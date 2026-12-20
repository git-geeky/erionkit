-- zones: Erion's areas with their level ranges and player deaths, and the zones that suit your level ('ek zones').
--
-- The list is Erion's 'areas' (typing 'areas' updates it). A zone is a candidate for your level when its range reaches
-- it (lo <= level + 2, hi >= level - 4), the kit's map has at least hunt.zone_min_rooms rooms of it, and its player
-- deaths per room are under hunt.zone_max_danger. Of those, the best fit for your level and the fewest deaths per
-- room comes first. A zone where you escaped twice (flee, recall) or had three fights that left you under
-- hunt.safe_hp in 30 minutes, or died, is left out for some levels (zone.death_levels, zone.escape_levels).
local Z = EK.keep("zones")
local U = EK.util

local function S(k) return EK.settings.get(k) end
local function now() return U.now() end

-- { lo, hi, name, player deaths } from Erion's 'areas'
Z.LIST = {
  { 1, 2, "Nokova Island", 24 },
  { 1, 3, "Hillock Hills", 264 },
  { 1, 3, "Oratory of Lucius", 52 },
  { 1, 3, "HoneyBee Village", 29 },
  { 1, 10, "Tombstone Park", 291 },
  { 1, 10, "Forest of Ancient Guardians", 324 },
  { 1, 151, "Monster Colosseum", 0 },
  { 3, 5, "Embergreen", 60 },
  { 3, 5, "Anglers Cove", 64 },
  { 4, 6, "Roads to Allwhere Highway", 24 },
  { 4, 7, "Hlua Orphanage", 116 },
  { 4, 8, "Undersea Shipwrecks", 22 },
  { 4, 10, "Primrose Plains Highway", 21 },
  { 5, 10, "The Nomad Moors", 241 },
  { 5, 10, "Underworld Den", 536 },
  { 5, 10, "Divinity Pond", 7 },
  { 5, 10, "Truel Village", 328 },
  { 5, 15, "Distant Destinies Highway", 19 },
  { 7, 10, "Crystal Creek", 68 },
  { 10, 13, "The Rose Forest", 305 },
  { 10, 15, "Crafters Forge", 74 },
  { 10, 15, "Grand Hearth Academy", 18 },
  { 10, 20, "Half-Moon Meadow", 274 },
  { 10, 20, "Feyine", 487 },
  { 10, 20, "Infested Mire", 450 },
  { 10, 20, "Nadven Beach", 540 },
  { 10, 20, "Crisscrossing Paths Highway", 35 },
  { 13, 15, "Holy Grove", 153 },
  { 14, 17, "Ironwood", 715 },
  { 14, 18, "Crow's Bay", 1207 },
  { 15, 20, "Palgrove Gallery", 2 },
  { 20, 21, "Nadven Shallows", 64 },
  { 20, 24, "Wayside Farm", 509 },
  { 20, 25, "Snow Spire", 436 },
  { 20, 25, "The Bandit Camp", 485 },
  { 20, 28, "Kyeldor Zoo", 208 },
  { 20, 30, "Draconian Tower", 650 },
  { 20, 30, "Everlasting Silence", 245 },
  { 20, 45, "Tree of Pixies", 1113 },
  { 20, 45, "Rocky Roadways Highway", 17 },
  { 21, 25, "Primatia", 9 },
  { 25, 30, "Tails Town", 669 },
  { 25, 30, "Nexus of Nature", 498 },
  { 25, 30, "Twilight Travels Highway", 44 },
  { 25, 35, "Haven Lake", 495 },
  { 25, 35, "Arachnos", 217 },
  { 30, 30, "The Horizon Chaser", 0 },
  { 30, 35, "Mahn-Tor", 736 },
  { 30, 40, "Carnival of Wonders", 66 },
  { 30, 40, "Monster Park", 785 },
  { 35, 40, "Tiegre Town", 1091 },
  { 35, 40, "Centaur-Shaman Wars", 140 },
  { 35, 40, "Mount Fulcrum", 111 },
  { 35, 45, "Ivory Temple", 416 },
  { 40, 45, "Alfrea", 3 },
  { 40, 45, "Lurid", 219 },
  { 40, 45, "Qualidesh", 171 },
  { 40, 45, "Woodland Church", 106 },
  { 40, 50, "Oolrith Mountains", 82 },
  { 40, 50, "Trails and Tales Highway", 21 },
  { 40, 50, "Wildlife Reserve", 299 },
  { 45, 50, "Town of Bandell", 150 },
  { 45, 50, "Abandoned Mines", 489 },
  { 45, 55, "Old Reactor", 383 },
  { 45, 55, "RiverRine", 53 },
  { 45, 55, "Dusk to Dawn", 211 },
  { 45, 55, "Hilltop Trail Highway", 17 },
  { 50, 60, "Darnok's Citadel", 508 },
  { 50, 60, "Arkham", 1035 },
  { 50, 60, "Glen Dhoo Forest", 805 },
  { 50, 60, "The Roadhouse Inn", 89 },
  { 50, 65, "Lierknay Forest", 316 },
  { 50, 70, "Grim Deeps", 210 },
  { 54, 56, "Orc Encampment", 1175 },
  { 55, 55, "Temple Veritas", 23 },
  { 55, 65, "Tree of Pixies II", 694 },
  { 60, 70, "Cursed Manor", 124 },
  { 60, 70, "Rambling Roads Highway", 11 },
  { 60, 70, "Cradlenook", 48 },
  { 65, 75, "Jungle of Xyzzyxx", 1536 },
  { 65, 75, "High Tower of Sorcery", 177 },
  { 65, 75, "Timeless Trails Highway", 3 },
  { 70, 75, "Cargan Ruins", 895 },
  { 70, 80, "Mages Academy", 395 },
  { 70, 80, "Avenue of the Ancients Highway", 6 },
  { 70, 80, "Elvander", 414 },
  { 70, 85, "Blackwater Canyon", 236 },
  { 70, 115, "Fanatics' Tower", 281 },
  { 75, 80, "Drowshade", 587 },
  { 75, 80, "Luminesea", 196 },
  { 80, 90, "Enchanted Falls", 780 },
  { 80, 90, "UnderDark North", 408 },
  { 80, 90, "Stone Forge", 556 },
  { 85, 90, "Necroton Village and Cemetery", 525 },
  { 90, 95, "Gauntlet of Death", 517 },
  { 90, 100, "Paths to Undecided Fates Highway", 12 },
  { 90, 100, "UnderDark South", 142 },
  { 90, 100, "Hobin's Haven", 153 },
  { 90, 100, "Besmirched Grounds", 116 },
  { 95, 100, "Realms of Delusion", 256 },
  { 95, 100, "Istyra Ocean", 89 },
  { 100, 110, "Accursed Ruins", 569 },
  { 100, 115, "Kriega", 1429 },
  { 100, 120, "Forgotten Fortress", 652 },
  { 100, 120, "Emerald Forest", 616 },
  { 110, 115, "Illyrian Forest", 709 },
  { 110, 115, "City of Illyria", 299 },
  { 110, 115, "Fortune's Demise Highway", 24 },
  { 110, 115, "The Illyrian Tavern & Inn", 294 },
  { 115, 120, "Haluwah Island", 501 },
  { 120, 130, "Drakyri Isle", 476 },
  { 120, 135, "Valley of the Titans", 277 },
  { 120, 140, "Tolchalla", 571 },
  { 125, 130, "Emerald Way Highway", 2 },
  { 130, 135, "Wayfarers Ridge Highway", 5 },
  { 130, 135, "Field of Dreams Highway", 6 },
  { 130, 140, "Land of the Lost Elves", 491 },
  { 130, 140, "Realms of Enchantment", 338 },
  { 130, 140, "Isle of the Dead", 99 },
  { 130, 151, "Lankford Ruins", 650 },
  { 135, 136, "Toy Factory", 517 },
  { 135, 138, "SW Witch's Wood", 332 },
  { 139, 143, "SE Witch's Wood", 293 },
  { 144, 148, "NW Witch's Wood", 373 },
  { 145, 150, "Stormy Straits Highway", 4 },
  { 145, 150, "Kingshelm", 274 },
  { 145, 150, "Divided Souls", 366 },
  { 145, 151, "Nhe'Syri Village", 456 },
  { 148, 151, "NE Witch's Wood", 2823 },
  { 150, 150, "The Hollow", 465 },
  { 150, 150, "Heaven's Command", 417 },
  { 150, 150, "Castle of Darkness", 200 },
  { 150, 150, "Hell", 425 },
  { 150, 156, "The Gate", 193 },
  { 151, 151, "Chasm of Mayhem Highway", 1 },
  { 151, 151, "Paths to Ancient Legends Highway", 0 },
  { 151, 152, "The Highlands", 1988 },
  { 151, 153, "City of Tanaria", 1159 },
  { 151, 154, "Llothland", 401 },
  { 151, 155, "Hadiran Monastery", 158 },
  { 151, 155, "Winter Veil", 443 },
  { 151, 155, "Witch's Mountain", 6013 },
  { 151, 155, "Bibliotheca Magicus", 1 },
  { 152, 152, "Demon Eruption", 98 },
  { 152, 152, "Nyxian Tunnels", 338 },
  { 152, 152, "Kextra's Legendary Land of Myth", 122 },
  { 152, 154, "Artemisia Temple", 97 },
  { 152, 154, "Jungle of Artemisia", 224 },
  { 152, 156, "Umbral Sanctum", 166 },
  { 153, 154, "The Horn Reborn", 8 },
  { 153, 154, "Wyvern's Aerie", 210 },
  { 153, 155, "Starlight Falls", 222 },
  { 154, 157, "Demonweb Dominion", 36 },
  { 155, 155, "Singing Dale", 14 }
}

