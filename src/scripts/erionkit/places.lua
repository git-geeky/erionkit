-- places: shops, banks, questmasters and the other rooms worth finding again, kept on the map.
--
-- Where they come from (all while you play, nothing is sent for it):
--  * Erion's little map beside every room (help 629): "$" an item, pet or player shop, "h" a hospital, "S" a safe
--    room, "<" a fishing room. The kit follows the map's links from "X" (you) to the mark and the same exits on its
--    own map, so the shops of every street you walk through are found, not only the rooms you stand in.
--  * Mob flags in the room (help 606): (Q) quests, expeditions and junkyards, (M) missions, (P) pilgrimages,
--    (D) delivery shop, (R) recharger, (Er) house errands, (T) tattoo artist.
--  * Answers: a shop's 'list', a bank's 'deposit'/'withdraw', and the rooms the kit already uses (quest.room,
--    quest.bank_room, practice.room).
-- Each is kept in the 'places' table and shown on Mudlet's map as a letter on the room (Q, B, $, H, T, M, P, D, R,
-- E, G, <), with the kinds in the room's user data "ek.places".
--   ek places [kind]     the nearest of each kind (or of one kind), with their rooms and steps
--   ek goto <kind>       walk to the nearest one (never through zones far above you: hunt.path_above)
local Pl = EK.keep("places")
local U = EK.util

local function now() return U.now() end
local function M() return EK.mapper end

local LONG = { n = "north", e = "east", s = "south", w = "west", ne = "northeast", nw = "northwest",
               se = "southeast", sw = "southwest", u = "up", d = "down" }
local SYMBOL = { ["$"] = "shop", h = "hospital", S = "safe", ["<"] = "fishing" }
local FLAG = { Q = "questmaster", M = "missions", P = "pilgrimage", D = "delivery", R = "recharger", Er = "errands",
               T = "tattoo" }
-- the room's own flags after its name: "World Wide Wyvern Deliveries (Post) (Glyph)" (live; help 193: the Erion
-- Parcel Service's main office is in Hillock Hills, 2 east of recall; house halls and player homes may have one)
local ROOMFLAG = { Post = "post" }
-- the letter shown on Mudlet's map, most important first
local CHAR = { { "questmaster", "Q" }, { "bank", "B" }, { "post", "P" }, { "shop", "$" }, { "hospital", "H" }, { "tattoo", "T" },
               { "missions", "M" }, { "pilgrimage", "P" }, { "delivery", "D" }, { "recharger", "R" },
               { "errands", "E" }, { "trainer", "G" }, { "donation", "D" }, { "fishing", "<" }, { "safe", "S" },
               { "regen", "+" }, { "slowregen", "-" }, { "hidden", "?" } }
Pl.KINDS = { "questmaster", "bank", "post", "shop", "hospital", "tattoo", "missions", "pilgrimage", "delivery", "recharger",
             "errands", "trainer", "donation", "fishing", "safe", "regen", "slowregen", "hidden" }

Pl.cache = Pl.cache or {}       -- vnum -> { kind = true }

function Pl.kinds_of(vnum)
  local c = Pl.cache[vnum]
  if c then return c end
  c = {}
  for _, r in ipairs(EK.db.query("SELECT kind FROM places WHERE vnum = " .. tonumber(vnum)) or {}) do c[r.kind] = true end
  Pl.cache[vnum] = c
  return c
end

