-- scout: what you walk into, judged, with the evidence
--
-- Each mob gets one of: CERTAIN DEATH, DEADLY, HARD FIGHT, EVEN FIGHT, UNKNOWN, EASY WIN, TRIVIAL, NO XP, and the
-- reasons: its level against yours, the deaths it gave you (and at which levels), your escapes from it, the worst
-- round it hit you for, what your fights with it took (hp, seconds), how often it attacked you on sight, whether it
-- tracked you, whether it blinds you, what it pays a minute against the median, undead and immunities, quest target.
--
--   on entering a room by hand: the room's mobs; a 'scan' you type adds the rooms around
--   on entering a zone: its levels, your deaths and escapes there, its mobs that attack on sight or tracked you,
--     rooms with no recall, what you have made there
--   ek scout [mob]    the same for the room you are in (or one mob by name); ek scout zone   the zone again
-- Settings: scout.room on|danger|off, scout.zone on|off, scout.repeat (seconds before a mob's
-- full reasons are shown again, 300), scout.levels (fights since this many levels under yours weigh fully, 3).
local Sc = EK.keep("scout")
local U = EK.util

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function now() return U.now() end
local function cur() return EK.state.cur or {} end
local function H() return EK.hunt end
local function T() return EK.tactics end
local function lvl() return tonumber(cur().level) or 1 end

Sc.ORDER = { ["CERTAIN DEATH"] = 1, DEADLY = 2, ["HARD FIGHT"] = 3, ["EVEN FIGHT"] = 4, UNKNOWN = 5, ["EASY WIN"] = 6,
  TRIVIAL = 7, ["NO XP"] = 8 }
Sc.STYLE = { ["CERTAIN DEATH"] = "bold red", DEADLY = "red", ["HARD FIGHT"] = "yellow", ["EVEN FIGHT"] = "cyan",
  UNKNOWN = "cyan", ["EASY WIN"] = "green", TRIVIAL = "white", ["NO XP"] = "white" }

local function bare(name)
  return U.lower(U.trim(name or "")):gsub("^the ", ""):gsub("^an? ", "")
end
local function names_sql(name)
  local n = bare(name)
  return EK.db.q(n) .. "," .. EK.db.q("a " .. n) .. "," .. EK.db.q("an " .. n) .. "," .. EK.db.q("the " .. n)
end
local function ago(ts)
  local s = now() - (tonumber(ts) or now())
  if s < 90 then return "just now" end
  if s < 5400 then return string.format("%d min ago", math.floor(s / 60 + 0.5)) end
  if s < 172800 then return string.format("%.0f h ago", s / 3600) end
  return string.format("%.0f days ago", s / 86400)
end
local function short(n) return U.short and U.short(n) or tostring(n) end

-- ------------------------------------------------------------------ attacks on sight
-- A fight that began with nothing but moves and looks from you (or the kit) in the 5 s before it: the mob started it.
-- Kept as events 'aggro' (detail: the mob, line: the zone); fights before 0.9.180 are read once from the commands.
Sc.PASSIVE = { "^$", "^l$", "^look", "^glance", "^scan", "^exits", "^score", "^aff", "^eq", "^i$", "^inv", "^where",
  "^consider", "^con ", "^map", "^who", "^time", "^quest info", "^gq info", "^prompt", "^save$", "^sleep", "^wake",
  "^rest", "^stand", "^sit", "^recall", "^petcall", "^follow", "^group", "^open ", "^unlock ", "^close ", "^runto",
  "^rt ", "^mgo", "^n$", "^s$", "^e$", "^w$", "^u$", "^d$", "^ne$", "^nw$", "^se$", "^sw$", "^north", "^south",
  "^east", "^west", "^up$", "^down$", "^enter", "^leave", "^climb", "^swim", "^\27", "^botcheck", "^lore ", "^get ",
  "^drop ", "^put ", "^wear ", "^remove ", "^eat ", "^drink ", "^quaff ", "^sac ", "^bury ", "^gt ", "^say ", "^tell ",
  "^ooc ", "^chat ", "^reply " }