-- never a hunting zone, whatever the numbers say
Z.NEVER = { ["monster colosseum"] = true, ["the horizon chaser"] = true, ["divinity pond"] = true,
            ["grand hearth academy"] = true, ["crafters forge"] = true, ["palgrove gallery"] = true }

Z.stat = Z.stat or {}       -- zone name (lower) -> { since, kills = {ts}, hurt = {ts}, danger = {ts} } while hunted

function Z.load()
  Z.by = {}
  for _, r in ipairs(Z.LIST) do Z.by[U.lower(r[3])] = { lo = r[1], hi = r[2], name = r[3], deaths = r[4] } end
  for _, r in ipairs(EK.db.query("SELECT name, lo, hi, deaths FROM zones") or {}) do
    Z.by[U.lower(r.name)] = { lo = tonumber(r.lo), hi = tonumber(r.hi), name = r.name, deaths = tonumber(r.deaths) or 0 }
  end
  Z.ids, Z.rooms = nil, {}
end

-- the map's area id of a zone (exact name, then case-insensitive)
function Z.area_id(name)
  if not Z.ids then
    Z.ids = {}
    local ok, t = pcall(getAreaTable)
    for n, id in pairs(ok and t or {}) do Z.ids[U.lower(n)] = id end
  end
  return Z.ids[U.lower(name or "")]
