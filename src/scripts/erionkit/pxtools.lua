-- pxtools: what px knows and tells, for playing by hand with one key. Nothing here acts by itself: px (tactics.lua)
-- asks it which mob to open on, what a fight is likely to cost, and whether the one in hand is being won; the rest
-- are notes and warnings.
--
--   px            in a fight: the round, then where the race stands (you vs it, seconds left at these rates)
--                 out of one: the chores between fights (eat, bind, raise, buffs, pets) on one press, then
--                 the best mob in the room on the next (quest targets first; ones that killed you, put you in
--                 danger or give no experience are left out)
--   px next       the best mob here now, chores or not
--   px ? [mob]    what each mob here (or that one) has cost you before, and whether px would fight it
--   px out        flee, then recall and call your pets; out of a fight: recall and petcall
--   px stop       ends a chores run
local X = EK.keep("pxtools")
local U = EK.util

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function now() return U.now() end
local function cur() return EK.state.cur or {} end
local function H() return EK.hunt end
local function T() return EK.tactics end

-- ------------------------------------------------------------------ the mobs in this room

local function names_sql(name)
  local n = U.lower(U.trim(name or "")):gsub("^the ", ""):gsub("^an? ", "")
  return EK.db.q(n) .. "," .. EK.db.q("a " .. n) .. "," .. EK.db.q("an " .. n) .. "," .. EK.db.q("the " .. n)
end

-- a name for a room line the kit has no fight with yet: its article and the words before its first verb
-- ("A snow owl perches on a ledge." -> "a snow owl"), as Erion names it in fights
function X.name_of(m)
  if m.short then return U.lower(m.short) end
  local h = H()
  local words = h and h.name_words and h.name_words(m.body) or {}
  if #words == 0 then return m.body end
  local first = U.lower(m.body:match("^(%a+)") or "")
  local art = (first == "a" or first == "an" or first == "the") and (first .. " ") or ""
  return art .. table.concat(words, " ")
end

