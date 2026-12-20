-- quest: what Erion says about your quests, expeditions and global quests (help 197, help expedition, help 200) -
-- read from 'quest info', 'quest request', 'expedition info' and the channels, kept, and shown by 'ek quest'. The kit
-- never asks for, works on, gives up or turns in a quest for you.
--
-- Live formats (Adventures Unlimited, The Giver):
--   "The Giver says to you, 'Thank you, brave <name>! Please hunt down a retired priest of Priests Chamber of Rest
--    and Repose in Temple Veritas. You have 21 minutes to complete the quest.'"
--   "You are on a quest to slay a retired priest in the vicinity of Priests Chamber of Rest and Repose in Temple
--    Veritas."     "[QUEST TARGET](Level 55)(N) A retired priest still lives in the temple."
--   "You have almost completed your QUEST!"   "You can go on another quest in 2 minutes and 38 seconds."
--   "... As a reward, I am giving you 36 questpoints and 728 gold.'"
--   "-------------------[ Expedition Targets ]-------------------" "Find and kill the giant rat in Old Reactor."
--   "You have 45 minutes to complete your expedition."
local Q = EK.keep("quest")
local U = EK.util

local function S(k) return EK.settings.get(k) end
local function now() return U.now() end
local function H() return EK.hunt end
local function M() return EK.mapper end
local function cur() return EK.state.cur or {} end
local function say(text, style) EK.echo("quest: " .. text, style or "bold magenta") end
-- what the kit asks Erion here only reads (quest info, quest time, expedition info)
local function send(cmd) azmud.send(cmd) end

Q.log = Q.log or {}

-- ------------------------------------------------------------------ reading Erion

-- "X in Y" (or "X of Y") where Y is a zone: the last " in " / " of " whose right side is a zone the kit knows (live:
-- the Giver said "... in the vicinity of Baeledon Cemetery in Dusk to Dawn" and 'quest info' "... of Dusk to Dawn")
function Q.split_area(s)
  s = U.trim((U.trim(s or ""):gsub("%s+%(here%)$", ""):gsub("[%.!]+$", "")))
  local best, blen
  for _, sep in ipairs({ " in ", " of " }) do
    local i = 1
    while true do
      local a, b = s:find(sep, i, true)
      if not a then break end
      local right = s:sub(b + 1)
      if (EK.zones.by[U.lower(right)] or Q.area_id(right)) and (not best or a > best) then best, blen = a, #sep end
      i = a + 1
    end
  end
  if not best then
    best = s:match("^.*() in ")
    blen = 4
  end
  if not best then return s, nil end
  return U.trim(s:sub(1, best - 1)), U.trim(s:sub(best + blen))
end

-- "2 minutes and 38 seconds" / "45 minutes" / "1 minute" -> seconds
function Q.secs(text)
  local m = tonumber(text:match("(%d+) minutes?")) or 0
  local s = tonumber(text:match("(%d+) seconds?")) or 0
  local h = tonumber(text:match("(%d+) hours?")) or 0
  if m == 0 and s == 0 and h == 0 then return nil end
  return h * 3600 + m * 60 + s
end

-- the map's id of a zone by name (the map gains zones as you explore them: looked up again when missing)
function Q.area_id(name)
  local id = EK.zones.area_id(name)
  if id then return id end
  if now() - (Q.ids_ts or 0) > 30 then
    Q.ids_ts = now()
    EK.zones.ids = nil
    id = EK.zones.area_id(name)
  end
  return id
end

local function lname(s)
  s = U.lower(U.trim(s or ""))
  return (s:gsub("^the ", ""):gsub("^an? ", ""))
end

function Q.on_request(lines)
  local t = now()
  local text = table.concat(lines, " ")
  -- live: "... You have 21 minutes to complete the quest.'" and "... You have 23 minutes to complete this quest.'"
  local mins = text:match("You have (%d+) minutes? to complete th%a+ quest")
  if mins then
    Q.quest = { deadline = t + tonumber(mins) * 60, asked = t, raw = text:sub(1, 300) }
    local who = text:match("[Hh]unt down (.-) in the vicinity of") or text:match("[Hh]unt down (.+) of .+ in .+%. You have")
    Q.quest.guess = who
    EK.events.record("quest_got", tostring(mins) .. " min", text:sub(1, 250))
    send("quest info")
    return
  end
  local wait = text:match("another quest in ([^%.]+)") or text:match("must wait ([^%.]+)")
  local secs = wait and Q.secs(wait)
  if text:find("already on a quest", 1, true) then
    if not Q.quest then
      Q.quest = { deadline = t + 600, asked = t }
      send("quest info")
      azmud.after(1.5, function() send("quest time") end)
    end
    return
  end
  -- live (a recover quest): a story ("This is a sad business. A young peasant lad ...") with no "You have N
  -- minutes to complete" the kit read: the questmaster spoke and named no wait, so it is a quest; read it
  if not secs and text:find("says to you, '", 1, true) and not text:lower():find("you must", 1, true) then
    Q.quest = { deadline = t + 600, asked = t, raw = text:sub(1, 300) }
    EK.events.record("quest_got", "story", text:sub(1, 250))
    send("quest info")
    azmud.after(1.5, function() send("quest time") end)
    return
  end
  Q.next_quest = t + (secs or 60) + 2
  EK.events.record("quest_refused", tostring(secs), text:sub(1, 250))
  -- "You cannot do this while on a global junkyard." / "... global quest.": 'gj quit' or 'gquest quit' first
  if text:find("while on a global junkyard", 1, true) then say("leave the global junkyard first: 'gj quit'.") end
  if text:find("while on a global quest", 1, true) then say("leave the global quest first: 'gquest quit'.") end
