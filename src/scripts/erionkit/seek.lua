-- find: what the kit knows of a mob, an item, a room, a zone or a place, from everything it has seen.
--
--   ek find <what> [in <zone>]   every room, mob sighting, item on the ground, shop and drop for it, nearest first,
--                                with the 'mgo' to walk there - nothing is sent for you
local Sk = EK.keep("seek")
local U = EK.util

local function now() return U.now() end
local function Mp() return EK.mapper end
local function S(k) return EK.settings.get(k) end

local SKIP = { a = true, an = true, the = true, of = true, ["in"] = true, some = true }

local function words(s)
  local out = {}
  for w in U.lower(s or ""):gmatch("[%a%-']+") do if not SKIP[w] then out[#out + 1] = w end end
  return out
end
Sk.words = words

local function has_all(text, want)
  if #want == 0 then return false end
  local low = U.lower(text or "")
  for _, w in ipairs(want) do if not low:find(w, 1, true) then return false end end
  return true
end





-- ------------------------------------------------------------------ paths

local function here_v() local mp = Mp(); return mp and mp.here and mp.here.vnum end

-- the nearest of a set of rooms by the kit's safe paths: to, dirs, path
function Sk.path(set)
  local here = here_v()
  if not here then return nil end
  if set[here] then return here, {}, {} end
  if EK.hunt and EK.hunt.path_to then
    local to, dirs, path = EK.hunt.path_to(here, function(id) return set[id] == true end, 900)
    if to then return to, dirs, path end
  end
  -- the kit's paths keep out of zones far above you; Mudlet's own map does not (only when nothing else reaches it)
  local best, bd, bp
  for v in pairs(set) do
    if getPath(here, v) and (not bd or #speedWalkDir < #bd) then
      best, bd, bp = v, {}, {}
      for i, d in ipairs(speedWalkDir) do bd[i] = d end
      for i, p in ipairs(speedWalkPath) do bp[i] = p end
    end
  end
  return best, bd, bp
end

-- steps to each room of a list (nearest first; at most n searches)
function Sk.steps(list, n)
  local here = here_v()
  local want, out = {}, {}
  for _, v in ipairs(list) do want[v] = true end
  if not here then return out end
  if want[here] then out[here] = 0; want[here] = nil end
  for _ = 1, n or 20 do
    if not next(want) or not (EK.hunt and EK.hunt.path_to) then break end
    local to, dirs = EK.hunt.path_to(here, function(id) return want[id] == true end, 900)
    if not to then break end
    out[to] = #dirs
    want[to] = nil
  end
  return out
end


-- ------------------------------------------------------------------ what the kit knows

-- objects lying in a room (the lines after the exits that begin with spaces: live "     A pile of magical dust is
-- sprinkled over the ground. (1)"), kept with when they were seen
function Sk.objects(lines)
  local out, after = {}, false
  for _, l in ipairs(lines or {}) do
    if l:find("%[Exits:") then after = true
    elseif after and l:match("^%s%s+%S") and not l:find("^%s*%-") then
      local t = U.trim((U.trim(l):gsub("%s*%(%d+%)%s*$", "")))
      if t ~= "" and #t < 200 then out[#out + 1] = t end
    end
  end
  return out
end

function Sk.note_objects(lines, vnum)
  if not vnum then return end
  local objs = Sk.objects(lines)
  if #objs == 0 or #objs > 40 then return end
  local t = now()
  for _, o in ipairs(objs) do
    EK.db.upsert("room_objects", { vnum = vnum, text = o, first = t, last = t, seen = 1 }, { "vnum", "text" },
      "last = excluded.last, seen = seen + 1")
  end
end

local function like_all(col, want)
  local parts = {}
  for _, w in ipairs(want) do parts[#parts + 1] = "lower(" .. col .. ") LIKE " .. EK.db.q("%" .. w .. "%") end
  return table.concat(parts, " AND ")
end

local function area_ok(area, zone)
  return not zone or U.lower(area or "") == U.lower(zone)
end

local function area_of(v)
  local ok, an = pcall(function() return getRoomAreaName(getRoomArea(v)) end)
  return ok and an or nil
end

-- everything known for a name: { places, zones, rooms, exact_rooms, mobs, ground, shops, drops, yours }
function Sk.know(what, zone)
  local want = words(what)
  local K = { want = want, what = what }
  if #want == 0 then return K end
  local low = U.lower(U.trim(what))
  -- a place kind
  for _, k in ipairs((EK.places and EK.places.KINDS) or {}) do
    if low == k or low == k .. "s" then K.place = k end
  end
  -- zones
  K.zones = {}
  for name, id in pairs(getAreaTable() or {}) do
    if has_all(name, want) then K.zones[#K.zones + 1] = { name = name, id = id, exact = U.lower(name) == low } end
  end
  table.sort(K.zones, function(a, b) return (a.exact and 1 or 0) > (b.exact and 1 or 0) end)
  -- rooms
  K.rooms, K.exact_rooms = {}, {}
  local ok, hits = pcall(searchRoom, what)
  for id, name in pairs(ok and type(hits) == "table" and hits or {}) do
    id = tonumber(id)
    if id and has_all(name, want) and area_ok(area_of(id), zone) then
      local r = { vnum = id, name = name, area = area_of(id) }
      K.rooms[#K.rooms + 1] = r
      if U.lower(name) == low then K.exact_rooms[#K.exact_rooms + 1] = r end
    end
  end
  -- mobs: where they were seen
  K.mobs = {}
  for _, r in ipairs(EK.db.query("SELECT mob, room, area, seen, last FROM mob_rooms WHERE " .. like_all("mob", want) ..
      " ORDER BY last DESC LIMIT 400") or {}) do
    if area_ok(r.area, zone) and roomExists(tonumber(r.room) or -1) then
      K.mobs[#K.mobs + 1] = { mob = r.mob, vnum = tonumber(r.room), area = r.area, seen = tonumber(r.seen) or 1, last = tonumber(r.last) or 0 }
    end
  end
  -- items on the ground
  K.ground = {}
  for _, r in ipairs(EK.db.query("SELECT vnum, text, seen, last FROM room_objects WHERE " .. like_all("text", want) ..
      " ORDER BY last DESC LIMIT 100") or {}) do
    local v = tonumber(r.vnum)
    if v and roomExists(v) and area_ok(area_of(v), zone) then
      K.ground[#K.ground + 1] = { vnum = v, text = r.text, last = tonumber(r.last) or 0, seen = tonumber(r.seen) or 1, area = area_of(v) }
    end
  end
  -- sold in shops
  K.shops = {}
  for _, r in ipairs(EK.db.query("SELECT s.vnum, s.n, s.line, s.name, l.room, l.area FROM shop_items s LEFT JOIN shop_lists l " ..
      "ON l.vnum = s.vnum WHERE " .. like_all("s.name", want) .. " ORDER BY s.last_seen DESC LIMIT 100") or {}) do
    local v = tonumber(r.vnum)
    if v and area_ok(r.area, zone) then
      local n, lv, price = (EK.shops and EK.shops.parse_line or function() end)(r.line)
      K.shops[#K.shops + 1] = { vnum = v, n = n or tonumber(r.n), lv = lv, price = price, name = r.name, room = r.room, area = r.area }
    end
  end
  -- dropped by mobs
  K.drops = {}
  for _, r in ipairs(EK.db.query("SELECT item, source, count(*) AS n, max(room) AS room FROM loot WHERE " .. like_all("item", want) ..
      " AND source IS NOT NULL GROUP BY item, source ORDER BY n DESC LIMIT 20") or {}) do
    K.drops[#K.drops + 1] = { item = r.item, mob = r.source, n = tonumber(r.n) or 1, room = tonumber(r.room) }
  end
  -- yours already
  K.yours = {}
  local I = EK.items
  if I then
    for _, w in ipairs(I.worn or {}) do
      if w.item and has_all(w.item, want) then K.yours[#K.yours + 1] = w.item .. " (worn, " .. tostring(w.slot) .. ")" end
    end
    for _, c in ipairs((I.owned and I.owned()) or {}) do
      if has_all(c.name, want) then
        K.yours[#K.yours + 1] = c.name .. ((c.count or 1) > 1 and (" x" .. c.count) or "") .. (c.container and (" in " .. c.container) or " carried")
      end
    end
  end
  return K
end

-- ------------------------------------------------------------------ ek find

local function ago(ts)
  local d = now() - (ts or 0)
  if d < 3600 then return string.format("%dm ago", math.floor(d / 60)) end
  if d < 86400 * 2 then return string.format("%dh ago", math.floor(d / 3600)) end
  return string.format("%dd ago", math.floor(d / 86400))
end

function Sk.find(arg)
  arg = U.trim(arg or "")
  if arg == "" then return EK.echo("ek find <what> [in <zone>]: every room, mob, item and shop the kit knows for it.", "cyan") end
  local what, zone = arg:match("^(.-)%s+in%s+(.+)$")
  what = what or arg
  local K = Sk.know(what, zone)
  local lines = { string.format("find '%s'%s:", what, zone and (" in " .. zone) or "") }
  local total = 0
  local function sec(title, n) total = total + n; if n > 0 then lines[#lines + 1] = string.format("  %s (%d):", title, n) end end
  if K.place then lines[#lines + 1] = "  a kind of place: 'ek goto " .. K.place .. "' walks to the nearest (ek places " .. K.place .. ")"; total = total + 1 end
  sec("zones", #K.zones)
  for i, z in ipairs(K.zones) do if i <= 5 then lines[#lines + 1] = "    " .. z.name end end
  -- rooms, nearest first
  local rv = {}
  for _, r in ipairs(K.rooms) do rv[#rv + 1] = r.vnum end
  local st = Sk.steps(rv, 8)
  table.sort(K.rooms, function(a, b) return (st[a.vnum] or 1e9) < (st[b.vnum] or 1e9) end)
  sec("rooms", #K.rooms)
  for i, r in ipairs(K.rooms) do
    if i > 8 then lines[#lines + 1] = string.format("    ... %d more", #K.rooms - 8); break end
    lines[#lines + 1] = string.format("    %-36s %-26s mgo %-6d%s", r.name, tostring(r.area or "?"), r.vnum,
      st[r.vnum] and string.format(" %d steps", st[r.vnum]) or "")
  end
  -- mobs: grouped by name and zone
  local mg, order = {}, {}
  for _, m in ipairs(K.mobs) do
    local key = m.mob .. "\0" .. tostring(m.area)
    if not mg[key] then mg[key] = { mob = m.mob, area = m.area, rooms = {}, seen = 0, last = 0 }; order[#order + 1] = key end
    local g = mg[key]
    g.rooms[#g.rooms + 1] = m
    g.seen, g.last = g.seen + m.seen, math.max(g.last, m.last)
  end
  sec("mobs seen", #order)
  for i, key in ipairs(order) do
    if i > 8 then break end
    local g = mg[key]
    table.sort(g.rooms, function(a, b) return a.seen > b.seen end)
    local top = {}
    for j, m in ipairs(g.rooms) do if j <= 3 then top[#top + 1] = string.format("%d (%dx)", m.vnum, m.seen) end end
    lines[#lines + 1] = string.format("    %s in %s: %d sighting%s in %d room%s, last %s - mostly %s", g.mob, tostring(g.area),
      g.seen, g.seen == 1 and "" or "s", #g.rooms, #g.rooms == 1 and "" or "s", ago(g.last), table.concat(top, ", "))
  end
  sec("lying on the ground", #K.ground)
  for i, o in ipairs(K.ground) do
    if i > 6 then break end
    lines[#lines + 1] = string.format("    %s - room %d (%s, %s), seen %d time%s, last %s", o.text, o.vnum,
      tostring(getRoomName(o.vnum) or "?"), tostring(o.area or "?"), o.seen, o.seen == 1 and "" or "s", ago(o.last))
  end
  local sv = {}
  for _, s in ipairs(K.shops) do sv[#sv + 1] = s.vnum end
  local ss = Sk.steps(sv, 8)
  table.sort(K.shops, function(a, b) return (ss[a.vnum] or 1e9) < (ss[b.vnum] or 1e9) end)
  sec("for sale", #K.shops)
  for i, s in ipairs(K.shops) do
    if i > 8 then break end
    lines[#lines + 1] = string.format("    %s - %s gold, level %s - %s, %s (mgo %d%s): buy %s", tostring(s.name), tostring(s.price or "?"),
      tostring(s.lv or "?"), tostring(s.room or "?"), tostring(s.area or "?"), s.vnum,
      ss[s.vnum] and string.format(", %d steps", ss[s.vnum]) or "", tostring(s.n or "?"))
  end
  sec("dropped by", #K.drops)
  for i, d in ipairs(K.drops) do
    if i > 6 then break end
    lines[#lines + 1] = string.format("    %s: %s (%d time%s)", d.item, d.mob, d.n, d.n == 1 and "" or "s")
  end
  sec("yours", #K.yours)
  for i, y in ipairs(K.yours) do if i <= 6 then lines[#lines + 1] = "    " .. y end end
  if total == 0 then lines[#lines + 1] = "  nothing known yet: the kit learns rooms, mobs, items and shops as you meet them." end
  U.show(lines, "cyan")
  return K
end


-- each room you enter: what lies there is noted (room_objects) for 'ek find'
function Sk.on_roomtext(lines, vnum, entered)
  if entered then
    Sk.last_lines = { [vnum] = lines }
    pcall(Sk.note_objects, lines, vnum)
  end
end




function Sk.init()
  Sk.state = nil
  EK.listen("roomtext", function(lines, vnum, entered) pcall(Sk.on_roomtext, lines, vnum, entered) end)
end

return Sk