end

function Z.room_count(name)
  local key = U.lower(name)
  if Z.rooms[key] == nil then
    local id, n = Z.area_id(name), 0
    if id then
      local ok, list = pcall(getAreaRooms, id)
      for _ in pairs(ok and list or {}) do n = n + 1 end
    end
    Z.rooms[key] = n
  end
  return Z.rooms[key]
end

function Z.danger(z) return (z.deaths or 0) / math.max(20, Z.room_count(z.name)) end

-- A zone left out until a level, and why (meta zonebad:<name> = "<level>|<why>"). A mark whose level you have reached
-- is over and is taken away.
function Z.sweep_bad(level)
  level = tonumber(level)
  if not level or level < 1 then return 0 end
  local n = 0
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'zonebad:%'") or {}) do
    local lv = tonumber(tostring(r.v):match("^(%d+)|"))
    if lv and lv <= level then
      EK.db.exec("DELETE FROM meta WHERE k = " .. EK.db.q(r.k))
      EK.events.record("zone_unbad", tostring(r.k):sub(9), string.format("level %d reached (left out until %d)", level, lv))
      n = n + 1
    end
  end
  Z.swept_level = level
  return n
end

function Z.bad(name, at_level)
  local now_level = tonumber(EK.state and EK.state.cur and EK.state.cur.level)
  if now_level and now_level ~= Z.swept_level then pcall(Z.sweep_bad, now_level) end
  local level = tonumber(at_level) or now_level
  local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("zonebad:" .. U.lower(name)))
  if not r then return nil end
  local lv, why = tostring(r.v):match("^(%d+)|(.*)$")
  lv = tonumber(lv)
  if lv and level and lv <= level then return nil end
  return lv, why
end

-- your level at a time (the last fight before it), for avoidance counted in levels
function Z.level_at(ts)
  if not ts then return nil end
  local char = EK.state and EK.state.char
  local r = EK.db.one(string.format("SELECT level FROM fights WHERE level IS NOT NULL AND start <= %.3f%s ORDER BY start DESC LIMIT 1",
    tonumber(ts) or 0, char and (" AND char = " .. EK.db.q(char)) or ""))
  if r and tonumber(r.level) then return tonumber(r.level) end
  -- no fight before it: within the last hour, your level when first asked (kept, so a later level does not move it)
  Z.level_memo = Z.level_memo or {}
  local key = string.format("%.3f", tonumber(ts) or 0)
  if Z.level_memo[key] then return Z.level_memo[key] end
  if now() - (tonumber(ts) or 0) < 3600 then
    Z.level_memo[key] = tonumber(EK.state.cur and EK.state.cur.level)
    return Z.level_memo[key]
  end
  return nil
end

-- levels a zone is left out for after a death there (zone.death_levels) or escapes (zone.escape_levels)
function Z.death_levels() return tonumber(S("zone.death_levels")) or 6 end
function Z.escape_levels() return tonumber(S("zone.escape_levels")) or 3 end

function Z.mark_bad(name, until_level, why)
  if not name then return end
  EK.db.upsert("meta", { k = "zonebad:" .. U.lower(name), v = tostring(until_level) .. "|" .. tostring(why) }, { "k" },
    "v = excluded.v")
  EK.events.record("zone_bad", name, string.format("left out until level %d: %s", until_level, tostring(why)))
end

-- Match the XP of each fight to the interval until the next fight.
-- A quest visit in another area or a reconnect breaks the sequence.
-- Isolated fights have no measured recovery time and contribute neither
-- XP nor seconds. The whole-run rate still includes all downtime.
function Z.rates(lo, hi, since)
  local char = EK.state.char
  local key = string.format("%s:%d:%d:%.0f", char or "", lo, hi, since or 0)
  if Z.rcache and Z.rcache.key == key and now() - Z.rcache.ts < 60 then return Z.rcache.out end
  local filter = char and (" AND char = " .. EK.db.q(char)) or ""
  local ok, rows = pcall(EK.db.query, string.format("SELECT session, area, start, xp FROM fights WHERE start > %.0f " ..
    "AND level BETWEEN %d AND %d%s ORDER BY start, id", since or (now() - 43200), lo, hi, filter))
  local acc, last, out = {}, nil, {}
  for _, r in ipairs(ok and rows or {}) do
    local a, st = U.lower(r.area or ""), tonumber(r.start)
    if a ~= "" and st and last and last.ts and last.area == a and r.session and r.session == last.session then
      local dt = st - last.ts
      if dt > 0 and dt < 300 then
        local e = acc[a] or { xp = 0, secs = 0 }
        e.xp, e.secs = e.xp + last.xp, e.secs + dt
        acc[a] = e
      end
    end
    last = { area = a, ts = st, session = r.session, xp = tonumber(r.xp) or 0 }
  end
  for a, e in pairs(acc) do
    if e.secs >= 600 then out[a] = { xph = e.xp / e.secs * 3600, mins = e.secs / 60 } end
  end
  Z.rcache = { key = key, ts = now(), out = out }
  return out
