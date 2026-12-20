-- Mapper glue: tells azMUD's mapper (#TAG) which room you entered, exactly once per room, and walks the map (mgo).
--
-- Where the room comes from, best first:
--   1. the kit's prompt (EK2 template): vnum, name, exits and area on every prompt;
--   2. Erion's room text, used while the prompt is not the kit's: a title line holding "(Id N)" (Erion's side map,
--      the 9-wide box left of the room text, is stripped first) and an "[Exits: ...]" list anywhere on a line;
--   3. MSDP ROOM_VNUM, if Erion reports it: only to put the marker back on the right room, never to add links.
--
-- azMUD pairs each room it is told about with the oldest move still queued. A failed "u" left in that queue would be
-- paired with the next room and draw a false "up" link into the map. The kit keeps the queue honest from what it sees:
-- every command sent to Erion passes the kit's input trigger, and Erion answers each command, in order, with lines
-- and a prompt, while it starts every block nobody asked for (chat, combat, someone arriving) with an empty line. So
-- each answering prompt is matched to the oldest unanswered command: a move whose answer did not change the room
-- failed and leaves the queue; a room reached by anything else (recall, runto, following) is told with no move.
local Mp = EK.keep("mapper")
local U = EK.util

Mp.ids = Mp.ids or {}            -- vnum -> map room id
Mp.created = Mp.created or {}    -- map room ids the mapper created (new to the map)
Mp.here = Mp.here or {}          -- the latest room from any source: vnum, name, area, exits, src, ts
Mp.samples = Mp.samples or {}    -- diagnostics written this connection, per kind
Mp.ring = Mp.ring or {}          -- the last lines from the MUD (for the diagnostics)
Mp.sent = Mp.sent or {}          -- commands sent and not yet answered, oldest first: { dir = "north" | nil, ts }
Mp.block = Mp.block or { lines = 0 }  -- the MUD's lines since the last prompt
Mp.RING = 60

local DIRWORDS = { north = "north", south = "south", east = "east", west = "west", up = "up", down = "down",
  northeast = "northeast", northwest = "northwest", southeast = "southeast", southwest = "southwest",
  n = "north", s = "south", e = "east", w = "west", u = "up", d = "down", ne = "northeast", nw = "northwest",
  se = "southeast", sw = "southwest" }

function Mp.available()
  local ok, v = pcall(azmud.map.available)
  return ok and v
end

function Mp.room_id(vnum)
  vnum = U.int(vnum)
  if not vnum or not Mp.available() then return nil end
  local id = Mp.ids[vnum]
  if id then
    local r = azmud.map.room(id)
    if r and r.vnum == vnum then return id end
  end
  for _, r in ipairs(azmud.map.find(tostring(vnum)) or {}) do
    if r.vnum == vnum then Mp.ids[vnum] = r.id; return r.id end
  end
  return nil
end

local function current_room()
  if not Mp.available() then return nil end
  local id = azmud.map.current()
  return id and azmud.map.room(id) or nil
end

local function pending_moves()
  local ok, dir = pcall(zs.func.lastdir)
  if ok and dir ~= nil and tostring(dir) ~= "" then return tostring(dir) end
  return nil
end

local function text_mode() return EK.prompt.last_kind ~= "ek" end

-- ------------------------------------------------------------------ diagnostics

