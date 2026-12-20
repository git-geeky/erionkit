-- assist: the gate every command the kit sends passes (commands.lua K.gate). What you type yourself never passes
-- here: only what the kit would send.
--
-- Erion's botting rule (3.3) forbids automation that moves you and then acts, chained move-and-act commands, fully
-- automated combat, quest or resource bots, play away from the keyboard, and scripts or triggers that give an
-- advantage during seasonal or player events; its test: "If I left the computer right now, would my character keep
-- acting or gaining rewards?" This kit keeps it by construction, and no setting changes that:
--
--   * one action per key press: a game action the kit sends goes out only as the answer to a key you just pressed
--     for it (an 'ek' command, px, a spell shortcut) - one action, within assist.window seconds of the press;
--   * reading commands (look, score, eq, lore, help, quest info, ...) pass only as the answer to something you just
--     did - a key you pressed, or a line you typed that is not a move - within assist.window seconds: they change
--     nothing. A reading run you start ('ek loreall', 'ek gearcheck', 'ek parcels') reads on while you keep playing
--     (a key or a typed line in the last assist.present seconds, 300). Nothing reads for you after a step, and
--     nothing at all is sent while you are away;
--   * a walk you start (mgo, rt, goto, a map double-click) moves you and does nothing else: its steps pass, and once
--     a step has gone no action follows without a new press;
--   * nothing acts on what the game shows: what the kit would do to save you (flee, recall, wake, rub eyes, sun
--     dome, petcall) is announced and sent by your next px; everything else is only said.
local A = EK.keep("assist")
local U = EK.util

local function S(k) return EK.settings.get(k) end
-- the windows are clamped, so no setting can make the kit act for you while you are away
local function secs(k, d, max) return math.max(1, math.min(tonumber(S(k)) or d, max)) end
local function now() return U.now() end

A.key_ts = A.key_ts or 0
A.credit = A.credit or 0
A.pending = A.pending or {}
A.held = A.held or {}            -- first word -> { n, last_echo }

-- what never acts: reading, looking, asking, the client's own settings (the answers feed the kit's tables)
A.PASSIVE = { "^$", "^l$", "^look$", "^look ", "^l ", "^glance", "^exits$", "^scan", "^score", "^sc$", "^aff",
  "^eq$", "^equip", "^i$", "^inv", "^prac$", "^practice$", "^spells", "^skills", "^train$", "^quest info",
  "^quest time", "^quest$", "^gq info", "^gquest info", "^gq$", "^expedition info", "^expedition time", "^help ",
  "^who", "^time$", "^weather", "^prompt", "^wimpy", "^mission list", "^missions$", "^areas",
  "^consider ", "^con ", "^lore ", "^appraise ", "^identify ", "^look in ", "^l in ", "^list$", "^pets$", "^waypoint$",
  "^waypoints$", "^battlespam", "^worth", "^gold$", "^balance", "^compare ", "^rule", "^levels", "^limit$",
  "^map$", "^where", "^config$", "^channels", "^note list", "^daily$", "^weekly$", "^monthly$",
  "^\27", "^botcheck$", "^scrabble inventory", "^tally", "^eqset list", "^post list", "^post lore ",
  "^socials$", "^commands$", "^race list$", "^mission$", "^mission nearby$", "^mission info", "^expedition$", "^mudpie$" }

-- what the kit would do to save you: announced, and sent by your next px
A.REFLEX = {
  { "^flee$", 1, "flee: you are low and the fight is going badly" },
  { "^recall$", 2, "recall: out of the fight that nearly killed you" },
  { "^wake$", 3, "wake" },
  { "^rub", 4, "rub eyes: you are blind" },
  { "^cast 'sun dome'", 5, "sun dome: the sun burns you" },
  { "^petcall$", 6, "petcall: your pets were left behind" },
}
A.said = A.said or {}            -- reflex -> when it was last announced

-- one mode: the kit acts on your keys (there is no automatic mode and no hunting loop in this kit)
function A.mode() return "assist" end

-- a key you pressed for the kit (an ek command, px, a spell shortcut, buffup): one action may answer it
function A.key()
  A.key_ts = now()
  A.credit = 1
end

-- a line you typed yourself (commands.lua): the kit may read what it did (not after a move); it gives no action
function A.touch(cmd)
  A.any_ts = now()
  if A.is_move(U.lower(U.trim(cmd or ""))) then return end
  A.typed_ts = now()
end
function A.allow() end

-- after a key's own handler has run: an action it did not use is not left for anything else. Only buffup (and bf)
-- answer later (the cast follows 'aff'), so their one action waits out the window.
A.LATER = { buffup = true, bf = true }
function A.after_key(name)
  if not A.LATER[name] then A.credit = 0 end
end

-- within assist.window of a key you pressed or a line you typed (not a move)
function A.responding()
  return now() - math.max(A.key_ts or 0, A.typed_ts or 0) <= secs("assist.window", 8, 15)
