-- Communication: tells, says, group, whispers, yells and every [channel] line.
-- Mudlet leaves text on the main feed. MSDP fills missing messages. History stays in SQLite.
-- Patterns follow the community ErionUI package's chat capture (tells/replies/says/gtell/[channel]).
local C = {}
local U = EK.util

-- Server info channels: logged as events, not as chatter.
C.INFO = {
  ["levels"] = true, ["global quest"] = true, ["logout"] = true, ["login"] = true, ["rankings"] = true,
  ["suicides"] = true, ["player deaths"] = true, ["new player"] = true, ["returned"] = true, ["junkyard"] = true,
  ["legend"] = true, ["achievement"] = true, ["scramble"] = true, ["quest"] = true, ["global junkyard"] = true,
  ["info"] = true, ["forum"] = true, ["announce"] = true, ["mudevent"] = true, ["guess"] = true,
  ["expedition"] = true, ["fighting"] = true,
}

C.EXIT_DIRS = { north = true, south = true, east = true, west = true, up = true, down = true, northeast = true,
  northwest = true, southeast = true, southwest = true, other = true }

local recent = {}   -- de-duplication between the text and MSDP copies of one message

local function norm(s) return U.lower(s):gsub("[^%w]", "") end

local function strip_quotes(m)
  m = U.trim(m)
  local inner = m:match("^'(.*)'$") or m:match('^"(.*)"$')
  return inner or m
end