end

function Q.on_info(lines)
  local t = now()
  local text = table.concat(lines, " ")
  if text:find("aren't currently on a quest", 1, true) or text:find("not currently on a quest", 1, true) then
    if Q.quest and not Q.quest.done then EK.events.record("quest_gone", tostring(Q.quest.mob), "quest info: none") end
    Q.quest = nil
    local wait = text:match("another quest in ([^%.]+)")
    if wait and Q.secs(wait) then Q.next_quest = t + Q.secs(wait) + 2 end
    return
  end
  local wait0 = text:match("another quest in ([^%.]+)")
  if wait0 and Q.secs(wait0) then Q.next_quest = t + Q.secs(wait0) + 2 end
  local info
  for _, l in ipairs(lines) do
    local rem = l:match("You have (.-) to complete this quest") or l:match("You have (.-) remaining on your timer")
    if rem and Q.secs(rem) and Q.quest then Q.quest.deadline = t + Q.secs(rem) end
    if l:find("You are on a quest to", 1, true) then info = l end
  end
  if not info then return end
  -- the sentence itself (joined, in case a client wrapped it), up to its full stop
  info = text:match("(You are on a quest to .-%.)%s") or text:match("(You are on a quest to .-%.)$") or info
  local verb, rest = info:match("You are on a quest to (%a+) (.+)$")
  if not verb then return end
  if verb == "spar" then rest = rest:gsub("^with ", "") end
  rest = U.trim(rest):gsub("[%.!]+$", "")
  local mob, place = rest:match("^(.-) in the vicinity of (.+)$")
  if not mob then mob, place = rest:match("^(.-) in (.+)$") end
  local room, area = Q.split_area(place or "")
  local fresh = not Q.quest
  Q.quest = Q.quest or { deadline = t + 600, asked = t }
  local q = Q.quest
  local same = q.mob == mob
  q.verb, q.mob, q.room, q.area = U.lower(verb), mob, room, area
  if text:find("almost completed", 1, true) then q.done = true end
  if same and not fresh then return end
  EK.events.record("quest_target", string.format("%s %s", tostring(verb), tostring(mob)), string.format("%s / %s", tostring(room), tostring(area)))
  say(string.format("%s %s near %s in %s (%d min left)", verb, tostring(mob), tostring(room), tostring(area),
    math.floor(((q.deadline or t) - t) / 60)))
  if fresh then send("quest time") end
  if q.verb ~= "slay" and q.verb ~= "recover" then
    -- only kill and recover quests are known so far: the text of the others is kept to learn them
    EK.events.record("quest_unknown_kind", q.verb, text:sub(1, 250))
  end
end

