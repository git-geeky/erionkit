-- ErionKit: an Erion MUD kit for Mudlet (Lua 5.1); the same code also runs under azMUD (Lua 5.4).
-- Entry point: the Mudlet profile's loader script runs  require("erionkit").start()  (README.md: Install).
--
-- Everything the kit learns is written to erionkit.db (SQLite) in the profile folder.
-- The kit reads the game and helps you decide; it never plays for you. Every key you press sends at most one game
-- action, a walk only walks, nothing is sent while you are away, and bot checks are only ever alerted (assist.lua).

local EK = rawget(_G, "EK") or {}
_G.EK = EK

EK.VERSION = "1.0.0"
EK.CLASS = "ErionKit"
-- The same kit runs in azMUD (Lua 5.4) and in Mudlet (Lua 5.1). In Mudlet, host_mudlet.lua provides the small
-- part of azMUD's scripting API the kit uses, and the map is Mudlet's own (mapper_mudlet.lua).
EK.HOST = rawget(_G, "getMudletVersion") and "mudlet" or "azmud"
if EK.HOST == "mudlet" then
  package.loaded["erionkit.host_mudlet"] = nil
  require("erionkit.host_mudlet")
end

-- Module state that survives 'ek reload' (who is logged in, the current room, what was already sent).
EK.kept = EK.kept or {}
function EK.keep(name)
  EK.kept[name] = EK.kept[name] or {}
  return EK.kept[name]
end
EK.modules = { "util", "db", "settings", "state", "prompt", "capture", "comms", "alerts", "events",
               "combat", "mobs", "items", "mapper", "places", "waypoints", "missions", "necro", "pets", "tactics", "pxtools", "zones", "hunt", "quest", "gauges", "msdp", "reports", "commands", "assist",
               "organize", "scout", "buffup", "seek", "openers", "stops", "help",
               "shops", "phrases", "facts", "tasks", "scrabble", "helpfiles", "gamefacts", "hangman", "dictionary" }

local function load_module(name)
  local file = (EK.HOST == "mudlet" and name == "mapper") and "mapper_mudlet" or name
  local full = "erionkit." .. file
  package.loaded[full] = nil
  local ok, mod = pcall(require, full)
  if not ok then
    azmud.echo("[ErionKit] failed to load " .. name .. ": " .. tostring(mod), "bold red")
    return nil
  end
  EK[name] = mod
  return mod
end

local pack = table.pack or function(...) return { n = select("#", ...), ... } end
local unpack_ = table.unpack or unpack

-- Wraps a callback so an error in one handler reports itself instead of breaking the line pipeline.
function EK.safe(where, fn)
  return function(...)
    local r = pack(pcall(fn, ...))
    if not r[1] then
      EK.warn(where .. ": " .. tostring(r[2]))
      return nil
    end
    return unpack_(r, 2, r.n)
  end
end

function EK.echo(text, style) azmud.echo("[EK] " .. text, style or "cyan") end
function EK.warn(text) azmud.echo("[EK] " .. text, "bold yellow") end
function EK.err(text) azmud.echo("[EK] " .. text, "bold red") end

-- Creates (or replaces) a regex trigger owned by the kit.
function EK.trigger(name, pattern, fn, opts)
  opts = opts or {}
  local o = { regex = true, name = "ek_" .. name, class = EK.CLASS }
  for k, v in pairs(opts) do o[k] = v end
  return azmud.trigger(pattern, EK.safe("trigger " .. name, fn), o)
end

-- Creates (or replaces) an alias owned by the kit. The callback gets the whole argument string.
EK.alias_names = EK.alias_names or {}
function EK.alias(name, fn)
  EK.alias_names[name] = true
  return azmud.alias(name, EK.safe("alias " .. name, function()
    -- a key of yours: one action may answer it (assist.lua)
    if EK.assist and EK.assist.key then EK.assist.key() end
    local args = (matches and matches[0]) or ""
    fn(EK.util.trim(args))
    if EK.assist and EK.assist.after_key then EK.assist.after_key(name) end
  end), { class = EK.CLASS })