local function mark_map(vnum)
  if not (roomExists and roomExists(vnum)) then return end
  local ks = Pl.kinds_of(vnum)
  local list = {}
  for _, k in ipairs(Pl.KINDS) do if ks[k] then list[#list + 1] = k end end
  pcall(setRoomUserData, vnum, "ek.places", table.concat(list, ","))
  for _, ch in ipairs(CHAR) do
    if ks[ch[1]] then pcall(setRoomChar, vnum, ch[2]); break end
  end
end

-- a place: kept (first time: an event and a line), marked on the map
function Pl.add(vnum, kind, source, note, quiet)
  vnum = tonumber(vnum)
  if not vnum or vnum <= 0 or not kind then return end
  local ks = Pl.kinds_of(vnum)
  local t = now()
  local name = roomExists and roomExists(vnum) and getRoomName(vnum) or nil
  local area
  if roomExists and roomExists(vnum) then
    local ok, nm = pcall(getRoomAreaName, getRoomArea(vnum))
    area = ok and nm or nil
  end
  if ks[kind] then return end
  ks[kind] = true
  EK.db.upsert("places", { vnum = vnum, kind = kind, name = name, area = area, source = source, note = note,
    first = t, last = t }, { "vnum", "kind" }, "last = excluded.last")
  if quiet then mark_map(vnum); return end
  EK.events.record("place", kind, string.format("%s (%s) %s", tostring(name), tostring(vnum), tostring(area)))
  if EK.settings.on("places.say") then
    EK.echo(string.format("places: %s - %s (%d, %s)", kind, tostring(name), vnum, tostring(area)), "dim_grey")
  end
  mark_map(vnum)
end

-- ------------------------------------------------------------------ Erion's little map beside the room

-- The grid inside "+---------+": rooms on even rows and columns, links between them ('-' east-west, '|' north-south,
-- '/' and '\' diagonals). Returns { [row] = string } and where X is.
function Pl.grid(lines)
  local g, top, x = {}, nil, nil
  for _, l in ipairs(lines) do
    local first = l:sub(1, 1)
    if l:find("^%+%-%-%-%-%-%-%-%-%-%+") then
      if top then break end
      top = true
    elseif top and (first == "|") and (l:sub(11, 11) == "|" or l:sub(11, 11) == "+") then
      local row = l:sub(2, 10)
      g[#g + 1] = row
      local c = row:find("X", 1, true)
      if c and not x then x = { r = #g, c = c } end
    elseif top and #g > 0 then
      break
    end
  end
  if not x then return nil end
  return g, x
end

local function at(g, r, c) local row = g[r]; return row and row:sub(c, c) or "" end

-- the moves from X to every marked cell: { { sym, dirs = { "n", "e", ... } } }
function Pl.marks(g, x)
  local steps = {
    { "n", -2, 0, -1, 0, "|" }, { "s", 2, 0, 1, 0, "|" }, { "e", 0, 2, 0, 1, "-" }, { "w", 0, -2, 0, -1, "-" },
    { "ne", -2, 2, -1, 1, "/" }, { "sw", 2, -2, 1, -1, "/" }, { "nw", -2, -2, -1, -1, "\\" }, { "se", 2, 2, 1, 1, "\\" },
  }
  local seen = { [x.r .. ":" .. x.c] = {} }
  local queue, qi, out = { { r = x.r, c = x.c, dirs = {} } }, 1, {}
  while qi <= #queue do
    local cur = queue[qi]
    qi = qi + 1
    for _, s in ipairs(steps) do
      local link = at(g, cur.r + s[4], cur.c + s[5])
      local nr, nc = cur.r + s[2], cur.c + s[3]
      local cell = at(g, nr, nc)
      if link == s[6] and cell ~= "" and cell ~= " " and not seen[nr .. ":" .. nc] then
        local dirs = {}
        for i, d in ipairs(cur.dirs) do dirs[i] = d end
        dirs[#dirs + 1] = s[1]
        seen[nr .. ":" .. nc] = dirs
        queue[#queue + 1] = { r = nr, c = nc, dirs = dirs }
        if SYMBOL[cell] then out[#out + 1] = { sym = cell, dirs = dirs } end
      end
    end
  end
  return out
end

-- the room the same moves lead to on the kit's map (nil when it does not know an exit on the way)
function Pl.follow(vnum, dirs)
  local v = vnum
  for _, d in ipairs(dirs) do
    local ex = getRoomExits(v) or {}
    local to = tonumber(ex[LONG[d]])
    if not to then return nil end
    v = to
  end
  return v
end

function Pl.on_roomtext(lines, vnum)
  if not EK.settings.on("places.track") or not vnum or vnum <= 0 then return end
  local ok, err = pcall(function()
    local g, x = Pl.grid(lines)
    if g then
      for _, mk in ipairs(Pl.marks(g, x)) do
        local to = Pl.follow(vnum, mk.dirs)
        if to then Pl.add(to, SYMBOL[mk.sym], "map", mk.sym) end
      end
    end
    -- the room's own flags, on its name line (the first line with a "(Word)" after the name, before the map)
    for i = 1, math.min(3, #lines) do
      local l = lines[i] or ""
      if not l:find("^%s*[%+|]") and l:find("%(%u%a+%)") then
        for t in l:gmatch("%((%u%a+)%)") do
          if ROOMFLAG[t] then Pl.add(vnum, ROOMFLAG[t], "room", U.trim(l):sub(1, 60)) end
        end
        break
      end
    end
    -- a donation pit or chest in the room (help 1253; live room 4637: " (G) Here is the charity chest of
    -- contribution. Thank you for your donations.")
    local seen_exits = false
    for _, l in ipairs(lines) do
      if l:find("%[Exits:") then seen_exits = true
      elseif seen_exits and l:find("^%s%s%s") then
        local low = U.lower(l)
        if low:find("donation", 1, true) or low:find("charity chest", 1, true) then Pl.add(vnum, "donation", "object", U.trim(l):sub(1, 60)) end
      end
    end
    -- mob flags of this room
    local after = false
    for _, l in ipairs(lines) do
      if l:find("%[Exits:") then after = true
      elseif after then
        local body = l:gsub("^%s+", "")
        while true do
          local t, rest = body:match("^%(([^%)]*)%)%s*(.*)$")
          if not t then
            local f, frest = body:match("^%[([%u%d][%u%d%s]*)%]%s*(.*)$")
            if not f then break end
            body = frest
          else
            if FLAG[t] then Pl.add(vnum, FLAG[t], "flag", body:sub(1, 60)) end
            body = rest
          end
        end
      end
    end
  end)
  if not ok then EK.events.record("places_error", tostring(err), nil) end
end

-- answers that show what a room is: a shop's list, a bank
function Pl.on_answer(cmd, b)
  if not EK.settings.on("places.track") then return end
  local here = M().here and M().here.vnum
  if not here then return end
  local c = U.lower(U.trim(cmd or ""))
  local text = table.concat((b and b.text) or {}, "\n")
  if c:find("^deposit") or c:find("^withdraw") then
    if text:find("You have deposited", 1, true) or text:find("Banked gold", 1, true) or text:find("You have withdrawn", 1, true) then
      Pl.add(here, "bank", "answer", c)
    end
  elseif c == "list" then
    local priced = 0
    for _, l in ipairs((b and b.text) or {}) do
      local n = 0
      for _ in l:gmatch("%d+") do n = n + 1 end
      if n >= 2 then priced = priced + 1 end
    end
    if priced >= 2 and not text:lower():find("can't do that", 1, true) then Pl.add(here, "shop", "answer", "list") end
  end
end

-- ------------------------------------------------------------------ browsing shops
-- In a shop (a known one, or a "(Shop)" keeper in the room) with nothing else going on (no fight, not blind, no rescue,
-- no quest target in hand): 'list' (again after places.appraise_hours), then 'appraise <n>' for every line on it not
-- appraised in that shop before (Erion's hint: "To browse items, use the command 'APPRAISE <KEYWORD or ITEM NUMBER>'").
-- Kept: the whole list (shop_lists), every line (shop_items), every appraisal in full with each "Label : value" line as
-- a field, and the item read like a lore (items, item_fields, source 'shop'). Cull waits while it browses.
local function fields_of(lines)
  local f, last = {}, nil
  for _, l in ipairs(lines) do
    local label, value = l:match("^%s*([%a][%a%s%-'/%(%)]-)%s*:%s*(.-)%s*$")
    if label and #label <= 40 then
      label = U.lower(U.trim(label))
      f[label] = f[label] and (f[label] .. "; " .. value) or value
      last = label
    elseif last and l:match("^%s%s+%S") and f[last] then
      f[last] = U.trim(f[last] .. " " .. U.trim(l))
    else
      last = nil
    end
  end
  return f
end

local function line_key(l) return (U.lower(U.trim(l)):gsub("%d+", "#"):gsub("%s+", " ")) end

function Pl.browsing()
  local b = Pl.browse
  if not b then return false end
  if now() - b.ts > 180 then Pl.browse_end("took over 3 minutes"); return false end
  return true
end

function Pl.browse_end(why)
  local b = Pl.browse
  if not b then return end
  Pl.browse = nil
  EK.events.record("shop_browsed", tostring(b.vnum), string.format("%d appraised; %s", b.done or 0, tostring(why or "done")))
  -- shops.lua: what here is worth buying for you or your pets
  if b.vnum and not tostring(why or ""):find("not a shop") and not tostring(why or ""):find("^Erion") then
    EK.emit("shop_ready", b.vnum)
  end
end

local function busy_elsewhere()
  if EK.state.fighting() or (EK.state.blind and EK.state.blind()) then return "busy" end
  local h = EK.hunt
  if h and (h.rescue or h.ending or h.trapped) then return "busy" end
  local q = EK.quest
  if q and q.work then return "quest" end
  return nil
end


function Pl.on_shop_list(lines, cap)
  local here = M().here and M().here.vnum
  if not here then return end
  local raw = table.concat(lines, "\n")
  if raw:lower():find("can't do that", 1, true) or raw:lower():find("^%s*huh") then Pl.browse_end("not a shop"); return end
  local t = now()
  EK.db.upsert("shop_lists", { vnum = here, ts = t, area = EK.state.area(), room = getRoomName and getRoomName(here) or nil,
    raw = raw }, { "vnum" }, "ts = excluded.ts, area = excluded.area, room = excluded.room, raw = excluded.raw")
  -- a pet shop appraises by name (live, Riverside Menagerie: "To learn about a pet, use 'appraise <pet name>'.", and
  -- 'appraise 1' got "No pet with that name was found."): "[Level 43] a submissive cat [8600 gold]" -> cat
  local by_name = raw:lower():find("appraise <pet name>", 1, true) ~= nil
  local entries, idx = {}, 0
  for _, l in ipairs(lines) do
    local nums = 0
    for _ in l:gmatch("%d+") do nums = nums + 1 end
    if nums >= 2 and not l:find("^%s*%-+") then
      idx = idx + 1
      local n = tonumber(l:match("^%s*[%[%(]?%s*(%d+)%s*[%]%)%.:]")) or idx
      local name = U.trim((l:gsub("^%s*[%[%(]?%s*%d+%s*[%]%)%.:]", "")))
      local e = { n = n, line = U.trim(l), name = name, key = line_key(l) }
      if by_name then
        local nm = U.trim((l:gsub("%b[]", "")))
        e.name = nm
        e.arg = U.lower(nm:match("([%a%-']+)%s*$") or "")
        if e.arg == "" then e.arg = nil end
      end
      entries[#entries + 1] = e
    end
  end
  local b = Pl.browse
  for _, e in ipairs(entries) do
    EK.db.upsert("shop_items", { vnum = here, key = e.key, n = e.n, line = e.line, name = e.name, first_seen = t, last_seen = t },
      { "vnum", "key" }, "n = excluded.n, line = excluded.line, last_seen = excluded.last_seen")
  end
  if not (b and b.vnum == here) then
    -- a 'list' of yours: what is worth buying here (shops.lua), from what the kit has appraised before
    if #entries > 0 then EK.emit("shop_ready", here) end
    return
  end
  local max = tonumber(EK.settings.get("places.appraise_max")) or 40
  for _, e in ipairs(entries) do
    local r = EK.db.one("SELECT appraised FROM shop_items WHERE vnum = " .. here .. " AND key = " .. EK.db.q(e.key))
    if not (r and r.appraised) and #b.queue < max then b.queue[#b.queue + 1] = e end
  end
  b.stage = "appraise"
  EK.events.record("shop_list", tostring(here), string.format("%d lines, %d to appraise", #entries, #b.queue))
  if #b.queue == 0 then Pl.browse_end("nothing new"); return end
  azmud.after(0.8, Pl.browse_next)
end

function Pl.browse_next()
  local b = Pl.browse
  if not b then return end
  local here = M().here and M().here.vnum
  if here ~= b.vnum then Pl.browse_end("left the shop"); return end
  if busy_elsewhere() == "busy" then Pl.browse_end("a fight or blindness"); return end
  local e = table.remove(b.queue, 1)
  if not e then Pl.browse_end("done"); return end
  b.cur, b.sent = e, now()
  azmud.send("appraise " .. (e.arg or e.n))
  azmud.after(8, function() if Pl.browse == b and b.cur == e then b.cur = nil; Pl.browse_next() end end)
end

function Pl.on_appraise(lines, cap)
  local here = M().here and M().here.vnum
  if not here then return end
  local raw = table.concat(lines, "\n")
  local n = tonumber((cap and cap.command or ""):match("^appraise%s+(%d+)"))
  local arg = U.lower((cap and cap.command or ""):match("^appraise%s+(%S+)") or "")
  local b = Pl.browse
  local e = b and b.cur
  if not (e and (n == e.n or (e.arg and arg == e.arg))) then
    local r = n and EK.db.one("SELECT key, n, line, name FROM shop_items WHERE vnum = " .. here .. " AND n = " .. n ..
      " ORDER BY last_seen DESC LIMIT 1")
    e = r and { key = r.key, n = tonumber(r.n), line = r.line, name = r.name } or nil
  end
  local low = raw:lower()
  if low:find("^%s*huh") or low:find("can't do that here", 1, true) then
    EK.db.upsert("meta", { k = "noappraise:" .. here, v = raw:sub(1, 200) }, { "k" }, "v = excluded.v")
    Pl.browse_end("Erion: " .. raw:sub(1, 80))
    return
  end
  local item
  local ok, it = pcall(EK.items.parse_lore, lines)
  if ok and it and it.name then item = EK.items.save(it, raw, "shop") end
  if e then
    EK.db.upsert("shop_items", { vnum = here, key = e.key, n = e.n, line = e.line, name = (ok and it and it.name) or e.name,
      first_seen = now(), last_seen = now(), appraised = now(), item = item, raw = raw, fields = U.json(fields_of(lines)) },
      { "vnum", "key" }, "appraised = excluded.appraised, item = excluded.item, raw = excluded.raw, fields = excluded.fields, " ..
      "name = excluded.name")
  end
  -- an 'appraise' of yours: its verdict (shops.lua)
  if e and not (b and b.cur and b.cur.key == e.key) then EK.emit("shop_appraised", here, e.key) end
  if b and b.cur and e and b.cur.key == e.key then
    b.cur = nil
    b.done = (b.done or 0) + 1
    azmud.after(1.0, Pl.browse_next)
  end
end

-- ------------------------------------------------------------------ finding them again

-- the nearest rooms of a kind, by the kit's safe paths: { { vnum, steps, name, area } }
function Pl.nearest(kind, n, maxd)
  local here = M().here and M().here.vnum
  local want = {}
  for _, r in ipairs(EK.db.query("SELECT vnum FROM places WHERE kind = " .. EK.db.q(kind)) or {}) do
    want[tonumber(r.vnum)] = true
  end
  local out = {}
  if not here or next(want) == nil then return out end
  local taken = { [here] = true }
  local goal = function(id) return want[id] and not taken[id] end
  for _ = 1, n or 1 do
    local to, dirs, path = EK.hunt.path_to(here, goal, maxd or 600)
    if not to then break end
    taken[to] = true
    local ok, an = pcall(getRoomAreaName, getRoomArea(to))
    out[#out + 1] = { vnum = to, steps = #dirs, name = getRoomName(to), area = ok and an or "?", dirs = dirs, path = path }
  end
  if here and want[here] then table.insert(out, 1, { vnum = here, steps = 0, name = getRoomName(here), area = "here" }) end
  return out
end

function Pl.show(arg)
  arg = U.lower(U.trim(arg or ""))
  local lines = {}
  local counts = {}
  for _, r in ipairs(EK.db.query("SELECT kind, count(*) AS n FROM places GROUP BY kind") or {}) do counts[r.kind] = tonumber(r.n) end
  if arg == "" then
    lines[#lines + 1] = "places (nearest of each kind; 'ek places <kind>' for more, 'ek goto <kind>' to walk there):"
    for _, k in ipairs(Pl.KINDS) do
      if counts[k] then
        local nb = Pl.nearest(k, 1)[1]
        lines[#lines + 1] = string.format("  %-12s %4d known; nearest %s", k, counts[k],
          nb and string.format("%s (%d, %s), %d steps", tostring(nb.name), nb.vnum, tostring(nb.area), nb.steps) or "none reachable")
      end
    end
  else
    local k = arg
    lines[#lines + 1] = string.format("%s: %d known, nearest:", k, counts[k] or 0)
    for _, nb in ipairs(Pl.nearest(k, 10)) do
      lines[#lines + 1] = string.format("  %-40s %6d  %-24s %d steps", tostring(nb.name), nb.vnum, tostring(nb.area), nb.steps)
    end
  end
  U.show(lines, "cyan")
end

-- ------------------------------------------------------------------ what Erion lets you sense of a room
-- Live: "You sense increased health recovery rates in Adventures Unlimited." (419 times, 22 rooms), "You sense
-- the lowered health recovery rates in ..." (once), "You sense 1 hidden exit and 2 hidden keywords." (once). Kept as
-- places (map marks: '+' faster recovery, '-' slower, '?' something hidden), with what was sensed as the note; 'ek
-- goto regen' walks to the nearest room where you recover faster. The log before 0.9.201 is read once in the
-- background.

-- the room a "You sense ... in <name>" names: where you stand, or a room next to it of that name
function Pl.sensed_room(name, here)
  here = tonumber(here)
  if not here or not (roomExists and roomExists(here)) then return nil end
  local want = U.lower(U.trim(tostring(name or ""))):gsub("%.$", "")
  if want == "" then return here end
  local function nm(v) return U.lower(U.trim(tostring(getRoomName(v) or ""))) end
  if nm(here) == want then return here end
  for _, to in pairs(getRoomExits(here) or {}) do
    if roomExists(to) and nm(to) == want then return to end
  end
  return nil
end

-- a note on a place, added to what it says (one room can be sensed for health, then mana)
function Pl.note(vnum, kind, text)
  local r = EK.db.one(string.format("SELECT note FROM places WHERE vnum = %d AND kind = %s", vnum, EK.db.q(kind)))
  local old = r and r.note or ""
  if old:find(text, 1, true) then return end
  EK.db.exec(string.format("UPDATE places SET note = %s WHERE vnum = %d AND kind = %s",
    EK.db.q(old ~= "" and (old .. "; " .. text) or text), vnum, EK.db.q(kind)))
end

function Pl.on_sense_rate(dir, stat, name, here, quiet)
  local v = Pl.sensed_room(name, here or (EK.state.room and EK.state.room()))
  if not v then
    EK.events.record("sense_unplaced", tostring(name), tostring(dir) .. " " .. tostring(stat))
    return
  end
  local up = U.lower(dir or "") == "increased" or U.lower(dir or "") == "improved" or U.lower(dir or "") == "enhanced"
  local kind = up and "regen" or "slowregen"
  local text = string.format("%s %s recovery", U.lower(stat or "?"), up and "faster" or "slower")
  Pl.add(v, kind, "sense", text, quiet)
  Pl.note(v, kind, text)
end

function Pl.on_sense_hidden(text, here, quiet)
  local v = tonumber(here or (EK.state.room and EK.state.room()))
  if not v or not (roomExists and roomExists(v)) then return end
  local t = U.trim(tostring(text or "")):gsub("^You sense ", ""):gsub("%.$", "")
  Pl.add(v, "hidden", "sense", t, quiet)
  Pl.note(v, "hidden", t)
end

-- the log before 0.9.201, once: 60,000 lines a step by id
function Pl.sense_step()
  local function meta(k) local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q(k)) return r and r.v or nil end
  local function set(k, v) EK.db.upsert("meta", { k = k, v = tostring(v) }, { "k" }, "v = excluded.v") end
  if meta("sense:done") then return true end
  local top = tonumber(meta("sense:until"))
  if not top then
    local r = EK.db.one("SELECT max(id) AS m FROM lines")
    top = tonumber(r and r.m) or 0
    set("sense:until", top)
  end
  local at = tonumber(meta("sense:at")) or 0
  if at >= top then set("sense:done", string.format("%.0f", now())); return true end
  local b = math.min(top, at + 60000)
  for _, r in ipairs(EK.db.query(string.format("SELECT room, text FROM lines WHERE id > %d AND id <= %d AND text LIKE 'You sense %%'", at, b)) or {}) do
    local t = tostring(r.text)
    local dir, stat, name = t:match("^You sense the (%a+) (%a+) recovery rates? in (.-)%.?$")
    if not dir then dir, stat, name = t:match("^You sense (%a+) (%a+) recovery rates? in (.-)%.?$") end
    if dir then pcall(Pl.on_sense_rate, dir, stat, name, r.room, true)
    elseif t:find("^You sense %d+ hidden") then pcall(Pl.on_sense_hidden, t, r.room, true) end
  end
  set("sense:at", b)
  return false
end

-- the other places of a kind, nearest first, each as an 'mgo <vnum>' link with its room, zone and steps
function Pl.others(kind, list, max)
  local shown = 0
  for i = 2, #list do
    local nb = list[i]
    if shown >= (max or 5) then break end
    shown = shown + 1
    if shown == 1 then EK.echo(string.format("  other %s%s, nearest first:", kind, kind:find("s$") and "" or "s"), "cyan") end
    local text = string.format("mgo %-6d %-34s %-24s %d steps", nb.vnum, tostring(nb.name):sub(1, 34), tostring(nb.area):sub(1, 24), nb.steps)
    if EK.phrases and EK.phrases.link then EK.phrases.link(text, "mgo " .. nb.vnum) else EK.echo("    " .. text, "cyan") end
  end
end

-- kinds by other names: 'ek goto donation' (help 1253: donation pits by item type)
Pl.ALIAS = { donate = "donation", donations = "donation", pit = "donation", pits = "donation", qm = "questmaster",
             questmasters = "questmaster", banks = "bank", shops = "shop", healer = "hospital", heal = "regen",
             healing = "regen", recovery = "regen", rest = "regen" }

function Pl.go(arg)
  local k = U.lower(U.trim(arg or ""))
  k = Pl.ALIAS[k] or k
  local list = Pl.nearest(k, 6)
  local nb = list[1]
  if not nb then
    if k == "donation" then
      EK.warn("no donation pit known yet: the kit marks one when you see it. Help 1253: Hillock Hills (level 1-50 weapons and "
        .. "armor); each house hall has one (Newbies: phoenix downs, pills, runes, sigils...) - 'hrecall' takes you to yours.")
      if EK.phrases and EK.phrases.link then EK.phrases.link("hrecall   (to your house hall)", "hrecall") end
      return
    end
    EK.warn("no known " .. k .. " that the map reaches safely ('ek places')."); return
  end
  if nb.steps == 0 then EK.echo("You are there.") Pl.others(k, list) return end
  EK.echo(string.format("walking to the nearest %s: %s (%d, %s), %d steps", k, tostring(nb.name), nb.vnum, tostring(nb.area), nb.steps))
  Pl.others(k, list)
  M().walk_path(nb.dirs, nb.path, nb.vnum)
end

-- ------------------------------------------------------------------ parcels (Erion Parcel Service, help 193)
-- 'ek parcels' (or 'parcels', 'parcel'): away from a post office, walks to the nearest (the walk only: there, the
-- kit says so and 'parcels' again reads them). In a post office: 'post list received' and every parcel lored
-- ('post lore N', reading only), then 'post accept all' as a link for you to click. Live: "You have 1 parcel waiting
-- in your post office chest."; 'post accept all' elsewhere gets "You need to be in a courier's office to send
-- items."; 'parcel' is not a command.
Pl.parcel = Pl.parcel or nil

local function post_here()
  local here = M().here and M().here.vnum
  return here and Pl.kinds_of(here).post and here or nil
end

local function parcel_say(text) EK.echo("parcels: " .. text, "cyan") end

function Pl.parcels(arg)
  local a = U.lower(U.trim(arg or ""))
  if a == "stop" then Pl.parcel = nil; parcel_say("stopped."); return end
  Pl.parcel = { accept = a ~= "look", ts = now(), stage = "walk", lored = {}, items = {} }
  if post_here() then return Pl.parcel_list() end
  local nb = Pl.nearest("post", 1)[1]
  if not nb then
    parcel_say("no post office on the map yet. The main one is World Wide Wyvern Deliveries in Hillock Hills, " ..
      "two rooms east of the Temple of Beginnings Waypoint; walk in once and the kit keeps it.")
    Pl.parcel = nil
    return
  end
  parcel_say(string.format("walking to %s (%d, %s), %d steps.", tostring(nb.name), nb.vnum, tostring(nb.area), nb.steps))
  Pl.parcel.goal = nb.vnum
  M().walk_path(nb.dirs, nb.path, nb.vnum)
end

function Pl.parcel_list()
  local j = Pl.parcel
  if not j then return end
  j.stage = "list"
  if EK.assist and EK.assist.reading then EK.assist.reading(60) end
  azmud.send("post list received")
end

-- "[ 1] a potion of sigil surge               Somebody     14 Dec 2026 06:28 EST"
function Pl.on_post(lines, cap)
  local cmd = U.lower(cap and cap.command or "")
  local text = table.concat(lines or {}, "\n")
  EK.events.record("post_answer", cmd, text:sub(1, 1500))
  local j = Pl.parcel
  if cmd:find("^post list") then
    local items = {}
    for _, l in ipairs(lines or {}) do
      local n, rest = l:match("^%s*%[%s*(%d+)%]%s+(.+)$")
      if n then
        local item, from = rest:match("^(.-)%s%s+(%S+)%s%s+")
        items[#items + 1] = { n = tonumber(n), item = U.trim(item or rest), from = from }
      end
    end
    if not j or j.stage ~= "list" then return end
    j.items = items
    if #items == 0 then
      parcel_say("no parcels waiting.")
      Pl.parcel = nil
      return
    end
    j.stage = "lore"
    for i, it in ipairs(items) do
      parcel_say(string.format("%d. %s, from %s", it.n, it.item, tostring(it.from or "?")))
      azmud.after(1.2 * i, function() if Pl.parcel == j then azmud.send("post lore " .. it.n) end end)
    end
    azmud.after(1.2 * #items + 2.5, function()
      if Pl.parcel ~= j then return end
      Pl.parcel = nil
      if EK.phrases and EK.phrases.link then EK.phrases.link("parcels: take them", "post accept all")
      else parcel_say("'post accept all' takes them.") end
    end)
  elseif cmd:find("^post lore") then
    local fields = {}
    for _, l in ipairs(lines or {}) do
      local k, v = l:match("^%s*(%a[%a ]-)%s*:%s*(.+)$")
      if k and #k <= 12 then fields[U.lower(k)] = U.trim(v) end
    end
    local spell = text:match("Spell '([^']+)'")
    if fields.short then
      parcel_say(string.format("%s: %s, level %s, worth %s%s%s", tostring(fields.short), tostring(fields.type or "?"),
        tostring(fields.level or "?"), tostring(fields.worth or "?"),
        spell and (", casts '" .. spell .. "'") or "", fields.flags and (" (" .. fields.flags .. ")") or ""))
    end
  elseif cmd:find("^post accept") then
    local got = {}
    for _, l in ipairs(lines or {}) do
      local it = l:match("gives you (.-)%.%s*$")
      if it then got[#got + 1] = it end
    end
    if #got > 0 then
      parcel_say("collected: " .. table.concat(got, ", ") .. ".")
      EK.events.record("parcels_collected", table.concat(got, ", "), nil)
    elseif text:find("courier's office", 1, true) then
      parcel_say("not in a post office.")
    end
    if j and j.stage == "accept" then Pl.parcel = nil end
  end
end

function Pl.init()
  EK.db.exec([[CREATE TABLE IF NOT EXISTS places (vnum INTEGER, kind TEXT, name TEXT, area TEXT, source TEXT, note TEXT,
    first REAL, last REAL, PRIMARY KEY (vnum, kind))]])
  Pl.cache = {}
  -- donation pits and chests seen before 0.9.197 (room_objects keeps every object line)
  pcall(function()
    for _, r in ipairs(EK.db.query("SELECT vnum, text FROM room_objects WHERE lower(text) LIKE '%donation%' OR lower(text) LIKE '%charity chest%'") or {}) do
      Pl.add(tonumber(r.vnum), "donation", "object", tostring(r.text):sub(1, 60), true)
    end
  end)
  EK.listen("roomtext", function(lines, vnum) Pl.on_roomtext(lines, vnum) end)
  EK.trigger("pl_sense_rate", [[^You sense (?:the )?(\w+) (\w+) recovery rates? in (.+?)\.?$]],
    function(dir, stat, name) pcall(Pl.on_sense_rate, dir, stat, name) end)
  EK.trigger("pl_sense_hidden", [[^You sense \d+ hidden .*]], function() pcall(Pl.on_sense_hidden, azmud.line and azmud.line.text or "") end)
  EK.every("sense_backfill", 3, function()
    if EK.state.fighting and EK.state.fighting() then return end
    local ok, done = pcall(Pl.sense_step)
    if ok and done and EK.timers and EK.timers.sense_backfill then
      pcall(function() EK.timers.sense_backfill:cancel() end)
      EK.timers.sense_backfill = nil
    end
  end)
  Pl.browse = nil
  -- 0.9.46: pet-shop lines appraised by number got "No pet with that name was found.": appraised again by name
  pcall(function() EK.db.exec("DELETE FROM shop_items WHERE raw LIKE 'No pet with that name%'") end)
  EK.capture.register("shoplist", Pl.on_shop_list, { "^list$" })
  EK.capture.register("appraise", Pl.on_appraise, { "^appraise%s" })
  EK.capture.register("post", Pl.on_post, { "^post%s" })
  EK.listen("walk_end", function(w, why)
    local j = Pl.parcel
    if not j or j.stage ~= "walk" then return end
    Pl.parcel = nil
    if not why and post_here() then
      if EK.phrases and EK.phrases.link then EK.phrases.link("parcels: at the post office", "parcels") else parcel_say("at the post office: 'parcels' reads them.") end
    elseif why then parcel_say("the walk stopped (" .. tostring(why) .. "): 'ek parcels' again.") end
  end)
  EK.alias("parcels", function(a) Pl.parcels(a) end)
  EK.alias("parcel", function(a) Pl.parcels(a) end)
  EK.trigger("parcel_waiting", [[^You have (\d+) parcels? waiting in your post office chest\.]], function(n)
    EK.events.record("parcels_waiting", tostring(n), nil)
    parcel_say(n .. " waiting: 'ek parcels' walks to the post office; there, 'parcels' lores them.")
  end)
  -- the main post office (help 193), known from the map's own room names
  pcall(function()
    for id, name in pairs(searchRoom and searchRoom("World Wide Wyvern Deliveries") or {}) do
      id = tonumber(id)
      if id and U.lower(name) == "world wide wyvern deliveries" and not Pl.kinds_of(id).post then
        Pl.add(id, "post", "map", "help 193: the main post office", true)
      end
    end
  end)
  EK.listen("roomtext", function(lines, vnum, entered)
    if not entered then return end
    if Pl.browse and Pl.browse.vnum ~= vnum then Pl.browse_end("left the shop") end
  end)
  EK.listen("answered", function(cmd, b) pcall(Pl.on_answer, cmd, b) end)
  -- the rooms the kit already uses
  local seeds = { { "quest.room", "questmaster" } }
  for _, s in ipairs(seeds) do
    local v = tonumber(EK.settings.get(s[1]))
    if v and roomExists and roomExists(v) and not Pl.kinds_of(v)[s[2]] then Pl.add(v, s[2], "setting", s[1]) end
  end
  -- places read from the logs before this module (tools: the room blocks and prompts of the 'lines' table),
  -- once per version of the file
  local path = (getMudletHomeDir and getMudletHomeDir():gsub("\\", "/") or ".") .. "/erionkit/places_seed.tsv"
  local f = io.open(path, "r")
  if f then
    local data = f:read("*a")
    f:close()
    local sig = tostring(#data) .. ":" .. tostring(U.hash and U.hash(data) or "")
    local done = EK.db.one("SELECT v FROM meta WHERE k = 'places.seed'")
    if not done or done.v ~= sig then
      local n = 0
      for line in data:gmatch("[^\n]+") do
        local v, k, src = line:match("^(%d+)\t(%a+)\t(%a*)")
        if v then Pl.add(tonumber(v), k, "log:" .. (src or ""), "seed", true); n = n + 1 end
      end
      EK.db.upsert("meta", { k = "places.seed", v = sig }, { "k" }, "v = excluded.v")
      EK.events.record("places_seed", tostring(n), nil)
    end
  end
  -- every known place gets its mark again (Mudlet's map file may be older than the table)
  for _, r in ipairs(EK.db.query("SELECT DISTINCT vnum FROM places") or {}) do mark_map(tonumber(r.vnum)) end
end

return Pl