end

-- the best experience an hour of the last 5 levels (15 minutes or more in a zone), or nil
function Z.ref(level)
  local best
  for _, r in pairs(Z.rates(level - 5, level)) do
    if r.mins >= 15 and (not best or r.xph > best) then best = r.xph end
  end
  return best
end

-- The same over the last 10 levels: what zones are measured against. Live, experience a kill hardly changes from 9
-- levels under a mob to 5 over it (median 1950-2260 a kill with the +750 scarce kill bonus), so what a zone gives an
-- hour is how fast its mobs die and how little you rest: Oolrith Mountains (40-50) gave 547k an hour at levels 45-50,
-- while the chain at 50-56 got Dusk to Dawn 387k, RiverRine 302k, Darnok's Citadel 249k, Lierknay Forest 185k (and
-- two deaths) and The Roadhouse Inn 106k.
function Z.ref10(level)
  local best
  for _, r in pairs(Z.rates(level - 10, level)) do
    if r.mins >= 15 and (not best or r.xph > best) then best = r.xph end
  end
  return best
end

-- a zone measured over the last 10 levels ({ xph, mins }), or nil
function Z.measured(z, level)
  local r = Z.rates(level - 10, level)[U.lower(z.name)]
  if r and r.mins >= 15 then return r end
  return nil
end

-- a zone under the usual reach that cull may hunt anyway: up to hunt.zone_below levels under you, measured over the
-- last 10 levels at 80% or more of the best zone of those levels
function Z.proven(z, level)
  local r, ref = Z.measured(z, level), Z.ref10(level)
  if not r or not ref or r.xph < 0.8 * ref then return nil end
  if z.hi < level - (tonumber(S("hunt.zone_below")) or 10) then return nil end
  return r
end

-- A road can look unusually safe simply because there is nothing to fight.
-- Timeless Trails: 34 rooms in a full sweep, zero level-tagged mobs. Count
-- distinct rooms, not laps, and keep unmapped or lightly sampled zones neutral.
function Z.empty_road(key)
  if (tonumber(S("hunt.skip_empty")) or 5) <= 0 then return false end
  local t = now()
  if not Z.road_cache or t - Z.road_cache.ts >= 30 then
    local cache = { ts = t, empty = {} }
    local rows = EK.db.query(string.format([[SELECT lower(r.area) AS area
      FROM rooms_seen r JOIN room_mobs m ON r.vnum=m.vnum
      WHERE lower(r.area) LIKE '%%highway' GROUP BY lower(r.area)
      HAVING count(m.mob_seen)=0 AND sum(CASE WHEN m.last>%.3f THEN 1 ELSE 0 END)>=15]], t - 3600))
    for _, r in ipairs(rows or {}) do cache.empty[r.area] = true end
    Z.road_cache = cache
  end
  return Z.road_cache.empty[key] or false
end

-- A zone left for having nobody to fight twice in the last 3 hours, with no kill there in 3 hours, is scored like an
-- empty road (live: Avenue of the Ancients Highway was the best fit by level, four trips there found it empty each
-- time and no fight there in 3 hours; Cursed Manor next door gave 94k).
function Z.came_up_empty(key)
  local t = now()
  if not Z.empty_cache or t - Z.empty_cache.ts >= 30 then
    local cache = { ts = t, zones = {} }
    -- three hours, the same as the kills (live: visits an hour apart, so one empty visit an hour never added up to
    -- two and the Avenue of the Ancients Highway was the first stop again)
    -- a wait cut short there for want of anything to fight counts too (live: Luminesea -> Avenue of the Ancients
    -- Highway -> Luminesea, both empty, no fight in 7 minutes)
    local rows = EK.db.query(string.format([[SELECT detail FROM events WHERE kind IN ('zone_empty_switch','wait_cut')
      AND detail LIKE '%% -> %%' AND ts>%.3f]], t - 3 * 3600))
    local n = {}
    for _, r in ipairs(rows or {}) do
      local from = U.lower(tostring(r.detail or "")):match("^(.-)%s+%->")
      if from then n[from] = (n[from] or 0) + 1 end
    end
    for area, c in pairs(n) do
      if c >= 2 then
        local k = EK.db.one(string.format("SELECT count(*) AS n FROM fights WHERE lower(area) = %s AND start > %.3f AND kills > 0",
          EK.db.q(area), t - 3 * 3600))
        if not k or (tonumber(k.n) or 0) == 0 then cache.zones[area] = true end
      end
    end
    Z.empty_cache = cache
  end
  return Z.empty_cache.zones[key] or false