local function passive(cmd)
  local low = U.lower(U.trim(cmd or ""))
  for _, p in ipairs(Sc.PASSIVE) do if low:find(p) then return true end end
  return false
end
Sc.sent = Sc.sent or {}
function Sc.on_input(cmd)
  if passive(cmd) then return end
  Sc.sent[#Sc.sent + 1] = now()
  if #Sc.sent > 20 then table.remove(Sc.sent, 1) end
end
local function acted_since(t0)
  for i = #Sc.sent, 1, -1 do if Sc.sent[i] >= t0 then return true end end
  return false
end

local function pet_name(name)
  local low = U.lower(U.trim(name or ""))
  for _, n in pairs((EK.pets and EK.pets.names) or {}) do if U.lower(U.trim(n)) == low then return true end end
  return false
end

function Sc.on_fight_start(f)
  if f then f.scout_aggro = not acted_since(now() - 5) end
end
function Sc.on_fight_end(f)
  if not f or not f.scout_aggro then return end
  local who = f.first_target or f.cur_target
  if not who or who == "" or pet_name(who) then return end
  EK.events.record("aggro", U.lower(U.trim(who)), f.area)
end

function Sc.backfill()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:aggro0180'") then return end
  EK.db.upsert("meta", { k = "migr:aggro0180", v = "1" }, { "k" }, "v = excluded.v")
  local t0 = now() - 21 * 86400
  local fights = EK.db.query(string.format("SELECT start, mob, area FROM fights WHERE start > %.0f AND mob IS NOT NULL " ..
    "AND outcome IN ('kill', 'fled', 'death') ORDER BY start", t0)) or {}
  local n = 0
  for _, f in ipairs(fights) do
    local st = tonumber(f.start) or 0
    if not pet_name(f.mob) then
      local cmds = EK.db.query(string.format("SELECT cmd FROM commands WHERE ts BETWEEN %.3f AND %.3f", st - 5, st + 0.2)) or {}
      local active = false
      for _, c in ipairs(cmds) do if not passive(c.cmd) then active = true; break end end
      if not active then
        EK.db.insert("events", { ts = st, kind = "aggro", detail = U.lower(U.trim(f.mob)), line = f.area })
        n = n + 1
      end
    end
  end
  EK.events.record("aggro_backfill", tostring(n), string.format("%d fights read", #fights))
end

-- how often it started the fight: n of the fights you had with it (last 21 days)
function Sc.aggro(name)
  local q = names_sql(name)
  local a = EK.db.one(string.format("SELECT count(*) AS n FROM events WHERE kind = 'aggro' AND detail IN (%s) AND ts > %.0f",
    q, now() - 21 * 86400))
  local f = EK.db.one(string.format("SELECT count(*) AS n FROM fights WHERE lower(mob) IN (%s) AND start > %.0f AND " ..
    "outcome IN ('kill', 'fled', 'death')", q, now() - 21 * 86400))
  return tonumber(a and a.n) or 0, tonumber(f and f.n) or 0
end

-- ------------------------------------------------------------------ tracked you
function Sc.on_gaze(who)
  EK.events.record("hunted", U.lower(U.trim(who or "")), EK.state.area and EK.state.area() or nil)
end
function Sc.hunted(name)
  local r = EK.db.one(string.format("SELECT count(*) AS n, max(ts) AS t FROM events WHERE kind = 'hunted' AND detail IN (%s) " ..
    "AND ts > %.0f", names_sql(name), now() - 3 * 86400))
  return tonumber(r and r.n) or 0, tonumber(r and r.t)
end

-- your quest's mob (a scan does not tag it the way the room does with "[QUEST TARGET]": live, the great enforcing eye
-- was found by scanning cell after cell)
function Sc.quest_target(name)
  local Q = EK.quest
  local q = Q and Q.quest
  if not q or q.done or not q.mob or (q.verb ~= "slay" and q.verb ~= "kill") then return false end
  return bare(q.mob) == bare(name)
end

-- ------------------------------------------------------------------ one mob
-- your fights with it: all of them, and those since you were scout.levels (3) levels under your level now (fights
-- keep your level at the time), so what it did to you at 85 weighs less at 96
local function fight_stats(name, minlv)
  local ch = EK.db.q(EK.state.char or "?")
  local r = EK.db.one("SELECT count(*) AS n, sum(CASE WHEN outcome = 'kill' THEN 1 ELSE 0 END) AS kills, " ..
    "sum(CASE WHEN outcome = 'fled' THEN 1 ELSE 0 END) AS fled, avg(CASE WHEN outcome = 'kill' THEN stop - start END) AS dur, " ..
    "avg(CASE WHEN hp_max > 0 THEN (hp_start - hp_min) * 100.0 / hp_max END) AS lost, " ..
    "min(CASE WHEN hp_max > 0 AND outcome <> 'death' THEN hp_min * 100.0 / hp_max END) AS low, min(level) AS lo, max(level) AS hi " ..
    "FROM fights WHERE char = " .. ch .. " AND lower(mob) IN (" .. names_sql(name) .. ") AND outcome IN ('kill', 'fled', 'death')" ..
    (minlv and (" AND level >= " .. math.floor(minlv)) or "")) or {}
  return { n = tonumber(r.n) or 0, kills = tonumber(r.kills) or 0, fled = tonumber(r.fled) or 0, dur = tonumber(r.dur),
           lost = tonumber(r.lost), low = tonumber(r.low), lo = tonumber(r.lo), hi = tonumber(r.hi) }
end

-- what a minute of your best zone of the last 10 levels pays (zones.lua Z.ref10), for "bad xp"
local function ref_min(lv)
  local Z = EK.zones
  local ok, r = pcall(function() return Z and Z.ref10 and Z.ref10(lv) end)
  return ok and tonumber(r) and r / 60 or nil
end

function Sc.judge(name, level, m)
  local lv = lvl()
  level = tonumber(level) or (EK.quest and EK.quest.known_level and EK.quest.known_level(name))
  local win = tonumber(S("scout.levels")) or 3
  local minlv = lv - win
  local X = EK.pxtools
  local a = (X and X.assess) and X.assess(name, m or { level = level }) or { flags = {} }
  local all, near = fight_stats(name, nil), fight_stats(name, minlv)
  local ev = {}
  local d = level and (level - lv) or nil
  local function add(s) ev[#ev + 1] = s end
  -- level
  if d then
    if d > 3 then add(string.format("%d levels above you (more than three)", d))
    elseif d > 0 then add(string.format("%d level%s above you", d, d == 1 and "" or "s"))
    elseif d < -8 then add(string.format("%d levels below you", -d)) end
  end
  -- deaths, with your level at each
  local ch = EK.db.q(EK.state.char or "?")
  local deaths = EK.db.query("SELECT ts FROM deaths WHERE char = " .. ch .. " AND lower(killer) IN (" .. names_sql(name) ..
    ") ORDER BY ts") or {}
  local dlv, dlast, dnear = {}, nil, 0
  for _, r in ipairs(deaths) do
    local at = EK.zones and EK.zones.level_at and EK.zones.level_at(r.ts)
    if at then dlv[#dlv + 1] = at end
    dlast = tonumber(r.ts)
    if at and at >= minlv then dnear = dnear + 1 end
  end
  if #deaths > 0 then
    table.sort(dlv)
    local since, top = dlv[1], dlv[#dlv]
    local at = ""
    if since and since == top then at = string.format(" at level %d", since)
    elseif since then at = string.format(" since you turned level %d (at %s)", since, table.concat(dlv, ", ")) end
    add(string.format("killed you %d time%s%s, last %s", #deaths, #deaths == 1 and "" or "s", at, ago(dlast)))
  end
  -- escapes, and how your fights went (the recent levels first)
  if all.fled > 0 then
    add(string.format("you escaped it %d time%s%s", all.fled, all.fled == 1 and "" or "s",
      near.fled == all.fled and "" or near.fled > 0 and string.format(" (%d since level %d)", near.fled, minlv)
        or string.format(" (none since level %d)", minlv)))
  end
  local worst = a.worst
  if worst and worst >= 25 then add(string.format("hits you for up to %d%% of your hp a round", worst)) end
  local st = near.n >= 2 and near or all
  if st.n > 0 and st.kills > 0 then
    add(string.format("you won %d of %d%s%s%s", st.kills, st.n,
      st == near and string.format(" since level %d", minlv) or (st.lo and st.hi and string.format(" (at levels %d-%d)", st.lo, st.hi) or ""),
      st.dur and string.format(", %.0f s each", st.dur) or "", st.lost and string.format(", -%d%% hp", math.floor(st.lost)) or ""))
  end
  if st.low and st.low > 0 and st.low < 40 then add(string.format("once left you at %d%% hp", math.floor(st.low))) end
  -- on sight, tracking, blinding
  local ag, of = Sc.aggro(name)
  if ag >= 2 or (ag >= 1 and of <= 2) then add(string.format("attacks on sight (%d of %d fights)", ag, math.max(of, ag))) end
  local hn, ht = Sc.hunted(name)
  if hn > 0 then add(string.format("tracked you %d time%s, last %s", hn, hn == 1 and "" or "s", ago(ht))) end
  local h = H()
  local bl = h and h.blinder and h.blinder(name)
  if bl then add("blinds you: " .. bl) end
  local marked = h and h.dangerous and h.dangerous(name)
  if marked then add("the kit keeps away from it for now") end
  -- xp: what it paid a minute (fight and recovery, hunt.lua) against your best zone's minute lately
  local noxp = T() and T().gives_no_xp and T().gives_no_xp(name)
  local ref = ref_min(lv)
  if noxp then add("gives no experience at your level")
  elseif a.xpm and a.xpm <= 0 and all.kills > 0 then add("its kills paid you no experience")
  elseif a.xpm and a.xpm > 0 and ref and ref > 0 and a.xpm < ref / 3 then
    add(string.format("bad xp: %s a minute (fight and rest), your best zone lately pays %s", short(math.floor(a.xpm)),
      short(math.floor(ref))))
  elseif a.xpm and ref and ref > 0 and a.xpm > 1.2 * ref then
    add(string.format("good xp: %s a minute, more than your best zone lately (%s)", short(math.floor(a.xpm)), short(math.floor(ref))))
  end
  for _, f in ipairs(a.flags or {}) do add(f) end
  -- the verdict
  local tier
  local recent_death = dlast and now() - dlast < 6 * 3600
  if dnear >= 2 or (recent_death and dnear > 0 and (d or 0) >= 0) or (d and d >= 8) or (worst and worst >= 70) then
    tier = "CERTAIN DEATH"
  elseif dnear >= 1 or (d and d >= 5) or (worst and worst >= 45) or near.fled >= 2 or (m and m.boss and (d or 0) >= 0)
      or (#deaths > 0 and (d or -99) >= 2) then
    tier = "DEADLY"
  elseif (d and d >= 2) or (near.n > 0 and near.lost and near.lost >= 35) or (near.low and near.low < 40) or near.fled >= 1
      or bl or (worst and worst >= 30) or #deaths > 0 or all.fled >= 3 or marked then
    tier = "HARD FIGHT"
  elseif noxp then tier = "NO XP"
  elseif d and d <= -10 then tier = "TRIVIAL"
  elseif st.n >= 2 and st.kills >= 0.9 * st.n and (st.lost or 0) < 20 then tier = "EASY WIN"
  elseif all.n == 0 and not d then tier = "UNKNOWN"; add("never fought, no level shown")
  elseif all.n == 0 then tier = "EVEN FIGHT"; add("never fought")
  else tier = "EVEN FIGHT" end
  if (ag >= 2 or hn > 0) and Sc.ORDER[tier] > 3 and (d or 0) >= 0 then tier = "HARD FIGHT" end
  return { name = name, level = level, tier = tier, ev = ev, target = (m and m.target) or Sc.quest_target(name) or nil }
end

function Sc.line(j, count, where)
  return string.format("%s%s%s%s L%s: %s%s", where and (where .. ": ") or "", j.target and "QUEST TARGET " or "",
    count and count > 1 and (count .. "x ") or "",
    tostring(j.name), tostring(j.level or "?"), j.tier, #j.ev > 0 and (" - " .. table.concat(j.ev, "; ")) or "")
end

-- ------------------------------------------------------------------ rooms
Sc.shown = Sc.shown or {}         -- name -> { ts, tier }: full reasons once per scout.repeat seconds

local function busy()
  local h = H()
  return h and h.on and not h.paused
end

-- show a set of mobs: [{ name, level, m, count, where }]
function Sc.show(mobs, label, force)
  if #mobs == 0 then return end
  local mode = U.lower(S("scout.room") or "on")
  local rep = tonumber(S("scout.repeat")) or 300
  local js = {}
  for _, e in ipairs(mobs) do
    local ok, j = pcall(Sc.judge, e.name, e.level, e.m)
    if ok and j then j.count, j.where = e.count, e.where; js[#js + 1] = j end
  end
  table.sort(js, function(a, b)
    if (a.target and 1 or 0) ~= (b.target and 1 or 0) then return a.target ~= nil end
    return Sc.ORDER[a.tier] < Sc.ORDER[b.tier]
  end)
  local brief = {}
  for _, j in ipairs(js) do
    local key = U.lower(j.name)
    local seen = Sc.shown[key]
    local bad = Sc.ORDER[j.tier] <= 3
    -- the full reasons when new (or its verdict changed); again after scout.repeat, or a minute for a hard one
    local fresh = not seen or seen.tier ~= j.tier or now() - seen.ts > (bad and 60 or rep)
    if force or j.target or (fresh and (bad or mode == "on")) then
      EK.echo("scout " .. Sc.line(j, j.count, j.where), j.target and "bold yellow" or Sc.STYLE[j.tier])
      Sc.shown[key] = { ts = now(), tier = j.tier }
    elseif mode == "on" or bad then
      brief[#brief + 1] = string.format("%s%s %s", j.where and (j.where .. " ") or "", j.name, U.lower(j.tier))
    end
  end
  if #brief > 0 then EK.echo("scout" .. (label and (" " .. label) or "") .. ": " .. table.concat(brief, "; "), "cyan") end
end

-- the room's own lines (hunt.lua parses each room)
function Sc.room_mobs(vnum)
  local X = EK.pxtools
  local list = X and X.room and X.room(vnum)
  local out, idx = {}, {}
  for _, e in ipairs(list or {}) do
    local key = U.lower(e.name or "")
    if idx[key] then out[idx[key]].count = out[idx[key]].count + 1
    else
      out[#out + 1] = { name = e.name, level = e.m.level, m = e.m, count = 1 }
      idx[key] = #out
    end
  end
  return out
end

function Sc.on_roomtext(lines, vnum, entered)
  if not entered or busy() then return end
  local mode = U.lower(S("scout.room") or "on")
  if mode == "off" then return end
  azmud.after(0.05, function()
    local mobs = Sc.room_mobs(vnum)
    local walking = EK.mapper and EK.mapper.walk
    if walking then
      -- on a walk: only what could kill you
      local bad = {}
      for _, e in ipairs(mobs) do
        local ok, j = pcall(Sc.judge, e.name, e.level, e.m)
        if ok and j and (Sc.ORDER[j.tier] <= 2 or j.target) then bad[#bad + 1] = e end
      end
      Sc.show(bad, "on the way")
    else
      Sc.show(mobs, "here")
    end
  end)
end


-- "Right here you see:" / "1 north you see:" then "     - (Level 90)(E) a female svirfneblin" (players and pets
-- carry no level: left out)
function Sc.on_scan(lines)
  local where, mobs, idx = "here", {}, {}
  -- everything the scan named, levels or not (seek.lua, reindeer.lua: "     - (G)(S) a reindeer" carries no level)
  local all, aidx = {}, {}
  for _, l in ipairs(lines or {}) do
    local s = U.trim(l)
    local dist, dir = s:match("^(%d+) (%a+) you see:$")
    if dist then where = dist .. " " .. dir
    elseif s:find("^Right here you see:") then where = "here"
    else
      local body = s:match("^%-%s+(.+)$")
      if body then
        local level = tonumber(body:match("%(Level (%d+)%)"))
        local name = body:gsub("%b()", ""):gsub("%s+%(%d+%)$", "")
        local count = tonumber(body:match("%((%d+)%)%s*$")) or 1
        name = U.trim((name:gsub("%(%d+%)%s*$", "")))
        if name ~= "" then
          local key = where .. "|" .. U.lower(name)
          if aidx[key] then all[aidx[key]].count = all[aidx[key]].count + count
          else
            local flags = {}
            for f in body:gmatch("%((%a[%a ]*)%)") do if f ~= "Level" then flags[#flags + 1] = f end end
            -- (C): a charmed mob - your pets (and others'); the kit's seek and reindeer look past them
            all[#all + 1] = { name = name, level = level, count = count, where = where, flags = table.concat(flags, ","),
                              pet = body:find("(C)", 1, true) ~= nil }
            aidx[key] = #all
          end
        end
        if level and name ~= "" then
          local key = where .. "|" .. U.lower(name)
          if idx[key] then mobs[idx[key]].count = mobs[idx[key]].count + count
          else
            mobs[#mobs + 1] = { name = name, level = level, count = count, where = where }
            idx[key] = #mobs
          end
        end
      end
    end
  end
  EK.emit("scanned", all)
  -- a scan does not repeat what the room showed a minute ago
  local around = {}
  for _, e in ipairs(mobs) do
    local seen = Sc.shown[U.lower(e.name)]
    if e.where ~= "here" or not (seen and now() - seen.ts < 60) then around[#around + 1] = e end
  end
  mobs = around
  if busy() then return end
  Sc.show(mobs, "around", true)
end

-- ------------------------------------------------------------------ zones
function Sc.zone_report(area, force)
  if not area or area == "" or area == "?" then return end
  local lv = lvl()
  local minlv = lv - (tonumber(S("scout.levels")) or 3)
  local Z = EK.zones
  local z = Z and Z.by and Z.by[U.lower(area)]
  local ch = EK.db.q(EK.state.char or "?")
  local qa = EK.db.q(area)
  local ev = {}
  local function add(s) ev[#ev + 1] = s end
  local over, below, low = false, false, false
  if z and z.lo then
    add(string.format("levels %d-%d, you %d", z.lo, z.hi or z.lo, lv))
    over = z.lo > lv + 3
    low = (z.hi or z.lo) < lv - 12
    below = (z.hi or z.lo) < lv - 5
  end
  -- deaths here, with your level at each
  local deaths = EK.db.query("SELECT ts, killer FROM deaths WHERE char = " .. ch .. " AND area = " .. qa .. " ORDER BY ts DESC") or {}
  local near_deaths = 0
  if #deaths > 0 then
    local by, order = {}, {}
    for _, r in ipairs(deaths) do
      local k = r.killer or "?"
      if not by[k] then by[k] = { n = 0, lv = {}, seen = {} }; order[#order + 1] = k end
      by[k].n = by[k].n + 1
      local at = Z and Z.level_at and Z.level_at(r.ts)
      if at then
        if not by[k].seen[at] then by[k].seen[at] = true; by[k].lv[#by[k].lv + 1] = at end
        if at >= minlv then near_deaths = near_deaths + 1 end
      end
    end
    local parts = {}
    for _, k in ipairs(order) do
      local b = by[k]
      table.sort(b.lv)
      parts[#parts + 1] = string.format("%s %dx%s", k, b.n, #b.lv > 0 and (" at " .. table.concat(b.lv, ",")) or "")
    end
    add(string.format("you died here %d time%s, last %s (%s)%s", #deaths, #deaths == 1 and "" or "s", ago(deaths[1].ts),
      table.concat(parts, "; "), near_deaths > 0 and string.format(", %d since level %d", near_deaths, minlv) or ""))
  end
  -- escapes in the last 3 days, and how many since you were scout.levels under your level
  local esc = EK.db.query(string.format("SELECT ts FROM events WHERE kind = 'area_danger' AND detail = %s AND ts > %.0f " ..
    "ORDER BY ts DESC", qa, now() - 3 * 86400)) or {}
  local near_esc = 0
  for _, r in ipairs(esc) do
    local at = Z and Z.level_at and Z.level_at(r.ts)
    if at and at >= minlv then near_esc = near_esc + 1 end
  end
  if #esc > 0 then
    add(string.format("%d escape%s here in 3 days (%d since level %d), last %s", #esc, #esc == 1 and "" or "s", near_esc,
      minlv, ago(esc[1].ts)))
  end
  -- mobs that attack on sight, and ones that tracked you
  local ag = EK.db.query(string.format("SELECT detail AS mob, count(*) AS n FROM events WHERE kind = 'aggro' " ..
    "AND line = %s AND ts > %.0f GROUP BY detail ORDER BY count(*) DESC LIMIT 6", qa, now() - 21 * 86400)) or {}
  local al = {}
  for _, r in ipairs(ag) do
    if (tonumber(r.n) or 0) >= 2 and not pet_name(r.mob) then
      local ml = EK.quest and EK.quest.known_level and EK.quest.known_level(r.mob)
      al[#al + 1] = string.format("%s%s (%dx)", r.mob, ml and (" L" .. ml) or "", tonumber(r.n))
    end
  end
  if #al > 0 then add("attack on sight: " .. table.concat(al, ", ")) end
  local hu = EK.db.query(string.format("SELECT detail AS mob, count(*) AS n, max(ts) AS t FROM events WHERE kind = 'hunted' " ..
    "AND line = %s AND ts > %.0f GROUP BY detail ORDER BY max(ts) DESC LIMIT 5", qa, now() - 3 * 86400)) or {}
  -- (only what tracked you in this zone: the last gaze anywhere was told of in every zone for half an hour, live
  -- "Centaur-Shaman Wars: DANGEROUS - levels 35-40, you 98; tracked you: a translucent wraith" from Necroton) A
  -- tracker makes the zone dangerous only if it is a threat to you now (its own verdict HARD FIGHT or worse).
  local hl, hunted_day = {}, false
  for _, r in ipairs(hu) do
    local okj, j = pcall(Sc.judge, r.mob, nil, nil)
    local threat = okj and j and Sc.ORDER[j.tier] <= 3
    hl[#hl + 1] = string.format("%s%s (%dx, last %s%s)", r.mob, okj and j and j.level and (" L" .. j.level) or "",
      tonumber(r.n) or 0, ago(r.t), okj and j and (", " .. U.lower(j.tier)) or "")
    if threat and now() - (tonumber(r.t) or 0) < 86400 then hunted_day = true end
  end
  local h = H()
  if #hl > 0 then add("tracked you: " .. table.concat(hl, ", ")) end
  -- no recall
  local nr = 0
  local id = Z and Z.area_id and Z.area_id(area)
  if id and h and h.norecall then
    for v in pairs(h.norecall) do
      local ok, a = pcall(getRoomArea, v)
      if ok and a == id then nr = nr + 1 end
    end
  end
  if nr > 0 then add(string.format("%d room%s here refused recall", nr, nr == 1 and "" or "s")) end
  if Z and Z.bad then
    local bad_lv, bad_why = Z.bad(area, lv)
    if bad_lv and lv < bad_lv then add(string.format("left out of 'ek zones' until level %d (%s)", bad_lv, tostring(bad_why or "?"))) end
  end
  -- what you made here
  local k = EK.db.one(string.format("SELECT count(*) AS n, sum(xp) AS xp FROM kills WHERE char = %s AND area = %s AND ts > %.0f",
    ch, qa, now() - 3 * 86400))
  local kn = tonumber(k and k.n) or 0
  if kn > 0 then add(string.format("%d kills here in 3 days, %s xp (%s a kill)", kn, short(tonumber(k.xp) or 0),
    short(math.floor((tonumber(k.xp) or 0) / kn)))) end
  local okm, meas = pcall(function() return z and Z.measured and Z.measured(z, lv) end)
  if okm and meas and meas.xph then add(string.format("%s xp an hour measured over %d min", short(math.floor(meas.xph)), math.floor(meas.mins or 0))) end
  -- the verdict
  local tier
  if near_deaths > 0 then tier = "DEADLY"
  elseif over then tier = "OVER YOUR LEVEL"
  elseif near_esc >= 3 or hunted_day or (#deaths > 0 and z and z.lo and z.lo >= lv - 3) then tier = "DANGEROUS"
  elseif (#al > 0 or near_esc >= 1 or (#deaths > 0 and not below) or nr > 0) and not low then tier = "CAREFUL"
  elseif low then tier = "POOR XP"
  elseif below then tier = "EASY"
  else tier = "FAIR" end
  local style = (tier == "DEADLY" or tier == "OVER YOUR LEVEL") and "bold red" or tier == "DANGEROUS" and "red"
    or tier == "CAREFUL" and "yellow" or "cyan"
  EK.echo(string.format("scout zone %s: %s%s", area, tier, #ev > 0 and (" - " .. table.concat(ev, "; ")) or ""), style)
  EK.events.record("scout_zone", area, tier .. ": " .. table.concat(ev, "; "))
end

function Sc.on_room(here, prev)
  if not here or busy() or not on("scout.zone") then return end
  local area = here.area
  if not area or area == "" or area == Sc.area then return end
  local was = Sc.area
  Sc.area = area
  if not was then return end                    -- the first room after a load: no zone change seen
  -- only the zone you stop in: a runto through nine highways (live) told of each one in the same second
  local n = (Sc.zone_n or 0) + 1
  Sc.zone_n = n
  azmud.after(tonumber(S("scout.zone_wait")) or 3, function()
    if Sc.zone_n == n and Sc.area == area then pcall(Sc.zone_report, area) end
  end)
end

-- 'ek scout [mob|zone]'
function Sc.cmd(arg)
  arg = U.trim(arg or "")
  if U.lower(arg) == "zone" then return Sc.zone_report(EK.state.area and EK.state.area(), true) end
  if arg ~= "" then
    local X = EK.pxtools
    local list = X and X.room and X.room(EK.state.room()) or {}
    for _, e in ipairs(list) do
      if U.lower(e.name):find(U.lower(arg), 1, true) then
        return EK.echo("scout " .. Sc.line(Sc.judge(e.name, e.m.level, e.m)), "cyan")
      end
    end
    local lv = EK.quest and EK.quest.known_level and EK.quest.known_level(arg)
    return EK.echo("scout " .. Sc.line(Sc.judge(arg, lv, nil)), "cyan")
  end
  local mobs = Sc.room_mobs(EK.state.room())
  if #mobs == 0 then EK.echo("scout: no mob here ('scan' shows the rooms around).", "cyan") end
  Sc.show(mobs, "here", true)
end

function Sc.init()
  Sc.sent, Sc.shown = {}, {}
  Sc.area = EK.state.area and EK.state.area() or nil
  EK.listen("input", Sc.on_input)
  EK.listen("fight_start", function(f) pcall(Sc.on_fight_start, f) end)
  EK.listen("fight_end", function(f) pcall(Sc.on_fight_end, f) end)
  EK.listen("roomtext", function(lines, vnum, entered) pcall(Sc.on_roomtext, lines, vnum, entered) end)
  EK.listen("room", function(here, prev) pcall(Sc.on_room, here, prev) end)
  EK.capture.register("scan", Sc.on_scan, { "^scan$" })
  EK.trigger("scout_gaze", [[^(.+) fixes (?:his|her|its) gaze on you!$]], function(who) pcall(Sc.on_gaze, who) end)
  azmud.after(4, function() local ok, err = pcall(Sc.backfill); if not ok then EK.events.record("aggro_backfill_failed", tostring(err), nil) end end)
end

return Sc
