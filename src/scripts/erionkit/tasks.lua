-- tasks: Erion's quests of every kind, worked out and said (the kit does none of them for you).
--
-- What Erion has (its help files: 197 autoquest, 211 expedition, 1450 junkyard, 252 missions, 1490 errands, 1101
-- prayer, daily challenges) and what the kit says for each:
--   autoquest (Questmaster: "slay" a mob or "recover" an object)
--     ek quest go     the next step: done - walks to the nearest questmaster and offers 'quest complete'; none in
--                     hand - walks there and offers 'quest request'; open - where its target is ('ek find')
--     QUEST READY     said when the timer runs out ("QUEST: You may now quest again.")
--   missions that want items ("mission info": "Fetch the following items for the Hermit:" / "You don't have a spear.",
--   or a giver's "I think I need a crowbar"):
--     ek fetch        each item: owned already, sold where (price, mgo, steps), seen lying where, dropped by whom
--   daily, weekly and monthly challenges: offered as a link when Erion offers them;
--     ek daily        the challenges, what is done, and the 5 easiest for you with how
--   prayer (help 1101: once every 22 hours at a temple whose room says (Prayer); double experience and gold)
--     ek pray         when it is due, the prayer buffs left; due in a prayer room: 'pray gods' offered as a link
--   house errands (help 1490): the Luminati word ('errand solve <word>') from its letters
--     ek errand <letters>   the words that fit, as commands to copy or click
--   word games (Guess the Phrase, Scramble): phrases.lua
-- Not solved (said by 'ek tasks'): crafting errands and challenges (Artisans, Alchemists, Hearthfolk, smelting,
-- skinning), the Healers errand, scripted missions (each its own story), pilgrimages.
--   ek tasks        all of it at a glance
local T = EK.keep("tasks")
local U = EK.util

local function now() return U.now() end
local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function M() return EK.mapper end
local function here() local m = M(); return m and m.here and m.here.vnum end
local function say(text, style) EK.echo(text, style or "bold magenta") end
local function q(v) return EK.db.q(v) end

-- what is yours to send: said as a link (a click sends it; the kit sends nothing for you)
local function offer(text, cmd)
  if EK.phrases and EK.phrases.link then EK.phrases.link(text, cmd) else say(text .. ": '" .. cmd .. "'") end
end

-- Whether recall works where you stand: refused ("The Gods have forsaken you.": hunt.lua's norecall rooms) or blocked
-- by a curse.

function T.recall_state()
  local H = EK.hunt
  local here = EK.state.room and EK.state.room()
  if H and H.cursed and H.cursed() then return "cursed", here end
  if H and H.norecall and here and H.norecall[here] then return "norecall", here end
  return "ok", here
end


-- walk to the nearest place of a kind (a walk you started: it moves you and nothing else); there, the command is
-- offered as a link
function T.go_and(kind, cmd, why)
  local P = EK.places
  local list = P and P.nearest and P.nearest(kind, 6) or {}
  local nb = list[1]
  if not nb then
    local known = EK.db.one("SELECT count(*) AS n FROM places WHERE kind = " .. q(kind)) or {}
    if (tonumber(known.n) or 0) > 0 then
      local st = T.recall_state()
      EK.warn(string.format("%s: no walkable route to a %s from here%s.", why or kind, kind, st == "ok" and
        " - 'recall', then 'ek goto " .. kind .. "'" or " and recall does not work here: walk out of this zone first"))
      return false
    end
    EK.warn("no " .. kind .. " known yet ('ek places " .. kind .. "').")
    return false
  end
  if nb.steps == 0 then offer(string.format("%s: you are at the %s", why or "task", kind), cmd); return true end
  T.at = { vnum = nb.vnum, cmd = cmd, why = why, ts = now() }
  say(string.format("%s: walking to the %s, %s (%d, %s), %d steps; there: '%s'.", why or "task", kind, tostring(nb.name), nb.vnum,
    tostring(nb.area), nb.steps, cmd))
  if P.others then P.others(kind, list) end
  M().walk_path(nb.dirs, nb.path, nb.vnum, false, true)
  return true
end

function T.on_walk_end(w, why)
  local a = T.at
  if not a or not w then return end
  if w.target ~= a.vnum then return end
  T.at = nil
  if why then EK.warn("task: the walk ended before the " .. a.cmd .. " (" .. tostring(why) .. ")."); return end
  offer(string.format("%s: you are there", a.why or "task"), a.cmd)
end

-- ------------------------------------------------------------------ autoquests

function T.quest_go()
  local Q = EK.quest
  local qq = Q and Q.quest
  if qq and qq.done then
    return T.go_and("questmaster", "quest complete", "quest done")
  end
  if qq and qq.mob then
    return say(string.format("quest: %s %s in %s ('ek find %s' says where it was seen).", tostring(qq.verb), qq.mob,
      tostring(qq.area), qq.mob))
  end
  for _, x in ipairs((Q and Q.exped and Q.exped.targets) or {}) do
    if not x.done and x.mob then
      return say(string.format("expedition: %s in %s ('ek find %s').", x.mob, tostring(x.area), x.mob))
    end
  end
  local wait = Q and Q.next_quest and Q.next_quest - now() or 0
  if wait > 5 then
    return say(string.format("quest: none in hand; the next one in %d:%02d.", math.floor(wait / 60), math.floor(wait % 60)))
  end
  return T.go_and("questmaster", "quest request", "quest")
end


function T.on_quest_ready()
  if now() - (T.ready_said or 0) < 60 then return end
  T.ready_said = now()
  EK.events.record("quest_ready", nil, nil)
  -- whether a walk gets there from here, and if not, whether recall does
  local more = {}
  local P = EK.places
  local nb = P and P.nearest and P.nearest("questmaster", 1)[1]
  if not nb then
    local st = T.recall_state()
    if st == "ok" then
      more[1] = "no walkable route to a questmaster from here - 'recall' first"
    else
      more[1] = "no walkable route to a questmaster from here, and recall " .. (st == "cursed" and "is blocked (cursed)"
        or "does not work in this room") .. " - walk out of " .. tostring(EK.state.area and EK.state.area() or "this zone") .. " first"
    end
  end
  EK.alerts.banner("QUEST READY - 'ek quest go' walks to the questmaster", "bold magenta", more)
end

-- ------------------------------------------------------------------ missions that want items

T.fetch = T.fetch or nil      -- { name, giver, where, items = { {name, have} }, ts }

local function item_name(s)
  s = U.trim((s or ""):gsub("%.$", ""))
  return s
end

function T.on_fetch_head(giver)
  local m = T.mi or {}
  T.fetch = { name = m.name, giver = m.giver or giver, where = m.where, items = {}, ts = now() }
  T.fetch_open = now()
end

function T.on_fetch_item(item, have)
  local f = T.fetch
  if not f or now() - (T.fetch_open or 0) > 4 then return end
  if item:lower():find("enough ", 1, true) then return end
  f.items[#f.items + 1] = { name = item_name(item), have = have }
  T.save_fetch()
end

function T.on_mission_field(k, v)
  if now() - ((T.mi and T.mi.ts) or 0) > 4 then T.mi = { ts = now() } end
  T.mi[k] = U.trim(v)
  T.mi.ts = now()
end

-- "I think I need a crowbar to dislodge it" (live, the weary farmer of Illyria)
function T.on_need(who, item)
  item = U.trim(item)
  if #item > 40 then return end
  T.fetch = { name = "help " .. who, giver = who, where = EK.state.area and EK.state.area() or nil,
              items = { { name = item, have = false } }, ts = now(), room = here() }
  T.save_fetch()
  say(string.format("mission: %s needs %s - 'ek fetch' says where to get it.", who, item))
end

function T.save_fetch() if T.fetch then EK.db.upsert("meta", { k = "fetch", v = U.json(T.fetch) }, { "k" }, "v = excluded.v") end end
function T.load_fetch()
  local r = EK.db.one("SELECT v FROM meta WHERE k = 'fetch'")
  local f = r and U.unjson(r.v)
  if type(f) == "table" then T.fetch = f end
end

-- where each item can be had: { item, owned, shops = {...}, ground = {...}, drops = {...} }
function T.fetch_plan()
  local f = T.fetch
  if not f then return nil end
  local out = {}
  for _, it in ipairs(f.items or {}) do
    local K = EK.seek.know((it.name:gsub("^an? ", ""):gsub("^the ", "")))
    local e = { item = it.name, have = it.have, owned = #K.yours > 0, shops = K.shops, ground = K.ground, drops = K.drops }
    out[#out + 1] = e
  end
  return out
end

function T.fetch_show()
  local f = T.fetch
  if not f then return EK.echo("no fetch mission known: 'mission info <n>' (or a giver saying what it needs) gives one.", "cyan") end
  local plan = T.fetch_plan()
  local lines = { string.format("mission: %s%s%s", tostring(f.name or "?"), f.giver and (" - for " .. f.giver) or "",
    f.where and (" in " .. f.where) or "") }
  local cost, missing = 0, 0
  for _, e in ipairs(plan) do
    local how
    if e.have or e.owned then how = "you have it"
    elseif #e.shops > 0 then
      local s = e.shops[1]
      how = string.format("sold at %s, %s (mgo %d) for %s gold: buy %s", tostring(s.room or "?"), tostring(s.area or "?"), s.vnum,
        tostring(s.price or "?"), tostring(s.n or "?"))
      cost = cost + (tonumber(s.price) or 0)
    elseif #e.ground > 0 then
      local g = e.ground[1]
      how = string.format("seen lying in room %d (%s)", g.vnum, tostring(g.area or "?"))
    elseif #e.drops > 0 then
      how = string.format("dropped by %s (%d time%s)", e.drops[1].mob, e.drops[1].n, e.drops[1].n == 1 and "" or "s")
    else
      how = "nowhere the kit knows yet"
      missing = missing + 1
    end
    lines[#lines + 1] = string.format("  %-28s %s", e.item, how)
  end
  lines[#lines + 1] = string.format("  shops: %s gold in all%s.", U.commas(cost),
    missing > 0 and string.format("; %d not known anywhere", missing) or "")
  U.show(lines, "cyan")
end


-- "1   (        ) L100 - Help a weary farmer dislodge his wagon from the mud."
function T.on_mission_line(n, name)
  if not T.giver_list or now() - T.giver_list > 5 then return end
  local f = T.fetch
  local want = f and U.lower(f.name or "")
  name = U.lower(U.trim(name):gsub("^%*", ""))
  if want and want ~= "" and (name:find(want, 1, true) or want:find(name, 1, true)) or (f and f.name and f.name:find("^help ")) then
    T.giver_list = nil
    offer(string.format("the fetch mission '%s' is number %s here", tostring(f and f.name), n), "mission complete " .. n)
  end
end

-- ------------------------------------------------------------------ daily challenges

T.daily = T.daily or nil      -- { need, list = { {text, left, unit} }, done, ts }

-- how easy each is for a necromancer who hunts and quests (lower first) and how to do it
T.EASE = {
  { "defeat a monster", 1, "kills in your level range (px)" },
  { "eat a bunny", 2, "chocolate bunnies on the floor are picked up and eaten by the kit (items.pills)" },
  { "complete an expedition", 2, "'expedition request small' at a questmaster ('ek quest' lists the targets)" },
  { "complete a junkyard", 3, "join a global junkyard ('gj join' when one starts for your levels)" },
  { "complete mission", 3, "a fetch mission: 'ek fetch' / 'ek fetch go'" },
  { "watch an aquarium", 3, "stand by an aquarium and 'watch' it for the time asked" },
  { "complete a house errand", 4, "'errand request small' at your house representative" },
  { "win a global junkyard", 5, "win a junkyard (luck and speed)" },
  { "skin a corpse", 5, "needs the skinning skill and a knife" },
  { "craft an item", 6, "crafting" }, { "prepare a dish", 6, "cooking" }, { "smelt a bar", 6, "smelting" },
}

function T.ease_of(text)
  local low = U.lower(text)
  for _, e in ipairs(T.EASE) do if low:find(e[1], 1, true) then return e[2], e[3] end end
  return 7, "?"
end

-- which list the answer is: the last of 'daily', 'weekly', 'monthly' sent (bare or 'start') within 10 s, else daily
T.chal_cmd = T.chal_cmd or nil
function T.chal_kind()
  local c = T.chal_cmd
  if c and now() - c.ts < 10 then return c.kind end
  return "daily"
end

local function chal_get(kind) if kind == "daily" then return T.daily end return T.chal[kind] end
local function chal_set(kind, d) if kind == "daily" then T.daily = d else T.chal[kind] = d end end

function T.on_daily_head(n, unit, need)
  local kind = T.chal_kind()
  chal_set(kind, { need = tonumber(need) or 5, hours = tonumber(n), unit = unit, list = {}, done = 0, ts = now() })
  T.daily_open = now()
  T.open_kind = kind
end

function T.on_daily_item(text, n, unit)
  local kind = T.open_kind or "daily"
  local d = chal_get(kind)
  if not d or now() - (T.daily_open or 0) > 4 then return end
  d.list[#d.list + 1] = { text = U.trim(text), left = tonumber(n), unit = unit }
  EK.db.upsert("meta", { k = kind, v = U.json(d) }, { "k" }, "v = excluded.v")
end

function T.on_daily_done(n, of, which)
  local kind = (which and which ~= "") and U.lower(which) or "daily"
  local d = chal_get(kind) or { list = {}, need = tonumber(of) }
  d.done = tonumber(n)
  chal_set(kind, d)
  EK.db.upsert("meta", { k = kind, v = U.json(d) }, { "k" }, "v = excluded.v")
  say(string.format("%s challenge: %s of %s done.", kind, n, of), "bold green")
end

function T.on_daily_offer()
  if now() - (T.daily_said or 0) < 120 then return end
  T.daily_said = now()
  offer("daily challenge ready", "daily start")
end

-- weekly and monthly (help 1428: 'weekly start' 5 of 12; 'monthly start' 3 of a smaller pool, a month is 30 days;
-- account-wide; the bare command shows the progress). Live login lines: "Kick off your weekly challenge with 'weekly
-- start'!" / "... monthly challenge with 'monthly start'!". Started when offered (daily.auto); the lists are read
-- like the daily one, kept apart by the command that asked for them.
T.chal = T.chal or {}         -- weekly/monthly -> the daily-shaped table
T.chal_sent = T.chal_sent or {}
function T.on_chal_offer(kind)
  if now() - (T.chal_sent[kind] or 0) < 120 then return end
  T.chal_sent[kind] = now()
  offer(kind .. " challenge ready", kind .. " start")
end

function T.daily_show(kind)
  kind = kind or "daily"
  local d = chal_get(kind)
  if not d then
    local r = EK.db.one("SELECT v FROM meta WHERE k = " .. q(kind))
    d = r and U.unjson(r.v) or nil
  end
  if type(d) ~= "table" or not d.list or #d.list == 0 then
    return EK.echo(string.format("no %s challenge read yet: '%s start' (the kit sends it when Erion offers it), or '%s' to read it.",
      kind, kind, kind), "cyan")
  end
  local list = {}
  for _, x in ipairs(d.list) do
    local ease, how = T.ease_of(x.text)
    list[#list + 1] = { x = x, ease = ease, how = how }
  end
  table.sort(list, function(a, b) return a.ease < b.ease end)
  local lines = { string.format("%s challenge: %s of %s done; the easiest for you first:", kind, tostring(d.done or 0), tostring(d.need or 5)) }
  for i, e in ipairs(list) do
    lines[#lines + 1] = string.format("  %s %-54s %s", i <= (d.need or 5) and ">" or " ", string.format("%s (%s more %s)", e.x.text,
      tostring(e.x.left), tostring(e.x.unit)), e.how)
  end
  U.show(lines, "cyan")
end

-- ------------------------------------------------------------------ prayer

local function meta_get(k) local r = EK.db.one("SELECT v FROM meta WHERE k = " .. q(k)) return r and r.v or nil end
local function meta_set(k, v) EK.db.upsert("meta", { k = k, v = tostring(v) }, { "k" }, "v = excluded.v") end

T.PRAY_ROOMS = { 13148 }   -- Temple of Beginnings Waypoint (Prayer) (Glyph), seen live

function T.pray_due()
  local nxt = tonumber(meta_get("pray:next"))
  if nxt then return now() >= nxt, nxt end
  local last = tonumber(meta_get("pray:last"))
  if not last then return true, nil end
  return now() - last >= 22 * 3600, last + 22 * 3600
end

function T.pray_rooms()
  local set = {}
  for _, v in ipairs(T.PRAY_ROOMS) do set[v] = true end
  for v in tostring(meta_get("pray:rooms") or ""):gmatch("%d+") do set[tonumber(v)] = true end
  return set
end

function T.on_prayed()
  meta_set("pray:last", now())
  EK.db.exec("DELETE FROM meta WHERE k = 'pray:next'")
  EK.events.record("prayed", tostring(here()), nil)
end

-- score: "Next Prayer : 3:12" (hours:minutes) - 0:00 is now
function T.on_next_prayer(h, m)
  local secs = (tonumber(h) or 0) * 3600 + (tonumber(m) or 0) * 60
  meta_set("pray:next", now() + secs)
end

function T.on_roomtext(lines, vnum, entered)
  for _, l in ipairs(lines or {}) do
    if l:find("%(Prayer%)") then
      local set = T.pray_rooms()
      if vnum and not set[vnum] then
        meta_set("pray:rooms", (meta_get("pray:rooms") or "") .. " " .. vnum)
      end
      if entered and T.pray_due() and now() - (T.pray_sent or 0) > 60 then
        T.pray_sent = now()
        offer("prayer: due and you stand in a prayer room (double experience and gold)", "pray gods")
      end
      return
    end
  end
end

-- Santa (help 534, Christmas): 'present' where Santa stands (recall, Santa's Sanctum) once every 18 hours. Live:
-- "(G)(S)(Shop) Santa is here giving gifts to boys and girls."; for others: "X asks Santa for a present.", "Santa
-- asks, 'Have you been naughty or nice this year, Y?'", "Santa says, 'My elves have informed me that you've been very
-- good this year, Z.'", "Santa gives Christmas Ornament -2026- to W.". Where Santa stands and the present is due,
-- 'present' is offered as a link; the 18 hours start when Santa gives you the gift ("Santa gives ... to you." or to
-- your name). When the 18 hours are up the kit says so once.
function T.santa_due()
  local last = tonumber(meta_get("santa:last"))
  if not last then return true, now() end
  return now() - last >= 18 * 3600, last + 18 * 3600
end

function T.on_santa()
  if not T.santa_due() then return end
  if now() - (T.santa_said or 0) < 600 then return end
  T.santa_said = now()
  azmud.after(0.3, function() offer("Santa is here and your present is due", "present") end)
end

function T.on_santa_gift(g, who)
  local me = U.lower(tostring(EK.state.char or ""))
  local w = U.lower(U.trim(who or ""))
  if w ~= "you" and (me == "" or w ~= me) then return end
  meta_set("santa:last", string.format("%.0f", now()))
  T.santa_told = nil
  EK.events.record("santa_gift", tostring(g):sub(1, 80), nil)
  say(string.format("Santa's present: %s - the next one in 18 hours.", U.trim(g or "a gift")), "bold green")
end

-- once, when the 18 hours are up (the hourly tick)
function T.santa_tick()
  local last = tonumber(meta_get("santa:last"))
  if not last or not T.santa_due() or T.santa_told == last then return end
  T.santa_told = last
  say("Santa's present is due again: 'present' where Santa stands (at recall during the event).")
end

function T.on_input(cmd)
  local low = U.lower(U.trim(cmd or ""))
  local ck = low:match("^(daily)$") or low:match("^(weekly)$") or low:match("^(monthly)$")
    or low:match("^(daily) start$") or low:match("^(weekly) start$") or low:match("^(monthly) start$")
  if ck then T.chal_cmd = { kind = ck, ts = now() } end
  if low == "present" then T.santa_asked = now() end
  if low == "pray gods" or low == "pray" or low:match("^pray %a") and not low:match("^pray list") then
    -- in a prayer room the prayer is taken as said (Erion's answer has not been seen yet)
    local v = here()
    if v and T.pray_rooms()[v] then azmud.after(2, T.on_prayed) end
  end
end

function T.pray_tick()
  local due = T.pray_due()
  if not due or now() - (T.pray_said or 0) < 3600 then return end
  T.pray_said = now()
  local v = T.PRAY_ROOMS[1]
  say(string.format("prayer is due (double experience and gold for a day): mgo %d, 'pray gods'.", v), "bold green")
end

function T.pray_show()
  local due, at = T.pray_due()
  local lines = { due and "prayer: due now" or string.format("prayer: next in %s", at and string.format("%dh %02dm",
    math.floor((at - now()) / 3600), math.floor(((at - now()) % 3600) / 60)) or "?") }
  local rooms = {}
  for v in pairs(T.pray_rooms()) do rooms[#rooms + 1] = string.format("%s (mgo %d)", tostring(getRoomName and getRoomName(v) or v), v) end
  lines[#lines + 1] = "  prayer rooms: " .. table.concat(rooms, ", ")
  for _, b in ipairs(T.pray_buffs or {}) do lines[#lines + 1] = "  " .. b end
  U.show(lines, "cyan")
end

-- aff: "prayer               L.161 : double exp mob kills +52 (prayer)" and the lines under it
function T.on_aff(lines)
  local out = {}
  for _, l in ipairs(lines or {}) do
    if l:find("(prayer)", 1, true) then out[#out + 1] = U.trim((l:gsub("^prayer%s+L%.%d+%s*", ""):gsub("^%s*:%s*", ""))) end
  end
  if #out > 0 then T.pray_buffs = out end
end

-- ------------------------------------------------------------------ errands (the Luminati word)

function T.errand(arg)
  local letters = U.lower((arg or ""):gsub("[^%a]", ""))
  if letters == "" then return EK.echo("ek errand <letters>: the words they make, as 'errand solve <word>'.", "cyan") end
  local sig = EK.facts.sig(letters)
  local rows = EK.db.query("SELECT word, n FROM words WHERE sig = " .. q(sig) .. " ORDER BY n DESC LIMIT 8") or {}
  if #rows == 0 then return EK.echo("errand: no word the game has shown has the letters '" .. letters .. "'.", "dim_grey") end
  EK.echo(string.format("errand '%s': %d word%s - copy a line or click it:", letters, #rows, #rows == 1 and "" or "s"), "bold green")
  for _, r in ipairs(rows) do
    local cmd = "errand solve " .. r.word
    if EK.phrases and EK.phrases.link then EK.phrases.link(cmd, cmd) else EK.echo("  " .. cmd, "green") end
  end
end

-- ------------------------------------------------------------------ all of it

function T.overview()
  local Q = EK.quest
  local lines = { "tasks (ek help tasks):" }
  local qq = Q and Q.quest
  local wait = Q and Q.next_quest and math.max(0, Q.next_quest - now()) or 0
  lines[#lines + 1] = "  quest: " .. (qq and qq.mob and string.format("%s %s in %s%s", tostring(qq.verb), qq.mob, tostring(qq.area),
    qq.done and " - DONE, turn it in" or "") or (wait > 0 and string.format("none; next in %d:%02d", math.floor(wait / 60), math.floor(wait % 60)) or "none - ready ('ek quest go')"))
  local ex = Q and Q.exped
  if ex and ex.targets then
    local left = 0
    for _, x in ipairs(ex.targets) do if not x.done then left = left + 1 end end
    lines[#lines + 1] = string.format("  expedition: %d of %d targets left", left, #ex.targets)
  end
  local due, at = T.pray_due()
  lines[#lines + 1] = "  prayer: " .. (due and "DUE" or (at and string.format("in %dh", math.floor((at - now()) / 3600)) or "?"))
  local d = T.daily
  lines[#lines + 1] = "  daily challenge: " .. (d and string.format("%s of %s", tostring(d.done or 0), tostring(d.need or 5)) or "not started ('ek daily')")
  for _, k in ipairs({ "weekly", "monthly" }) do
    local c = T.chal[k]
    lines[#lines + 1] = string.format("  %s challenge: %s", k, c and string.format("%s of %s", tostring(c.done or 0), tostring(c.need or 5)) or "not read ('ek " .. k .. "')")
  end
  if T.santa_due then
    local due, at = T.santa_due()
    lines[#lines + 1] = "  Santa's present: " .. (due and "due ('present' where Santa stands)" or string.format("in %dh", math.max(0, math.floor((at - now()) / 3600))))
  end
  lines[#lines + 1] = "  fetch mission: " .. (T.fetch and tostring(T.fetch.name) or "none")
  lines[#lines + 1] = "  not solved by the kit: crafting errands and challenges, the Healers errand, scripted missions, pilgrimages"
  U.show(lines, "cyan")
end

function T.init()
  -- a 'mission list' of yours: a fetch mission's number on it is offered as 'mission complete N'
  EK.listen("input", function(cmd) if U.lower(U.trim(cmd or "")) == "mission list" then T.giver_list = now() end end)
  T.at, T.run = nil, nil
  T.load_fetch()
  EK.listen("walk_end", function(w, why) pcall(T.on_walk_end, w, why) end)
  EK.listen("roomtext", function(lines, vnum, entered) pcall(T.on_roomtext, lines, vnum, entered) end)
  EK.listen("input", function(cmd) pcall(T.on_input, cmd) end)
  EK.listen("aff", function(lines) pcall(T.on_aff, lines) end)
  EK.trigger("tk_qready", [[^QUEST: You may now quest again\.]], function() T.on_quest_ready() end)
  EK.trigger("tk_fetch", [[^Fetch the following items for (.+):$]], function(g) T.on_fetch_head(g) end)
  EK.trigger("tk_fetch_no", [[^You don't have (.+)\.$]], function(it) T.on_fetch_item(it, false) end)
  EK.trigger("tk_fetch_yes", [[^You have (an? .+|the .+)\.$]], function(it) T.on_fetch_item(it, true) end)
  EK.trigger("tk_mname", [[^Name\s*: (.+)$]], function(v) T.on_mission_field("name", v) end)
  EK.trigger("tk_mgiver", [[^Given by\s*: (.+)$]], function(v) T.on_mission_field("giver", v) end)
  EK.trigger("tk_mwhere", [[^Where\s*: (.+)$]], function(v) T.on_mission_field("where", v) end)
  EK.trigger("tk_need", [[^(.+?) says to you, '.*\bI (?:think I )?need an? ([a-z][a-z \-]+?) (?:to|for|so|and)\b]],
    function(who, it) T.on_need(who, it) end)
  EK.trigger("tk_mlist", [[^\s*(\d+)\s+\([^)]*\)\s+L\s*\d+\s+-\*?\s*(.+?)\.?$]], function(n, name) T.on_mission_line(n, name) end)
  EK.trigger("tk_daily_head", [[^You have (\d+) (hours?|days?|minutes?) remaining to complete (\d+) of the following challenges:]],
    function(h, u, n) T.on_daily_head(h, u, n) end)
  EK.trigger("tk_daily_item", [[^\s+(.+?) \((\d+) more (times?|seconds?)\)$]], function(t, n, u) T.on_daily_item(t, n, u) end)
  EK.trigger("tk_daily_done", [[^Congratulations! You have completed (\d+) of (\d+) (daily|weekly|monthly) challenges!]], function(n, of, k) T.on_daily_done(n, of, k) end)
  EK.trigger("tk_daily_offer", [[^Kick off your daily challenge with 'daily start'!]], function() T.on_daily_offer() end)
  EK.trigger("tk_chal_offer", [[^Kick off your (weekly|monthly) challenge with '(?:weekly|monthly) start'!]], function(k) T.on_chal_offer(k) end)
  EK.trigger("tk_santa", [[^\s*(?:\([^)]*\))*\s*Santa (?:Claus )?is here giving gifts]], function() T.on_santa() end)
  EK.trigger("tk_santa_gift", [[^Santa gives (.+) to (\w+)\.$]], function(g, who) T.on_santa_gift(g, who) end)
  EK.trigger("tk_nextpray", [[Next Prayer : (\d+):(\d+)]], function(h, m) T.on_next_prayer(h, m) end)
  EK.every("tasks", 30, function() pcall(T.pray_tick); pcall(T.santa_tick) end)
end

return T