end

-- Global quest travel can bypass Z.enter and therefore the current
-- zone's danger list. Apply the same two-escape limit before a new trip.
function Z.recent_escapes(key)
  local t = now()
  if not EK.state or not EK.state.session then return false end
  local cache = Z.escape_cache
  if not cache or cache.session ~= EK.state.session or t - cache.ts >= 30 then
    local rows = EK.db.query(string.format([[SELECT lower(detail) AS area FROM events
      WHERE kind='area_danger' AND ts>%.3f AND detail IS NOT NULL
      GROUP BY lower(detail) HAVING count(*)>=2]], t - 1800))
    cache = { ts = t, session = EK.state.session, zones = {} }
    local lv = tonumber(EK.state.cur and EK.state.cur.level)
    for _, r in ipairs(rows or {}) do
      cache.zones[r.area] = true
      -- and left out for levels, not just these 30 minutes
      local blv = Z.bad(r.area, lv)
      if lv and (not blv or blv < lv + Z.escape_levels()) then
        local z = Z.by and Z.by[r.area]
        Z.mark_bad(z and z.name or r.area, lv + Z.escape_levels(), "two escapes in 30 minutes")
      end
    end
    Z.escape_cache = cache
  end
  return cache.zones[key] or false
end

-- the zone's score for a level, or nil and why it is no candidate
Z.readded_hard = Z.readded_hard or {}  -- zone key -> true when that readd was a hard one (nothing else playable)
Z.readded = Z.readded or {}      -- zone key -> when Z.best last chose it back (it is scored that way for an hour)
function Z.is_readded(name)
  local t = name and Z.readded[U.lower(name)]
  return t ~= nil and now() - t < 3600
end

