-- hunt: what the kit knows about the mobs it meets - how they read in a room, which word names them, what they are
-- worth and what they cost you, where they were, which ones to leave alone - and the buffs you keep up. px
-- (tactics.lua) and scout ask it; it never moves you or fights for you (this kit has no hunting loop).
local H = EK.keep("hunt")
local U = EK.util

local SHORT = { north = "n", east = "e", south = "s", west = "w", up = "u", down = "d", northeast = "ne",
                northwest = "nw", southeast = "se", southwest = "sw" }
local STOP = { carrying = true, is = true, are = true, stands = true, sits = true, lies = true, rests = true, floats = true,
               hovers = true, wanders = true, waits = true, sleeps = true, here = true, has = true, with = true,
               of = true, ["in"] = true, on = true, at = true, from = true, who = true, that = true, which = true,
               -- adverbs before the verb (live, Temple Veritas: "A retired priest still lives in the temple." gave
               -- "still": "You don't see that here." four times, the quest target left alone)
               occasionally = true, still = true, slowly = true, quietly = true, silently = true, calmly = true, patiently = true,
               lazily = true, idly = true, peacefully = true, happily = true, carefully = true, just = true }

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function now() return U.now() end
local function cur() return EK.state.cur or {} end
local function M() return EK.mapper end
local function T() return EK.tactics end
-- a global quest in hand: its targets first
local function questing()
  if EK.quest and EK.quest.gq_active and EK.quest.gq_active() then return true end   -- a global quest: its targets only
  return H.cfg and H.cfg.quest and EK.quest and EK.quest.questing()
end
H.questing = questing

H.on = H.on or false
H.mobs = H.mobs or {}           -- vnum -> { list of parsed mob lines, ts }
H.arrived = H.arrived or {}     -- vnum -> last time Erion said something arrived there
H.danger = H.danger or {}       -- mob name -> time until which px leaves it out (kept in meta 'danger:<mob>')
H.spawn = H.spawn or {}         -- vnum -> last time a mob you want was seen there
H.lines = H.lines or {}         -- known mob lines: body -> { name, kw, level, avoid }
H.untargetable = H.untargetable or {}   -- mob line -> when an attack on it hit you or nothing (left alone for an hour)

-- ------------------------------------------------------------------ reading mobs from the room