function Q.on_exped(lines)
  local t = now()
  local text = table.concat(lines, " ")
  local targets = {}
  local done_n = 0
  for _, l in ipairs(lines) do
    local what = l:match("^%s*Find and kill (.+)$")
    if what then
      -- live: "Find and kill a human officer in Grim Deeps. (here)" in the zone you are in
      what = U.trim(what):gsub("%s*%b()%s*$", "")
      local mob, area = Q.split_area(what)
      local fin = l:lower():find("complete", 1, true) ~= nil or l:find("%(done%)") ~= nil or l:find("✓", 1, true) ~= nil
      mob = mob:gsub("%s*%(.-%)%s*$", "")
      if fin then done_n = done_n + 1 end
      targets[#targets + 1] = { mob = mob, area = area, done = fin }
    end
  end
  local left
  for _, l in ipairs(lines) do
    local mins = l:match("You have (.-) to complete your expedition") or l:match("You have (.-) to complete this expedition")
    if mins and Q.secs(mins) then left = Q.secs(mins) end
  end
  if left and Q.exped and #targets == 0 then Q.exped.deadline = t + left end
  -- granted, but the list came after the prompt: ask for it
  if #targets == 0 and not Q.exped and text:find("to complete this expedition", 1, true) then
    Q.exped = { targets = {}, deadline = t + (left or 2700), asked = t, total = 0 }
    azmud.after(1, function() send("expedition info") end)
    return
  end
  if #targets > 0 then
    local old = Q.exped
    if old and #old.targets == 0 then old = nil end
    if not old then
      Q.exped = { targets = targets, deadline = t + (left or 2700), asked = t, total = #targets }
      local names = {}
      for _, x in ipairs(targets) do names[#names + 1] = x.mob .. " (" .. tostring(x.area) .. ")" end
      EK.events.record("exped_got", tostring(#targets), table.concat(names, "; "):sub(1, 250))
      say("expedition: " .. table.concat(names, ", "))
    else
      -- a later 'expedition info': targets it no longer lists, or marks complete, are done
      if left then old.deadline = t + left end
      if done_n == 0 and #targets <= #old.targets then
        -- Erion lists what is left (live): that list decides. Each listed target re-opens one of ours of that name and
        -- zone (one still open first); the rest are done (live, a misread zone had closed a second officer).
        local was = {}
        for i, o in ipairs(old.targets) do was[i] = o.done; o.done = true end
        for _, x in ipairs(targets) do
          local pick
          for i, o in ipairs(old.targets) do
            if o.done and not was[i] and lname(o.mob) == lname(x.mob) and U.lower(o.area or "") == U.lower(x.area or "") then pick = o; break end
          end
          if not pick then
            for _, o in ipairs(old.targets) do
              if o.done and lname(o.mob) == lname(x.mob) and U.lower(o.area or "") == U.lower(x.area or "") then pick = o; break end
            end
          end
          if pick then pick.done = false end
        end
      elseif done_n > 0 then
        for i, x in ipairs(targets) do if old.targets[i] and x.done then old.targets[i].done = true end end
      end
    end
    return
  end
  -- live 'expedition info' when all are dead: the header, "You have killed all of your targets.", the footer
  local low = U.lower(text)
  if Q.exped and (low:find("almost completed your expedition", 1, true) or low:find("return to the expedition giver", 1, true)
     or low:find("killed all of your targets", 1, true) or (#targets == 0 and low:find("expedition targets", 1, true))) then
    for _, x in ipairs(Q.exped.targets) do x.done = true end
    return
  end
  if text:find("not currently on an expedition", 1, true) or text:find("aren't currently on an expedition", 1, true) then
    if Q.exped then EK.events.record("exped_gone", nil, text:sub(1, 200)) end
    Q.exped = nil
  end
  local wait = text:match("wait ([^%.]+)") or text:match("another expedition in ([^%.]+)") or text:match("again in ([^%.]+)")
  local secs = wait and Q.secs(wait)
  if text:find("already on an expedition", 1, true) then
    if not Q.exped then send("expedition info") end
    return
  end
  if Q.asked_exped and t - Q.asked_exped < 10 and not Q.exped then
    Q.next_exped = t + (secs or 300) + 2
    EK.events.record("exped_refused", tostring(secs), text:sub(1, 250))
  end
end

function Q.on_reward(kind, qp, gold)
  local t = now()
  Q.turnins = {}
  EK.events.record("q_reward_" .. kind, string.format("qp %s gold %s", tostring(qp), tostring(gold)), nil)
  Q.log[#Q.log + 1] = { ts = t, kind = kind, qp = tonumber(qp) or 0, gold = tonumber(gold) or 0 }
  if kind == "quest" then
    Q.quest = nil
    Q.next_quest = t + 185
    azmud.after(1.5, function() send("quest time") end)
  else
    Q.exped = nil
    Q.next_exped = t + 25 * 60 + 5
  end
  Q.answer_until = nil
  say(string.format("%s turned in: %s qp, %s gold", kind == "quest" and "quest" or "expedition", tostring(qp), tostring(gold)))
end

-- the kill that completed a part of the expedition: the target with that name (else one in this zone)
function Q.on_exped_part()
  local e = Q.exped
  if not e then send("expedition info"); return end
  local dead = lname(Q.last_dead)
  local hit
  for _, x in ipairs(e.targets) do
    if not x.done and dead ~= "" and lname(x.mob) == dead then hit = x; break end
  end
  if not hit then
    local here = M().here and M().here.vnum
    local an = here and getRoomAreaName(getRoomArea(here))
    for _, x in ipairs(e.targets) do
      if not x.done and an and U.lower(x.area or "") == U.lower(an) then hit = x; break end
    end
  end
  if hit then hit.done = true end
  EK.events.record("exped_part", tostring(hit and hit.mob or Q.last_dead), string.format("%d left", Q.exped_left()))
  say(string.format("expedition: %s done, %d to go", tostring(hit and hit.mob or Q.last_dead), Q.exped_left()))
  azmud.after(1, function() send("expedition info") end)
end


-- ------------------------------------------------------------------ giving up


-- ------------------------------------------------------------------ what cull hunts in the quest phase


function Q.questing() return false end      -- the kit never quests for you

function Q.exped_left()
  local n = 0
  for _, x in ipairs((Q.exped or {}).targets or {}) do if not x.done and not x.skip then n = n + 1 end end
  return n
end

local function exped_open()
  local n = 0
  for _, x in ipairs((Q.exped or {}).targets or {}) do if not x.done then n = n + 1 end end
  return n
end


function Q.wants(m)
  if m.pet then return false end
  if m.target == nil then return false end
  local lv = (EK.state.cur or {}).level or 1
  if m.level and m.level > lv + (tonumber(S("quest.max_above")) or 6) then return false end
  return true
end


-- the keyword for a mob Erion marks as your target: from the target's name in the quest or expedition text
-- ("a retired priest" -> "priest"), not from the room line (whose verb can hide behind an adverb)
function Q.kw_for(m)
  local body = lname(m.body)
  local list = Q.todo()
  -- Tagged descriptions sometimes omit every word of the quest name.
  if m.target == "GQ TARGET" and body:find("single sharp horn", 1, true) then
    for _, w in ipairs(list) do
      if w.kind == "gq" and lname(w.mob) == "rhinoceros" then return "rhinoceros" end
    end
  end
  -- a word Erion refused for this line is not tried again (H.kw_bad; live: 'will-o-the-wisp' four times)
  local bad = (H().kw_bad or {})[m.body] or {}
  local function first_ok(name)
    for _, kw in ipairs(H().kw_candidates(name) or {}) do if not bad[kw] then return kw end end
    return nil
  end
  for _, w in ipairs(list) do
    local nm = lname(w.mob)
    if nm ~= "" and body:sub(1, #nm) == nm then
      local kw = first_ok(w.mob)
      if kw then return kw end
    end
  end
  -- a line that does not begin with the name ("... a reddish blur resolves into an armoured pixie" for the copper
  -- pixie): the target of this zone whose keyword the line has, else this zone's only target
  local here = M().here and M().here.vnum
  local an = here and U.lower(getRoomAreaName(getRoomArea(here)) or "") or ""
  local mine = {}
  for _, w in ipairs(list) do if U.lower(w.area or "") == an then mine[#mine + 1] = w end end
  for _, w in ipairs(mine) do
    local kw = first_ok(w.mob)
    if kw and body:find("%f[%a]" .. kw:gsub("%p", "%%%0") .. "%f[%A]") then return kw end
  end
  if #mine == 1 then return first_ok(mine[1].mob) end
  return nil
end


-- the targets still to kill: { mob, area, room, kind = "quest" | "exped", ref }
function Q.todo()
  local list = {}
  if Q.gq and Q.gq.state == "on" then
    for _, x in ipairs(Q.gq.targets) do
      if not x.done and not x.skip then
        list[#list + 1] = { mob = x.mob, area = x.area, kind = "gq", ref = x, deadline = Q.gq.deadline }
      end
    end
  end
  local q = Q.quest
  if q and q.mob and q.area and not q.done and (q.verb == "slay" or q.verb == "recover")
     and not (q.wait_until and now() < q.wait_until) then
    list[#list + 1] = { mob = q.mob, area = q.area, room = q.room, kind = "quest", ref = q, deadline = q.deadline }
  end
  for _, x in ipairs((Q.exped or {}).targets or {}) do
    if not x.done and not x.skip and not x.area then x.skip = "no zone in the text" end
    if not x.done and not x.skip then
      list[#list + 1] = { mob = x.mob, area = x.area, kind = "exped", ref = x, deadline = Q.exped.deadline }
    end
  end
  return list
end


-- ------------------------------------------------------------------ expedition sizes ('ek quest')
-- What each size paid, per minute it took. The next expedition comes 25 minutes after one is turned in (quests fill
-- that gap), so a size is worth (its qp + 4 qp a minute * 25) / (its minutes + 25). Live: medium, 5 targets, 107 qp
-- in 11 minutes.
local SIZE = { [3] = "small", [5] = "medium", [10] = "large" }
function Q.size_stats()
  local rows = EK.db.query("SELECT ts, kind, detail FROM events WHERE kind IN ('exped_got', 'q_reward_exped', 'exped_giveup', " ..
    "'exped_timeout', 'expedition_fail') AND ts > " .. (now() - 14 * 86400) .. " ORDER BY ts") or {}
  local st = { small = { n = 0, qp = 0, min = 0 }, medium = { n = 0, qp = 0, min = 0 }, large = { n = 0, qp = 0, min = 0 } }
  local open
  for _, r in ipairs(rows) do
    if r.kind == "exped_got" then
      open = { ts = tonumber(r.ts), size = SIZE[tonumber(r.detail) or 0] }
    elseif open then
      if open.size then
        local x = st[open.size]
        x.n, x.min = x.n + 1, x.min + (tonumber(r.ts) - open.ts) / 60
        if r.kind == "q_reward_exped" then x.qp = x.qp + (tonumber(tostring(r.detail):match("qp (%d+)")) or 0) end
      end
      open = nil
    end
  end
  return st
end

function Q.size_value(x)
  local qr = 4
  return (x.qp / x.n + qr * 25) / (x.min / x.n + 25)
end


-- ------------------------------------------------------------------ quest point purchases
-- Long-term quest items bought at the questmaster once affordable (quest.buy). Live 'quest list': "The Sphere of
-- Knowledge - 750 qps"; without it Erion refuses training away from a guildmaster ("You are not near a guildmaster
-- and do not have a sphere of knowledge.", at 58). A purchase is known by the prompt's quest points falling by
-- its cost within 15 s; it is kept in meta 'bought:<item>'.
Q.COSTS = { ["sphere of knowledge"] = 750 }


-- ------------------------------------------------------------------ the phases


-- ------------------------------------------------------------------ global quests (help 200) and global junkyards
-- You's ask: join and hunt global quests. "[Global Quest] Starting in 3 minutes for levels 61 to 70. (Gq Join)" in
-- your range while cull runs: 'gq join' (quest.gq, on). At "... begins! Time given to complete is 35 minutes." Erion
-- lists the targets (" 1. a young apprentice in High Tower of Sorcery."); each carries [GQ TARGET] in its room and
-- "Congrats! You've killed a global quest monster!" follows its death. Cull hunts them before anything else (zones
-- with the most targets first; the quest rules for danger, levels and 10 minutes a zone apply), then goes back to
-- what it did. Help 200: 4 a day an account, a win means 4 hours' wait, every target killed pays a little. Global
-- junkyards ("(Gj Join)") are joined only with quest.gj on: what one asks of you is not known to the kit yet (its
-- help, 'help 1450', is read and kept the first time one comes up).
Q.gq = Q.gq

-- the last word of each open target's name (global quest, quest, expedition) in the zone you are in: "a buffalo" ->
-- buffalo (hunt.lua's keyword fallback)
function Q.target_words()
  local an = U.lower(cur().area or "")
  local out, seen = {}, {}
  local function add(name, area)
    if area and U.lower(area) ~= an then return end
    local w = U.lower(tostring(name or "")):match("([%a'%-]+)%W*$")
    if w and #w >= 3 and not seen[w] then seen[w] = true; out[#out + 1] = w end
  end
  for _, x in ipairs((Q.gq or {}).targets or {}) do if not x.done and not x.junk then add(x.mob, x.area) end end
  if Q.quest and not Q.quest.done then add(Q.quest.mob, Q.quest.area) end
  for _, x in ipairs((Q.exped or {}).targets or {}) do if not x.done then add(x.mob, x.area) end end
  return out
end

function Q.gq_open()
  local n = 0
  for _, x in ipairs((Q.gq or {}).targets or {}) do if not x.done and not x.skip then n = n + 1 end end
  return n
end

function Q.gq_active() return Q.gq ~= nil and Q.gq.state == "on" and Q.gq_open() > 0 end


function Q.on_gq_soon(kind, lo, hi)
  kind = U.lower(kind)
  lo, hi = tonumber(lo), tonumber(hi)
  local lv = cur().level
  if not lv or not lo or lv < lo or lv > hi then return end
  say(string.format("a global %s for levels %d-%d starts soon: '%s' joins it", kind, lo, hi,
    kind == "junkyard" and "gj join" or "gq join"))
end

function Q.on_gq_joined(kind)
  kind = U.lower(kind)
  local r = Q.gq_range or {}
  Q.gq = { kind = kind, state = "joined", ts = now(), targets = {}, lo = r.lo, hi = r.hi }
  EK.events.record("gq_joined", kind, r.lo and (r.lo .. "-" .. r.hi) or nil)
end

function Q.on_gq_begins(kind, lo, hi, left)
  local g = Q.gq
  if not g or g.state ~= "joined" or g.kind ~= U.lower(kind) then return end
  if g.lo and tonumber(lo) ~= g.lo then return end
  g.began = now()
  g.state, g.deadline, g.collect_until, g.lo, g.hi = "listing", now() + (Q.secs(left or "") or 1800), now() + 3, tonumber(lo), tonumber(hi)
  EK.events.record("gq_begin", g.kind, string.format("%s-%s, %s", lo, hi, tostring(left)))
end

-- the rooms of a zone with that name (exact, any case), on the map
function Q.junk_rooms(room, aid)
  local out = {}
  if not room or room == "" then return out end
  local hits = searchRoom(room) or {}
  for rid, name in pairs(hits) do
    rid = tonumber(rid)
    if rid and U.lower(name or "") == U.lower(room) and (not aid or getRoomArea(rid) == aid) then out[#out + 1] = rid end
  end
  table.sort(out)
  return out
end

-- "a flask of many coloured powder in A Guest Bedroom" -> item, room: the " in " whose right side is a room of
-- that zone on the map (an item or a room can hold " in " itself), else the first one
function Q.junk_split(thing, area)
  thing = U.trim(thing or "")
  local aid = area and Q.area_id(area)
  local first_item, first_room
  local i = 1
  while true do
    local a, b = thing:find(" in ", i, true)
    if not a then break end
    local item, room = thing:sub(1, a - 1), thing:sub(b + 1)
    if not first_item then first_item, first_room = item, room end
    if #Q.junk_rooms(room, aid) > 0 then return item, room end
    i = a + 1
  end
  return first_item or thing, first_room
end

-- " 1. a young apprentice in High Tower of Sorcery. "
function Q.on_gq_line(line)
  local g = Q.gq
  if not (g and g.collect_until and now() < g.collect_until) then return end
  local what = line:match("^%s*%d+%.%s+(.-)%s*$")
  if not what then return end
  local mob, area = Q.split_area(what)
  if not area then return end
  if g.kind == "junkyard" then
    local item, room = Q.junk_split(mob, area)
    g.targets[#g.targets + 1] = { mob = item, item = item, room = room, area = area, junk = true }
  else
    g.targets[#g.targets + 1] = { mob = mob, area = area }
  end
  if g.state == "listing" then g.state = "on" end
  if #g.targets == 1 then
    azmud.after(3.5, function()
      local names = {}
      for _, x in ipairs(g.targets) do names[#names + 1] = x.mob .. " (" .. x.area .. ")" end
      EK.events.record("gq_targets", tostring(#g.targets), table.concat(names, "; "):sub(1, 1000))
      say(string.format("global %s: %d targets: %s", g.kind, #g.targets, table.concat(names, ", ")))
    end)
  end
end

function Q.on_gq_kill()
  local g = Q.gq
  if not g then return end
  local dead = lname(Q.last_dead)
  local hit
  for _, x in ipairs(g.targets) do
    if not x.done and dead ~= "" and (lname(x.mob) == dead or dead:find(lname(x.mob), 1, true)) then hit = x; break end
  end
  if not hit then
    local here = M().here and M().here.vnum
    local an = here and U.lower(getRoomAreaName(getRoomArea(here)) or "")
    for _, x in ipairs(g.targets) do
      if not x.done and an and U.lower(x.area or "") == an then hit = x; break end
    end
  end
  if hit then hit.done = true end
  -- Erion can mark both copies of one mob for a single assignment.
  -- Re-read the room before attacking the second cached marker.
  local h, here = H(), M().here and M().here.vnum
  if h and h.mobs and h.mobs[here] then h.mobs[here].stale = true end
  g.progress_at = now()
  Q.work = nil
  EK.events.record("gq_kill", tostring(hit and hit.mob or Q.last_dead), string.format("%d left", Q.gq_open()))
  say(string.format("global %s: %s killed, %d to go", g.kind, tostring(hit and hit.mob or Q.last_dead), Q.gq_open()))
end

function Q.gq_finish(why, won)
  local g = Q.gq
  if not g then return end
  Q.gq, Q.work = nil, nil
  if won then Q.gq_wait = now() + 4 * 3600 end
  local done = 0
  for _, x in ipairs(g.targets) do if x.done then done = done + 1 end end
  EK.events.record(won and "gq_won" or "gq_end", g.kind, string.format("%s; %d of %d killed", tostring(why), done, #g.targets))
  say(string.format("global %s over (%s): %d of %d killed", g.kind, tostring(why), done, #g.targets))
end

-- other lines of the channel: a win, a cancel, the end
function Q.on_gq_news(kind, rest)
  local g = Q.gq
  if not g or g.kind ~= U.lower(kind) then return end
  local low = U.lower(rest)
  local me = U.lower(EK.state.char or "?")
  if low:find(" wins ", 1, true) then
    Q.gq_finish(rest, low:find("^" .. me .. " ") ~= nil)
  elseif low:find("cancel", 1, true) and g.state == "joined" and (not g.lo or low:find(tostring(g.lo), 1, true)) then
    Q.gq_finish(rest)
  elseif low:find("is over", 1, true) or low:find(" ended", 1, true) or low:find("time is up", 1, true) then
    Q.gq_finish(rest)
  end
end


-- the global quest's next target: one in this zone, else in the zone with the most still to kill
-- ------------------------------------------------------------------ global junkyards: objects to pick up
-- Help 1450: "a competition to see who can find designated objects the fastest"; picking one up pays a little quest
-- points and gold, the first to find them all wins. The list (live, 22 of them): " 1. a flask of many coloured powder
-- in A Guest Bedroom in High Tower of Sorcery." Each is walked to (every room of that name in that zone, nearest
-- first) and picked up there with 'get'. Until the kit hunted the whole text as a monster name and stood in High
-- Tower of Sorcery looking at the dark.


-- Erion marks the objects in a room with (QUEST), under a description of their own (live, High Tower of Sorcery: "
-- (QUEST) A cracked glass flask leaks gleaming powder onto the ground here. (1)" for "a flask of many coloured
-- powder", and cull walked past it). Seen anywhere during a junkyard: the open object sharing the most words with it
-- (this zone's first) is picked up at once, the walk stopped for it.
local STOP = { a = true, an = true, the = true, of = true, ["in"] = true, on = true, from = true, here = true,
  is = true, lies = true, lying = true, ground = true, floor = true, onto = true, some = true, many = true,
  with = true, ["and"] = true, its = true, it = true, has = true, been = true, left = true, sits = true }


-- A zone that was dangerous lately is no place for a quest (live: five escapes in Lierknay Forest from Goblin
-- Guards at 65, then the death): 3 escapes in 2 hours or a death in 6 hours there (events area_danger /
-- area_death) and its targets are given up (quest) or skipped (expedition). nil, or why.
Q.hot_cache = Q.hot_cache or {}


-- Whether a quest target is too risky to go for, and why (nil: go for it). "Don't give up so easily": only a target
-- that killed you in the last day, or that you escaped from twice in the last hour, is given up for what it did to
-- you.
function Q.too_risky(name)
  local n = lname(name)
  if n == "" then return nil end
  local names = EK.db.q(n) .. "," .. EK.db.q("a " .. n) .. "," .. EK.db.q("an " .. n) .. "," .. EK.db.q("the " .. n)
  local ch = EK.db.q(EK.state.char or "?")
  local d = EK.db.one("SELECT count(*) AS n FROM deaths WHERE char = " .. ch .. " AND lower(killer) IN (" .. names ..
    ") AND ts > " .. string.format("%.0f", now() - 86400))
  if d and (tonumber(d.n) or 0) > 0 then return "it killed you in the last day" end
  local f = EK.db.one("SELECT count(*) AS n FROM fights WHERE char = " .. ch .. " AND lower(mob) IN (" .. names ..
    ") AND outcome IN ('fled', 'death') AND start > " .. string.format("%.0f", now() - 3600))
  local k = f and tonumber(f.n) or 0
  if k >= 2 then return string.format("%d escapes from it in the last hour", k) end
  return nil
end


-- the level of a mob the kit has seen (mob_lines), by name with or without its article
function Q.known_level(name)
  local n = lname(name)
  if n == "" then return nil end
  local q1, q2, q3 = EK.db.q(n), EK.db.q("a " .. n), EK.db.q("the " .. n)
  local r = EK.db.one("SELECT level FROM mob_lines WHERE level IS NOT NULL AND lower(name) IN (" .. q1 .. "," .. q2 .. "," .. q3 ..
    ", " .. EK.db.q("an " .. n) .. ") ORDER BY last DESC LIMIT 1")
  return r and tonumber(r.level) or nil
end

-- escapes cull made from a zone since a time (events area_danger), cached 10 s
Q.esc_cache = Q.esc_cache or {}


-- ------------------------------------------------------------------ status

function Q.status()
  local t = now()
  local lines = {}
  if Q.gq then
    local g = Q.gq
    lines[#lines + 1] = string.format("Global %s / %s / %d actionable / %.1f min left", g.kind, g.state, Q.gq_open(),
      math.max(0, (g.deadline or t) - t) / 60)
    for _, x in ipairs(g.targets) do
      lines[#lines+1] = string.format("  %s  %s / %s", x.done and "[x]" or x.skip or "[ ]", x.mob, x.area)
    end
  end
  for _, kind in ipairs({ "xp", "qp" }) do
    local bn, be
    if EK.events.bonus_on then bn, be = EK.events.bonus_on(kind) end
    if bn then
      lines[#lines + 1] = string.format("  %s bonus: %s until %s", kind == "xp" and "experience" or "questpoint", bn, os.date("%H:%M", be))
    end
  end
  local q = Q.quest
  if q then
    lines[#lines + 1] = string.format("  quest: %s %s near %s in %s, %d min left%s", tostring(q.verb), tostring(q.mob),
      tostring(q.room), tostring(q.area), math.floor((q.deadline - t) / 60), q.done and " (done: turn it in)" or "")
  else
    lines[#lines + 1] = string.format("  quest: none; next in %ds", math.max(0, math.floor((Q.next_quest or 0) - t)))
  end
  local e = Q.exped
  if e then
    lines[#lines + 1] = string.format("  expedition: %d of %d left, %d min left", exped_open(), #e.targets, math.floor((e.deadline - t) / 60))
    for _, x in ipairs(e.targets) do
      lines[#lines + 1] = string.format("    %s %s in %s%s", x.done and "[x]" or "[ ]", x.mob, tostring(x.area), x.skip and (" (skipped: " .. x.skip .. ")") or "")
    end
  else
    lines[#lines + 1] = string.format("  expedition: none; next in %ds", math.max(0, math.floor((Q.next_exped or 0) - t)))
  end
  local st = Q.size_stats()
  local parts = {}
  for _, s in ipairs({ "small", "medium", "large" }) do
    local x = st[s]
    if x.n > 0 then parts[#parts + 1] = string.format("%s %d: %.0f qp in %.0f min (%.1f qp/min with quests)", s, x.n, x.qp / x.n, x.min / x.n, Q.size_value(x)) end
  end
  lines[#lines + 1] = "  expedition sizes: " .. (#parts > 0 and table.concat(parts, "; ") or "none yet")
  local qp, gold, n = 0, 0, 0
  for _, r in ipairs(Q.log) do if t - r.ts < 86400 then qp, gold, n = qp + r.qp, gold + r.gold, n + 1 end end
  lines[#lines + 1] = string.format("  last 24 h: %d turned in, %d qp, %s gold; qp now %s", n, qp, U.commas(gold), tostring(cur().qp))
  U.show(lines, "magenta")
end


function Q.init()
  -- a reload keeps the kit's idea of the quest: an open one is read again from Erion (live, 0.9.159 loaded while the
  -- kit still swept UnderDark South for a quest target already dead)
  if Q.quest and not Q.quest.done and azmud and azmud.after then
    azmud.after(3, function() if Q.quest and not Q.quest.done then send("quest info") end end)
  end
  -- once (0.9.171, you: "don't give up so easily"): quest.escapes back to its default, 2, from the 1 kept in the
  -- settings - one escape from a quest's zone no longer gives the quest up
  pcall(function()
    if EK.db.one("SELECT v FROM meta WHERE k = 'migr:qescapes0171'") then return end
    EK.db.upsert("meta", { k = "migr:qescapes0171", v = "1" }, { "k" }, "v = excluded.v")
    if tonumber(EK.settings.values["quest.escapes"]) == 1 then EK.settings.reset("quest.escapes") end
  end)
  -- deaths from before 0.9.40 count for the zones' recent dangers
  pcall(function()
    local t = now()
    for _, r in ipairs(EK.db.query("SELECT ts, area FROM deaths WHERE ts > " .. (t - 6 * 3600) .. " AND area IS NOT NULL") or {}) do
      local has = EK.db.one("SELECT 1 AS x FROM events WHERE kind = 'area_death' AND detail = " .. EK.db.q(r.area) ..
        " AND abs(ts - " .. tonumber(r.ts) .. ") < 60")
      if not has then EK.db.insert("events", { ts = tonumber(r.ts), kind = "area_death", detail = r.area, line = "from deaths" }) end
    end
  end)
  EK.trigger("q_item", [[^You have found your quest item]], function()
    if Q.quest then Q.quest.done = true end
    Q.work = nil
    say("quest item found: back to the questmaster")
  end)
  EK.capture.register("questreq", Q.on_request, { "^quest request" })
  EK.capture.register("questinfo", Q.on_info, { "^quest info", "^quest time" })
  EK.capture.register("exped", Q.on_exped, { "^expedition request", "^expedition info", "^expedition time" })
  -- 'quest info' says "Your quest is ALMOST complete!" (live: not read, so after a turn-in refused the quest was
  -- taken for open and cull ran back to UnderDark South, 90-100, for a target already dead)
  EK.trigger("q_near", [[^(?:You have almost completed your QUEST|Your quest is ALMOST complete)]], function()
    if Q.quest then Q.quest.done = true; Q.work = nil end
    say("quest target down: back to the questmaster")
  end)
  -- the reward line comes right after "You inform <questmaster> you have completed your quest/expedition."
  EK.trigger("q_reward", [[I am giving you (\d+) questpoints and (\d+) gold]], function(qp, gold)
    local line = U.lower(azmud.line and azmud.line.text or "")
    local kind = (Q.turned and now() - (Q.turned_ts or 0) < 15 and Q.turned) or (line:find("expedition", 1, true) and "exped") or "quest"
    Q.turned = nil
    Q.on_reward(kind, qp, gold)
  end)
  EK.trigger("q_exped_done", [[^You inform .+ you have completed (?:your|the|\w+) expedition]], function()
    Q.turned, Q.turned_ts = "exped", now()
    if Q.turnins then Q.turnins.exped = 0 end
    Q.exped = nil
    Q.next_exped = now() + 25 * 60 + 5
  end)
  -- the turn-in count starts again at every turn-in (only the questpoint reward reset it: with experience rewards,
    -- live, the fourth quest's first turn-in counted as the fourth try and was given up untried)
  EK.trigger("q_quest_done", [[^You inform .+ you have completed your quest]], function()
    Q.turned, Q.turned_ts = "quest", now()
    if Q.turnins then Q.turnins.quest = 0 end
    Q.quest = nil
    Q.next_quest = now() + 185
  end)
  EK.trigger("q_exped_part", [[^You have completed a part of your EXPEDITION]], function() Q.on_exped_part() end)
  -- live: the last target's kill says "You have almost completed your EXPEDITION!" / "Return to the
  -- Expedition giver before your time runs out!" instead
  EK.trigger("q_exped_near", [[^You have almost completed your EXPEDITION]], function()
    if Q.exped then for _, x in ipairs(Q.exped.targets) do x.done = true end end
    Q.work = nil
    EK.events.record("exped_near", nil, nil)
    say("expedition done: back to the questmaster")
  end)
  EK.trigger("q_dead", [[^(.+) is dead! R\.I\.P\.]], function(name) Q.last_dead = name end)
  EK.trigger("gq_soon", [[^\[Global (Quest|Junkyard)\] Starting in \d+ minutes? for levels (\d+) to (\d+)\.]],
    function(kind, lo, hi) Q.on_gq_soon(kind, lo, hi) end)
  EK.trigger("gq_joined", [[^You join the global (quest|junkyard)!]], function(kind) Q.on_gq_joined(kind) end)
  EK.trigger("gq_begins", [[^\[Global (Quest|Junkyard)\] Global (?:quest|junkyard) for levels (\d+) to (\d+) begins! Time given to complete is (.+?)\.?$]],
    function(kind, lo, hi, left) Q.on_gq_begins(kind, lo, hi, left) end)
  EK.trigger("gq_line", [[^\s*\d+\.\s+\S]], function() Q.on_gq_line(azmud.line and azmud.line.text or "") end)
  -- "You quit the global junkyard." (live)
  EK.trigger("gq_quit", [[^You quit the global (?:quest|junkyard)]], function() if Q.gq then Q.gq_finish("you left it") end end)
  EK.trigger("gq_kill", [[^Congrats! You've killed a global (?:quest|junkyard) monster!]], function() azmud.after(0.4, Q.on_gq_kill) end)
  EK.trigger("gq_news", [[^\[Global (Quest|Junkyard)\] (.+)$]], function(kind, rest) Q.on_gq_news(kind, rest) end)
  EK.trigger("q_failed", [[^You shamefully fail your quest|^You have run out of time for your quest|^You have failed your quest]], function()
    Q.quest, Q.work = nil, nil
    Q.next_quest = math.max(Q.next_quest or 0, now() + 180)
  end)
  EK.trigger("q_exclusive", [[^You cannot do this while on (?:a quest|an expedition)]], function(line)
    EK.events.record("quest_exclusive", azmud.line and azmud.line.text or "", nil)
  end)
  EK.trigger("q_exped_failed", [[^You have failed your expedition|^You fail your expedition]], function()
    Q.exped, Q.work = nil, nil
    Q.next_exped = math.max(Q.next_exped or 0, now() + 300)
  end)
  EK.trigger("q_stoprun", [[^You stop running\.]], function() Q.running = nil end)
  -- live (right after a turn-in): "QUEST: You may now quest again." (the wait runs from the request)
  EK.trigger("q_again", [[^QUEST: You may now quest again]], function()
    Q.next_quest = now()
    EK.events.record("quest_again", nil, nil)
  end)
  EK.trigger("q_forsaken", [[^The Gods have forsaken you\.]], function() Q.forsaken, Q.running = now(), nil end)
  -- blind (live: "runto hillock hills" -> "But you can't see anything!"): walk by the map instead
  EK.trigger("q_blindrun", [[^But you can't see anything!]], function() Q.running = nil end)
  EK.trigger("q_noqm", [[^You need to be at a questmaster]], function()
    EK.events.record("quest_noqm", tostring(M().here and M().here.vnum), nil)
  end)
end

return Q