function Z.score(z, level, current, loose, readd)
  local key = U.lower(z.name)
  if not readd and Z.is_readded(key) then readd = Z.readded_hard[key] and "hard" or true end
  if Z.NEVER[key] then return nil, "not a hunting zone" end
  for n in tostring(S("hunt.zone_skip") or ""):gmatch("[^,]+") do
    if U.lower(U.trim(n)) == key then return nil, "in hunt.zone_skip" end
  end
  -- loose (no zone fits otherwise): 1 = zones left out only for poor kills or xp count again, 2 = also a wider level
  -- reach, 3 = also up to half again as many deaths a room. Cull never has to stop for want of a zone.
  loose = loose or 0
  local up, down = loose >= 2 and 5 or 2, loose >= 2 and 7 or 4
  if z.lo > level + up or (z.hi < level - down and not Z.proven(z, level)) then return nil, "levels " .. z.lo .. "-" .. z.hi end
  local rooms = Z.room_count(z.name)
  if rooms < (tonumber(S("hunt.zone_min_rooms")) or 25) then return nil, rooms .. " mapped rooms" end
  local d = Z.danger(z)
  if d > (tonumber(S("hunt.zone_max_danger")) or 10) * (loose >= 3 and 1.5 or 1) then
    return nil, string.format("%.1f deaths a room", d)
  end
  local blv, why = Z.bad(z.name, level)
  local poor = why and (tostring(why):find("kills in 20 minutes", 1, true) or tostring(why):find("xp an hour", 1, true))
  -- left out for escapes (not a death) but the best of your recent zones: back once the escapes are 30 minutes old,
  -- scored 1 lower; the mobs that did it stay left alone for zone.escape_levels levels (hunt.lua H.mark_danger).
  -- Live: Blackwater Canyon (266k xp an hour at 80-81) was left until 84 after the Will-o-the-Wisp and a placid
  -- sheep; Fanatics' Tower blinded her twice and Stone Forge forced two more escapes, 17k xp an hour.
  local escaped_proven = false
  if blv and level < blv and why and tostring(why):find("escapes", 1, true) and not Z.recent_escapes(key) then
    local r0, ref0 = Z.measured(z, level), Z.ref10(level)
    escaped_proven = r0 ~= nil and ref0 ~= nil and r0.xph >= 0.8 * ref0
  end
  -- readd (Z.best, no good choice otherwise): a zone left out comes back unless its escapes are under 30 minutes old
  -- or a death there under an hour; scored 2 lower (3 after a death)
  local readd_pen
  -- hard (Z.best: every other choice scores below 0, an empty zone or one past your level): escapes under 30 minutes
  -- old do not keep it out (live at 84: UnderDark North, Drowshade and Blackwater Canyon all out for two escapes
  -- each, cull went back and forth between empty Luminesea and a highway for 3+ minutes with no fight; Blackwater had
  -- given ~19k xp in the 4 minutes before). The mobs that did it are still left alone.
  local hard = readd == "hard"
  if hard and not (blv and level < blv) and Z.recent_escapes(key) then readd_pen = 3 end
  if readd and blv and level < blv and not escaped_proven then
    if Z.recent_escapes(key) and not hard then return nil, "two escapes in 30 minutes" end
    local dead = tostring(why):find("died", 1, true) ~= nil
    if dead then
      local r = EK.db.one(string.format("SELECT max(ts) AS ts FROM deaths WHERE lower(area) = %s", EK.db.q(key)))
      local dw = (tonumber(S("zone.death_wait")) or 15) * 60
      if r and tonumber(r.ts) and now() - tonumber(r.ts) < dw then return nil, "a death there in the last " .. math.floor(dw / 60) .. " minutes" end
    end
    -- (no longer only zones that proved themselves: live at 82 the choices left scored -5.4 and -6.2, both empty, and
    -- Blackwater Canyon, measured below 80% of a zone of easier levels, stayed out)
    readd_pen = (dead and 3 or 2) + (hard and Z.recent_escapes(key) and 1 or 0)
  end
  if blv and level < blv and not (loose >= 1 and poor) and not escaped_proven and not readd_pen then return nil, "left out until level " .. blv .. " (" .. tostring(why) .. ")" end
  if Z.recent_escapes(key) and not hard then return nil, "two escapes in 30 minutes" end
  local unr = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("zoneunreach:" .. key))
  if unr and now() - (tonumber(unr.v) or 0) < 6 * 3600 then return nil, "runto did not get there" end
  -- A zone cull measured in the last 10 levels is scored by what it gave an hour against the best of them (its level
  -- fit hardly matters, see Z.ref10); one it has not is assumed to give half the best, less for a poor level fit
  -- (mobs around your level are the ones measured; a range reaching above you lasts longer).
  local target = level + 1
  local miss = target < z.lo and (z.lo - target) or target > z.hi and (target - z.hi) or 0
  local r, ref = Z.measured(z, level), Z.ref10(level)
  local s
  if r and ref and ref > 0 then
    s = 10 + 6 * math.max(-1, math.min(0.5, r.xph / ref - 1)) + 0.1 * math.min(z.hi - level, 6)
  elseif ref and ref > 0 then
    s = 7 - 1.5 * miss + 0.3 * math.min(z.hi - level, 6)
  else
    s = 10 - 1.5 * miss + 0.3 * math.min(z.hi - level, 6)
  end
  s = s - 0.6 * d - (blv and level < blv and (readd_pen or (escaped_proven and 1) or 3) or readd_pen or 0)
  -- The top of a broad zone is a liability when even its floor exceeds
  -- our level. Give measured XP priority over this estimate.
  if not r and z.lo > level and z.hi >= level + 10 then s = s - 3 end
  -- a zone reaching far above you: 0.2 a level past your level + 10, at most 4 (live at 82: Fanatics' Tower, 70-115,
  -- came back first over Blackwater Canyon; it had blinded her twice and a great mage took her to 26% that morning)
  s = s - math.min(4, 0.2 * math.max(0, z.hi - (level + 10)))
  if key:match("highway$") then
    s = s - 2
    if not r and Z.empty_road(key) then s = s - 6 end  -- still available as a last resort
  end
  -- measured zones too (live at 79: High Tower of Sorcery, measured at 69-75, scored 10.0 and drew her out of
  -- Blackwater Canyon's 40k xp in 10 minutes, though it had come up empty six times since its last kill at 75)
  if Z.came_up_empty(key) and not (key:match("highway$") and Z.empty_road(key)) then s = s - 6 end
  -- escapes and deaths per fight there in the last 6 hours: from 30% on, 6 points times the share (live at 88, last 3
  -- hours: UnderDark South 8 of 16 fights fled or died, Gauntlet of Death 4 of 8, Necroton 3 of 5, for 16k, 4k and 0
  -- xp; Blackwater Canyon 12 of 53 for 98k. With Blackwater and UnderDark North out for two escapes, cull went to
  -- Gauntlet of Death and UnderDark South, scored on level fit alone)
  local fr = Z.flee_rate(key)
  if fr and fr >= 0.3 then s = s - 6 * fr end
  if current and U.lower(current) == key then s = s + 1 end
  return s
end

-- (fled + deaths) / fights in a zone over the last 6 hours, from 5 fights; cached a minute
function Z.flee_rate(key)
  local t = now()
  local c = Z.flee_cache
  if not c or t - c.ts >= 60 then
    c = { ts = t, by = {} }
    for _, r in ipairs(EK.db.query(string.format("SELECT lower(area) AS a, count(*) AS n, sum(CASE WHEN outcome IN ('fled', 'death') " ..
        "THEN 1 ELSE 0 END) AS bad FROM fights WHERE start > %.0f AND area IS NOT NULL AND outcome IN ('kill', 'fled', 'death') " ..
        "GROUP BY lower(area)", t - 6 * 3600)) or {}) do
      local n = tonumber(r.n) or 0
      if n >= 5 then c.by[r.a] = (tonumber(r.bad) or 0) / n end
    end
    Z.flee_cache = c
  end
  return c.by[key]
end

-- candidates for a level, best first: { z, score }
function Z.candidates(level, current, loose)
  local out = {}
  for _, z in pairs(Z.by or {}) do
    local s = Z.score(z, level, current, loose)
    if s then out[#out + 1] = { z = z, score = s } end
  end
  table.sort(out, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.z.name < b.z.name end)
  return out
end

-- the best zone for a level: the strict list first, then looser ones (see Z.score), so there is always a next zone
-- zones left out that proved themselves, for when no good zone is left (Z.score's readd)
function Z.readd_candidates(level, current, hard)
  local out = {}
  for _, z in pairs(Z.by or {}) do
    local blv = Z.bad(z.name, level)
    if blv and level < blv or (hard and Z.recent_escapes(U.lower(z.name))) then
      local s = Z.score(z, level, current, 0, hard and "hard" or true)
      if s then out[#out + 1] = { z = z, score = s, readd = true } end
    end
  end
  table.sort(out, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.z.name < b.z.name end)
  return out
end

-- A good choice scores zone.good (8.5) or more: a proven zone (80% of the best xp an hour of the last 10 levels) or a
-- well-fitting new one. With none, a left-out zone comes back when it scores higher than the best choice left (live
-- at 81: Blackwater Canyon left out until 87, cull went through Fanatics' Tower, Stone Forge and Enchanted Falls at
-- 17-35k xp an hour with an escape every few minutes).
function Z.best(level, current, except, strict, except2)
  local function ok(c)
    local n = U.lower(c.z.name)
    return not (except and n == U.lower(except)) and not (except2 and n == U.lower(except2))
  end
  local good = tonumber(S("zone.good")) or 8.5
  local first
  for loose = 0, strict and 0 or 3 do
    for _, c in ipairs(Z.candidates(level, current, loose)) do
      if ok(c) then first = { z = c.z, score = c.score, loose = loose }; break end
    end
    if first then break end
  end
  -- strict asks for a zone that is not left out (hunt.lua, repeated danger: "another strict, productive zone"), so
  -- no readd there
  if not strict and (not first or first.loose > 0 or first.score < good) then
    -- hard (escape zones back while their escapes are fresh): every other choice scores under zone.hard_below (2):
    -- empty, past your level, or a zone where most fights end in an escape
    local hard = not first or first.score < (tonumber(S("zone.hard_below")) or 2)
    for _, c in ipairs(Z.readd_candidates(level, current, hard)) do
      if ok(c) and (not first or c.score > first.score) then
        local blv, why = Z.bad(c.z.name, level)
        local lr = Z.last_readd
        if not lr or lr.name ~= c.z.name or now() - lr.ts > 600 then
          Z.last_readd = { name = c.z.name, ts = now() }
          EK.events.record("zone_readd", c.z.name, string.format("%.1f against %s (%s): left out until %s, %s", c.score,
          first and string.format("%.1f in %s", first.score, first.z.name) or "nothing", first and "not a good choice" or "no other zone",
          tostring(blv), tostring(why)))
        end
        Z.readded[U.lower(c.z.name)] = now()
        Z.readded_hard[U.lower(c.z.name)] = hard or nil
        return c.z, c.score, 0
      end
    end
  end
  if first then return first.z, first.score, first.loose end
  return nil
end

-- ------------------------------------------------------------------ how the zone is going

function Z.enter(name)
  Z.cur = name
  Z.stat[U.lower(name)] = { since = now(), kills = {}, hurt = {}, danger = {} }
  EK.events.record("zone_enter", name, nil)
  -- a zone reached is not unreachable (see Z.init)
  pcall(EK.db.exec, "DELETE FROM meta WHERE k = " .. EK.db.q("zoneunreach:" .. U.lower(name)))
end

local function recent(list, secs)
  local n, t = 0, now()
  for _, ts in ipairs(list or {}) do if t - ts <= secs then n = n + 1 end end
  return n
end



-- Blinded in the zone cull hunts (state.lua's blind event): two in 30 minutes leave it like two escapes. Each
-- blindness is 3 minutes of nothing (no fight, no rest, no Pill of Remedy while blind). Live, Fanatics' Tower at 81:
-- blinded twice, 6 of 10 minutes blind, no kill in 8.6 minutes.
function Z.on_blind()
  if not (EK.hunt and EK.hunt.on and EK.hunt.cfg and EK.hunt.cfg.chain) then return end
  local st = Z.cur and Z.stat[U.lower(Z.cur)]
  if not st then return end
  st.blind = st.blind or {}
  st.blind[#st.blind + 1] = now()
end

-- One vote per occupied room per level and visit. Mixed rooms that
-- also offer normal targets should not drive us out of productive areas.
function Z.observe(area, vnum, level, lo, hi, mobs)
  if not Z.cur or not area or U.lower(area) ~= U.lower(Z.cur) or not level
      or not lo or not hi or not vnum or vnum <= 0 then return end
  local st = Z.stat[U.lower(Z.cur)]
  if not st then return end
  local sample = st.sample
  if not sample or sample.level ~= level then
    sample = {level=level, rooms={}, n=0, high=0, fit=0, kills=#st.kills}
    st.sample = sample
  end
  if sample.rooms[vnum] then return end
  local occupied, high, fit
  for _, m in ipairs(mobs) do
    if m.tagged and m.level and not m.safe and not m.pet then
      occupied = true
      if m.level >= level + 10 then high = true end
      if m.level >= lo and m.level <= hi then fit = true end
    end
  end
  if not occupied then return end
  sample.rooms[vnum] = true
  sample.n = sample.n + 1
  if high then sample.high = sample.high + 1 end
  if fit then sample.fit = sample.fit + 1 end
  if sample.n >= 10 and sample.high * 10 >= 7 * sample.n and sample.fit * 3 < sample.n
      and #st.kills - sample.kills < 3 then
    sample.reason = string.format("%d of %d occupied rooms had mobs at least 10 levels above you, %d in range",
      sample.high, sample.n, sample.fit)
    return true
  end
  sample.reason = nil
end


-- 'ek zones [level]': the chain from that level to 151, and why the others are left out at that level
function Z.show(arg)
  local lv = tonumber(arg) or tonumber(EK.state.cur and EK.state.cur.level) or 1
  local out = { string.format("zones for level %d (best first):", lv) }
  for i, c in ipairs(Z.candidates(lv, Z.cur)) do
    if i > 6 then break end
    local r = Z.measured(c.z, lv)
    out[#out + 1] = string.format("  %-32s %3d-%-3d  %4.1f deaths/room  %3d rooms  score %.1f%s", c.z.name, c.z.lo, c.z.hi,
      Z.danger(c.z), Z.room_count(c.z.name), c.score,
      r and string.format("  %.0fk xp/h over %.0f min", r.xph / 1000, r.mins) or "  not measured")
  end
  out[#out + 1] = "the chain, every 5 levels: the first choice, then the backups"
  for l = lv, 151, 5 do
    local names = {}
    for loose = 0, 3 do
      for _, c in ipairs(Z.candidates(l, nil, loose)) do
        local dup = false
        for _, n in ipairs(names) do if n == c.z.name then dup = true end end
        if not dup and #names < 4 then names[#names + 1] = c.z.name end
      end
      if #names >= 3 then break end
    end
    out[#out + 1] = string.format("  %3d+  %s", l, #names > 0 and table.concat(names, " | ") or "(none)")
  end
  U.show(out, "cyan")
end

-- Erion's 'areas': "[50  to 60 ] Darnok's Citadel                 Kextra Murmandus  508"
function Z.on_areas(lines)
  local n = 0
  for _, l in ipairs(lines) do
    local lo, hi, name, deaths = l:match("^%[(%d+)%s+to%s+(%d+)%s*%] (.-)%s%s+.-%s(%d+)%s*$")
    if lo and #l >= 60 then
      name = U.trim(l:sub(14, 45))
      EK.db.upsert("zones", { name = name, lo = tonumber(lo), hi = tonumber(hi), deaths = tonumber(deaths), ts = now() },
        { "name" }, "lo = excluded.lo, hi = excluded.hi, deaths = excluded.deaths, ts = excluded.ts")
      n = n + 1
    end
  end
  if n > 0 then Z.load(); EK.events.record("zones_read", tostring(n), nil) end
end

-- 0.9.40 marked the chain's last zone "you died here" when a death came elsewhere (live: died in Old Reactor on
-- an expedition, The Roadhouse Inn was left out until 63, and an expedition failed over its inn patron): once, a death
-- mark with no death recorded in that zone is taken back
local function fix_death_marks()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:deathmark0942'") then return end
  EK.db.upsert("meta", { k = "migr:deathmark0942", v = "1" }, { "k" }, "v = excluded.v")
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'zonebad:%' AND v LIKE '%you died here%'") or {}) do
    local name = tostring(r.k):sub(9)
    local d = EK.db.one("SELECT count(*) AS n FROM events WHERE kind = 'area_death' AND lower(detail) = " .. EK.db.q(name))
    if d and (tonumber(d.n) or 0) == 0 then
      EK.db.exec("DELETE FROM meta WHERE k = " .. EK.db.q(r.k))
      EK.events.record("zone_unbad", name, "a death mark with no death there")
    end
  end
end

function Z.init()
  EK.db.exec([[CREATE TABLE IF NOT EXISTS zones (name TEXT PRIMARY KEY, lo INTEGER, hi INTEGER, deaths INTEGER, ts REAL)]])
  pcall(fix_death_marks)
  -- "runto did not get there" marks made from a trap (live, Nhe'Syri Village's tunnel: runto reached nothing, so
  -- Necroton, Enchanted Falls, Stone Forge, Fanatics' Tower and Elvander were each marked unreachable for 6 hours,
  -- and at 88-89 cull had only zones far above or escapes left): cleared once; from now on a zone entered clears its
  -- own mark
  pcall(function()
    if EK.db.one("SELECT v FROM meta WHERE k = 'migr:unreach0164'") then return end
    EK.db.upsert("meta", { k = "migr:unreach0164", v = "1" }, { "k" }, "v = excluded.v")
    EK.db.exec("DELETE FROM meta WHERE k LIKE 'zoneunreach:%'")
  end)
  Z.load()
  EK.capture.register("areas", Z.on_areas, { "^areas$" })
  EK.listen("blind", function(on) if on then pcall(Z.on_blind) end end)
end

return Z