-- the room lines that are mobs you could attack (not pets, players, objects or safe ones)
function X.room(vnum)
  local h = H()
  local entry = h and vnum and h.mobs and h.mobs[vnum]
  if not entry then return nil end
  local out = {}
  local pets = {}
  for _, p in ipairs(EK.pets and EK.pets.live and EK.pets.live() or {}) do
    local n = EK.pets.names and EK.pets.names[p.id]
    if n then pets[U.lower(U.trim(n))] = true end
  end
  for _, m in ipairs(entry.list or {}) do
    local name = h.lines[m.body] and h.lines[m.body].name
    if not m.pet and m.npc and not (name and pets[U.lower(name)]) and not (m.safe and not m.target) then
      out[#out + 1] = { m = m, name = name or X.name_of(m) }
    end
  end
  return out, entry
end

-- What fighting it has cost you: from your last 20 fights with it, your deaths, the kit's marks.
function X.assess(name, m)
  local lv = tonumber(cur().level) or 1
  local key = U.lower(U.trim(name or ""))
  local a = { name = name, level = m and m.level, flags = {}, n = 0 }
  local ch = EK.db.q(EK.state.char or "?")
  local row = EK.db.one("SELECT count(*) AS n, sum(CASE WHEN outcome = 'kill' THEN 1 ELSE 0 END) AS kills, " ..
    "sum(CASE WHEN outcome = 'fled' THEN 1 ELSE 0 END) AS fled, avg(CASE WHEN outcome = 'kill' THEN stop - start END) AS dur, " ..
    "avg(CASE WHEN hp_max > 0 THEN (hp_start - hp_min) * 100.0 / hp_max END) AS lost, " ..
    "min(CASE WHEN hp_max > 0 THEN hp_min * 100.0 / hp_max END) AS low, avg(CASE WHEN outcome = 'kill' THEN xp END) AS xp " ..
    "FROM (SELECT * FROM fights WHERE char = " .. ch .. " AND lower(mob) IN (" .. names_sql(key) .. ") AND outcome IN " ..
    "('kill', 'fled', 'death') ORDER BY id DESC LIMIT 20)") or {}
  a.n, a.kills, a.fled = tonumber(row.n) or 0, tonumber(row.kills) or 0, tonumber(row.fled) or 0
  a.dur, a.lost, a.low, a.xp = tonumber(row.dur), tonumber(row.lost), tonumber(row.low), tonumber(row.xp)
  local d = EK.db.one("SELECT count(*) AS n, max(ts) AS t FROM deaths WHERE char = " .. ch .. " AND lower(killer) IN (" ..
    names_sql(key) .. ")") or {}
  a.deaths, a.death_ts = tonumber(d.n) or 0, tonumber(d.t)
  local worst = T().worst and T().worst[key]
  local maxhp = tonumber(cur().maxhp) or 0
  a.worst = worst and maxhp > 0 and math.floor(worst * 100 / maxhp) or nil
  local v = H() and H().mob_value and H().mob_value(key)
  a.xpm = v and v.n and v.n > 0 and v.v or nil
  local p = T().profile and T().profile(key)
  if p then
    if p.undead then a.flags[#a.flags + 1] = "undead" end
    local imm = {}
    for k in pairs(p.imm or {}) do imm[#imm + 1] = k end
    if #imm > 0 then table.sort(imm); a.flags[#a.flags + 1] = "immune: " .. table.concat(imm, ",") end
  end
  if m and m.boss then a.flags[#a.flags + 1] = "boss" end
  if m and m.target then a.flags[#a.flags + 1] = U.lower(m.target) end
  -- the verdict: skip (px leaves it out when it picks), risky (px warns first), fair, good
  local why
  if a.death_ts and now() - a.death_ts < 86400 then a.verdict, why = "skip", "killed you in the last day"
  elseif H() and H().dangerous and H().dangerous(key) then a.verdict, why = "skip", "put you in danger lately"
  elseif T().gives_no_xp and T().gives_no_xp(key) then a.verdict, why = "skip", "gives no experience at your level"
  elseif m and m.level and m.level < lv - 10 and not m.target then
    a.verdict, why = "skip", string.format("level %d: more than 10 below you, no experience (help 5)", m.level)
  elseif m and m.level and m.level > lv + (tonumber(S("hunt.above")) or 3) and not m.target then
    a.verdict, why = "skip", string.format("level %d, over your window", m.level)
  elseif m and m.level and m.level < lv - (tonumber(S("hunt.below")) or 12) and not m.target then
    a.verdict, why = "skip", string.format("level %d, under your window", m.level)
  elseif a.deaths > 0 or (a.worst and a.worst >= 40) or a.fled >= 2 or (a.low and a.low < 25) or (m and m.boss) then
    a.verdict = "risky"
    why = a.deaths > 0 and "it has killed you" or (a.worst and a.worst >= 40) and string.format("hits up to %d%% a round", a.worst)
      or a.fled >= 2 and string.format("you escaped it %d times", a.fled) or (a.low and a.low < 25) and
      string.format("took you to %d%%", math.floor(a.low)) or "a boss"
  elseif a.n == 0 then a.verdict, why = "fair", "never fought"
  else a.verdict, why = "good", nil end
  a.why = why
  return a
end

function X.line(a)
  local parts = { string.format("%-28s L%-3s %-5s", tostring(a.name):sub(1, 28), tostring(a.level or "?"), a.verdict) }
  if a.n > 0 then
    parts[#parts + 1] = string.format("%d fights (%d won, %d fled)", a.n, a.kills or 0, a.fled or 0)
    if a.dur then parts[#parts + 1] = string.format("%.0fs", a.dur) end
    if a.lost then parts[#parts + 1] = string.format("-%d%% hp", math.floor(a.lost)) end
    if a.xp then parts[#parts + 1] = U.short(a.xp) .. " xp" end
    if a.xpm then parts[#parts + 1] = U.short(a.xpm) .. "/min" end
  end
  if a.worst then parts[#parts + 1] = string.format("worst round %d%%", a.worst) end
  if a.deaths > 0 then parts[#parts + 1] = string.format("killed you %dx", a.deaths) end
  if #a.flags > 0 then parts[#parts + 1] = table.concat(a.flags, "; ") end
  if a.why then parts[#parts + 1] = "(" .. a.why .. ")" end
  return table.concat(parts, "  ")
end

-- the mob px opens on when you press it with nothing to do: quest targets first, then the best experience a minute
-- of what you have fought here, unknown mobs at the median; "skip" ones never, "risky" ones only when nothing else
function X.pick(vnum)
  local list = X.room(vnum)
  if not list then return nil, "no look at this room yet" end
  local best, bscore, risky
  local med = H() and H().median_value and H().median_value() or 100
  local lv = tonumber(cur().level) or 1
  for _, e in ipairs(list) do
    local a = X.assess(e.name, e.m)
    e.a = a
    if a.verdict ~= "skip" then
      local score = (a.xpm or med or 100)
      -- no xp record of it: the alignment bonus breaks the tie (help 5; gamefacts.lua)
      if not a.xpm and EK.gamefacts and EK.gamefacts.align_factor then score = score * EK.gamefacts.align_factor(e.m.tags) end
      if e.m.target then score = score * 3 + 1e6 end
      if a.verdict == "risky" then score = score * 0.4 end
      score = score - math.abs((e.m.level or lv) - lv) * 0.01
      if a.verdict == "risky" and not e.m.target then
        if not risky or score > risky.score then risky = { e = e, score = score } end
      elseif not bscore or score > bscore then best, bscore = e, score end
    end
  end
  best = best or (risky and risky.e)
  if not best then
    local skips = {}
    for _, e in ipairs(list) do if e.a and e.a.why then skips[#skips + 1] = tostring(e.name) .. ": " .. e.a.why end end
    return nil, #list == 0 and "no mob here" or ("nothing here worth it (" .. table.concat(skips, "; ") .. ")")
  end
  local h = H()
  local entry = h.mobs[vnum]
  local kw = h.indexed_kw and h.indexed_kw(entry.list, best.m, best.m.target and EK.quest and EK.quest.kw_for and
    EK.quest.kw_for(best.m) or best.m.kw) or best.m.kw
  local alt
  -- your autoquest's target: '@qt' for your own spells (help 1192: "@quest, @qt to interact with a quest target") -
  -- no keyword to get wrong (live: 'will-o-the-wisp' refused four times); your pets are still ordered by its keyword.
  -- px.qt (on); Erion refusing '@qt' turns it off for the session.
  if best.m.target == "QUEST TARGET" and EK.settings.on("px.qt") and not X.qt_refused then
    alt, kw = kw, "@qt"
    X.qt_sent = now()
  end
  if not kw then return nil, "no keyword for " .. tostring(best.name) end
  return { kw = kw, alt = alt, name = best.name, a = best.a, m = best.m }
end

-- 'px ? [mob]': what each mob here has cost you
function X.info(arg)
  local vnum = EK.state.room()
  local list = X.room(vnum)
  local lines = {}
  arg = U.lower(U.trim(arg or ""))
  if arg ~= "" then
    local m
    for _, e in ipairs(list or {}) do if U.lower(e.name):find(arg, 1, true) or (e.m.kw and e.m.kw == arg) then m = e end end
    lines[#lines + 1] = "px ? " .. arg .. ":"
    lines[#lines + 1] = "  " .. X.line(X.assess(m and m.name or arg, m and m.m))
  elseif not list then
    lines[#lines + 1] = "px ?: no look at this room yet ('look', then px ? again)"
  else
    lines[#lines + 1] = string.format("px ? - the mobs here (you are level %s):", tostring(cur().level or "?"))
    for _, e in ipairs(list) do lines[#lines + 1] = "  " .. X.line(X.assess(e.name, e.m)) end
    if #list == 0 then lines[#lines + 1] = "  no mob here" end
    local p, why = X.pick(vnum)
    lines[#lines + 1] = p and ("  px would open on: " .. tostring(p.name) .. " ('" .. p.kw .. "')") or ("  px would open on nothing: " .. tostring(why))
  end
  U.show(lines, "cyan")
end

-- ------------------------------------------------------------------ the fight in hand

-- where the race stands: your hp against its, at the rates since the fight began
function X.race()
  local f = EK.combat and EK.combat.fight
  local c = cur()
  if not f or not f.start or not tonumber(c.tpct) then return nil end
  local el = now() - f.start
  if el < 3 then return nil end
  local maxhp = tonumber(c.maxhp) or 0
  local hp0 = tonumber(f.hp_start) and maxhp > 0 and f.hp_start * 100 / maxhp or 100
  local hp = U.pct(c.hp, c.maxhp) or 100
  local tp = tonumber(c.tpct)
  local hrate, trate = (hp0 - hp) / el, (100 - tp) / el
  local kill_s = trate > 0 and tp / trate or math.huge
  local die_s = hrate > 0 and math.max(0, hp - 10) / hrate or math.huge
  return { hp = hp, tp = tp, kill_s = kill_s, die_s = die_s, losing = die_s < kill_s }
end

function X.race_note()
  local r = X.race()
  if not r then return nil end
  local function s(x) return x == math.huge and "-" or string.format("~%.0fs", x) end
  local note = string.format("it %d%% dies in %s, you %d%% in %s", r.tp, s(r.kill_s), math.floor(r.hp), s(r.die_s))
  if r.losing and r.hp < 70 then note = note .. " - LOSING: 'px out' flees and recalls" end
  return note, r
end

-- 'px out': out of the fight and back to safety, with the pets
function X.out()
  local t = T()
  if EK.state.fighting() then
    -- the lifesaver's flee: when it works, recall and petcall are announced for your next px (tactics.lua T.on_fled)
    t.save.flee_ts, t.save.low = now(), now()
    azmud.send("flee")
    EK.echo("px out: flee (recall and petcall come on your next presses)", "cyan")
  else
    t.save.recalled, t.save.recall_ts = EK.state.room(), now()
    azmud.send("recall")
    EK.echo("px out: recall (petcall on your next px)", "cyan")
  end
end

-- ------------------------------------------------------------------ after a fight, and warnings

function X.on_fight_end(f)
  if not on("px.summary") or not f or not f.start or (H() and H().on and not H().paused) then return end
  if (f.kills or 0) == 0 and (f.dmg_out or 0) == 0 then return end
  local maxhp = tonumber(f.hp_max) or tonumber(cur().maxhp) or 0
  local lost = maxhp > 0 and tonumber(f.hp_start) and tonumber(f.hp_min) and math.floor((f.hp_start - f.hp_min) * 100 / maxhp) or nil
  local tot = (f.dmg_out or 0) + (f.dmg_pets or 0)
  local pets = tot > 0 and math.floor((f.dmg_pets or 0) * 100 / tot) or nil
  local who = f.first_target or f.cur_target or "?"
  local what = f.outcome == "kill" and "dead" or f.outcome == "fled" and "escaped from" or f.outcome
  EK.echo(string.format("px: %s %s in %.0fs%s%s%s", tostring(who), tostring(what), (f.stop or now()) - f.start,
    (f.xp or 0) > 0 and (", +" .. U.commas(f.xp) .. " xp") or "", lost and string.format(", you lost %d%% hp", lost) or "",
    pets and string.format(", pets did %d%%", pets) or ""), "cyan")
end

-- a mob that has killed you or nearly did walks in, or one tracks you: a warning, nothing more
function X.warn_arrival(name)
  if not on("px.warn") then return end
  local key = U.lower(U.trim(name or ""))
  if key == "" or (X.warned[key] and now() - X.warned[key] < 120) then return end
  local a = X.assess(key, nil)
  if a.verdict == "skip" or (a.verdict == "risky" and (a.deaths > 0 or (a.worst and a.worst >= 40))) then
    X.warned[key] = now()
    EK.warn(string.format("arrived: %s - %s", name, a.why or "dangerous"))
  end
end

function X.on_refused()
  if not X.qt_sent or now() - X.qt_sent > 4 or X.qt_refused then return end
  X.qt_refused = true
  EK.warn("px: Erion did not take '@qt' for your quest target - px names it by its keyword again for this session.")
end

function X.init()
  X.warned = {}
  X.qt_refused, X.qt_sent = nil, nil
  EK.trigger("pxt_qt_refused", [[^(?:They aren't here\.|You don't see that here\.|Kill whom\?|They aren't here!|No one by that name)]],
    function() pcall(X.on_refused) end)
  EK.listen("fight_end", function(f) pcall(X.on_fight_end, f) end)
  EK.trigger("pxt_arrived", [[^(.+) has arrived\.$]], function(name) pcall(X.warn_arrival, name) end)
  EK.trigger("pxt_gaze", [[^(.+) fixes (?:his|her|its) gaze on you!$]], function(name)
    if on("px.warn") and not (H() and H().on and not H().paused) then
      EK.warn(string.format("%s is tracking you: it will follow a flee ('px out' recalls after it)", name))
    end
  end)
end

return X