function Mp.remember(text)
  local ring = Mp.ring
  ring[#ring + 1] = text
  if #ring > Mp.RING then table.remove(ring, 1) end
end

-- Keeps what the MUD sent around a mapper event (the first few per connection), so formats can be checked later:
-- ek sql SELECT kind, command, raw FROM captures WHERE kind LIKE 'map:%'
function Mp.sample(kind, note)
  local n = Mp.samples[kind] or 0
  if n >= 3 then return end
  Mp.samples[kind] = n + 1
  EK.db.insert("captures", { ts = U.now(), char = EK.state.char, kind = "map:" .. kind, command = note,
    raw = table.concat(Mp.ring, "\n") })
end

-- ------------------------------------------------------------------ commands sent, answers received

function Mp.on_input(cmd, typed)
  local low = U.lower(U.trim(cmd))
  Mp.sent[#Mp.sent + 1] = { dir = DIRWORDS[low], ts = U.now(), cmd = U.trim(cmd) }
  if #Mp.sent > 200 then table.remove(Mp.sent, 1) end
end

function Mp.on_line(text)
  local b = Mp.block
  if b.lines == 0 then b.unasked = (text == "") end
  b.lines = b.lines + 1
  Mp.remember(text)
end

-- The command Erion is answering right now (nil while unasked text arrives).
function Mp.answering()
  if Mp.block.lines > 0 and Mp.block.unasked then return nil end
  local e = Mp.sent[1]
  return e and e.cmd or nil
end

-- The mapper's queue becomes exactly the moves sent and not yet answered (or used).
local function requeue()
  pcall(azmud.map.cancelmove, true)
  for _, e in ipairs(Mp.sent) do
    if e.dir and not e.used then pcall(azmud.map.move, e.dir) end
  end
end

local function norm(cmd)
  if not cmd then return nil end
  return DIRWORDS[U.lower(U.trim(cmd))] or cmd
end

local function expected_head()
  for _, e in ipairs(Mp.sent) do if e.dir and not e.used then return e.dir end end
  return nil
end

-- Rebuilds the queue only when its first move is not the one expected: a cancelled queue stops azMUD's own walks.
local function sync_queue()
  if norm(pending_moves()) ~= expected_head() then requeue() end
end

-- At every prompt: the block it ends answered the oldest command, unless it began with an empty line.
function Mp.end_block(room_changed)
  local b = Mp.block
  Mp.block = { lines = 0 }
  Mp.last_block = b
  if b.unasked then return end
  local e = table.remove(Mp.sent, 1)
  if e then EK.emit("answered", e.cmd, b) end
  if not e or not e.dir or e.used or room_changed then return end
  -- a move answered without a room change: refused ("Alas, you cannot go up.", a door, a guard...)
  Mp.cancelled = (Mp.cancelled or 0) + 1
  requeue()
  if Mp.walk then Mp.walk_end("a step was refused") end
end

-- ------------------------------------------------------------------ the room you are in

local function visit(o)
  local now = U.now()
  EK.db.upsert("rooms_seen", { vnum = o.vnum, name = o.name, area = o.area, sector = o.sector,
    exits = o.exits and table.concat(o.exits, " ") or nil, first = now, last = now, visits = 1 },
    { "vnum" }, "name = coalesce(excluded.name, name), area = coalesce(excluded.area, area), " ..
    "sector = coalesce(excluded.sector, sector), exits = coalesce(excluded.exits, exits), " ..
    "last = excluded.last, visits = visits + 1")
end

function Mp.set_here(o, src)
  local h = Mp.here
  if h.vnum ~= o.vnum then
    Mp.here = { vnum = o.vnum }
    h = Mp.here
  end
  h.name = (o.name and o.name ~= "") and o.name or h.name
  h.area = (o.area and o.area ~= "") and o.area or h.area
  h.exits = o.exits or h.exits
  h.sector = o.sector or h.sector
  h.src, h.ts = src, U.now()
end

-- The one place that tells the mapper about a room. Returns true when the mapper was told.
function Mp.observe(o, src)
  if not o or not o.vnum then return false end
  Mp.set_here(o, src)
  if o.vnum == Mp.done_vnum then return false end
  local prev = Mp.done_vnum
  Mp.done_vnum = o.vnum
  Mp.last_obs = U.now()
  Mp.obs_since_prompt = true
  visit(o)
  EK.emit("room", o, prev)
  Mp.sample("room", src .. " " .. tostring(o.vnum))
  if not Mp.available() then return true end
  -- the command this room answers: a move of yours, or something else (recall, runto, a portal) or nothing (followed)
  local e = (not Mp.block.unasked) and Mp.sent[1] or nil
  local move = e and e.dir and not e.used and e or nil
  if move then
    -- the queue must start with this move
    if norm(pending_moves()) ~= move.dir then requeue() end
    move.used = true
  elseif pending_moves() then
    pcall(azmud.map.cancelmove, true)             -- not a move of yours: the room is told without one
  end
  if o.name and o.name ~= "" then zs.cmd.tag("name", o.name) end
  zs.cmd.tag("vnum", tostring(o.vnum))
  if o.exits then zs.cmd.tag("exit", table.concat(o.exits, " ")) end
  zs.cmd.tag("prompt")
  Mp.after_tag(o.vnum, o.area)
  sync_queue()                                      -- the moves still on their way
  if Mp.walk then azmud.after(0.05, Mp.walk_step) end
  return true
end

-- After the mapper took the room: keep its marker on the MUD's vnum.
function Mp.after_tag(vnum, area)
  local r = current_room()
  if r and r.vnum == vnum then
    Mp.ids[vnum] = r.id
    -- a room the mapper just added goes into the zone named after its Erion area
    if Mp.created[r.id] and area and area ~= "" and r.zone ~= area then pcall(zs.cmd.zone, area) end
    return
  end
  local rid = Mp.room_id(vnum)
  if rid then
    azmud.map.setroom(rid)
    return
  end
  -- The room is not on the map and the mapper did not add it (no move to place it by, or it followed a link of the
  -- imported map that leads elsewhere). Take the marker off, so no new link is drawn from the wrong room.
  if r then
    pcall(azmud.map.setroom, -1)
    Mp.sample("unmapped", tostring(vnum))
  end
end

-- The kit's prompt arrived: its vnum is authoritative.
function Mp.on_prompt(cur)
  Mp.remember("<EK2 " .. tostring(EK.prompt.last_raw) .. ">")
  Mp.pending = nil
  local told = cur.vnum and Mp.observe({ vnum = cur.vnum, name = cur.room, area = cur.area, exits = cur.exits,
    sector = cur.sector }, "prompt")
  Mp.end_block(told or Mp.obs_since_prompt)
  Mp.obs_since_prompt = false
end

-- ------------------------------------------------------------------ room text (while the prompt is not the kit's)

local SIDEMAP = "^[%+|]" .. string.rep(".", 9) .. "[%+|]  "

-- Erion's side map takes the first 13 columns of the room's first lines; the lines under it are indented 13 spaces.
function Mp.strip_sidemap(s)
  if s:find(SIDEMAP) then return s:sub(14) end
  return s
end

local function clean_name(s)
  local name = U.trim(s)
  -- trailing flags such as "(Safe)" or "[Inside]"
  while true do
    local stripped = name:gsub("%s*%b()%s*$", ""):gsub("%s*%b[]%s*$", "")
    if stripped == name or stripped == "" then break end
    name = stripped
  end
  -- decoration around the name: keep from the first to the last letter or digit
  name = name:match("^[^%w]*(.-)[^%w%.%!%?']*$") or name
  return U.trim((name:gsub("%s+", " ")))
end

-- "Area: Room Name (Id 1234)" or "Room Name (Id 1234)", side map or not. Returns vnum, name, area.
function Mp.parse_title(line)
  local s = Mp.strip_sidemap(line)
  local i, _, vnum = s:find("%(Id%s+(%d+)%)")
  if not i then return nil end
  local before = U.trim(s:sub(1, i - 1))
  local area, name = before:match("^([^:]+):%s+(.+)$")
  if not area then name = before end
  name = clean_name(name or "")
  if name == "" then return nil end
  return tonumber(vnum), name, area and U.trim(area) or nil
end

-- "[Exits: north (east) *down*]" anywhere on the line. Returns the directions, or nil.
function Mp.parse_exits(line)
  local inner = Mp.strip_sidemap(line):match("%[Exits:%s*(.-)%]")
  if not inner then return nil end
  local out = {}
  for w in inner:lower():gmatch("%a+") do
    if DIRWORDS[w] then out[#out + 1] = DIRWORDS[w] end
  end
  return out
end

function Mp.on_title(line)
  local vnum, name, area = Mp.parse_title(line)
  if not vnum then return end
  area = area or Mp.passed_into
  Mp.passed_into = nil
  local o = { vnum = vnum, name = name, area = area, ts = U.now() }
  if text_mode() then Mp.pending = o else Mp.set_here(o, "text") end
end

function Mp.on_exits_line(line)
  local exits = Mp.parse_exits(line)
  if not exits then return end
  local p = Mp.pending
  if p and U.now() - p.ts < 3 and text_mode() then
    p.exits = exits
    Mp.pending = nil
    Mp.observe(p, "text")
  end
end

-- Any prompt that is not the kit's: a room title seen since the last prompt is complete.
function Mp.on_plain_prompt(text)
  Mp.remember(text)
  local p = Mp.pending
  Mp.pending = nil
  local told = p and U.now() - p.ts < 5 and Mp.observe(p, "text")
  -- a room told on its exits line before this prompt counts too
  Mp.end_block(told or Mp.obs_since_prompt)
  Mp.obs_since_prompt = false
end

-- MSDP room variables, if Erion sends them.
function Mp.on_msdp(var, value)
  local h = Mp.msdp or {}
  Mp.msdp = h
  if var == "ROOM_VNUM" then h.vnum = U.int(value)
  elseif var == "ROOM_NAME" then h.name = value
  elseif var == "AREA_NAME" then h.area = value
  elseif var == "ROOM_EXITS" then h.exits = value end
  h.ts = U.now()
  if var == "ROOM_VNUM" and h.vnum and text_mode() then
    Mp.set_here({ vnum = h.vnum, name = h.name, area = h.area }, "msdp")
  end
end

-- Every 2 seconds: drop moves left in the queue with nothing sent waiting for them, and put the marker back on the
-- room the MUD reported if it drifted (a late map, a teleport, a click on the map).
function Mp.tick()
  if not Mp.available() then return end
  local now = U.now()
  if Mp.walk and now - (Mp.walk.sent or now) > 8 then Mp.walk_end("no room came back for the last step") end
  local waiting = false
  for _, e in ipairs(Mp.sent) do if e.dir and not e.used and now - e.ts < 8 then waiting = true end end
  if pending_moves() and not waiting and not Mp.walk then
    Mp.queue_seen = Mp.queue_seen or now
    if now - Mp.queue_seen >= 3 then
      Mp.sample("stale", pending_moves())
      pcall(azmud.map.cancelmove, true)
      Mp.dropped = (Mp.dropped or 0) + 1
      Mp.queue_seen = nil
    end
  else
    Mp.queue_seen = nil
  end
  -- re-sync while things are quiet
  if now - (EK.prompt.last_time or 0) < 1 or now - (EK.prompt.last_plain_time or 0) < 1 then return end
  local vnum = (not text_mode() and EK.state.cur.vnum) or Mp.here.vnum
  if not vnum or Mp.walk or pending_moves() then return end
  local r = current_room()
  if r and r.vnum == vnum then return end
  local rid = Mp.room_id(vnum)
  if rid then azmud.map.setroom(rid) end
end

-- ------------------------------------------------------------------ walking (mgo)
-- One step at a time, each sent when the room of the last one has been told to the map, along the shortest path
-- from where you are; a refused step or a room that never comes ends the walk where you stand.

local function describe(r)
  return string.format("%s  %s  (%s)", r.vnum or "?", r.name or "?", r.zone or "?")
end

function Mp.walk_end(why, arrived)
  local w = Mp.walk
  Mp.walk = nil
  if not w then return end
  if arrived then EK.echo("Arrived: " .. describe(current_room() or {}) .. ".")
  else EK.warn("Walk stopped: " .. tostring(why) .. ".") end
end

function Mp.walk_step()
  local w = Mp.walk
  if not w then return end
  local r = current_room()
  if not r then Mp.walk_end("the map does not know where you are"); return end
  if r.id == w.dest then Mp.walk_end(nil, true); return end
  if w.steps >= w.max then Mp.walk_end("too many steps"); return end
  local path = azmud.map.path(w.dest)
  if not path or #path == 0 then Mp.walk_end("no known path from " .. describe(r)); return end
  w.steps = w.steps + 1
  w.sent = U.now()
  if EK.mark_kit then EK.mark_kit(path[1]) end   -- the kit's step, not you taking over
  azmud.send(path[1])           -- through the kit's gate (assist.lua), like every command it sends
end

function Mp.find(text)
  text = U.trim(text)
  if text == "" then return {} end
  local n = U.int(text)
  if n then
    local id = Mp.room_id(n)
    return id and { azmud.map.room(id) } or {}
  end
  local out, low = {}, U.lower(text)
  for _, r in ipairs(azmud.map.find(text) or {}) do
    if U.lower(r.name) == low then table.insert(out, 1, r) else out[#out + 1] = r end
  end
  return out
end

function Mp.go(text)
  if not Mp.available() then EK.warn("No map is loaded."); return end
  if not current_room() then EK.warn("The map does not know where you are yet: type 'look' (or move one room) first."); return end
  local rooms = Mp.find(text)
  if #rooms == 0 then EK.warn("No mapped room matches '" .. text .. "'. Try 'rt <area>' (Erion's runto)."); return end
  local exact = {}
  for _, r in ipairs(rooms) do if U.lower(r.name) == U.lower(text) or tostring(r.vnum) == text then exact[#exact + 1] = r end end
  local pick = (#rooms == 1 and rooms[1]) or (#exact == 1 and exact[1]) or nil
  if not pick then
    EK.echo("Several rooms match; walk with 'mgo <vnum>':")
    for i = 1, math.min(#rooms, 12) do azmud.echo("  " .. describe(rooms[i])) end
    return
  end
  local path = azmud.map.path(pick.id)
  if not path then EK.warn("No known path to " .. describe(pick) .. " from here."); return end
  if #path == 0 then EK.echo("You are already there."); return end
  EK.echo(string.format("Walking to %s: %d steps.", describe(pick), #path))
  if EK.settings.get("map.walk") == "fast" then azmud.map.walk(pick.id); return end
  Mp.walk = { dest = pick.id, steps = 0, max = #path * 2 + 10, user = (EK.assist and EK.assist.recent and EK.assist.recent()) or false }
  Mp.walk_step()
end

function Mp.where()
  local h = Mp.here
  local r = current_room()
  EK.echo(string.format("Room %s  %s  (%s)  exits: %s  [from %s]", h.vnum or "?", h.name or "?", h.area or "?",
    table.concat(h.exits or {}, " "), h.src or "nothing yet"))
  EK.echo(string.format("Map marker: %s%s", r and describe(r) or "none",
    (r and r.notes and r.notes ~= "") and ("  note: " .. r.notes) or ""))
  local row = h.vnum and EK.db.one("SELECT visits, first FROM rooms_seen WHERE vnum = " .. EK.db.q(h.vnum))
  if row then EK.echo(string.format("Visited %d times since %s.", row.visits or 0, os.date("%Y-%m-%d", math.floor(row.first or 0)))) end
end

-- 'ek map': what the mapper is working from.
function Mp.status()
  local r = current_room()
  local h = Mp.here
  EK.echo("Map: " .. (Mp.available() and "loaded" or "not loaded") .. ", marker " .. (r and describe(r) or "none"))
  EK.echo(string.format("Room source: %s (prompt is %s; %d kit prompts seen)", h.src or "none yet",
    EK.prompt.last_kind == "ek" and "the kit's" or (EK.prompt.last_kind == "plain" and "not the kit's" or "unknown"),
    EK.prompt.count or 0))
  EK.echo(string.format("Last room: %s %s (%s)   queued move: %s   refused %d, dropped %d",
    h.vnum or "?", h.name or "?", h.area or "?", pending_moves() or "none", Mp.cancelled or 0, Mp.dropped or 0))
  if Mp.msdp and Mp.msdp.vnum then EK.echo("MSDP room: " .. tostring(Mp.msdp.vnum) .. " " .. tostring(Mp.msdp.name or "")) end
  if EK.prompt.last_kind ~= "ek" then
    EK.warn("The kit's prompt is not active: the map follows room titles only. 'ek setup' sets it.")
  end
end

function Mp.note(text)
  local id = Mp.available() and azmud.map.current()
  if not id then EK.warn("The mapper does not know where you are."); return end
  azmud.map.setprop(id, "note", text)
  EK.echo("Note saved on room " .. tostring(Mp.here.vnum) .. ".")
end

function Mp.reset_link()
  Mp.sent, Mp.block, Mp.pending, Mp.walk = {}, { lines = 0 }, nil, nil
end

function Mp.init()
  Mp.created = {}
  Mp.queue_seen = nil
  Mp.reset_link()
  -- moves queued before this load were never answered for the kit (0.1.0, or a reload mid-walk): drop them, so the
  -- first room is not paired with an old move
  if Mp.available() then pcall(azmud.map.cancelmove, true) end
  EK.listen("connect", function()
    Mp.samples, Mp.ring, Mp.done_vnum, Mp.here = {}, {}, nil, {}
    Mp.reset_link()
  end)
  EK.listen("login", Mp.reset_link)
  EK.listen("in_game", Mp.reset_link)
  EK.listen("input", Mp.on_input)
  EK.listen("prompt", Mp.on_prompt)
  EK.listen("plain_prompt", Mp.on_plain_prompt)
  EK.listen("line", Mp.on_line)
  EK.every("mapsync", 2, Mp.tick)

  EK.trigger("room_title", [[^(.*\(Id\s+\d+\).*)$]], function(line) Mp.on_title(line) end)
  EK.trigger("room_exits", [[^(.*\[Exits:.*\].*)$]], function(line) Mp.on_exits_line(line) end)
  EK.trigger("room_passed", [[^You have passed into (.+)\.$]], function(area) Mp.passed_into = U.trim(area) end)
  EK.on("onRoomCreate", function(key)
    local id = U.int(key)
    if id then Mp.created[id] = true end
  end)

  EK.alias("mgo", function(t) if t == "" then EK.warn("mgo <vnum | room name>") else Mp.go(t) end end)
  EK.alias("rt", function(area)
    if area == "" then EK.warn("rt <area name>  (Erion's runto)"); return end
    azmud.send("runto " .. area)
  end)
  EK.alias("mwhere", function() Mp.where() end)
  EK.alias("mnote", function(text) if text ~= "" then Mp.note(text) else EK.warn("mnote <text>") end end)
  EK.alias("mstop", function()
    Mp.walk_end("you stopped it")
    pcall(zs.cmd.stop)
    azmud.send("stop")
  end)
end

return Mp