local function strip(l)
  l = l:gsub("^[%+|].........[%+|]  ", "")
  return (l:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- A keyword your own name begins with is you. Live (Oolrith Mountains): "A strong man is slowly ice picking
-- his way down the slope." gave "man"; the character's curse and chill touch landed on the character ("You can't cast
-- debuffs on yourself.") every 14 seconds for seven minutes.
function H.is_self(kw)
  local me = U.lower(EK.state.char or "")
  kw = U.lower(kw or "")
  return kw ~= "" and me ~= "" and me:sub(1, #kw) == kw
end

-- Erion takes no hyphenated word as a keyword: "will-o-the-wisp" and "pot-bellied" were answered "They aren't here."
-- every time (live: a quest's Will-o-the-Wisp was attacked 4 times by that word, left alone for an hour, and killed
-- by hand with 'feed wisp'). A hyphenated word gives its last part of 3 letters or more.
local function unhyphen(w)
  if not w or not w:find("-", 1, true) then return w end
  local parts = {}
  for p in w:gmatch("[^%-]+") do parts[#parts + 1] = p end
  for k = #parts, 1, -1 do if #parts[k] >= 3 then return parts[k] end end
  return w
end
H.unhyphen = unhyphen

-- "A gnome toddler wriggles across the floor." -> "toddler": the last word of the name before the first verb
-- (the word before it when the last one would be you; nil when no word of the name is safe)
function H.keyword(body)
  local kw = H.keyword_raw(body)
  local u = unhyphen(kw)
  if u ~= kw and not H.is_self(u) then return u end
  return kw
end

function H.keyword_raw(body)
  local words = {}
  for w in body:gmatch("[%a'%-]+") do words[#words + 1] = w end
  local i = 1
  if words[1] and ({ a = true, an = true, the = true })[words[1]:lower()] then i = 2 end
  local last, names = nil, {}
  while words[i] do
    local w = words[i]:lower()
    if STOP[w] then break end
    if last and w:match("[^s]s$") and not w:match("ss$") and not w:match("us$") then break end
    last = w:gsub("'s$", "")
    names[#names + 1] = last
    i = i + 1
  end
  for k = #names, 1, -1 do
    if not H.is_self(names[k]) and #names[k] >= 2 then return names[k] end
  end
  if last and not H.is_self(last) then return last end
  return nil
end

-- Keywords to try for a line, best guess first: H.keyword's, then the names in it (capitalised words after the first:
-- "Peter", "Sorlen"; the first word too when a comma follows it: "Rael, the most visible guard"), then the word after
-- "the"/"a"/"an" inside it ("Spattered in blood, the butcher carves..." -> "butcher"). Live, Astendar: "spattered",
-- "guard" and "cleaning" were answered "You don't see that here." / "They aren't here." on every sweep and those
-- three level 55 mobs were never fought.
function H.kw_candidates(body)
  local out, seen = {}, {}
  local function add(w)
    w = w and U.lower(w):gsub("'s$", "")
    -- the parts of a hyphenated word, last first (unhyphen above); the whole word last of all
    if w and w:find("-", 1, true) then
      local parts = {}
      for p in w:gmatch("[^%-]+") do parts[#parts + 1] = p end
      for k = #parts, 1, -1 do add(parts[k]) end
    end
    if w and #w >= 3 and not seen[w] and not STOP[w] and not H.is_self(w)
      and not ({ the = true, a = true, an = true, ["and"] = true })[w] then
      seen[w] = true
      out[#out + 1] = w
    end
  end
  -- "A pixie clad in mithril armour raises a tiny glowing bow."
  -- Try the distinguishing metal first. Neither 'clad' nor 'tiny' names the mob.
  local subject, metal = body:match("^(.+) clad in ([%a%-]+) armo[u]?r%f[%A]")
  if subject then
    add(metal)
    body = subject
  end
  -- "A young apprentice magic user is sitting on the floor." Erion
  -- accepts apprentice. Both user and floor were rejected in the tower.
  local apprentice = body:match("^([Aa] young apprentice) magic user is ")
  if apprentice then body = apprentice end
  add(H.keyword(body))
  -- Inventory words after the subject do not identify the creature.
  body = body:match("^(.+) carrying an? ") or body
  local first = true
  for w, sep in body:gmatch("([%a'%-]+)([^%a'%-]*)") do
    if w:match("^%u") and (not first or sep:find(",")) then add(w) end
    first = false
  end
  for w in body:gmatch("[%s,][Tt]he%s+([%a'%-]+)") do add(w) end
  for w in body:gmatch("[%s,][Aa]n?%s+([%a'%-]+)") do add(w) end
  return out
end

H.kw_bad = H.kw_bad or {}

H.target_body = H.target_body or {}
function H.kw_for(body, known_kw)
  local bad = H.kw_bad[body] or {}
  if known_kw and not bad[U.lower(known_kw)] then return known_kw end
  for _, w in ipairs(H.kw_candidates(body)) do if not bad[w] then return w end end
  -- the description names nothing Erion takes: the names of the quest's and the global quest's open targets in this
  -- zone (live: "[GQ TARGET] A rather large grazing animal feeds on the lush grasses." - 'animal' and 'lush' refused,
  -- so the buffalo was passed by for 20 minutes; 'kill buffalo' worked at once) only for a line Erion marks as a
  -- target (live, UnderDark North: "A reptilian man stands in the shadows off to the side." got the global quest's
  -- 'trader' and three openers went to "They aren't here.")
  if H.target_body[body] and EK.quest and EK.quest.target_words then
    local ok, words = pcall(EK.quest.target_words)
    if ok then for _, w in ipairs(words or {}) do if not bad[w] then return w end end end
  end
  return nil
end

-- Rooms where recall is refused (guide 20: "The Gods have forsaken you." when cursed or in a no-recall room). Live
-- every refusal was in one of a few places (UnderDark's Slaver's Route and Onyx Square, Necroton's Trail of Ashes,
-- Nhe'Syri Village's tunnel) with no curse on her; a refusal within 30 minutes of "You feel unclean." is not counted.
-- An escape from a known room heals in place at once instead of spending a recall on it; a recall that works there
-- clears the mark. meta norecall:<vnum>.
H.norecall = H.norecall or {}
function H.load_norecall()
  H.norecall = {}
  for _, r in ipairs(EK.db.query("SELECT k FROM meta WHERE k LIKE 'norecall:%'") or {}) do
    local v = tonumber(r.k:sub(10))
    if v then H.norecall[v] = true end
  end
end
function H.cursed() return now() - (H.cursed_ts or 0) < 1800 end

function H.load_kw_bad()
  H.kw_bad = {}
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'kwbad:%'") or {}) do
    local b = {}
    for w in tostring(r.v or ""):gmatch("[^,]+") do b[w] = true end
    H.kw_bad[r.k:sub(7)] = b
  end
end

-- one line after the exits: "(Level 2)(G) A gnome toddler wriggles across the floor." -> a mob, or nil
function H.parse_mob(line)
  local s = strip(line)
  if s == "" then return nil end
  local level = tonumber(s:match("%(Level (%d+)%)"))
  local tags, flags = {}, {}
  local body = s
  -- live (Temple Veritas): "[QUEST TARGET](Level 55)(N) A retired priest still lives in the temple." The
  -- bracket flag came first, so the keyword was "still" ("You don't see that here.") and cull circled the zone.
  while true do
    local f, frest = body:match("^%[([%u%d][%u%d%s]*)%]%s*(.*)$")
    if f then
      flags[#flags + 1] = f
      body = frest
    else
      local t, rest = body:match("^%(([^%)]*)%)%s*(.*)$")
      if not t then break end
      tags[#tags + 1] = t
      body = rest
    end
  end
  if body == "" or body:find("[Cc]orpse") then return nil end
  local known = H.lines[body]
  local first = U.lower(body:match("^(%a+)") or "")
  local m = { line = s, body = body, low = body:lower(), level = level or (known and known.level), tags = tags,
              tagged = level ~= nil, npc = level ~= nil or first == "a" or first == "an" or first == "the" }
  m.flags = flags
  -- in a fight 'look' says who fights whom (live, Darnok's Citadel): "(Wounded by the character)(Level 52)(N) An
  -- invading thuggish orc is here, fighting YOU!" and "(E)(S)(C)(Z)(6) A golem is here, fighting an invading thuggish
  -- orc." Area spells (tactics.lua) go off only when every mob here fights you or your pets.
  local who, foe = body:match("^(.-) is here, fighting (.-)[%.!]*$")
  if who and foe ~= "" then m.short, m.fighting = who, foe end
  for _, t in ipairs(tags) do
    if t == "S" then m.safe = true end                    -- help 606: (S) safe, nobody can attack it (pets, shops)
    if t == "Boss" then m.boss = true end
    if t:find("^Wounded by") then m.wounded = true end
  end
  for _, f in ipairs(flags) do if f:find("TARGET", 1, true) then m.target = f end end
  if m.target then m.npc = true; m.safe = nil; H.target_body[body] = true end
  m.kw = H.kw_for(body, known and known.kw)
  if m.kw and H.is_self(m.kw) then m.kw = H.kw_for(body, nil) end   -- a stored keyword from before 0.9.24
  -- a marked target is kept without one (live, Tree of Pixies II: "[EXPEDITION TARGET](Level 51)(N) With a flash like
  -- the sun gleaming on a new penny, a reddish blur resolves into an armoured pixie." has no name up front): its
  -- keyword comes from the quest's text (quest.lua)
  if not m.kw and not m.target then return nil end                  -- no word to aim at that is not you
  m.avoid = known and known.avoid
  -- live 'look': "(E)(S)(C)(Z)(5) A skeletal warrior is determined to protect its master." Pets carry (Z), yours
  -- also their id; no level tag. Never a target.
  -- (live, Dusk to Dawn: "[QUEST TARGET](Level 55)(E)(Z) A wandering zombie searches for new flesh." - undead mobs
  -- carry (Z) too; a mob Erion marks as your target is never your pet)
  -- A (Z) line with a level is an undead mob, not a pet (live, Dusk to Dawn: "(Level 55)(E)(Z) A wandering zombie
  -- searches for new flesh." seen 42 times, the ghost 33, the skeleton 19, never attacked: all taken for pets). Pets
  -- show no level.
  for _, t in ipairs(tags) do if t == "Z" and not m.target and not level then m.pet = true end end
  return m
end

-- Objects lie here indented five spaces, mobs and players stand flush left: live, every one of 6,765 indented lines
-- after the exits had no level and was never a mob the kit fought (" (C) A chocolate bunny lies here looking rather
-- yummy. (1)", " An old wooden swingset of five swings takes up most of the playground."). The bunny was explained as
-- a mob ("not one of your targets"); the swingset could be aimed at ("You don't see that here").
function H.is_object_line(l)
  return (l or ""):gsub("^[%+|].........[%+|]  ", ""):match("^%s") ~= nil
end

function H.parse_room(lines)
  local mobs, after = {}, false
  for _, l in ipairs(lines) do
    if l:find("%[Exits:") then after = true
    elseif after and not H.is_object_line(l) then
      local m = H.parse_mob(l)
      if m then mobs[#mobs + 1] = m end
    end
  end
  return mobs
end

local function word_in(low, kw)
  kw = kw:lower():gsub("^%d+%.", "")
  return low:find("%f[%a]" .. U.pesc(kw) .. "%f[%A]") ~= nil
end

-- ------------------------------------------------------------------ choosing a target

-- The next room is usually seconds away. A magical blind can cost
-- three minutes after a nine-second kill. Charge only observed downtime
-- after combat, pairing the first clear with its fight in this session.
function H.blind_cost(name)
  local c, cfg, session = cur(), H.cfg, EK.state.session
  if not name or not session or not c.area or c.area == "" or not cfg.chain or cfg.range or cfg.roam
      or #cfg.targets > 0 or questing() then return nil end
  local t, cache = now(), H.blind_cache
  if not cache or cache.session ~= session or cache.area ~= c.area or cache.goal ~= cfg.goal_level or t - cache.ts >= 30 then
    cache = { session = session, area = c.area, ts = t, goal = cfg.goal_level, costs = {} }
    local rows = EK.db.query(string.format([[
      SELECT lower(f.mob) AS mob, f.outcome, f.stop,
        (SELECT min(x.ts) FROM events x WHERE x.session=f.session AND x.kind='blind_end'
          AND x.ts BETWEEN b.ts AND b.ts+205) AS cleared
      FROM fights f LEFT JOIN events b ON b.session=f.session AND b.kind='blind'
        AND b.room=f.room AND b.ts BETWEEN f.start-0.4 AND f.stop+0.4
      WHERE f.start > %.3f AND f.session=%s AND f.area=%s AND f.mob IS NOT NULL
        AND f.outcome IN ('kill','fled','death')]], t - 1800, EK.db.q(session), EK.db.q(c.area)))
    local stats = {}
    for _, r in ipairs(rows or {}) do
      local a = stats[r.mob] or { n = 0, lost = 0 }
      if r.outcome == "kill" then a.killed = true end
      a.n = a.n + 1
      if tonumber(r.cleared) and tonumber(r.stop) then
        a.lost = a.lost + math.max(0, tonumber(r.cleared) - tonumber(r.stop))
      end
      stats[r.mob] = a
    end
    -- Only bypass expensive targets with other productive species nearby.
    local alternatives = 0
    for mob, a in pairs(stats) do
      if a.lost >= 90 and a.lost / a.n >= 20 then cache.costs[mob] = a.lost / a.n
      elseif a.killed then alternatives = alternatives + 1 end
    end
    -- On a return trip, the only recent fights may be against the
    -- same blinding mob. Older wins still establish alternatives for a
    -- level run. Keep the actual blindness penalty limited to 30 minutes.
    if alternatives < 2 and cfg.goal_level and next(cache.costs) then
      local wins = EK.db.query(string.format([[SELECT DISTINCT lower(mob) AS mob
        FROM fights WHERE session=%s AND area=%s AND start>%.3f AND outcome='kill'
        AND xp>0 AND hp_max>0 AND hp_min*100.0/hp_max>=%.2f AND mob IS NOT NULL]],
        EK.db.q(session), EK.db.q(c.area), t - 7200, tonumber(S("hunt.safe_hp")) or 35))
      for _, r in ipairs(wins or {}) do
        local seen = stats[r.mob]
        if not cache.costs[r.mob] and not (seen and seen.killed) and not H.dangerous(r.mob) then
          alternatives = alternatives + 1
        end
      end
    end
    cache.few_alternatives = alternatives < 2
    H.blind_cache = cache
  end
  -- A blinding opponent can be the very first fight in a new area.
  -- Explore the rest before repeating it. If a sweep comes up empty
  -- without two proven alternatives, allow another try.
  if cache.few_alternatives and not (cfg.goal_level and H.empty_sweeps == 0) then return nil end
  return cache.costs[U.lower(name)]
end

-- A mob whose blindings cost more experience than it gives, over the last 3 days and every zone (H.blind_cost above
-- looks at this session's last 30 minutes in one zone only). A blinding is one that lasted 60 s or more (the 180 s
-- ones; dirt and dark rooms clear in seconds), counted against the fights it fell in. Its cost is the time at the
-- best xp an hour of the last 10 levels (Z.ref10, else 200k). Two blindings or more, and the cost per fight above the
-- xp per fight: left alone. Live at 84-85: a lizard slave driver blinded her in both fights (2.4k xp each, 3 minutes
-- of blindness each); a rogue elf in 4 of 22 (1.8k xp a kill); 47 minutes blind in 24 hours.
function H.blinder(name)
  if not name then return nil end
  local t, c = now(), H.blinder_cache
  local lv = cur().level or 0
  if not c or t - c.ts >= 300 or c.level ~= lv then
    c = { ts = t, level = lv, bad = {} }
    local rows = EK.db.query(string.format([[
      SELECT lower(f.mob) AS mob, count(*) AS n, sum(coalesce(f.xp, 0)) AS xp,
        sum(CASE WHEN EXISTS (SELECT 1 FROM events b WHERE b.kind = 'blind' AND b.ts BETWEEN f.start - 0.4 AND f.stop + 0.4
          AND (SELECT min(x.ts) FROM events x WHERE x.kind = 'blind_end' AND x.ts > b.ts) - b.ts >= 60) THEN 1 ELSE 0 END) AS b
      FROM fights f WHERE f.start > %.3f AND f.mob IS NOT NULL AND f.stop IS NOT NULL
        AND f.outcome IN ('kill', 'fled', 'death') GROUP BY lower(f.mob)]], t - 3 * 86400)) or {}
    -- "A lizard slave driver jabs you in the eye and blinds you!" names the mob even when the fight's times miss it
    local jab = {}
    for _, r in ipairs(EK.db.query(string.format([[SELECT lower(substr(detail, 1, instr(detail, ' jabs you in the eye') - 1)) AS mob,
        count(*) AS n FROM events WHERE kind = 'blind' AND ts > %.3f AND detail LIKE '%% jabs you in the eye%%' GROUP BY 1]],
        t - 3 * 86400)) or {}) do jab[r.mob] = tonumber(r.n) end
    local ok, ref = pcall(function() return EK.zones and EK.zones.ref10 and EK.zones.ref10(lv) end)
    local xph = (ok and tonumber(ref)) or 200000
    for _, r in ipairs(rows) do
      local n, b, xp = tonumber(r.n) or 0, tonumber(r.b) or 0, tonumber(r.xp) or 0
      b = math.max(b, jab[r.mob] or 0)
      n = math.max(n, b)
      if n > 0 and b >= 2 then
        local cost = b / n * 180 * xph / 3600
        if cost > xp / n then
          c.bad[r.mob] = string.format("blinded you in %d of %d fights lately (~%.0fk xp of blindness a fight against %.1fk it gives)",
            b, n, cost / 1000, xp / n / 1000)
        end
      end
    end
    H.blinder_cache = c
  end
  return c.bad[U.lower(U.trim(name))]
end

-- At the upper edge of the default window, new opponents cost more
-- recovery and escapes. Prefer proven alternatives on a level run, but
-- keep scouting when the area is new or the last sweep was empty.
function H.defer_unproven(m, name)
  local cfg, level = H.cfg, cur().level
  if not cfg.goal_level or not cfg.chain or cfg.range or cfg.roam or #cfg.targets > 0 or questing()
      or m.target or not level or not m.level or m.level < level + 2 or H.empty_sweeps ~= 0
      or EK.settings.values["hunt.above"] ~= nil then return false end
  local _, observed = H.farm_scores()
  if not observed or (name and observed[U.lower(name)]) then return false end
  local alternatives = 0
  for other, sample in pairs(observed) do
    if sample.v > 0 and sample.low >= 50 and (sample.loss or 100) < 40
        and not H.dangerous(other) and not H.blind_cost(other) then
      alternatives = alternatives + 1
      if alternatives >= 2 then return true end
    end
  end
  return false
end

-- Whether cull hunts a room line, and why (the reason is what 'hunt.explain' shows for each mob in a room).
function H.why(m)
  local c = H.cfg
  local name = H.lines[m.body] and H.lines[m.body].name
  if questing() then
    -- the quest's target is fought again after an escape, unless it killed you lately or you escaped it twice in the
    -- last hour (quest.lua Q.too_risky)
    if EK.quest.wants(m) then
      local risky = name and EK.quest.too_risky and EK.quest.too_risky(name)
      if risky then return false, "the quest's target, but " .. risky end
      return true, "the quest's marked target"
    end
    if name and H.dangerous(name, true) then return false, "put you in danger in the last hour" end
    if m.target then return false, "a marked target too far above you (quest.max_above)" end
    return false, "quest hour: only Erion's marked target"
  end
  if m.avoid or (H.lines[m.body] and H.lines[m.body].avoid) then return false, "marked avoid" end
  -- your own hands of the dead give no experience
  local b = U.lower(m.body or "")
  if b:find("hands of the dead", 1, true) or (b:find("hands", 1, true) and (b:find("earth", 1, true) or b:find("claw", 1, true))) then
    return false, "your hands of the dead"
  end
  -- a mob that put you in danger is left alone for an hour and zone.escape_levels levels
  if name and H.dangerous(name) then return false, "put you in danger (left alone for an hour and some levels)" end
  if name and T().gives_no_xp(name) then return false, "gives no experience" end
  if c.safe and name and H.unsafe(name) then return false, "safe: a death, an escape or a fight under 35% hp with it lately" end
  for _, a in ipairs(c.avoid) do if word_in(m.low, a) or m.kw == a then return false, "on your avoid list (-" .. a .. ")" end end
  if (H.skip or {})[m.body] then return false, "skipped this sweep (no fight started, or no keyword Erion knows)" end
  local inrange = m.level and m.level >= c.lo and m.level <= c.hi
  local range = string.format("level %s, outside %d-%d", tostring(m.level or "?"), c.lo, c.hi)
  if #c.targets > 0 then
    for _, t in ipairs(c.targets) do
      if word_in(m.low, t) or m.kw == t then
        c.hit = c.hit or {}
        c.hit[t] = true
        if c.range and not inrange then return false, range end
        return true, "one of your targets (" .. t .. ")"
      end
    end
    return false, "not one of your targets (" .. table.concat(c.targets, ", ") .. ")"
  end
  if not m.npc then return false, "no level shown: not a mob (a player?)" end
  if not inrange then return false, range end
  -- a boss near your level (live, UnderDark North's entrance: "(Level 92)(Boss)(E) A massive glowing eye", attacked
  -- at 90, took 643 hp in one round; after the escape and the heal cull came back to the same room, the eye joined
  -- the next fight and killed her in two rounds): only one hunt.boss_below (5) levels under you
  if m.boss and not m.target and (m.level or 999) > (cur().level or 1) - (tonumber(S("hunt.boss_below")) or 5) then
    return false, string.format("a boss (level %s): only %d levels under you or more", tostring(m.level or "?"), tonumber(S("hunt.boss_below")) or 5)
  end
  local lost = H.blind_cost(name)
  if lost then return false, string.format("blindness cost %.0f s per fight here over the last 30 min", lost) end
  local bl = not m.target and H.blinder(name)
  if bl then return false, bl end
  if H.defer_unproven(m, name) then return false, "unproven above-level mob: two safer alternatives here" end
  return true, "in your level window"
end

function H.wanted(m) return (H.why(m)) end

-- "2.priest": the n-th mob in the room that the keyword names (Erion counts in the order the room lists them)
-- the words of a room line's name: the ones before its first verb, as H.keyword reads them ("A hunched stone golem
-- protects its Necromancer master." -> hunched, stone, golem)
function H.name_words(body)
  local words = {}
  for w in (body or ""):gmatch("[%a'%-]+") do words[#words + 1] = w end
  local i = 1
  if words[1] and ({ a = true, an = true, the = true })[words[1]:lower()] then i = 2 end
  local out, last = {}, nil
  while words[i] do
    local w = words[i]:lower()
    if STOP[w] then break end
    if last and w:match("[^s]s$") and not w:match("ss$") and not w:match("us$") then break end
    last = w:gsub("'s$", "")
    out[#out + 1] = last
    i = i + 1
  end
  return out
end

-- Erion counts the mobs (your pets too) whose names answer to the word, not their descriptions: live, Arkham,
-- "2.necromancer" counted the golem's line "A hunched stone golem protects its Necromancer master." and the
-- expedition's necromancer was never attacked
local function name_has(x, kw)
  local ws = H.name_words(x.body)
  if #ws == 0 then return x.low ~= nil and word_in(x.low, kw) end
  kw = U.lower(kw)
  for _, w in ipairs(ws) do
    if w == kw then return true end
  end
  return false
end

function H.indexed_kw(list, m, kw)
  kw = kw or m.kw
  if not kw or kw:find("^%d+%.") then return kw end
  local n = 0
  for _, x in ipairs(list or {}) do
    if x == m then break end
    if x.body and name_has(x, kw) then n = n + 1 end
  end
  return n > 0 and ((n + 1) .. "." .. kw) or kw
end

-- (0.9.0: the "killed in the last hour" penalty is gone: live, 348 of 362 kills got the +750 scarce bonus, 79 of 81
-- repeat kills of a mob in the same room within a minute included)

-- What a kind of mob is worth: xp per minute over its last 10 fights, counting the fight and the rest it costs
-- (hp it took, at the rest rate measured on your own rests). Fled fights count as 0 xp. { v, n, low (avg lowest hp %) }
H.vcache = H.vcache or {}
function H.mob_value(name)
  name = U.lower(U.trim(name or ""))
  if name == "" then return nil end
  -- Actual time through the next fight includes eating and binding.
  -- Sleep-only estimates can overstate recovery by a factor of ten.
  local _, observed = H.farm_scores()
  if observed and next(observed) then
    -- Do not rank a sleep-based estimate against real elapsed samples.
    -- Unsampled mobs get the local median until three intervals are known.
    return observed[name]
  end
  local c = H.vcache[name]
  if c and now() - c.ts < 120 then return c end
  local row = EK.db.one("SELECT count(*) AS n, avg(xp) AS xp, avg(max(stop - start, 3.0)) AS dur, " ..
    "avg(max(0, (hp_start - hp_end) * 100.0 / hp_max)) AS lost, avg(hp_min * 100.0 / hp_max) AS low FROM " ..
    "(SELECT * FROM fights WHERE lower(mob) = " .. EK.db.q(name) .. " AND char = " .. EK.db.q(EK.state.char or "?") ..
    " AND outcome IN ('kill', 'fled', 'death') AND hp_max > 0 ORDER BY id DESC LIMIT 10)")
  local n = row and tonumber(row.n) or 0
  local v
  if n > 0 then
    local cost = (tonumber(row.dur) or 10) + H.rest_rate() * (tonumber(row.lost) or 0)
    v = (tonumber(row.xp) or 0) / math.max(cost, 3) * 60
  end
  c = { v = v, n = n, low = row and tonumber(row.low), ts = now() }
  H.vcache[name] = c
  return c
end

-- seconds of resting per hp %, measured on your own rests (start with 3)
function H.rest_rate()
  if not H.rrate and not EK.db.one("SELECT v FROM meta WHERE k = 'migr:rest090'") then
    EK.db.exec("DELETE FROM meta WHERE k LIKE 'restrate:%'")      -- learned wrong before 0.9.0
    EK.db.upsert("meta", { k = "migr:rest090", v = "1" }, { "k" }, "v = excluded.v")
  end
  if not H.rrate then
    local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("restrate:" .. (EK.state.char or "?")))
    H.rrate = r and tonumber(r.v) or 3
  end
  return H.rrate
end


-- Your pets stand in the room too, and their lines look like any mob's (live: three lion lines and the kangaroo
-- were marked "cannot be attacked" after cull went for your own pets). As many lines as you have pets of a name are
-- left out, the first ones (your pets come first in the room).
local function pet_line_filter()
  local names = {}
  for _, p in ipairs(EK.pets.live()) do
    local n = EK.pets.names and EK.pets.names[p.id]
    if n then names[#names + 1] = U.lower(U.trim(n)) end
  end
  local used = {}
  return function(m)
    local nm = H.lines[m.body] and H.lines[m.body].name
    nm = nm and U.lower(nm)
    for i, pn in ipairs(names) do
      if not used[i] then
        local hit = nm and nm == pn
        if not hit and m.kw and m.kw ~= "" then
          local words = {}
          for w in pn:gmatch("[%a']+") do words[#words + 1] = w end
          for j, w in ipairs(words) do
            -- roster names are cut at 20 characters: "an escape artist kan" is a kangaroo
            if w:sub(1, #m.kw) == m.kw or (j == #words and #pn >= 20 and m.kw:sub(1, #w) == w) then hit = true end
          end
        end
        if hit then used[i] = true; return true end
      end
    end
    return false
  end
end

H.pet_line_filter = pet_line_filter

function H.pick(vnum)
  local entry = H.mobs[vnum]
  if not entry then return nil end
  -- the room of an escape is left alone for 10 minutes: what put you in danger may still be there (the eye above)
  if vnum and H.avoid_room[vnum] and now() < H.avoid_room[vnum] and not questing() then return nil end
  local best, bscore
  local lvl = cur().level or 1
  local is_pet = pet_line_filter()
  for _, m in ipairs(entry.list) do
    if not m.pet and not is_pet(m) and H.wanted(m) and not (H.untargetable[m.body] and now() - H.untargetable[m.body] < 3600) then
      local name = H.lines[m.body] and H.lines[m.body].name
      local val = name and H.mob_value(name)
      -- unknown mobs get a fair try: about the value of what you have fought here
      local score = (val and val.n >= 2 and val.v) or (H.median_value() or 100)
      if val and val.n >= 2 and val.low and val.low < 30 then score = score * 0.5 end   -- it takes you near death
      score = score - math.abs((m.level or lvl) - lvl) * 0.01
      if not best or score > bscore then best, bscore = m, score end
    end
  end
  return best
end

function H.median_value()
  local vs = {}
  local _, observed = H.farm_scores()
  for _, c in pairs(observed or {}) do vs[#vs + 1] = c.v end
  if #vs > 0 then table.sort(vs); return vs[math.ceil(#vs / 2)] end
  for _, c in pairs(H.vcache) do if c.v and c.n >= 2 then vs[#vs + 1] = c.v end end
  if #vs == 0 then return nil end
  table.sort(vs)
  return vs[math.ceil(#vs / 2)]
end

-- ------------------------------------------------------------------ walking the zone

-- A room the map knows no way out of (no exit that is not locked, no special exit, no stub): a trap. Never walked
-- into (live: room 437 in Carnival of Wonders' House of Horrors, "Oh no, there are no exits here! Hmmm, if only you
-- had a potion of escape...", reached by the one-way west exit of 438; the community map knows it).
function H.no_way_out(id)
  id = tonumber(id)
  if not id or not roomExists(id) then return false end
  for dir, _ in pairs(getRoomExits(id) or {}) do
    local s = SHORT[dir]
    local ok, locked = pcall(hasExitLock, id, s or dir)
    if not (ok and locked) then return false end
  end
  local ok, sp = pcall(getSpecialExitsSwap, id)
  if ok and type(sp) == "table" and next(sp) then return false end
  local ok2, stubs = pcall(getExitStubs1, id)
  if ok2 and type(stubs) == "table" and next(stubs) then return false end
  return true
end

local function exits_of(id)
  local out = {}
  for dir, to in pairs(getRoomExits(id) or {}) do
    local s = SHORT[dir]
    if s then
      local ok, locked = pcall(hasExitLock, id, s)
      if not (ok and locked) and not H.no_way_out(to) then out[#out + 1] = { to = tonumber(to), cmd = s } end
    end
  end
  local ok, sp = pcall(getSpecialExitsSwap, id)
  if ok and type(sp) == "table" then
    for cmd, to in pairs(sp) do
      if not H.no_way_out(to) then out[#out + 1] = { to = tonumber(to), cmd = cmd } end
    end
  end
  return out
end

-- exits the prompt showed but the map does not know where they lead (stubs), not tried yet this sweep
local DIRNUM = { "n", "ne", "nw", "e", "w", "s", "se", "sw", "u", "d", "in", "out" }
local REV = { n = "s", s = "n", e = "w", w = "e", u = "d", d = "u", ne = "sw", sw = "ne", nw = "se", se = "nw", ["in"] = "out", out = "in" }
-- Stubs Erion refused ("Alas, you cannot go north.") twice in the last day are not explored again. Erion lists some
-- exits it will not let you take, and the mapper adds the stub again on every visit (live: the kit re-explored 'n'
-- from room 437, House of Horrors, 85 sweeps in a row, because each sweep forgot the last one's try).
H.stub_refused = H.stub_refused or {}
function H.note_refused(vnum, dir)
  local k = tostring(vnum) .. ":" .. tostring(dir)
  H.stub_refused[k] = (H.stub_refused[k] or 0) + 1
end


-- Quest exploration (see the sweep): a direction Erion lists for a room of the zone (here: the prompt; elsewhere: the
-- exits kept in rooms_seen) whose map exit is missing or leads out of the zone, not yet tried for this quest. Here:
-- the step is sent (H.exploring brings you back if it left the zone); elsewhere: the walk to that room.
H.qx = H.qx or { key = nil, tried = {} }

-- Estimate the XP per second of returning to a room, including the
-- healing and travel before the next fight. Ignore breaks and level chores.
-- With little evidence, keep the existing distance and spawn preference.
function H.farm_scores()
  local c, cfg = cur(), H.cfg
  if not cfg or not cfg.chain or cfg.range or cfg.roam or #(cfg.targets or {}) > 0 or questing()
      or not c.level or not c.area or c.area == "" or not EK.state.char then return nil end
  local t, cache = now(), H.farm_cache
  if cache and cache.area == c.area and cache.level == c.level and cache.char == EK.state.char
      and t - cache.ts < 60 and cache.mobs then return cache.scores, cache.mobs end
  local ok, rows = pcall(EK.db.query, string.format([[SELECT session, area, room, level, start, stop, xp, outcome, mob, hp_start, hp_min, hp_max FROM fights
    WHERE char = %s AND start > %.0f AND level BETWEEN %d AND %d AND outcome IN ('kill','fled','death')
    ORDER BY id DESC LIMIT 300]], EK.db.q(EK.state.char), t - 7200, c.level - 4, c.level))
  local stats, scores, nextfight, xp, seconds = {}, {}, nil, 0, 0
  local samples, mobs, losses = {}, {}, {}
  for _, r in ipairs(ok and rows or {}) do
    local id, start, stop = tonumber(r.room), tonumber(r.start), tonumber(r.stop)
    local name, maxhp = U.lower(r.mob or ""), tonumber(r.hp_max) or 0
    -- A recall can take longer than the gap allowed for an XP sample.
    -- Retain that HP loss even if the next fight has not started yet.
    if r.area == c.area and name ~= "" and maxhp > 0 and tonumber(r.hp_start) and tonumber(r.hp_min) then
      losses[name] = math.max(losses[name] or 0, (tonumber(r.hp_start) - tonumber(r.hp_min)) * 100 / maxhp)
    end
    if id and start and stop and nextfight and r.area == c.area and nextfight.area == c.area
        and r.level == nextfight.level and r.session == nextfight.session then
      local finish = tonumber(nextfight.start)
      if finish and finish >= stop and finish - stop <= 75 then
        local a = stats[id] or { n = 0, xp = 0, seconds = 0 }
        local gain = r.outcome == "kill" and (tonumber(r.xp) or 0) or 0
        local cost = math.max(3, finish - start)
        a.n, a.xp, a.seconds = a.n + 1, a.xp + gain, a.seconds + cost
        stats[id] = a
        xp, seconds = xp + gain, seconds + cost
        if name ~= "" and maxhp > 0 and tonumber(r.hp_start) and tonumber(r.hp_min) then
          local m = samples[name] or { n = 0, xp = 0, seconds = 0, low = 0 }
          if m.n < 10 then
            m.n, m.xp, m.seconds = m.n + 1, m.xp + gain, m.seconds + cost
            m.low = m.low + tonumber(r.hp_min) * 100 / maxhp
            samples[name] = m
          end
        end
      end
    end
    nextfight = r
  end
  if xp > 0 and seconds >= 60 then
    for id, a in pairs(stats) do
      if a.n >= 2 then
        local ratio = (a.xp / a.seconds) / (xp / seconds)
        scores[id] = math.max(-1.5, math.min(1.5, (ratio - 1) * 4 * a.n / (a.n + 2)))
      end
    end
  end
  for name, m in pairs(samples) do
    if m.n >= 3 then
      mobs[name] = { n = m.n, v = 60 * m.xp / m.seconds, low = m.low / m.n, loss = losses[name] }
    end
  end
  H.farm_cache = { area = c.area, level = c.level, char = EK.state.char, ts = t, scores = scores, mobs = mobs }
  return scores, mobs
end


-- Zones far above your level are never walked through (live: the map's way from Lierknay Forest to the Questmaster
-- went through Divided Souls, levels 145-150, by its mirror pool; a bloody sadist killed the character at 55). A zone
-- of Erion's 'areas' list whose lowest level is over yours + hunt.path_above (2) is left out of every path.
H.high_cache = H.high_cache or {}
function H.too_high(area)
  if not area then return false end
  local lv = cur().level or 1
  -- the zone of the quest target being worked on is never too high to walk in (quest.zone_above decides it)
  local qw0 = EK.quest and EK.quest.work
  if qw0 and qw0.area then
    local ok0, nm0 = pcall(getRoomAreaName, area)
    if ok0 and nm0 and U.lower(nm0) == U.lower(qw0.area) then return false end
  end
  local c = H.high_cache[area]
  if c and c.lv == lv and now() - (c.ts or 0) < 60 then return c.v end
  local ok, nm = pcall(getRoomAreaName, area)
  local z = ok and nm and EK.zones and EK.zones.by[U.lower(nm)]
  local v = (z and z.lo > lv + (tonumber(S("hunt.path_above")) or 2)) and true or false
  local qw = EK.quest and EK.quest.work
  -- a zone cull left out for a death or escapes is not walked through either (live: Istyra Ocean)
  if not v and ok and nm and EK.zones and EK.zones.bad then
    local blv, why = EK.zones.bad(nm, lv)
    local w = tostring(why or "")
    if blv and blv > lv and (w:find("died", 1, true) or w:find("death", 1, true) or w:find("escape", 1, true))
        and not (EK.zones.is_readded and EK.zones.is_readded(nm))
        and not (qw and qw.area and U.lower(qw.area) == U.lower(nm)) then v = true end
  end
  H.high_cache[area] = { lv = lv, v = v, ts = now() }
  return v
end

-- A path to the nearest room that goal(id) accepts, across zones, up to maxd steps (locked exits and rooms left out,
-- and zones far above your level: H.too_high).
function H.path_to(here, goal, maxd)
  local dist, prev, how = { [here] = 0 }, {}, {}
  local queue, qi = { here }, 1
  -- the zone you stand in is never too high to walk out of (live, Hobin's Haven, 90-100, at 87: the quest target was
  -- dead, the zone no longer the quest's, every room of it left out, so no way to the questmaster; runto answered
  -- "The Gods have forsaken you." and she stood in a dead-end room for minutes)
  local start_area = getRoomArea(here)
  while qi <= #queue do
    local id = queue[qi]
    qi = qi + 1
    if id ~= here and goal(id) then
      local dirs, path, x = {}, {}, id
      while x ~= here do
        table.insert(dirs, 1, how[x])
        table.insert(path, 1, x)
        x = prev[x]
      end
      return id, dirs, path
    end
    if dist[id] < maxd then
      for _, e in ipairs(exits_of(id)) do
        local to = e.to
        local ta = to and roomExists(to) and getRoomArea(to)
        if to and dist[to] == nil and roomExists(to) and not roomLocked(to) and (goal(to) or ta == start_area or not H.too_high(ta)) then
          dist[to] = dist[id] + 1
          prev[to], how[to] = id, e.cmd
          queue[#queue + 1] = to
        end
      end
    end
  end
  return nil
end



-- ------------------------------------------------------------------ repops
-- Erion sends MSDP AREA_REPOP when the zone you are in repops (live: every ~600 s per zone, 141 signals; 110 of 366
-- kills came in the 2 minutes after one). Cull sweeps again on the signal, waits for the expected next one instead
-- of a blind 30-90 s, and hunts other zones meanwhile (hunt.rotate).
H.repop_ts = H.repop_ts or {}      -- area id -> list of signal times (newest last, at most 6)
H.swept_at = H.swept_at or {}      -- area id -> when cull last finished sweeping it

function H.repop_gap(area)
  local ts = H.repop_ts[area] or {}
  local gaps = {}
  for i = 2, #ts do if ts[i] - ts[i - 1] > 120 then gaps[#gaps + 1] = ts[i] - ts[i - 1] end end
  if #gaps == 0 then
    local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("repopgap:" .. tostring(area)))
    return r and tonumber(r.v) or nil
  end
  table.sort(gaps)
  return gaps[math.ceil(#gaps / 2)]
end

function H.on_area_repop()
  local here = M().here and M().here.vnum
  local area = here and getRoomArea(here)
  if not area then return end
  local ts = H.repop_ts[area] or {}
  local t = now()
  if ts[#ts] and t - ts[#ts] < 5 then return end
  ts[#ts + 1] = t
  while #ts > 6 do table.remove(ts, 1) end
  H.repop_ts[area] = ts
  local gap = H.repop_gap(area)
  if gap then EK.db.upsert("meta", { k = "repopgap:" .. tostring(area), v = string.format("%.0f", gap) }, { "k" }, "v = excluded.v") end
end






-- the spell to train while waiting: on your prac list, under 100%, the lowest % first
-- Never a buff you keep up (necro.buffs): a training cast of one only replaces it ("The ancient, unholy symbol fades
-- from your body. An unholy symbol binds its magic with your body."), every 15 s through a wait. You,, after three
-- pastes of it: "why can't you fix this?"
-- Nor sun dome (a lost cast is recast at once by necro.lua: live, six casts in a second) or invisibility (shopkeepers
-- and questmasters do not deal with someone they cannot see).
H.TRAIN_FIRST = {}
H.TRAIN_NEVER = { ["sun dome"] = true, ["invisibility"] = true }

-- safe mode, unskipped gradually as you level: a mob that killed you at level L stays off the list until level
-- L + hunt.unskip_death (6); one that left you under hunt.safe_hp in at least a fifth of your fights with it stays off
-- until hunt.unskip_hurt (3) levels past those fights. A fight that goes badly again puts it back.
-- (live: crystal and red dragons killed you at 25 and 26; a watchful lioness took you to 30% at 28, a young spider
-- to 34% at 29)
function H.unsafe(name, lvl)
  if not name or name == "" then return false end
  local key = U.lower(name)
  H.safe_cache = H.safe_cache or {}
  local c = H.safe_cache[key]
  if not lvl and c and now() - c.ts < 600 then return c.bad end
  local L = lvl or cur().level or 1
  local q = EK.db.q
  local nd = tonumber(S("hunt.unskip_death")) or 6
  local nh = tonumber(S("hunt.unskip_hurt")) or 3
  local d = EK.db.one("SELECT count(*) AS n FROM fights WHERE lower(mob) = " .. q(key) .. " AND outcome = 'death' AND level > " .. (L - nd))
  local r = EK.db.one("SELECT count(*) AS n, sum(CASE WHEN hp_max > 0 AND hp_min * 100.0 / hp_max < " ..
    (tonumber(S("hunt.safe_hp")) or 35) .. " THEN 1 ELSE 0 END) AS low, sum(CASE WHEN outcome = 'fled' THEN 1 ELSE 0 END) " ..
    "AS fled FROM fights WHERE lower(mob) = " .. q(key) .. " AND level > " .. (L - nh) .. " AND level <= " .. L)
  local n, low, fled = tonumber(r and r.n) or 0, tonumber(r and r.low) or 0, tonumber(r and r.fled) or 0
  -- a fight cull had to escape from counts too, and two escapes are enough: each costs a recall, a rest and the way
  -- back (live 35-38: the horny mushroom, 3 escapes in 50 fights, 228 damage a fight for 1,594 xp)
  local bad = (tonumber(d and d.n) or 0) > 0 or ((low + fled) > 0 and (low + fled) / math.max(1, n) >= 0.2) or fled >= 2
  if not lvl then H.safe_cache[key] = { ts = now(), bad = bad } end
  return bad
end


-- ------------------------------------------------------------------ resting, buffs

local function pct(a, b) return U.pct(a, b) or 100 end


-- buffs from necro.buffs that are not on you ('aff' shows what is), each tried at most every 2 minutes
function H.on_aff(lines)
  local text = U.lower(table.concat(lines, "\n")):gsub("'", "")   -- "beginner's luck" = "beginners luck"
  -- not 'aff's answer (live: a run of 'ethereal bind' casts ahead of it, its block taken for the affects): nothing is
  -- changed, and the capture waits for the real answer
  if not (text:find("%f[%a]l%.%d+%s*:") or text:find("affected", 1, true) or text:find("racial:", 1, true)) then
    return "again"
  end
  H.active = {}
  -- every spell on you ("protection cold      L.72  : resistance to cold +8% (1:16:08)"): none is cast for training
  H.aff_on = {}
  for _, l in ipairs(lines) do
    local nm = U.lower(l):gsub("'", ""):match("^(%a[%a ]-)%s+l%.%d+")
    if nm then H.aff_on[U.trim(nm)] = true end
  end
  for name in tostring(S("necro.buffs") or ""):gmatch("[^,]+") do
    name = U.trim(U.lower(name))
    if text:find(name, 1, true) then H.active[name] = true; H.worn[name] = nil end
  end
  -- the death aura's length at your own level ("death aura  L.90  : resistance to damage +10% (1:10:24)"), for the
  -- pets' renewals (tactics.lua T.pet_aura_act): the longest time left seen
  for _, l in ipairs(lines) do
    local lv, a, b, c3 = U.lower(l):match("^death aura%s+l%.(%d+)%s*:.-%((%d+):(%d+):?(%d*)%)")
    if lv and tonumber(lv) == cur().level then
      local secs = (c3 ~= "" and (tonumber(a) * 3600 + tonumber(b) * 60 + tonumber(c3))) or (tonumber(a) * 60 + tonumber(b))
      local r = EK.db.one("SELECT v FROM meta WHERE k = 'aura_secs'")
      if secs > 120 and (not r or secs > (tonumber(r.v) or 0)) then
        EK.db.upsert("meta", { k = "aura_secs", v = tostring(secs) }, { "k" }, "v = excluded.v")
      end
    end
  end
  H.aff_ts = now()
  EK.emit("aff", lines)                                   -- buffup.lua reads the time left on each buff
end


function H.erion_bufflist_empty()
  H.erionlist = false
  EK.db.upsert("meta", { k = "erion_bufflist_empty", v = string.format("%.0f", now()) }, { "k" }, "v = excluded.v")
  EK.events.record("bufflist_empty", "buff self", nil)
end

-- Buffs wearing off (seen live): noted for buffup (it says so; px between fights casts the next one).
local in_list_name            -- set below (the buff list test, for the dark-room reflex)
H.WEAROFF = {
  ["you are no longer feeling lucky"] = "beginners luck",
  ["you are no longer learning quite as rapidly"] = "fast study",
  ["you are no longer protected against death"] = "death guard",
  ["the ancient, unholy symbol fades from your body"] = "unholy symbol",   -- live: 2.5 minutes without it
}
H.worn = H.worn or {}           -- buff -> time it wore off (until recast)
H.cast_at = H.cast_at or {}     -- buff -> when it was last sent ('cast', 'buff self' counts for every buff)
H.retry_at = H.retry_at or {}   -- buff -> earliest time the kit may cast it again for a wear-off
H.recasts = H.recasts or {}     -- buff -> times the kit recast it for a wear-off (last 10 minutes)

-- Live (0.6.1-0.7.0): 'cast fast study' while it was on you printed its wear-off line (the old spell is taken off
-- before the new one goes on), the kit read that as wearing off and cast again: 245 casts in 50 s. A wear-off line
-- within 5 s of sending that spell (or 'buff self') is a refresh, not a wear-off.
function H.note_cast(cmd)
  local c = U.lower(U.trim(cmd or ""))
  local t = now()
  if c == "buff self" or c == "bf" then
    for name in tostring(S("necro.buffs") or ""):gmatch("[^,]+") do H.cast_at[U.trim(U.lower(name))] = t end
    return
  end
  local spell = c:match("^c%a*%s+'([^']+)'") or c:match("^c%a*%s+(.+)$")
  if spell then H.cast_at[U.trim(spell)] = t end
end

function H.on_wearoff(line)
  local key = U.lower(U.trim(line or "")):gsub("%.$", "")
  local spell = H.WEAROFF[key]
  if not spell then
    for name in tostring(S("necro.buffs") or ""):gmatch("[^,]+") do
      name = U.trim(U.lower(name))
      if key:find(name, 1, true) then spell = name; break end
    end
  end
  if spell then
    if now() - (H.cast_at[spell] or 0) < 5 then return end      -- a refresh of a buff you just cast
    H.worn[spell] = now()
    if H.active then H.active[spell] = nil end
  else
    H.aff_ts = 0          -- something wore off: cull looks at 'aff' next
  end
end

-- buffs worth more than anything between fights: back at once when they wear off (or a cast was lost)
H.PRIORITY_BUFFS = { "unholy symbol", "darkvision" }

local function in_list(name)
  for n in tostring(S("necro.buffs") or ""):gmatch("[^,]+") do if U.trim(U.lower(n)) == name then return true end end
  return false
end
in_list_name = in_list

-- px upkeep between fights: one buff that wore off, if you have it. Once a minute at most per buff (a buff lasts
-- hours), 3 times in 10 minutes at most: past that the kit stops recasting it and says so.
function H.rebuff_act()
  if not on("hunt.buffs") then return nil end
  local t = now()
  for spell in pairs(H.worn) do
    local s = EK.necro.SPELLS[spell]
    local recent = {}
    for _, x in ipairs(H.recasts[spell] or {}) do if t - x < 600 then recent[#recent + 1] = x end end
    H.recasts[spell] = recent
    if not in_list(spell) or not s then H.worn[spell] = nil
    elseif #recent >= 3 then
      H.worn[spell] = nil
      EK.warn("Rebuff: " .. spell .. " was recast 3 times in 10 minutes for wear-offs: not again for now. 'aff' shows it.")
    elseif T().usable(spell, true) and t >= (H.retry_at[spell] or 0) and t - (H.cast_at[spell] or 0) >= 60 then
      H.retry_at[spell] = t + 60
      recent[#recent + 1] = t
      return { cmd = T().cmd_for(spell, s.self and EK.state.char or nil), why = spell .. " wore off", lag = true, spell = spell,
               rebuff = spell }
    end
  end
  return nil
end

-- a buff Erion just confirmed is on you is not cast again for 10 minutes, whatever the bookkeeping says (live: 'cast
-- unholy symbol' every 17-20 s, each time "fades ... binds")
H.applied = H.applied or {}
H.APPLIED_LINES = {
  ["an unholy symbol binds its magic with your body"] = "unholy symbol",
  ["your surroundings glow green"] = "darkvision",
  ["you are surrounded by a shrieking aura"] = "banshee aura",
  ["you are surrounded by a death aura"] = "death aura",          -- live (recast 50 s later without it)
}
function H.on_applied(line)
  local key = U.lower(U.trim(line or "")):gsub("[%.!]+$", "")
  local name = H.APPLIED_LINES[key]
  if not name then return end
  H.applied[name] = now()
  H.worn[name] = nil
  H.active = H.active or {}
  H.active[name] = true
end
local function just_applied(name) return now() - (H.applied[name] or 0) < 600 end
H.just_applied = just_applied


-- ------------------------------------------------------------------ map repairs


-- 0.9.44: rooms Erion showed with no exits got stubs and a way back from "none" read as north + east (prompt.lua):
-- their stubs are cleared
function H.fix_none_exits()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:noneexits0944'") then return end
  local n = 0
  for _, r in ipairs(EK.db.query("SELECT vnum FROM rooms_seen WHERE lower(trim(exits)) = 'none'") or {}) do
    local id = tonumber(r.vnum)
    if id and roomExists(id) then
      for _, d in ipairs({ "n", "e" }) do
        local ok = pcall(setExitStub, id, d, false)
        if ok then n = n + 1 end
      end
    end
  end
  EK.db.upsert("meta", { k = "migr:noneexits0944", v = tostring(n) }, { "k" }, "v = excluded.v")
  EK.events.record("map_fix", "none exits", string.format("%d stubs cleared", n))
end


-- ------------------------------------------------------------------ prayer (help prayer: once every 22 hours)
local PRAY_EVERY = 22 * 3600

-- "You send a prayer up to the gods." and "You can pray again in 22 hours, 0 minutes, and 0 seconds." (live)
function H.on_prayer(hours, mins)
  local left = (tonumber(hours) or 22) * 3600 + (tonumber(mins) or 0) * 60
  local ts = now() - (PRAY_EVERY - left)
  EK.db.upsert("meta", { k = "prayer_ts", v = tostring(ts) }, { "k" }, "v = excluded.v")
  H.prayer_answer = string.format("next in %sh %sm", tostring(hours or 22), tostring(mins or 0))
end



-- the zone a room is in, by name ("?" when the map does not know)
function H.area_name(vnum)
  if not vnum or not roomExists(vnum) then return tostring(cur().area or "?") end
  local ok, nm = pcall(getRoomAreaName, getRoomArea(vnum))
  return ok and nm or "?"
end




-- ------------------------------------------------------------------ danger
-- Mobs px leaves out of its pick and warns about: an hour after one put you in danger, a day after one killed you.
-- Kept across reloads. levels: also left out until your level reaches yours now + levels.
H.danger_lv = H.danger_lv or {}
function H.mark_danger(name, secs, levels)
  name = U.lower(U.trim(name or ""))
  if name == "" or name == "someone" then return end
  local lv = cur().level
  if levels and lv then
    local until_lv = lv + levels
    if (H.danger_lv[name] or 0) < until_lv then
      H.danger_lv[name] = until_lv
      EK.db.upsert("meta", { k = "dangerlv:" .. name, v = tostring(until_lv) }, { "k" }, "v = excluded.v")
    end
  end
  local untl = now() + secs
  if (H.danger[name] or 0) >= untl then return end
  H.danger[name] = untl
  EK.db.upsert("meta", { k = "danger:" .. name, v = string.format("%.0f", untl) }, { "k" }, "v = excluded.v")
end

-- hour_only: the time mark alone (the quest phase: a quest target is given up only for the hour after its danger)
function H.dangerous(name, hour_only)
  local key = U.lower(U.trim(name or ""))
  local u = H.danger[key]
  if u ~= nil and now() < u then return true end
  if hour_only then return false end
  local l = H.danger_lv[key]
  return l ~= nil and (cur().level or 0) < l
end

local function area_name(id)
  local ok, n = pcall(getRoomAreaName, id)
  return ok and n or nil
end


H.avoid_room = H.avoid_room or {}







-- ------------------------------------------------------------------ events

function H.on_roomtext(lines, vnum, entered)
  if entered then H.last_move = now() end
  local list = H.parse_room(lines)
  H.mobs[vnum] = { list = list, ts = now() }
  if entered then pcall(H.room_note, vnum, list) end
end

-- Rooms cull walks into only to find nobody (live, Dusk to Dawn: 599 of 5,801 steps went straight back out of a tent,
-- a shop or a dead end): after hunt.skip_empty (5) visits with never a mob that shows a level, a room is not a
-- sweep's goal any more (still walked through; the quest hour still looks everywhere). One mob seen there puts it
-- back.
H.empty = H.empty or {}
function H.room_note(vnum, list)
  local has = false
  for _, m in ipairs(list or {}) do if m.level and not m.pet then has = true; break end end
  local t = now()
  EK.db.upsert("room_mobs", { vnum = vnum, visits = 1, mob_seen = has and t or nil, last = t }, { "vnum" },
    "visits = visits + 1, last = excluded.last, mob_seen = coalesce(excluded.mob_seen, mob_seen)")
  local need = tonumber(S("hunt.skip_empty")) or 5
  if has then H.empty[vnum] = nil
  elseif need > 0 then
    H.room_visits = H.room_visits or {}
    local n = H.room_visits[vnum]
    if not n then
      local r = EK.db.one("SELECT visits, mob_seen FROM room_mobs WHERE vnum = " .. tonumber(vnum))
      n = r and not r.mob_seen and tonumber(r.visits) or 0
    else
      n = n + 1
    end
    H.room_visits[vnum] = n
    if n >= need then H.empty[vnum] = true end
  end
end

function H.load_empty()
  H.empty, H.room_visits = {}, {}
  local need = tonumber(S("hunt.skip_empty")) or 5
  if need <= 0 then return end
  for _, r in ipairs(EK.db.query("SELECT vnum FROM room_mobs WHERE mob_seen IS NULL AND visits >= " .. need) or {}) do
    H.empty[tonumber(r.vnum)] = true
  end
end


function H.on_fight_end(f)
  -- the zone of the room you died in is left out for zone.death_levels levels (zones.lua, scout)
  local dz = f.area or H.area_name(f.room)
  if f.outcome == "death" and dz and dz ~= "" then
    EK.zones.mark_bad(dz, (f.level or cur().level or 1) + EK.zones.death_levels(), "you died here")
  end
end


function H.load_lines()
  -- 0.9.0: "cannot be attacked" marks so far came from your own pets (lions, kangaroo): cleared once
  if not EK.db.one("SELECT v FROM meta WHERE k = 'migr:avoid090'") then
    EK.db.exec("UPDATE mob_lines SET avoid = 0 WHERE avoid = 1")
    EK.db.upsert("meta", { k = "migr:avoid090", v = "1" }, { "k" }, "v = excluded.v")
  end
  H.lines = {}
  for _, r in ipairs(EK.db.query("SELECT body, name, kw, level, avoid FROM mob_lines") or {}) do
    H.lines[r.body] = { name = r.name, kw = r.kw, level = tonumber(r.level), avoid = (tonumber(r.avoid) or 0) == 1 }
  end
end

local function load_danger()
  H.danger = {}
  H.danger_lv = {}
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'dangerlv:%'") or {}) do
    local l = tonumber(r.v)
    if l then H.danger_lv[r.k:sub(10)] = l end
  end
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'danger:%'") or {}) do
    local u = tonumber(r.v)
    if u and u > now() then H.danger[r.k:sub(8)] = u end
  end
  -- deaths of the last day (also from before this list existed)
  for _, r in ipairs(EK.db.query("SELECT killer, max(ts) AS ts FROM deaths WHERE killer IS NOT NULL AND ts > " ..
      string.format("%.0f", now() - 86400) .. " GROUP BY killer") or {}) do
    local name, u = U.lower(r.killer), (tonumber(r.ts) or 0) + 86400
    if u > (H.danger[name] or 0) then H.danger[name] = u end
  end
  -- every mob that hit you in a fight you died in the last day, for a day and zone.death_levels levels (the killer
  -- MSDP names is the mob you fought; live the Will-o-the-Wisp, which joined, did most of it)
  local dlv = EK.zones and EK.zones.death_levels and EK.zones.death_levels() or 6
  for _, r in ipairs(EK.db.query("SELECT DISTINCT lower(d.actor) AS who, f.start AS ts, f.level AS level FROM fights f " ..
      "JOIN fight_damage d ON d.fight = f.id WHERE f.outcome = 'death' AND lower(d.target) = 'you' AND f.start > " ..
      string.format("%.0f", now() - 86400)) or {}) do
    local who = U.trim(r.who or "")
    if who ~= "" and who ~= "someone" and who ~= "you" then
      local u = (tonumber(r.ts) or 0) + 86400
      if u > (H.danger[who] or 0) then H.danger[who] = u end
      local l = tonumber(r.level)
      if l and l + dlv > (H.danger_lv[who] or 0) then H.danger_lv[who] = l + dlv end
    end
  end
end

H.load_danger = load_danger

-- : marks made under the old 6 levels after a death and 3 after escapes are shortened once to the new
-- zone.death_levels / zone.escape_levels
local function migrate_risk()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:risk0142'") then return end
  local Z = EK.zones
  local dl, el = Z.death_levels(), Z.escape_levels()
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'zonebad:%'") or {}) do
    local lv, why = tostring(r.v):match("^(%d+)|(.*)$")
    lv = tonumber(lv)
    if lv and why then
      local cut = why:find("died", 1, true) and (6 - dl) or (why:find("escape", 1, true) or why:find("blind", 1, true)) and (3 - el) or 0
      if cut > 0 then EK.db.upsert("meta", { k = r.k, v = tostring(lv - cut) .. "|" .. why }, { "k" }, "v = excluded.v") end
    end
  end
  local now_lv = cur().level or Z.level_at(now()) or 0
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'dangerlv:%'") or {}) do
    local v = tonumber(r.v)
    if v then
      local cut = (v - now_lv >= 4) and (6 - dl) or (3 - el)
      EK.db.upsert("meta", { k = r.k, v = tostring(v - cut) }, { "k" }, "v = excluded.v")
    end
  end
  EK.db.upsert("meta", { k = "migr:risk0142", v = "1" }, { "k" }, "v = excluded.v")
  EK.events.record("migration", "risk0142", "zone and mob marks shortened to the new levels")
end
H.migrate_risk = migrate_risk

-- a recall room kept in a hunting zone is wrong (see above): forgotten once
local function fix_recallroom()
  local k = "recallroom:" .. (EK.state.char or "?")
  local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q(k))
  local v = r and tonumber(r.v)
  if not v or not roomExists(v) then return end
  local ok, an = pcall(function() return getRoomAreaName(getRoomArea(v)) end)
  -- only a zone for levels 30 and up: the real recall room (Temple of Beginnings, Hillock Hills) lies in a hunting
  -- zone for low levels, and was forgotten at each reload of 0.9.146-0.9.153
  local z = ok and an and EK.zones and EK.zones.by and EK.zones.by[U.lower(an)]
  if z and (tonumber(z.lo) or 0) >= 30 then
    EK.db.exec("DELETE FROM meta WHERE k = " .. EK.db.q(k))
    EK.events.record("recallroom_forgotten", tostring(v), an)
  end
end
H.fix_recallroom = fix_recallroom

-- room lines stored under the wrong name by an ambiguous keyword (see learn_name): once, live
local function fix_mob_lines()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:moblines0154'") then return end
  EK.db.upsert("meta", { k = "migr:moblines0154", v = "1" }, { "k" }, "v = excluded.v")
  EK.db.exec("DELETE FROM mob_lines WHERE body LIKE 'A broad shouldered human slave has his head clamped%' AND name = 'a lizard slave driver'")
  H.lines["A broad shouldered human slave has his head clamped in the vice, receiving his tattoo."] = nil
end
H.fix_mob_lines = fix_mob_lines


-- Help 819 covers aggressive attacks. Pet orders and ordinary redirected
-- hits are not proof of a skill activation. Keep observations separate.
local function is_pet(name)
  for _, pet in pairs(EK.pets.names or {}) do
    if U.lower(pet) == U.lower(name or "") then return true end
  end
  return false
end

function H.first_hit(actor, ability, target)
  local f = EK.combat.fight
  if not f or not f.watch_first_hit then return end
  f.watch_first_hit = nil
  if actor == "you" or is_pet(actor) then return end
  if target == "you" or is_pet(target) then
    EK.events.record("tank_first", target == "you" and "player" or "pet", actor)
  end
end



function H.tank_status(value)
  if value == "NO" and (EK.necro.pct.suicidal or 0) >= 50 and H.tank_status_last ~= value then
    EK.warn("Suicidal is passive and requires Tank. Tank is off. Use 'toggle tank' to enable it.")
  end
  H.tank_status_last = value
end

function H.init()
  if EK.state.session and H.tank_session ~= EK.state.session then
    local last = EK.db.one("SELECT line FROM events WHERE kind='tank_status' AND session=" ..
      EK.db.q(EK.state.session) .. " ORDER BY id DESC LIMIT 1")
    H.tank_status_last = last and last.line and last.line:match("^Tank%s+(%u+)")
    H.tank_session = EK.state.session
  end
  EK.listen("login", function() H.tank_status_last = nil end)
  EK.listen("damage", H.first_hit)
  EK.trigger("hunt_buff_applied", [[^(An unholy symbol binds its magic with your body|Your surroundings glow green|You are surrounded by a shrieking aura|You are surrounded by a death aura)]],
    function() H.on_applied(azmud.line and azmud.line.text) end)
  EK.trigger("hunt_bufflist_empty", [[^You don't have any skills or spells in your list\.]], H.erion_bufflist_empty)
  EK.trigger("hunt_tank_status", [[^Tank\s+(YES|NO)\s+Your pet will tank]], H.tank_status)
  pcall(migrate_risk)
  pcall(fix_recallroom)
  pcall(fix_mob_lines)
  load_danger()
  pcall(H.fix_none_exits)
  H.stub_refused = {}
  for _, r in ipairs(EK.db.query("SELECT detail, count(*) AS n FROM events WHERE kind = 'move_refused' AND ts > " ..
    string.format("%.0f", U.now() - 86400) .. " GROUP BY detail") or {}) do
    local v, d = tostring(r.detail):match("^(%d+):(%a+)$")
    local long = { north = "n", south = "s", east = "e", west = "w", up = "u", down = "d", northeast = "ne",
      northwest = "nw", southeast = "se", southwest = "sw" }
    if v then
      local k = v .. ":" .. (long[d] or d)
      H.stub_refused[k] = (H.stub_refused[k] or 0) + (tonumber(r.n) or 0)
    end
  end
  H.untargetable = {}
  H.safe_cache = {}
  -- a mob that killed you: px leaves it alone for a day and some levels
  EK.listen("fight_end", function(f)
    if f.outcome == "death" and (f.first_target or f.cur_target) then
      local dlv = EK.zones and EK.zones.death_levels and EK.zones.death_levels() or 6
      H.mark_danger(f.first_target or f.cur_target, 86400, dlv)
      for who in pairs(f.attackers or {}) do
        if U.lower(who) ~= U.lower(f.first_target or f.cur_target) then H.mark_danger(who, 86400, dlv) end
      end
    end
  end)
  pcall(function() math.randomseed(math.floor((U.now() % 1) * 1e6) + os.time()) end)
  EK.db.exec([[CREATE TABLE IF NOT EXISTS mob_lines (body TEXT PRIMARY KEY, name TEXT, kw TEXT, level INTEGER,
    avoid INTEGER DEFAULT 0, last REAL)]])
  H.load_lines()
  H.load_kw_bad()
  pcall(H.load_norecall)
  pcall(H.load_empty)
  H.tried = H.tried or {}
  H.visited, H.bad, H.skip, H.stub_tried = H.visited or {}, H.bad or {}, H.skip or {}, H.stub_tried or {}
  EK.listen("blind", function(active) if not active then H.blind_cache = nil end end)
  EK.listen("roomtext", H.on_roomtext)
  EK.listen("fight_end", H.on_fight_end)
  EK.capture.register("aff", H.on_aff, { "^aff$", "^aff compact$", "^affects?$" })
  EK.listen("input", H.note_cast)
  EK.listen("input", function(cmd, typed) if not typed then H.last_kit_send = now() end end)
  EK.listen("area_repop", H.on_area_repop)
  EK.trigger("cursed_self", [[^You feel unclean\.$]], function() H.cursed_ts = now() end)
  EK.trigger("hunted_self", [[^(.+) fixes (?:his|her|its) gaze on you!$]], function(who)
    H.hunted_ts, H.hunted_by = now(), U.lower(U.trim(who or "a mob"))
  end)
  EK.trigger("wearoff", [[^(You are no longer .+|.+ wears off\.?|.+ fades from your body\.?)$]], function(line) H.on_wearoff(line) end)
  EK.trigger("rebuff_lost", [[^You lost your concentration while trying to cast '(.+)'\.]], function(spell)
    spell = U.lower(spell or "")
    if H.just_applied(spell) or (H.train_ts and now() - H.train_ts < 8) then return end
    if in_list(spell) and EK.necro.SPELLS[spell] then H.worn[spell] = now(); H.retry_at[spell] = now() + 3; H.cast_at[spell] = nil end
  end)
  EK.trigger("prayed", [[^You can pray again in (\d+) hours?, (\d+) minutes?]], function(h, m) H.on_prayer(h, m) end)
  EK.trigger("blindrun", [[^(But you can't see anything!|You can't see a thing!)]], function() H.blind_ts = now() end)
  -- "The orange mushroom has arrived." (live): the room's mob list is no longer whole (area spells look again)
  EK.trigger("arrived", [[^(.+) has arrived\.$]], function()
    local here = EK.state.room()
    if here then H.arrived[here] = now() end
  end)
  -- the limit break meter (help 520): what Erion says is logged
  EK.trigger("limitbreak", [[(?i)\blimit break\b|\blimit meter\b|your meter is full]], function()
    local line = azmud.line and azmud.line.text or ""
    if not line:find("^%[") then EK.events.record("limit_break", nil, line:sub(1, 200)) end
  end)
  if not EK.db.one("SELECT v FROM meta WHERE k = 'prayer_ts'") then
    local r = EK.db.one("SELECT ts FROM lines WHERE text = 'You send a prayer up to the gods.' ORDER BY ts DESC LIMIT 1")
    if r and r.ts then EK.db.upsert("meta", { k = "prayer_ts", v = tostring(r.ts) }, { "k" }, "v = excluded.v") end
  end
end
return H