local function is_dup(rec, line, source)
  local now = U.now()
  local n = norm(rec.msg or line or "")
  if n == "" then return false end
  for i = #recent, 1, -1 do
    local r = recent[i]
    if now - r.ts > 3 then table.remove(recent, i)
    elseif r.source ~= source and r.channel == rec.channel and
        (not r.who or not rec.who or r.who == rec.who) and
        (r.n == n or (#n > 12 and #r.n > 12 and (r.n:find(n, 1, true) or n:find(r.n, 1, true)))) then
      table.remove(recent, i)
      return true
    end
  end
  recent[#recent + 1] = {ts=now,n=n,source=source,channel=rec.channel,who=rec.who}
  return false
end

-- Returns a comms record for a line, or nil. dir: "in" (to you), "out" (from you), "room", "chan".
function C.classify(text)
  local t = text:gsub("^%[Fighting%]%s*", "")
  local who, msg

  who, msg = t:match("^(.-) tells you, (.*)$")
  if who then return { channel = "tell", dir = "in", who = who, msg = strip_quotes(msg) } end
  who, msg = t:match("^(.-) replies to you, (.*)$")
  if who then return { channel = "tell", dir = "in", who = who, msg = strip_quotes(msg) } end
  who, msg = t:match("^You tell (.-), (.*)$")
  if who then return { channel = "tell", dir = "out", who = who, msg = strip_quotes(msg) } end
  who, msg = t:match("^You reply to (.-), (.*)$")
  if who then return { channel = "tell", dir = "out", who = who, msg = strip_quotes(msg) } end
  who, msg = t:match("^(.-) whispers to you, (.*)$")
  if who then return { channel = "whisper", dir = "in", who = who, msg = strip_quotes(msg) } end
  who, msg = t:match("^You whisper to (.-), (.*)$")
  if who then return { channel = "whisper", dir = "out", who = who, msg = strip_quotes(msg) } end
  who, msg = t:match("^(.-) says to you, (.*)$")
  if who then return { channel = "say", dir = "in", who = who, msg = strip_quotes(msg) } end

  msg = t:match("^%(Gtell%)%s*[:>]%s*(.*)$") or t:match("^%(Group%)%s*(.*)$")
  if msg then
    who = msg:match("^([%w']+)[:%s]")
    return { channel = "gtell", dir = "chan", who = who, msg = msg }
  end
  msg = t:match("^%(Friend%)%s*(.*)$")
  if msg then return { channel = "friend", dir = "chan", who = msg:match("^([%w']+)"), msg = msg } end
  msg = t:match("^%(Reply%)%s*(.*)$")
  if msg then return { channel = "reply", dir = "chan", who = msg:match("^([%w']+)"), msg = msg } end
  msg = t:match("^Auction:%s*(.*)$")
  if msg then return { channel = "auction", dir = "chan", msg = msg } end
  msg = t:match("^<ghouse>%s*(.*)$")
  if msg then return { channel = "ghouse", dir = "chan", who = msg:match("^([%w']+)"), msg = msg } end

  local verb, rest = t:match("^You (%a+)(.*)$")
  if verb and (verb == "say" or verb == "ask" or verb == "exclaim" or verb == "chuckle") and rest:find("'", 1, true) then
    return { channel = "say", dir = "out", msg = strip_quotes(rest:gsub("^[^']*", "")) }
  end
  if verb == "yell" then return { channel = "yell", dir = "out", msg = strip_quotes(rest:gsub("^[^']*", "")) } end
  who, verb, msg = t:match("^(.-) (%a+), (.*)$")
  if who and (verb == "says" or verb == "asks" or verb == "exclaims" or verb == "chuckles") and not who:find("^You") then
    return { channel = "say", dir = "room", who = who, msg = strip_quotes(msg) }
  end
  who, msg = t:match("^(.-) yells,? (.*)$")
  if who and not who:find("^You") and #who < 40 then return { channel = "yell", dir = "room", who = who, msg = strip_quotes(msg) } end

  -- [channel] or <[channel]> prefix
  local chan
  chan, msg = t:match("^<?%[([%a][%a '%-]*)%]>?%s*(.*)$")
  if chan then
    local key = U.lower(chan)
    -- "[North ] - Snow Spire 2nd Floor": a line of the 'exits' command, not a channel
    if C.EXIT_DIRS[U.trim(key)] and (msg == "" or msg:find("^%-")) then return nil end
    if C.INFO[key] then return { channel = key, dir = "info", msg = msg } end
    who = msg:match("^([%w']+)[:%s]") or msg:match("^([%w']+)$")
    return { channel = key, dir = "chan", who = who, msg = msg }
  end
  return nil
end

function C.mentioned(msg)
  local low = " " .. U.lower(msg):gsub("[^%w]", " ") .. " "
  local names = {}
  if EK.state.char then names[#names + 1] = EK.state.char end
  for w in tostring(EK.settings.get("alert.names") or ""):gmatch("[^,]+") do names[#names + 1] = U.trim(w) end
  for _, n in ipairs(names) do
    if n ~= "" and low:find(" " .. U.lower(n) .. " ", 1, true) then return true end
  end
  return false
end

function C.window(text)
  if EK.HOST == "mudlet" then return end
  local win = EK.settings.get("comms.window")
  if win and win ~= "" then zs.cmd.window(win, os.date("%H:%M ") .. text) end
end

-- source: "text" or "msdp"
function C.record(rec, line, source)
  source = source or "text"
  if is_dup(rec, line, source) then return false end
  if EK.HOST == "mudlet" and source == "msdp" then
    azmud.echo(line or ("[" .. rec.channel .. "] " .. (rec.msg or "")))
  end
  EK.db.insert("comms", EK.state.base({ channel = rec.channel, dir = rec.dir, who = rec.who, msg = rec.msg,
    line = line, room = EK.state.room(), source = source or "text" }))
  if rec.dir == "info" then
    EK.events.record("info:" .. rec.channel, rec.msg, line)
    if rec.channel == "player deaths" then EK.emit("player_death", line or rec.msg or "") end
    return true
  end
  C.window(line or (rec.channel .. ": " .. (rec.who and (rec.who .. ": ") or "") .. (rec.msg or "")))
  EK.emit("comm", rec)
  -- alerts: never for your own messages
  if rec.dir == "out" then return true end
  local kind = rec.channel
  if rec.dir == "in" then kind = (rec.channel == "say") and "tell" or rec.channel end
  local mention = rec.dir ~= "in" and rec.msg and C.mentioned(rec.msg)
  if mention then EK.alerts.fire("mention", line)
  elseif kind == "tell" or kind == "whisper" or kind == "say" or kind == "gtell" or kind == "yell" then EK.alerts.fire(kind, line)
  elseif rec.dir == "chan" then EK.alerts.fire("channel", line) end
  return true
end

function C.on_line(text)
  local rec = C.classify(text)
  if not rec then return end
  C.record(rec, text, "text")
end

function C.init()
  recent = {}
  if EK.HOST == "mudlet" then
    local name = EK.settings.get("comms.window")
    if not name or name == "" then name = "Comms" end
    if name ~= "main" and (name == "Comms" or (azmud.host.windows or {})[name]) then
      local ok, result = pcall(hideWindow, name)
      local visible = type(windowIsVisible) == "function" and windowIsVisible(name)
      EK.events.record("comms_feed", "main", string.format("hide=%s visible=%s", tostring(ok and result), tostring(visible)))
    end
  end
  EK.listen("line", C.on_line)
end

-- ------------------------------------------------------------------ how a line is shown in 'ek comms'
-- Each line gets a colour by its kind and a weight:
--   3 FOR YOU   a tell or whisper to you, someone saying something to you or naming you, a bot check, your own death
--               on [Player Deaths]                                                     bold, marked "!!"
--   2 MATTERS   your group, friends and house; your achievements and rankings; a global quest or junkyard for your
--               levels; double/quadruple experience, events, copyovers                 bold, marked "! "
--   1 TALK      chat, newbie, says in the room, yells, auctions, your own tells        its colour
--   0 NOISE     logins, levels, other players' achievements, rankings and deaths, word games, hints, forum
--                                                                                     grey, marked "· "
C.KIND_COLOR = {
  tell = "magenta", whisper = "magenta", reply = "magenta", say = "white", yell = "yellow",
  gtell = "green", group = "green", friend = "pale_green", ghouse = "orange", house = "orange", clan = "orange",
  chat = "cyan", gossip = "cyan", ooc = "cyan", newbie = "light_sky_blue", auction = "khaki", hint = "cadet_blue",
  ["global quest"] = "gold", ["global junkyard"] = "gold", junkyard = "gold", ["quest target"] = "gold", quest = "gold",
  expedition = "gold", mudevent = "orange", announce = "orange", event = "orange", ["player deaths"] = "tomato",
  suicides = "tomato", achievement = "orchid", rankings = "orchid", legend = "orchid", guess = "dark_cyan",
  scramble = "dark_cyan", levels = "gray", login = "gray", logout = "gray", ["new player"] = "gray", returned = "gray",
  forum = "gray", info = "gray", errand = "gray",
}

local function mine(text)
  local me = EK.state.char
  return me and me ~= "" and (" " .. U.lower(text or "") .. " "):find("[^%a]" .. U.lower(me) .. "[^%a]") ~= nil
end

-- 0..3 (see above)
function C.importance(r)
  local ch = U.lower(r.channel or "")
  local line = tostring(r.line or r.msg or "")
  local low = U.lower(line)
  if low:find("botcheck", 1, true) or low:find("bot check", 1, true) then return 3 end
  if (ch == "tell" or ch == "whisper") then return r.dir == "in" and 3 or 1 end
  if ch == "say" and r.dir == "in" then return 3 end
  if r.dir ~= "out" and r.dir ~= "info" and r.msg and C.mentioned(r.msg) then return 3 end
  if ch == "player deaths" or ch == "suicides" then return mine(line) and 3 or 0 end
  if ch == "achievement" or ch == "rankings" or ch == "legend" then
    return (mine(line) or low:find("you've", 1, true) or low:find("^%[%a+%] you ")) and 2 or 0
  end
  if ch == "global quest" or ch == "global junkyard" or ch == "junkyard" or ch == "quest target" or ch == "expedition" or ch == "quest" then
    if mine(line) then return 2 end
    local lo, hi = low:match("levels? (%d+) to (%d+)")
    local lv = tonumber(EK.state.cur and EK.state.cur.level)
    if lo and lv and lv >= tonumber(lo) and lv <= tonumber(hi) then return 2 end
    return 0
  end
  if ch == "mudevent" or ch == "announce" or ch == "event" then
    if low:find("exp", 1, true) or low:find("quadrupled", 1, true) or low:find("doubled", 1, true) or low:find("copyover", 1, true)
       or low:find("reboot", 1, true) or low:find("has started", 1, true) then return 2 end
    return 1
  end
  if ch == "gtell" or ch == "group" or ch == "friend" or ch == "ghouse" or ch == "house" or ch == "clan" then return 2 end
  if r.dir == "info" or ch == "guess" or ch == "scramble" or ch == "hint" or ch == "forum" or ch == "levels" then return 0 end
  return 1
end

-- the colour, bold, and mark of a line
function C.look(r)
  local imp = C.importance(r)
  local color = C.KIND_COLOR[U.lower(r.channel or "")] or (r.dir == "info" and "gray" or "light_grey")
  if imp == 0 then color = "gray" end
  if imp == 3 and (r.channel == "player deaths" or tostring(r.line or ""):lower():find("botcheck", 1, true)) then color = "red" end
  local mark = ({ [3] = "!!", [2] = "! ", [1] = "  ", [0] = "\194\183 " })[imp]
  return color, imp >= 2, mark, imp
end

return C