end

-- any line you typed (moves too) or key you pressed in the last assist.present seconds
function A.present()
  return now() - math.max(A.key_ts or 0, A.typed_ts or 0, A.any_ts or 0) <= secs("assist.present", 300, 600)
end

-- a reading run you started with a key (lore everything, read the parcels): its reading commands pass for up to
-- n seconds (at most 900) while you are present; A.reading(0) ends it
function A.reading(n)
  A.read_until = (n and n > 0) and (now() + math.min(n, 900)) or 0
end

function A.recent()
  return now() - (A.key_ts or 0) <= secs("assist.window", 8, 15)
end


-- the send gate (commands.lua K.gate): true = held
function A.hold(cmd)
  local low = U.lower(U.trim(cmd or ""))
  local t = now()
  for _, p in ipairs(A.PASSIVE) do
    if low:find(p) then
      if A.responding() then return false end
      if now() < (A.read_until or 0) and A.present() then return false end
      A.unasked = (A.unasked or 0) + 1
      return true
    end
  end
  local mp = EK.mapper
  if A.is_move(low) then
    -- a step of a walk you started: it moves you, and no action may follow it without a new press
    if mp and mp.walk and mp.walk.user and A.present() then A.credit = 0; return false end
    if A.credit > 0 and A.recent() then A.credit = 0; return false end
  else
    for _, r in ipairs(A.REFLEX) do
      if low:find(r[1]) then
        if A.credit > 0 and A.recent() then A.credit = 0; return false end
        A.pending[low] = { cmd = cmd, prio = r[2], why = r[3], ts = t }
        if t - (A.said[low] or 0) > 6 then
          A.said[low] = t
          if r[2] <= 2 then
            EK.alerts.banner("ASSIST: " .. r[3] .. " - press px", "bold red")
          elseif r[2] <= 5 and r[2] ~= 3 then
            EK.warn("assist: " .. r[3] .. " - press px")
          end
          EK.events.record("assist_reflex", low, r[3])
        end
        return true
      end
    end
    if A.credit > 0 and A.recent() then A.credit = 0; return false end
  end
  local key = low:match("^(%S+)") or low
  local h = A.held[key] or { n = 0, echo = 0 }
  A.held[key] = h
  h.n = h.n + 1
  if t - h.echo > 60 then
    h.echo = t
    EK.events.record("assist_held", low, tostring(h.n))
    EK.echo(string.format("held '%s': the kit sends one action for each key you press", low), "dim_grey")
  end
  return true
end

local MOVES = { n = 1, s = 1, e = 1, w = 1, u = 1, d = 1, ne = 1, nw = 1, se = 1, sw = 1, north = 1, south = 1,
  east = 1, west = 1, up = 1, down = 1, northeast = 1, northwest = 1, southeast = 1, southwest = 1 }
function A.is_move(low)
  return MOVES[low] ~= nil or low:find("^open ") ~= nil or low:find("^unlock ") ~= nil or low:find("^enter") ~= nil
end

-- px: the held reflexes still worth doing, most urgent first (flee only while fighting, recall only when hurt). px
-- sends the first; the rest stay held for the presses after it.
function A.take_reflexes()
  local out, t = {}, now()
  local fighting = EK.state.fighting()
  local c = EK.state.cur or {}
  local hp = U.pct(c.hp, c.maxhp) or 100
  for k, p in pairs(A.pending) do
    local fresh = t - p.ts < 30
    local ok = fresh
    if p.prio == 1 then ok = fresh and fighting end
    if p.prio == 2 then ok = fresh and (fighting or hp < 50) end
    if ok then out[#out + 1] = p else A.pending[k] = nil end
  end
  table.sort(out, function(a, b) return a.prio < b.prio end)
  if out[1] then A.pending[U.lower(U.trim(out[1].cmd))] = nil end
  return out
end

function A.status()
  local lines = { "assist: the kit sends one action for each key you press (px, an ek command, a spell shortcut); " ..
    "reading commands only in answer to what you did; a walk you start moves you and nothing else." }
  local held = {}
  for k, h in pairs(A.held) do held[#held + 1] = string.format("%s x%d", k, h.n) end
  table.sort(held)
  lines[#lines + 1] = "  held since the last load: " .. (#held > 0 and table.concat(held, ", ") or "nothing")
  if (A.unasked or 0) > 0 then lines[#lines + 1] = string.format("  reading commands nobody asked for, not sent: %d", A.unasked) end
  local p = {}
  for _, r in pairs(A.pending) do p[#p + 1] = r.why end
  if #p > 0 then lines[#lines + 1] = "  waiting for your px: " .. table.concat(p, "; ") end
  return lines
end

function A.init()
  A.held = {}
  -- logging in is something you did (your name and password, or Mudlet's login for you): the kit's prompt setup and
  -- the reads that follow answer it
  EK.listen("login", function() A.typed_ts = now(); A.any_ts = now() end)
end

return A