end

-- Internal event bus between modules (prompt, fight_start, kill, room, ...).
EK.listeners = {}
function EK.listen(name, fn)
  EK.listeners[name] = EK.listeners[name] or {}
  table.insert(EK.listeners[name], fn)
end
function EK.emit(name, ...)
  for _, fn in ipairs(EK.listeners[name] or {}) do
    local ok, err = pcall(fn, ...)
    if not ok then EK.warn("on " .. name .. ": " .. tostring(err)) end
  end
end

EK.handlers = EK.handlers or {}
function EK.on(event, fn)
  local h = azmud.on(event, EK.safe("event " .. event, fn))
  EK.handlers[#EK.handlers + 1] = h
  return h
end

function EK.stop()
  for _, h in ipairs(EK.handlers or {}) do pcall(azmud.off, h) end
  EK.handlers = {}
  if EK.timers then for _, t in pairs(EK.timers) do pcall(function() t:cancel() end) end end
  EK.timers = {}
  if EK.db and EK.db.flush then pcall(EK.db.flush) end
end

function EK.every(name, seconds, fn)
  EK.timers = EK.timers or {}
  if EK.timers[name] then pcall(function() EK.timers[name]:cancel() end) end
  EK.timers[name] = azmud.every(seconds, EK.safe("timer " .. name, function() fn(); return true end))
end

function EK.start()
  if EK.started then EK.stop() end
  EK.started = true
  EK.listeners = {}
  for _, name in ipairs(EK.modules) do load_module(name) end
  -- init order matters: storage first, then state, then everything that writes or reads it
  for _, name in ipairs(EK.modules) do
    local m = EK[name]
    if m and m.init then
      local ok, err = pcall(m.init)
      if not ok then EK.err("init " .. name .. ": " .. tostring(err)) end
    end
  end
  EK.echo(string.format("ErionKit %s loaded. Type 'ek help'. Database: %s", EK.VERSION, (EK.db and EK.db.path) or "data/erionkit.db"))
  pcall(EK.every, "autoreload", 15, function() pcall(EK.check_update) end)
  pcall(function() EK.events.record("kit_loaded", EK.VERSION, nil) end)
  return EK
end

-- Auto-reload: an installed new version (init.lua's EK.VERSION changes, and reads the same twice 15 s apart so the
-- copy is complete) is loaded by itself as soon as you are out of a fight and not walking. 'ek set autoreload off'.
pcall(function() EK.init_path = debug.getinfo(1, "S").source:match("^@(.+)$") end)
function EK.check_update()
  if not EK.init_path or not (EK.settings and EK.settings.on("autoreload")) then return end
  local f = io.open(EK.init_path, "r")
  if not f then return end
  local text = f:read("*a")
  f:close()
  local v = text:match('EK%.VERSION%s*=%s*"([^"]+)"')
  if not v or v == EK.VERSION then EK.pending_version = nil; return end
  if EK.pending_version ~= v then EK.pending_version = v; return end
  if EK.state and EK.state.fighting and EK.state.fighting() then return end
  -- a walk that has not left its room for 45 s is stuck, not walking (live: 'e' into a keyless door every 10 s; the
  -- walk was never over long enough for 0.9.143, the fix for it, to load)
  local here = EK.mapper and EK.mapper.here and EK.mapper.here.vnum
  local t = EK.util and EK.util.now and EK.util.now() or os.time()
  if here ~= EK.reload_room then EK.reload_room, EK.reload_room_ts = here, t end
  if EK.mapper and EK.mapper.walk and t - (EK.reload_room_ts or t) < 45 then return end
  EK.pending_version = nil
  EK.echo("ErionKit " .. v .. " was installed: reloading (was " .. EK.VERSION .. ").", "bold cyan")
  azmud.after(0.2, function() EK.reload() end)
end

function EK.reload()
  EK.stop()
  EK.started = false
  for name in pairs(package.loaded) do
    if name == "erionkit" or name:find("^erionkit%.") then package.loaded[name] = nil end
  end
  return require("erionkit").start()
end

return EK
