-- Mudlet host: the part of azMUD's scripting API that ErionKit uses, on top of Mudlet's Lua API (Mudlet 4.17+/5.x,
-- Lua 5.1). Loaded by init.lua only when running inside Mudlet; it defines the globals 'azmud' and 'zs'.
--
-- Lines are dispatched the way azMUD does it, so the kit behaves the same in both clients:
--   a prompt (a line ended by telnet GA) runs the prompt triggers first, then the line is run again as a normal line
--   through the other triggers; every other line runs through all triggers that are not prompt-only.
-- One Mudlet trigger feeds the dispatcher; kit triggers are PCRE regexes (Mudlet's rex_pcre2), compiled once.
-- One table for the life of the profile: 'ek reload' loads this file again, and the Mudlet trigger, aliases and event
-- handlers made by the previous load must be found and removed, or every line would be handled twice.
local H = (rawget(_G, "azmud") and rawget(azmud, "host")) or {}
local rex = rawget(_G, "rex") or require("rex_pcre2")
local unpack_ = table.unpack or unpack

azmud = rawget(_G, "azmud") or {}
zs = rawget(_G, "zs") or {}
zs.cmd = zs.cmd or {}

H.triggers = H.triggers or {}      -- ordered: { name, re, fn, prompt, online }
H.byname = H.byname or {}
H.aliases = H.aliases or {}        -- name -> Mudlet alias id
H.inputs = H.inputs or {}          -- handlers for every line sent to the MUD
H.msdp_fns = H.msdp_fns or {}      -- onMSDP handlers
H.msdp_vars = H.msdp_vars or {}    -- variables with a Mudlet event handler already
H.windows = H.windows or {}

local function home() return (getMudletHomeDir():gsub("\\", "/")) end
H.home = home

-- ------------------------------------------------------------------ output

local COLORS = { default = "light_grey", cyan = "cyan", yellow = "yellow", red = "red", green = "green",
                 white = "white", magenta = "magenta", blue = "royal_blue", gray = "gray", grey = "gray" }

local function style_color(style)
  local c = tostring(style or "cyan"):match("(%a+)%s*$") or "cyan"
  return COLORS[c] or c
end

-- Inside a trigger the text goes on a line of its own after the line being processed (Mudlet appends echo() to that
-- line); elsewhere (aliases, timers) it starts a fresh line if the last one has text, and ends its own line, so the
-- next output from the game or your next command does not run on.
local function last_line_open()
  local n = getLastLineNumber("main")
  local l = n and getLines("main", n, n + 1)
  return l and l[1] and l[1] ~= "" or false
end

function azmud.echo(text, style)
  local s = tostring(style or "")
  local inside = azmud.line ~= nil
  if inside or last_line_open() then echo("\n") end
  fg(style_color(style))
  if s:find("bold") then setBold(true) end
  echo(tostring(text))
  resetFormat()
  if not inside then echo("\n") end
end

-- a line in any of Mudlet's named colours (color_table: "orchid", "pale_green", ...), bold or not
function azmud.echo_color(text, color, bold)
  local inside = azmud.line ~= nil
  if inside or last_line_open() then echo("\n") end
  if not pcall(fg, color) then fg("light_grey") end
  if bold then setBold(true) end
  echo(tostring(text))
  resetFormat()
  if not inside then echo("\n") end
end

-- the line being processed, with azMUD's two line operations
local LineMT = {}
LineMT.__index = LineMT
function LineMT:colorall(style)
  selectCurrentLine()
  fg(style_color(style))
  if tostring(style or ""):find("bold") then setBold(true) end
  resetFormat()
  deselect()
end
function LineMT:replace(text)
  selectCurrentLine()
  replace(text)
  deselect()
end
-- off the screen (still read by every trigger, stored and captured)
function LineMT:gag()
  deleteLine()
end

-- ------------------------------------------------------------------ triggers

local function compile(pattern)
  local ok, re = pcall(rex.new, pattern)
  if ok then return re end
  return nil, re
end

function azmud.trigger(pattern, fn, opts)
  opts = opts or {}
  local name = opts.name or ("anon" .. tostring(#H.triggers + 1))
  if opts.type == "input" then
    H.inputs[name] = fn
    return name
  end
  local re, err = compile(pattern)
  if not re then
    azmud.echo("[ErionKit] bad trigger pattern " .. name .. ": " .. tostring(err), "bold red")
    return nil
  end
  local t = { name = name, re = re, fn = fn, prompt = opts.prompt and true or false, online = opts.online ~= false }
  local old = H.byname[name]
  if old then
    for i, x in ipairs(H.triggers) do if x == old then H.triggers[i] = t end end
  else
    H.triggers[#H.triggers + 1] = t
  end
  H.byname[name] = t
  return name
end

local function run(t, text)
  local caps = { t.re:match(text) }
  if caps[1] == nil then return end
  local n = #caps
  -- a pattern without groups gives the whole match; groups that did not take part come back as false
  for i = 1, n do if caps[i] == false then caps[i] = nil end end
  t.fn(unpack_(caps, 1, n))
end

function H.dispatch()
  local text = line or ""
  local prompt = isPrompt and isPrompt() or false
  local list = H.triggers
  if prompt then
    azmud.line = setmetatable({ text = text, prompt = true }, LineMT)
    for _, t in ipairs(list) do if t.prompt then run(t, text) end end
    azmud.line = setmetatable({ text = text, prompt = false }, LineMT)
    for _, t in ipairs(list) do if not t.prompt and t.online then run(t, text) end end
  else
    azmud.line = setmetatable({ text = text, prompt = false }, LineMT)
    for _, t in ipairs(list) do if t.online then run(t, text) end end
  end
  azmud.line = nil
end

-- ------------------------------------------------------------------ aliases

-- 'name' alone or 'name <arguments>'; the callback reads the arguments from matches[0], as in azMUD
function azmud.alias(name, fn)
  if H.aliases[name] then killAlias(H.aliases[name]) end
  local pat = "^" .. name:gsub("([%^%$%(%)%.%[%]%*%+%-%?\\|{}])", "\\%1") .. "(?:\\s+(.*))?$"
  H.aliases[name] = tempAlias(pat, function()
    local args = matches[2] or ""
    local saved = matches
    matches = { [0] = args }
    local ok, err = pcall(fn)
    matches = saved
    if not ok then azmud.echo("[ErionKit] alias " .. name .. ": " .. tostring(err), "bold red") end
  end)
  return name
end

function azmud.execute(text) expandAlias(text, true) end

-- ------------------------------------------------------------------ sending

function azmud.send(cmd) send(cmd, true) end

function H.on_send(_, cmd)
  for _, fn in pairs(H.inputs) do
    local ok, err = pcall(fn, cmd)
    if not ok then azmud.echo("[ErionKit] input: " .. tostring(err), "bold red") end
  end
end

-- ------------------------------------------------------------------ events, timers, clock

local EVENTS = { onConnect = "sysConnectionEvent", onDisconnect = "sysDisconnectionEvent" }

function azmud.on(event, fn)
  if event == "onMSDP" then
    H.msdp_fns[#H.msdp_fns + 1] = fn
    return { msdp = fn }
  end
  local ev = EVENTS[event] or event
  return { id = registerAnonymousEventHandler(ev, function() fn() end) }
end

function azmud.off(h)
  if not h then return end
  if h.id then killAnonymousEventHandler(h.id) end
  if h.msdp then
    for i, f in ipairs(H.msdp_fns) do if f == h.msdp then table.remove(H.msdp_fns, i); break end end
  end
end

local Timer = {}
Timer.__index = Timer
function Timer:cancel() if self.id then killTimer(self.id); self.id = nil end end

function azmud.after(sec, fn)
  local t = setmetatable({}, Timer)
  t.id = tempTimer(sec, function() t.id = nil; fn() end)
  return t
end

-- fn returning a true value keeps it going
function azmud.every(sec, fn)
  local t = setmetatable({}, Timer)
  t.id = tempTimer(sec, function()
    local ok, keep = pcall(fn)
    if not ok or not keep then t:cancel() end
  end, true)
  return t
end

function azmud.time() return getEpoch() end

function azmud.profile()
  local host, port = getConnectionInfo()
  return { host = host, port = port, name = getProfileName() }
end

function azmud.isconnected()
  local _, _, connected = getConnectionInfo()
  return connected and true or false
end

azmud.json = {
  encode = function(v) return yajl.to_string(v) end,
  decode = function(s) return yajl.to_value(s) end,
  null = yajl.null,
}

-- ------------------------------------------------------------------ sound, status bar, windows

-- alert.sound off (the default): no beep and no sound at all
local function silent()
  local ok, on = pcall(function() return EK.settings.on("alert.sound") end)
  return not (ok and on)
end
azmud.silent = silent

function azmud.sound(file)
  if silent() then return end
  local path = home() .. "/erionkit/sounds/" .. file
  if not io.open(path, "rb") then path = home() .. "/sounds/" .. file end
  playSoundFile(path)
end

function azmud.beep()
  if silent() then return end
  pcall(playSoundFile, home() .. "/erionkit/sounds/beep.wav")
  pcall(alert, 3)
end

-- space under the main console for the kit's bars (status line, gauges); it only ever grows
function H.reserve_bottom(px)
  if (H.bottom or 0) >= px then return end
  H.bottom = px
  pcall(setBorderBottom, px)
end

function azmud.status(text)
  if not H.status then
    local ok, lbl = pcall(function()
      H.reserve_bottom(22)
      return Geyser.Label:new({ name = "ErionKitStatus", x = 0, y = -22, width = "100%", height = 22,
                                fgColor = "white", color = "#202830" })
    end)
    if not ok then return end
    H.status = lbl
  end
  local safe = tostring(text):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
  H.status:echo("&nbsp;" .. safe)
end

function zs.cmd.window(name, text)
  if not H.windows[name] then
    pcall(openUserWindow, name)
    H.windows[name] = true
  end
  echo(name, tostring(text) .. "\n")
end

-- ------------------------------------------------------------------ MSDP

local function msdp_value(var)
  local v = rawget(_G, "msdp") and msdp[var]
  if type(v) == "table" then return yajl.to_string(v) end
  if v == nil then return "" end
  return tostring(v)
end

local function watch_msdp(var)
  if H.msdp_vars[var] then return end
  H.msdp_vars[var] = registerAnonymousEventHandler("msdp." .. var, function()
    local value = msdp_value(var)
    for _, fn in ipairs(H.msdp_fns) do pcall(fn, var, value) end
  end)
end

-- IAC SB <opt> <payload> IAC SE; for MSDP (69) "\1VAR\2VAL" goes through Mudlet's own sendMSDP
function zs.cmd.sendsb(opt, payload)
  if opt == 69 then
    local var, val = payload:match("^\1([^\2]*)\2(.*)$")
    if not var then return end
    if var == "REPORT" then watch_msdp(val) end
    if var == "LIST" then watch_msdp(val) end
    sendMSDP(var, val)
  else
    sendSocket(string.char(255, 250, opt) .. payload .. string.char(255, 240))
  end
end

-- ------------------------------------------------------------------ start

function H.start()
  if H.trigger_id then killTrigger(H.trigger_id) end
  H.trigger_id = tempRegexTrigger("^(.*)$", H.dispatch)
  if H.send_handler then killAnonymousEventHandler(H.send_handler) end
  H.send_handler = registerAnonymousEventHandler("sysDataSendRequest", H.on_send)
  if H.speedwalk_handler then killAnonymousEventHandler(H.speedwalk_handler) end
  H.speedwalk_handler = registerAnonymousEventHandler("doSpeedWalk", function()
    if EK and EK.mapper and EK.mapper.speedwalk then EK.mapper.speedwalk() end
  end)
end

function H.reset()
  H.triggers, H.byname, H.inputs, H.msdp_fns = {}, {}, {}, {}
  for _, id in pairs(H.msdp_vars) do killAnonymousEventHandler(id) end
  H.msdp_vars = {}
  for _, id in pairs(H.aliases) do killAlias(id) end
  H.aliases = {}
end

azmud.host = H
H.reset()
H.start()
return H
