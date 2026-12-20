-- The Erion map in Mudlet: Mudlet's own mapper, with room id = Erion vnum.
--
-- Where you are comes from the kit's prompt (%R vnum, %r room name, %B area, %e exits) on every prompt, so the map is
-- never lost. A room seen for the first time is created next to the room you came from (the move Erion answered with
-- this prompt), with exit stubs for the exits the prompt lists. The community map (12,435 rooms, 166 areas) is
-- imported once on first start; your own rooms are never overwritten.
--
--   mgo <vnum|room name>   walk there, one step per confirmed room     mstop   stop walking
--   rt <area>              Erion's runto                               mwhere  where the map thinks you are
--   mnote <text>           a note on this room                         ek map  status; ek mapimport re-imports
--   ek map show            open Mudlet's map window again (it opens by itself at every start; 'map.window' setting)
-- Double-clicking a room on Mudlet's map walks there the same way.
local Mp = EK.keep("mapper_mudlet")
local U = EK.util

Mp.sent = Mp.sent or {}          -- commands sent and not yet answered, oldest first: { dir, ts, cmd }
Mp.block = Mp.block or { lines = 0 }
Mp.here = Mp.here or nil         -- { vnum, name, area }
Mp.walk = Mp.walk or nil
Mp.created = Mp.created or 0

local SHORT = { n = "n", north = "n", e = "e", east = "e", s = "s", south = "s", w = "w", west = "w", u = "u", up = "u",
                d = "d", down = "d", ne = "ne", northeast = "ne", nw = "nw", northwest = "nw", se = "se",
                southeast = "se", sw = "sw", southwest = "sw" }
local LONG = { n = "north", e = "east", s = "south", w = "west", u = "up", d = "down", ne = "northeast",
               nw = "northwest", se = "southeast", sw = "southwest" }
local REV = { n = "s", s = "n", e = "w", w = "e", u = "d", d = "u", ne = "sw", sw = "ne", nw = "se", se = "nw" }
local OFFSET = { n = { 0, 1, 0 }, s = { 0, -1, 0 }, e = { 1, 0, 0 }, w = { -1, 0, 0 }, u = { 0, 0, 1 }, d = { 0, 0, -1 },
                 ne = { 1, 1, 0 }, nw = { -1, 1, 0 }, se = { 1, -1, 0 }, sw = { -1, -1, 0 } }
Mp.MAPFILE = "erionkit/erion_map.tsv"

local function H_home() return (getMudletHomeDir():gsub("\\", "/")) end

-- 0.9.44: rooms the map renamed "darkness" while you were blind get their name back from the community map
function Mp.fix_darkness_names()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:darkness0944'") then return end
  local want = {}
  for _, r in ipairs(EK.db.query("SELECT vnum FROM rooms_seen WHERE lower(name) = 'darkness'") or {}) do
    want[tonumber(r.vnum)] = true
  end
  local n = 0
  if next(want) then
    local f = io.open(H_home() .. "/" .. Mp.MAPFILE, "r")
    if f then
      for line in f:lines() do
        local v, name = line:match("^R\t(%d+)\t[^\t]*\t[^\t]*\t[^\t]*\t[^\t]*\t(.-)%s*$")
        v = tonumber(v)
        if v and want[v] and roomExists(v) and U.lower(getRoomName(v) or "") == "darkness" then
          setRoomName(v, name)
          EK.db.exec("UPDATE rooms_seen SET name = " .. EK.db.q(name) .. " WHERE vnum = " .. v)
          n = n + 1
        end
      end
      f:close()
    end
  end
  EK.db.upsert("meta", { k = "migr:darkness0944", v = tostring(n) }, { "k" }, "v = excluded.v")
  if n > 0 then EK.events.record("map_fix", "darkness names", string.format("%d rooms named again", n)) end
end

function Mp.available() return true end

-- ------------------------------------------------------------------ commands sent, answers received

function Mp.on_input(cmd)
  local t = U.trim(cmd)
  Mp.sent[#Mp.sent + 1] = { dir = SHORT[U.lower(t)], ts = U.now(), cmd = t }
  if #Mp.sent > 200 then table.remove(Mp.sent, 1) end
end

function Mp.on_line(text)
  local b = Mp.block
  if b.lines == 0 then b.unasked = (text == "") end
  b.lines = b.lines + 1
  if b.lines <= 120 then
    b.text = b.text or {}
    b.text[#b.text + 1] = text
  end
end

-- The command Erion is answering right now (nil while unasked text arrives).
function Mp.answering()
  if Mp.block.lines > 0 and Mp.block.unasked then return nil end
  local e = Mp.sent[1]
  return e and e.cmd or nil
end

-- Answers that begin with an empty line although you asked for them (live, 10 hours of cull: aff 111 of 114, inventory
-- 83 of 88, look 80 of 87, eq 58 of 62), known by a line only that answer has. Read as unasked they left their command
-- waiting, every prompt after that answered the command before its own, and cull, which acts when nothing waits,
-- sat out a 15 s timeout after nearly every command: 4.6% of its time was fights.
local BLANK_ANSWERS = {
  { cmds = { look = true, l = true }, marks = { "%[Exits:" } },
  { cmds = { eq = true, equipment = true }, marks = { "^You are wearing:" } },
  { cmds = { i = true, inv = true, inventory = true }, marks = { "^You are carrying:", "^%[Searching for keyword" } },
  { cmds = { aff = true, affects = true, affect = true }, marks = { "%sL%.%d+%s*:", "^You are affected", "not affected" } },
}
Mp.STALE = 8        -- a command this old that no prompt answered will not be answered any more

local function blank_answer(b)
  for i = 1, math.min(4, #Mp.sent) do
    local word = U.lower(Mp.sent[i].cmd or ""):match("^(%S+)")
    for _, g in ipairs(BLANK_ANSWERS) do
      if word and g.cmds[word] then
        for _, l in ipairs(b.text or {}) do
          for _, m in ipairs(g.marks) do
            if l:find(m) then return i end
          end
        end
      end
    end
  end
  return nil
end

-- What Erion says by itself, between answers: channels and info ("[Levels] Ruri is now a level 63 Mage."), tells
-- and says, the time of day and the weather, regeneration zones, mobs coming and going, buffs wearing off.
Mp.UNSOLICITED = { "^%[[%a%s%-']+%]", "^%(%a[%a%s]*%)", " tells you", " tells the group", " says '", " says, '", " yells",
  " shouts", " whispers", " chats", " gossips", " auctions", "^you sense ", "^the sun ", "^the stars ", "^dawn ",
  "^the day ", "^the night ", "^the sky ", "^it starts to ", "^it stops ", "^the rain ", "^lightning ", "^thunder ",
  " leaves %a+%.$", " arrives from ", " has arrived", "^you are hungry", "^you are thirsty", "wears off", "fades from",
  "^you are no longer ", "^you feel ", " is now a level ", "^info:", "^%*%*%*", "^saving", "^welcome back",
  -- (out-of-combat lines seen live with a prompt of their own)
  "^quest: ", "^zzz", "^the light sears", "blindness clears", "^the new day", "^your rage ", " vanishes", "^a ray of light",
  "^you are filled with" }
local function unsolicited(b)
  for _, l in ipairs(b.text or {}) do
    local t = U.lower(U.trim(l))
    if t ~= "" then
      for _, p in ipairs(Mp.UNSOLICITED) do if t:find(p) then return true end end
    end
  end
  return false
end
Mp.unsolicited = unsolicited

-- At every prompt: the block it ends answered the oldest command, unless it began with an empty line (and is not one
-- of the answers above). Out of a fight, a block that begins with an empty line but holds nothing Erion says by
-- itself is the oldest command's answer too (live: 'look eye' was answered "\nA blood shot eye that looks half mad.",
-- stayed waiting, and every move after it was paired one off: "Alas, you cannot go south." for a north). Commands too
-- old to be answered are dropped first, so one missed answer costs at most Mp.STALE seconds instead of delaying
-- everything after it.
local function end_block()
  local b = Mp.block
  Mp.block = { lines = 0 }
  Mp.last_block = b
  local t = U.now()
  while Mp.sent[1] and t - Mp.sent[1].ts > Mp.STALE do table.remove(Mp.sent, 1) end
  local e
  if b.unasked then
    local i = blank_answer(b)
    if not i then
      local fighting = EK.state and EK.state.fighting and EK.state.fighting()
      if fighting or not Mp.sent[1] or unsolicited(b) or #(b.text or {}) <= 1 then return nil end
      i = 1
    end
    for _ = 1, i - 1 do table.remove(Mp.sent, 1) end
    e = table.remove(Mp.sent, 1)
  else
    e = table.remove(Mp.sent, 1)
  end
  if e then EK.emit("answered", e.cmd, b) end
  return e
end

-- a block that shows a room (it has the exits line): moving, looking, being moved
local function room_text(b)
  for _, l in ipairs(b.text or {}) do
    if l:find("%[Exits:") then return b.text end
  end
  return nil
end

-- ------------------------------------------------------------------ the map

local function area_id(name)
  local t = getAreaTable() or {}
  if t[name] then return t[name] end
  local id = addAreaName(name)
  return id
end

-- sure: the block showed exactly one room and Erion's own "You glide east." named the direction. Otherwise an exit
-- that already leads to another room is left alone: live, Erion answered two moves with one prompt, the kit paired
-- the second room with the first direction, and 1684 east (Destroyed Garden Plot) was rewritten to the Elder's
-- Dwelling two rooms away, so 'ek chores' walked into the garden plot.
local function link(from, to, dir, sure)
  local ex = getRoomExits(from) or {}
  local cur = ex[LONG[dir]]
  if cur == to then return end
  if cur and cur ~= to and roomExists(cur) and not sure then
    EK.events.record("map_conflict", from .. ":" .. dir, "kept " .. cur .. ", not " .. to)
    return
  end
  if cur and cur ~= to then EK.events.record("map_relink", from .. ":" .. dir, cur .. " -> " .. to) end
  setExit(from, to, dir)
end

-- Does a block (with no room in it) say a move was refused? Erion's "Alas, you cannot go west." and the usual reasons.
local REFUSE = { "^alas, you cannot go", "^you lack the key", "^no way!", "^you can't", "^you cannot", "too exhausted", "^you are dreaming",
                 "^in your dreams", "^nah", "is closed", "^you need ", "^you are too ", "^you'd ", "^maybe you should",
                 "^you are not able", "^you failed", "^you aren't able", "^it's too ", "^you're too ",
                 "blocks the way", "blocks you from going" }
function Mp.refusal(b)
  for _, l in ipairs((b and b.text) or {}) do
    local t = U.lower(U.trim(l))
    if t ~= "" then
      for _, p in ipairs(REFUSE) do if t:find(p) then return true end end
    end
  end
  return false
end

-- How many rooms a block showed, and the directions Erion said you moved ("You glide east.", "You walk north.")
local function block_moves(b)
  local rooms, dirs = 0, {}
  for _, l in ipairs((b and b.text) or {}) do
    if l:find("%[Exits:") then rooms = rooms + 1 end
    local w = l:match("^You %a+ (%a+)%.%s*$")
    if w and SHORT[U.lower(w)] then dirs[#dirs + 1] = SHORT[U.lower(w)] end
  end
  return rooms, dirs
end
Mp.block_moves = block_moves

function Mp.enter(vnum, st, prev, dir, sure)
  local area = (st.area and st.area ~= "") and st.area or "Erion"
  local created = false
  if not roomExists(vnum) then
    addRoom(vnum)
    created = true
    Mp.created = Mp.created + 1
    local aid = area_id(area)
    setRoomArea(vnum, aid)
    local x, y, z = 0, 0, 0
    if prev and dir and OFFSET[dir] and roomExists(prev) and getRoomArea(prev) == aid then
      local px, py, pz = getRoomCoordinates(prev)
      local o = OFFSET[dir]
      x, y, z = px + o[1], py + o[2], pz + o[3]
    end
    setRoomCoordinates(vnum, x, y, z)
  end
  -- blind (live): the prompt calls every room "darkness" with "none" for exits: the map keeps what it knew
  local blind = U.lower(st.room or "") == "darkness" and EK.state.blind and EK.state.blind()
  if not blind and st.room and st.room ~= "" and getRoomName(vnum) ~= st.room then setRoomName(vnum, st.room) end
  local exits = getRoomExits(vnum) or {}
  local listed = {}
  for _, d in ipairs(blind and {} or st.exits or {}) do
    local s = SHORT[d]
    if s then
      listed[s] = true
      if not exits[LONG[s]] then setExitStub(vnum, s, true) end
    end
  end
  if dir and prev and prev ~= vnum and roomExists(prev) then
    link(prev, vnum, dir, sure)
    local back = REV[dir]
    if back and listed[back] and not exits[LONG[back]] then link(vnum, prev, back, false) end
  end
  Mp.here = { vnum = vnum, name = st.room, area = area }
  centerview(vnum)
  if created or dir then updateMap() end
  if Mp.created >= 25 then Mp.created = 0; saveMap() end
  local now = U.now()
  if blind then
    Mp.here = { vnum = vnum, name = getRoomName(vnum), area = area }
    EK.emit("room", Mp.here, prev, dir)
    return
  end
  pcall(Mp.paint, vnum, st.sector)
  EK.db.upsert("rooms_seen", { vnum = vnum, name = st.room, area = area, sector = st.sector, exits = st.exits_raw,
    first = now, last = now, visits = 1 }, { "vnum" },
    "name = excluded.name, area = excluded.area, sector = excluded.sector, exits = excluded.exits, last = excluded.last, visits = visits + 1")
  EK.emit("room", Mp.here, prev, dir)
end

-- The move Erion's answer names ("You glide north.", "Alas, you cannot go south.", "...the door east...") is the
-- oldest one waiting in that direction; whatever was sent before it has had its answer already (taken for something
-- else). The queue is put back in step there, so one answer read wrong no longer pairs every move after it one off.
Mp.MOVERS = { flee = true, recall = true, runto = true, rt = true, enter = true, climb = true, swim = true, jump = true,
  follow = true, mission = true, portal = true, go = true, push = true, pull = true, ["return"] = true, home = true }
local function sync_to(want, e)
  if not want then return e end
  if e and e.dir == want then return e end
  for i, x in ipairs(Mp.sent) do
    if x.dir == want then
      local skipped = {}
      for _ = 1, i - 1 do skipped[#skipped + 1] = tostring(table.remove(Mp.sent, 1).cmd) end
      local found = table.remove(Mp.sent, 1)
      EK.events.record("move_resync", want, string.format("paired with %s; skipped %s", e and tostring(e.cmd) or "nothing",
        #skipped > 0 and table.concat(skipped, ", ") or "nothing"))
      return found
    end
  end
  return e
end
Mp.sync_to = sync_to

-- the direction a refusal names
local function refused_dir(b)
  for _, l in ipairs((b and b.text) or {}) do
    local t = U.lower(U.trim(l))
    local d = t:match("^alas, you cannot go (%a+)") or t:match("^you lack the key on your keyring to unlock the door (%a+)")
      or t:match("blocks you from going (%a+)")
    if d and SHORT[d] then return SHORT[d] end
  end
  return nil
end

-- the exits a prompt lists, as a set of long names
local function exit_set(st)
  local s = {}
  for _, d in ipairs(st.exits or {}) do s[d] = true end
  return s
end

-- openers.lua: in the same room, a command answered by a prompt that lists an exit the prompt before did not opened a
-- hidden way ('part bushes', live: exits "s" -> "Ns"). Not in the dark or blind (exits come back with sight).
local function way_opened(last, vnum, st, e)
  if not (last and last.vnum == vnum and e and e.cmd and not e.dir and EK.openers) then return end
  if not next(last.set) or last.name == "darkness" or U.lower(st.room or "") == "darkness" then return end
  if EK.state.blind and EK.state.blind() then return end
  local gained = {}
  for d in pairs(exit_set(st)) do if not last.set[d] then gained[#gained + 1] = d end end
  if #gained > 0 then EK.openers.on_gained(vnum, gained, e.cmd, Mp.last_block) end
end

function Mp.on_prompt(st)
  local e = end_block()
  local lines = room_text(Mp.last_block)
  local vnum = st.vnum
  if not vnum or vnum <= 0 then return end
  local prev = Mp.here and Mp.here.vnum
  local last = Mp.last_exits
  Mp.last_exits = { vnum = vnum, set = exit_set(st), name = U.lower(st.room or "") }
  if prev == vnum then
    pcall(way_opened, last, vnum, st, e)
    local rd = refused_dir(Mp.last_block)
    if rd then e = sync_to(rd, e) end
    if e and e.dir then
      if Mp.refusal(Mp.last_block) then
        Mp.refused(vnum, e.dir, Mp.last_block)
        if Mp.walk then Mp.walk_end("a step was refused") end
      else
        -- not the move's answer: live, "You sense increased health recovery rates in Wild Walk." came with a prompt of
        -- its own, the walk took it for a refusal, ended, walked again and went a room too far. The move still waits.
        table.insert(Mp.sent, 1, e)
      end
    end
    if lines then EK.emit("roomtext", lines, vnum, false) end
    return
  end
  -- which direction took you here: Erion's own move line when the block shows one room; the oldest sent command
  -- only when Erion printed no move line; nothing when the block holds two rooms (answers without a prompt between)
  local rooms, said = block_moves(Mp.last_block)
  -- a block with two rooms answered two moves: the second one's entry is spent too (pairing stays in step)
  for _ = 2, rooms do
    if Mp.sent[1] and Mp.sent[1].dir then table.remove(Mp.sent, 1) else break end
  end
  local dir, sure = nil, false
  if rooms <= 1 then
    if #said == 1 then
      dir, sure = said[1], (rooms == 1)
      -- the queue in step with the move Erion named, unless a command of yours moved you itself (flee, recall, ...)
      local verb = e and U.lower(e.cmd or ""):match("^(%S+)") or ""
      if not Mp.MOVERS[verb] then e = sync_to(dir, e) end
    elseif #said == 0 then dir = e and e.dir or nil end
  end
  Mp.enter(vnum, st, prev, dir, sure)
  if lines then EK.emit("roomtext", lines, vnum, true) end
  Mp.walk_on(vnum)
end

-- A move Erion refused (the prompt came back in the same room). Logged (events: move_refused) with Erion's answer;
-- an exit refused 3 times for a reason other than your position (fighting, asleep, stunned...) is locked on the map,
-- so walks and cull route around it ('ek map refused' lists them; unlock it in Mudlet's map to retry).
-- Only Erion's "Alas, you cannot go south." counts (seen live); any other answer belonged to another command (the
-- live log had "You consume the corpse..." and "...turns blue and shivers" paired with moves) and is logged apart.
function Mp.refused(vnum, dir, block)
  local why = ""
  for _, l in ipairs((block and block.text) or {}) do
    if U.trim(l) ~= "" then why = U.trim(l); break end
  end
  -- live: 44 of 163 "Alas, you cannot go north." answers were paired with another move (logged as west): the
  -- direction in the answer has to be the one sent
  local said = U.lower(why):match("^alas, you cannot go (%a+)")
  -- a locked door you hold no key for (live, Enchanted Falls' Cliff Ledge, 5922: 'e' every 10 s for a global junkyard
  -- object, "You lack the key on your keyring to unlock the door east from here." each time): locked on the map at
  -- once, so walks go round it or give the room up
  local keyless = U.lower(why):match("^you lack the key on your keyring to unlock the door (%a+)")
  if keyless then said = keyless end
  -- an obstacle that names no direction (live, Nhe'Syri Village's tunnel, 23825: "A giant boulder blocks the way
  -- through the tunnel."): only a move gets that answer, so it is the step sent; 3 of them lock the exit
  if not said and U.lower(why):find("blocks the way") then said = U.lower(dir) end
  -- a mob guarding an exit (live, UnderDark South: "Dryad of decay blocks you from going west." and the global
  -- junkyard walk tried it again for 7 minutes): the exit is locked on the map for 10 minutes
  local guard = U.lower(why):match("blocks you from going (%a+)")
  if guard and SHORT[guard] == SHORT[U.lower(dir)] then
    EK.events.record("move_guarded", vnum .. ":" .. dir, why)
    if pcall(lockExit, vnum, dir, true) then
      azmud.after(600, function() pcall(lockExit, vnum, dir, false) end)
    end
    if Mp.walk then Mp.walk_end("a mob guards the way") end
    return
  end
  if not said or SHORT[said] ~= SHORT[U.lower(dir)] then
    EK.events.record("move_unclear", vnum .. ":" .. dir, why)
    return
  end
  EK.events.record("move_refused", vnum .. ":" .. dir, why)
  if EK.hunt and EK.hunt.note_refused then EK.hunt.note_refused(vnum, SHORT[U.lower(dir)] or dir) end
  -- a hidden way (openers.lua) is refused whenever it is closed: never locked for that
  if EK.openers and EK.openers.get(vnum, dir) then return end
  if keyless then
    local ok = pcall(lockExit, vnum, dir, true)
    if ok then
      EK.events.record("exit_locked", vnum .. ":" .. dir, why)
      EK.echo(string.format("Map: the door %s of room %d needs a key you lack: locked on the map.", dir, vnum), "yellow")
    end
    return
  end
  if EK.state.fighting() then return end
  local row = EK.db.one("SELECT count(*) AS n FROM events WHERE kind = 'move_refused' AND detail = " .. EK.db.q(vnum .. ":" .. dir))
  if row and tonumber(row.n) >= 3 then
    local ok = pcall(lockExit, vnum, dir, true)
    if ok then EK.echo(string.format("Map: the exit %s of room %d was refused 3 times (%s): locked on the map.", dir, vnum, why ~= "" and why or "no answer"), "yellow") end
  end
end

-- 0.7.0: exits locked from answers that were not refusals are unlocked, and those entries moved out of the log
function Mp.fix_refused_locks()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:refused070'") then return end
  for _, r in ipairs(EK.db.query("SELECT detail, sum(CASE WHEN line LIKE 'Alas, you cannot go%' THEN 1 ELSE 0 END) AS alas, " ..
      "count(*) AS n FROM events WHERE kind = 'move_refused' GROUP BY detail") or {}) do
    local v, d = tostring(r.detail):match("^(%d+):(%a+)$")
    if v and tonumber(r.n) >= 3 and tonumber(r.alas) < 3 then pcall(lockExit, tonumber(v), d, false) end
  end
  EK.db.exec("UPDATE events SET kind = 'move_unclear' WHERE kind = 'move_refused' AND (line IS NULL OR line NOT LIKE 'Alas, you cannot go%')")
  EK.db.upsert("meta", { k = "migr:refused070", v = "1" }, { "k" }, "v = excluded.v")
end

-- 0.8.0: refusals whose answer named another direction move out of the count; exits locked on them are unlocked
function Mp.fix_refused_dirs()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:refused080'") then return end
  local before, bad = {}, {}
  for _, r in ipairs(EK.db.query("SELECT id, detail, line FROM events WHERE kind = 'move_refused'") or {}) do
    local d = tostring(r.detail):match(":(%a+)$")
    local said = U.lower(r.line or ""):match("^alas, you cannot go (%a+)")
    before[r.detail] = (before[r.detail] or 0) + 1
    if not d or not said or SHORT[said] ~= SHORT[U.lower(d)] then bad[#bad + 1] = tonumber(r.id) end
  end
  for i = 1, #bad, 200 do
    local ids = {}
    for j = i, math.min(i + 199, #bad) do ids[#ids + 1] = tostring(bad[j]) end
    EK.db.exec("UPDATE events SET kind = 'move_unclear' WHERE id IN (" .. table.concat(ids, ",") .. ")")
  end
  local unlocked = 0
  for detail, n in pairs(before) do
    if n >= 3 then
      local row = EK.db.one("SELECT count(*) AS n FROM events WHERE kind = 'move_refused' AND detail = " .. EK.db.q(detail))
      local v, d = tostring(detail):match("^(%d+):(%a+)$")
      if v and row and tonumber(row.n) < 3 then
        local ok, locked = pcall(hasExitLock, tonumber(v), d)
        if ok and locked then pcall(lockExit, tonumber(v), d, false); unlocked = unlocked + 1 end
      end
    end
  end
  EK.db.upsert("meta", { k = "migr:refused080", v = "1" }, { "k" }, "v = excluded.v")
  if #bad > 0 then
    EK.echo(string.format("Map: %d logged refusals named another direction; %d exit(s) locked on them unlocked.", #bad, unlocked), "yellow")
  end
end

-- 0.9.2: exits the old pairing wrote wrong. For rooms the community map knows, an exit it lists goes back to the room
-- it names; an exit it does not list is removed when Erion's own exit list for that room (rooms_seen) lacks it too.
local function seen_dirs(s)
  local out = {}
  s = U.lower(s or "")
  if s:find("%a%a%a") and (s:find("north") or s:find("south") or s:find("east") or s:find("west") or s:find("up")
      or s:find("down")) then
    for w in s:gmatch("%a+") do if SHORT[w] then out[SHORT[w]] = true end end
  else
    for ch in s:gmatch("%a") do if SHORT[ch] then out[SHORT[ch]] = true end end
  end
  return out
end
Mp.seen_dirs = seen_dirs

function Mp.repair_links()
  local f = io.open(H_home() .. "/" .. Mp.MAPFILE, "r")
  if not f then return nil end
  local tsv = {}
  for ln in f:lines() do
    local from, to, dir = ln:match("^X\t(%d+)\t(%d+)\t(%a+)%s*$")
    if from and SHORT[dir] then
      from = tonumber(from)
      tsv[from] = tsv[from] or {}
      tsv[from][SHORT[dir]] = tonumber(to)
    end
  end
  f:close()
  local seen = {}
  for _, r in ipairs(EK.db.query("SELECT vnum, exits FROM rooms_seen") or {}) do seen[tonumber(r.vnum)] = r.exits end
  local fixed, removed, notes = 0, 0, {}
  for from, dirs in pairs(tsv) do
    if roomExists(from) then
      for long, to in pairs(getRoomExits(from) or {}) do
        local d = SHORT[long]
        if d then
          local want = dirs[d]
          if want and want ~= to and roomExists(want) then
            setExit(from, want, d); fixed = fixed + 1
            if #notes < 8 then notes[#notes + 1] = from .. d .. ":" .. to .. "->" .. want end
          elseif not want and seen[from] and seen[from] ~= "" and not seen_dirs(seen[from])[d] then
            setExit(from, -1, d); removed = removed + 1
            if #notes < 8 then notes[#notes + 1] = from .. d .. ":" .. to .. " removed" end
          end
        end
      end
    end
  end
  if fixed + removed > 0 then saveMap(); updateMap() end
  return fixed, removed, table.concat(notes, " ")
end

function Mp.fix_links()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:links092'") then return end
  local fixed, removed, notes = Mp.repair_links()
  if fixed then
    EK.events.record("map_repair", fixed .. " exits restored, " .. removed .. " removed", notes)
    if fixed + removed > 0 then
      EK.echo(string.format("Map: %d exit(s) put back to the community map's rooms, %d removed (wrong links from moves " ..
        "Erion answered without a prompt between).", fixed, removed), "yellow")
    end
  end
  EK.db.upsert("meta", { k = "migr:links092", v = "1" }, { "k" }, "v = excluded.v")
end

function Mp.refused_report()
  local lines = { "Moves Erion refused (room:exit, times, last answer):" }
  for _, r in ipairs(EK.db.query("SELECT detail, count(*) AS n, max(line) AS why FROM events WHERE kind = 'move_refused' " ..
      "GROUP BY detail ORDER BY n DESC LIMIT 20") or {}) do
    local v, d = tostring(r.detail):match("^(%d+):(%a+)$")
    local locked = v and select(2, pcall(hasExitLock, tonumber(v), d))
    lines[#lines + 1] = string.format("  %-12s %3d  %s%s", r.detail, r.n, r.why or "", locked == true and "  [locked]" or "")
  end
  if #lines == 1 then lines[#lines + 1] = "  none" end
  U.show(lines, "cyan")
end

function Mp.on_msdp(var, value)
  if var ~= "ROOM_VNUM" then return end
  local v = tonumber(value)
  if v and not Mp.here and roomExists(v) then
    Mp.here = { vnum = v, name = getRoomName(v), area = getRoomAreaName(getRoomArea(v)) }
    centerview(v)
  end
end

-- ------------------------------------------------------------------ walking

function Mp.walk_end(why)
  if not Mp.walk then return end
  local w = Mp.walk
  Mp.walk = nil
  if why and not w.quiet then EK.warn("Walk stopped: " .. why .. ".") end
  EK.emit("walk_end", w, why)
  return w
end

local function step()
  local w = Mp.walk
  if not w then return end
  local d = w.dirs[w.i]
  if not d then
    Mp.walk = nil
    if not w.quiet then EK.echo("Arrived: " .. tostring(getRoomName(w.target) or w.target) .. " (" .. tostring(w.target) .. ").") end
    EK.emit("walk_end", w, nil)
    return
  end
  -- a hidden way (openers.lua): the walk stops before it; the command that opens it is yours to send
  local here = Mp.here and Mp.here.vnum
  local o = here and EK.openers and EK.openers.get and EK.openers.get(here, d)
  if o and not (EK.openers.is_open and EK.openers.is_open(here, d)) then
    local target = w.target
    Mp.walk_end("a hidden way: '" .. o.cmd .. "' opens it")
    local text = string.format("the way %s opens with '%s': send it, then walk on (mgo %s)", d, o.cmd, tostring(target))
    if EK.phrases and EK.phrases.link then EK.phrases.link(text, o.cmd) else EK.echo(text, "bold yellow") end
    return
  end
  w.sent = U.now()
  azmud.send(d)
end

-- A walk set aside for a stop on the way: no walk_end. Mp.walk_resume goes on to its target from where you are.
function Mp.walk_pause(why)
  local w = Mp.walk
  if not w then return nil end
  Mp.walk = nil
  EK.events.record("walk_pause", tostring(w.target), why)
  return w
end

function Mp.walk_resume(w)
  if not w or Mp.walk then return false end
  local here = Mp.here and Mp.here.vnum
  if here and here == w.target then
    if not w.quiet then EK.echo("Arrived: " .. tostring(getRoomName(w.target) or w.target) .. " (" .. tostring(w.target) .. ").") end
    EK.emit("walk_end", w, nil)
    return true
  end
  if not (here and w.target and getPath(here, w.target)) then
    EK.emit("walk_end", w, "no way on after the stop")
    return false
  end
  Mp.walk_path(rawget(_G, "speedWalkDir") or {}, rawget(_G, "speedWalkPath") or {}, w.target, w.quiet)
  if Mp.walk then
    for k, v in pairs(w) do
      if k ~= "dirs" and k ~= "path" and k ~= "i" and k ~= "sent" then Mp.walk[k] = v end
    end
  end
  return true
end

-- every new room: the next step when it is the room the path expected
function Mp.walk_on(vnum)
  local w = Mp.walk
  if not w then return end
  -- the room expected, or one further along the path (two steps answered with one prompt)
  local at
  for k = w.i, #w.path do if w.path[k] == vnum then at = k; break end end
  if at then
    w.i = at + 1
    step()
  else
    Mp.walk_end("you are off the path (room " .. vnum .. ")")
  end
end

-- a fight on the way ends the walk (live: a swordbat attacked in an abandoned mine, wimpy fled her west, which was
-- the walk's next step, and the walk went on west into more of them; death a second later)
function Mp.on_fight_start()
  if Mp.walk then Mp.walk_end("attacked on the way") end
end

function Mp.walk_path(dirs, path, target, quiet, user)
  if not dirs or #dirs == 0 then EK.warn("No path."); return end
  local d, p = {}, {}
  for i, v in ipairs(dirs) do d[i] = v end
  for i, v in ipairs(path) do p[i] = tonumber(v) end
  -- a walk is yours when you started it (a key within assist.window): its steps go on, and nothing else follows
  local mine = (EK.assist and EK.assist.recent and EK.assist.recent()) or false
  Mp.walk = { dirs = d, path = p, i = 1, target = target or p[#p], quiet = quiet, user = mine }
  if not quiet then
    EK.echo(string.format("Walking %d steps to %s.", #d, tostring(getRoomName(Mp.walk.target) or Mp.walk.target)))
  end
  step()
end

-- Mudlet's map: double-click (gotoRoom) raises doSpeedWalk with the path in speedWalkDir / speedWalkPath
function Mp.speedwalk()
  if EK.assist and EK.assist.key then EK.assist.key() end         -- a double-click on the map is yours
  Mp.walk_path(rawget(_G, "speedWalkDir") or {}, rawget(_G, "speedWalkPath") or {})
end

function Mp.find(what)
  what = U.trim(what or "")
  local v = tonumber(what)
  if v then return roomExists(v) and v or nil end
  if what == "" then return nil end
  local hits = searchRoom(what) or {}
  local best, bestd
  local here = Mp.here and Mp.here.vnum
  for id, name in pairs(hits) do
    local exact = U.lower(name) == U.lower(what)
    local score = exact and 0 or 1
    if not best or score < bestd then best, bestd = tonumber(id), score end
  end
  return best
end

-- every room a name matches: the exact name (any case) when some room has it, else the rooms whose name has it
function Mp.find_all(what)
  what = U.trim(what or "")
  if what == "" or tonumber(what) then return {} end
  local hits = searchRoom(what) or {}
  local exact, part = {}, {}
  for id, name in pairs(hits) do
    id = tonumber(id)
    if id then
      if U.lower(name) == U.lower(what) then exact[#exact + 1] = id else part[#part + 1] = id end
    end
  end
  local out = #exact > 0 and exact or part
  table.sort(out)
  return out
end

-- groups of rooms joined by exits among themselves: { { rooms = {..}, links = { [v] = { "e 1302", ... } } } }
function Mp.clusters(list)
  local set = {}
  for _, v in ipairs(list) do set[v] = true end
  local links, seen, groups = {}, {}, {}
  for _, v in ipairs(list) do
    links[v] = {}
    local ok, ex = pcall(getRoomExits, v)
    local ds = {}
    for dir, to in pairs(ok and ex or {}) do
      to = tonumber(to)
      if to and set[to] and to ~= v then ds[#ds + 1] = { d = SHORT[U.lower(dir)] or dir, to = to } end
    end
    table.sort(ds, function(a, b) return a.to < b.to end)
    for _, x in ipairs(ds) do links[v][#links[v] + 1] = x end
  end
  for _, v in ipairs(list) do
    if not seen[v] then
      local g, q, h = {}, { v }, 1
      seen[v] = true
      while q[h] do
        local x = q[h]; h = h + 1
        g[#g + 1] = x
        for _, l in ipairs(links[x]) do
          if not seen[l.to] then seen[l.to] = true; q[#q + 1] = l.to end
        end
        -- an exit into x from a room of the set (one-way exits count both ways for "next to each other")
        for _, y in ipairs(list) do
          if not seen[y] then
            for _, l in ipairs(links[y]) do if l.to == x then seen[y] = true; q[#q + 1] = y; break end end
          end
        end
      end
      table.sort(g)
      groups[#groups + 1] = { rooms = g }
    end
  end
  table.sort(groups, function(a, b) return #a.rooms > #b.rooms end)
  return groups, links
end

-- 'mgo <name>' with several rooms of that name: each with its zone and steps, grouped by the exits between them
function Mp.list_matches(what, list, here)
  local groups, links = Mp.clusters(list)
  local steps, routes = {}, {}
  if EK.hunt and EK.hunt.path_to then
    local want = {}
    for _, v in ipairs(list) do want[v] = true end
    if want[here] then steps[here], routes[here] = 0, { dirs = {}, path = {} }; want[here] = nil end
    for _ = 1, math.min(#list, 12) do
      local to, dirs, path = EK.hunt.path_to(here, function(id) return want[id] == true end, 900)
      if not to then break end
      steps[to], routes[to] = #dirs, { dirs = dirs, path = path }
      want[to] = nil
    end
  end
  local function area(v)
    local ok, an = pcall(function() return getRoomAreaName(getRoomArea(v)) end)
    return ok and an or "?"
  end
  local lines = { string.format("mgo: %d rooms called '%s', in %d group%s of rooms next to each other:", #list,
    tostring(getRoomName(list[1]) or what), #groups, #groups == 1 and "" or "s") }
  for gi, g in ipairs(groups) do
    if gi > 12 then lines[#lines + 1] = string.format("  ... %d more groups", #groups - 12); break end
    local near
    for _, v in ipairs(g.rooms) do if steps[v] and (not near or steps[v] < steps[near]) then near = v end end
    lines[#lines + 1] = string.format("  group %d: %d room%s in %s%s", gi, #g.rooms, #g.rooms == 1 and "" or "s", area(g.rooms[1]),
      near and string.format(", nearest %d (%d steps)", near, steps[near]) or "")
    for i, v in ipairs(g.rooms) do
      if i > 16 then lines[#lines + 1] = string.format("    ... %d more", #g.rooms - 16); break end
      local nb = {}
      for _, l in ipairs(links[v] or {}) do nb[#nb + 1] = l.d .. " " .. l.to end
      lines[#lines + 1] = string.format("    %-7d%s%s", v, #nb > 0 and ("next to: " .. table.concat(nb, ", ")) or "next to none of them",
        steps[v] and string.format("  (%d steps)", steps[v]) or "")
    end
  end
  return lines, steps, routes
end

function Mp.go(what)
  local here = Mp.here and Mp.here.vnum
  if not here then EK.warn("The map does not know where you are yet (wait for a prompt)."); return end
  -- several rooms of that name: listed, grouped by adjacency, and the nearest one walked to
  local all = Mp.find_all(what)
  if #all > 1 then
    local lines, steps, routes = Mp.list_matches(what, all, here)
    local best
    for _, v in ipairs(all) do if steps[v] and (not best or steps[v] < steps[best]) then best = v end end
    if best then lines[#lines + 1] = string.format("walking to the nearest, %d (%d steps); 'mgo <number>' for another.", best, steps[best]) end
    U.show(lines, "cyan")
    if best == here then EK.echo("You are there."); return end
    if best and routes[best] then return Mp.walk_path(routes[best].dirs, routes[best].path, best) end
    if not best then EK.warn("none of them is reachable by the kit's safe paths: 'mgo <number>' for one.") end
    return
  end
  local to = Mp.find(what)
  if not to then EK.warn("No room matches '" .. tostring(what) .. "'."); return end
  if to == here then EK.echo("You are there."); return end
  if not getPath(here, to) then EK.warn("No known path from " .. here .. " to " .. to .. "."); return end
  Mp.walk_path(speedWalkDir, speedWalkPath, to)
end

function Mp.tick()
  local w = Mp.walk
  if w and w.sent and U.now() - w.sent > 8 then Mp.walk_end("no room came back for the last step") end
  local t = U.now()
  for i = #Mp.sent, 1, -1 do if t - Mp.sent[i].ts > 30 then table.remove(Mp.sent, i) end end
end

-- ------------------------------------------------------------------ community map import

function Mp.import(quiet)
  local path = H_home() .. "/" .. Mp.MAPFILE
  local f = io.open(path, "r")
  if not f then if not quiet then EK.warn("No community map at " .. path) end; return 0 end
  local t0 = os.clock()
  local areas, added, links, kept = {}, 0, 0, 0
  for ln in f:lines() do
    local kind, rest = ln:match("^(%u)\t(.*)$")
    if kind == "A" then
      local zid, name = rest:match("^(%d+)\t(.*)$")
      areas[tonumber(zid)] = area_id(name)
    elseif kind == "R" then
      local vnum, zid, x, y, z, name = rest:match("^(%d+)\t(%d+)\t(%-?%d+)\t(%-?%d+)\t(%-?%d+)\t(.*)$")
      vnum = tonumber(vnum)
      if vnum and not roomExists(vnum) then
        addRoom(vnum)
        setRoomArea(vnum, areas[tonumber(zid)])
        setRoomCoordinates(vnum, tonumber(x), tonumber(y), tonumber(z))
        setRoomName(vnum, name)
        added = added + 1
      elseif vnum then
        kept = kept + 1
      end
    elseif kind == "X" then
      local from, to, dir = rest:match("^(%d+)\t(%d+)\t(.*)$")
      from, to = tonumber(from), tonumber(to)
      if from and to and roomExists(from) and roomExists(to) then
        if LONG[dir] then
          local ex = getRoomExits(from) or {}
          if not ex[LONG[dir]] then setExit(from, to, dir); links = links + 1 end
        elseif dir ~= "" then
          addSpecialExit(from, to, dir)
          links = links + 1
        end
      end
    end
  end
  f:close()
  saveMap()
  updateMap()
  EK.db.upsert("meta", { k = "map.imported", v = os.date("!%Y-%m-%dT%H:%M:%SZ") }, { "k" }, "v = excluded.v")
  EK.echo(string.format("Community map imported: %d rooms added, %d exits, %d rooms you already had kept (%.1fs).",
    added, links, kept, os.clock() - t0))
  return added
end

-- ------------------------------------------------------------------ status, notes

function Mp.where()
  local h = Mp.here
  if not h then EK.warn("The map does not know where you are yet."); return end
  EK.echo(string.format("Room %d: %s (%s)", h.vnum, tostring(h.name), tostring(h.area)))
end

function Mp.status()
  local h = Mp.here
  local n = 0
  for _ in pairs(getRooms() or {}) do n = n + 1 end
  local lines = {
    string.format("Map: Mudlet's own, %d rooms; you are %s", n,
      h and string.format("in %d %s (%s)", h.vnum, tostring(h.name), tostring(h.area)) or "not located yet"),
    "Location source: the kit's prompt (" .. (EK.prompt.last_kind == "ek" and "active" or "not seen yet: 'ek setup'") .. ")",
    string.format("Commands waiting for an answer: %d%s", #Mp.sent, Mp.walk and string.format("; walking, step %d of %d", Mp.walk.i, #Mp.walk.dirs) or ""),
  }
  U.show(lines, "cyan")
end

function Mp.note(text)
  local h = Mp.here
  if not h then EK.warn("Not located yet."); return end
  setRoomUserData(h.vnum, "note", text)
  EK.echo("Note kept on room " .. h.vnum .. ".")
end

-- Mudlet's map window. It is opened at every start (Mudlet puts it back where you left it); the first time it is
-- docked on the side 'map.window' names (right by default). 'ek set map.window off' leaves it to you, 'ek map show'
-- brings it back after you closed it.
local AREAS = { right = "r", left = "l", top = "t", bottom = "b", float = "f", floating = "f", r = "r", l = "l", t = "t", b = "b", f = "f" }

function Mp.show_window(forced)
  local mode = U.lower(EK.settings.get("map.window") or "right")
  if mode == "off" and not forced then return end
  local area = AREAS[mode] or "r"
  local docked = EK.db.one("SELECT v FROM meta WHERE k = 'map.docked'")
  local ok, res, err
  if docked and not forced then
    ok, res, err = pcall(openMapWidget)
  else
    ok, res, err = pcall(openMapWidget, area)
    if ok and res then EK.db.upsert("meta", { k = "map.docked", v = area }, { "k" }, "v = excluded.v") end
  end
  if not ok or not res then
    EK.warn("Mudlet did not open its map window: " .. tostring(err or res))
    return false
  end
  if Mp.here and roomExists(Mp.here.vnum) then centerview(Mp.here.vnum) end
  return true
end

-- ------------------------------------------------------------------ the map's look
-- You: "check on map and make prettier and more useful. add legend (dynamically updating based on what is in the
-- zone)". Rooms you have walked through take the colour of their terrain (the prompt's sector); rooms you have not
-- seen yet are a quiet grey instead of Mudlet's default red, so the map shows what you know. A legend sits in the
-- map's corner (Mudlet's map info, "ErionKit"): the zone's levels and the kit's verdict on it, the place letters
-- there are in the zone shown, its terrains, and where you died in it. 'ek map legend' prints the colours.
local TERRAIN = {
  -- id, rgb, sectors
  { 301, { 58, 122, 58 }, { "forest", "trees", "woods" } },
  { 302, { 34, 102, 70 }, { "jungle" } },
  { 303, { 128, 150, 64 }, { "field", "grass", "plains", "dirt", "mud" } },
  { 304, { 150, 120, 78 }, { "hills" } },
  { 305, { 170, 148, 104 }, { "trail", "road", "bridge", "dock", "path" } },
  { 306, { 120, 128, 142 }, { "city", "village", "street" } },
  { 307, { 196, 160, 64 }, { "market", "shop", "potion shop", "pet shop", "blacksmith", "tavern", "inn", "cafe", "bank",
    "tinkerer workshop", "stables", "barn", "kitchen", "library" } },
  { 308, { 118, 96, 76 }, { "inside", "bedchamber", "castle", "prison", "house" } },
  { 309, { 84, 78, 72 }, { "tunnel", "cave", "rocks", "underground" } },
  { 310, { 70, 140, 210 }, { "shallow water", "pond", "water", "river" } },
  { 311, { 40, 80, 170 }, { "deep water", "ocean", "lake" } },
  { 312, { 78, 104, 74 }, { "swamp", "marsh" } },
  { 313, { 220, 225, 232 }, { "snow", "snowy mountain", "ice" } },
  { 314, { 140, 140, 140 }, { "mountain" } },
  { 315, { 110, 90, 128 }, { "graveyard", "cursed structure", "dead forest", "dead field", "ruins" } },
  { 316, { 120, 196, 196 }, { "holy temple", "hospital", "temple" } },
  { 317, { 204, 180, 120 }, { "sand", "desert", "beach" } },
  { 318, { 160, 150, 210 }, { "air", "dream", "sky" } },
  { 319, { 180, 100, 84 }, { "arena", "practice yard" } },
  { 320, { 105, 105, 105 }, {} },                 -- a sector the kit has no colour for
}
local UNSEEN = 399
local UNSEEN_RGB = { 66, 66, 74 }
local ENV_OF, NAME_OF = {}, {}
for _, t in ipairs(TERRAIN) do
  for _, sec in ipairs(t[3]) do ENV_OF[sec] = t[1] end
  NAME_OF[t[1]] = t[3][1] or "other"
end
Mp.TERRAIN = TERRAIN

function Mp.palette()
  for _, t in ipairs(TERRAIN) do pcall(setCustomEnvColor, t[1], t[2][1], t[2][2], t[2][3], 255) end
  pcall(setCustomEnvColor, UNSEEN, UNSEEN_RGB[1], UNSEEN_RGB[2], UNSEEN_RGB[3], 255)
end

function Mp.env_for(sector)
  sector = U.lower(U.trim(sector or ""))
  if sector == "" then return nil end
  return ENV_OF[sector] or 320
end

function Mp.paint(vnum, sector)
  local env = Mp.env_for(sector)
  if not env or not roomExists(vnum) then return end
  if getRoomEnv(vnum) ~= env then setRoomEnv(vnum, env); Mp.painted = true end
end

-- every room: its terrain when the kit saw it, else the unseen grey (once per map; 'ek map paint' again)
function Mp.paint_all(force)
  if not force and getMapUserData and getMapUserData("ek.painted") == "2" then return 0 end
  Mp.palette()
  local known = {}
  for _, r in ipairs(EK.db.query("SELECT vnum, sector FROM rooms_seen") or {}) do known[tonumber(r.vnum)] = r.sector end
  local n = 0
  for id in pairs(getRooms() or {}) do
    id = tonumber(id)
    local env = known[id] and Mp.env_for(known[id]) or UNSEEN
    if id and getRoomEnv(id) ~= env then setRoomEnv(id, env); n = n + 1 end
  end
  if setMapUserData then pcall(setMapUserData, "ek.painted", "2") end
  updateMap()
  EK.events.record("map_paint", tostring(n), nil)
  return n
end

-- the legend: what the zone on screen holds, worked out at most every 10 s (Mudlet asks at every repaint)
local CHAR_NAME = { Q = "questmaster", B = "bank", P = "post", ["$"] = "shop", H = "healer", T = "tattoo", M = "missions",
  D = "delivery", R = "recharger", E = "errands", G = "trainer", ["<"] = "fishing", S = "safe", W = "waypoint",
  X = "you died", O = "a command opens a way" }
local CHAR_ORDER = { "Q", "B", "P", "H", "$", "G", "M", "W", "T", "D", "R", "E", "<", "S", "O", "X" }
Mp.legend_cache = Mp.legend_cache or {}

function Mp.legend_text(aid)
  if not aid or aid <= 0 then return "" end
  local c = Mp.legend_cache[aid]
  local t = U.now()
  if c and t - c.ts < 10 then return c.text end
  local name = getRoomAreaName(aid) or "?"
  local rooms = getAreaRooms(aid) or {}
  local chars, terr, seen, total = {}, {}, 0, 0
  for _, id in pairs(rooms) do
    total = total + 1
    local ch = getRoomChar(id)
    if ch and ch ~= "" and ch ~= " " then chars[ch] = (chars[ch] or 0) + 1 end
    local env = getRoomEnv(id)
    if env and env ~= UNSEEN and NAME_OF[env] then terr[env] = (terr[env] or 0) + 1; seen = seen + 1 end
  end
  local out = {}
  -- the zone: levels, and what cull thinks of it
  local z = EK.zones and EK.zones.by and EK.zones.by[U.lower(name)]
  local head = name
  if z and z.lo then head = head .. string.format("  ·  levels %d-%d", z.lo, z.hi or z.lo) end
  if EK.zones and EK.zones.bad then
    local blv, why = EK.zones.bad(name)
    if blv then head = head .. string.format("  ·  left out until %d (%s)", blv, tostring(why)) end
  end
  out[#out + 1] = head
  out[#out + 1] = string.format("explored %d of %d rooms", seen, total)
  local marks = {}
  for _, ch in ipairs(CHAR_ORDER) do
    if chars[ch] then marks[#marks + 1] = string.format("%s %s%s", ch, CHAR_NAME[ch], chars[ch] > 1 and (" ×" .. chars[ch]) or "") end
  end
  for ch, n in pairs(chars) do
    if not CHAR_NAME[ch] then marks[#marks + 1] = string.format("%s ×%d", ch, n) end
  end
  if #marks > 0 then out[#out + 1] = table.concat(marks, "  ·  ") end
  local list = {}
  for env, n in pairs(terr) do list[#list + 1] = { env = env, n = n } end
  table.sort(list, function(a, b) return a.n > b.n end)
  local tl = {}
  for i = 1, math.min(5, #list) do tl[#tl + 1] = string.format("%s %d", NAME_OF[list[i].env], list[i].n) end
  if #tl > 0 then out[#out + 1] = "terrain: " .. table.concat(tl, ", ") end
  -- the hidden ways (openers.lua): how to open each
  if EK.openers then
    for _, id in pairs(rooms) do
      for dir, o in pairs(EK.openers.by[tonumber(id)] or {}) do
        out[#out + 1] = string.format("O %s: '%s' opens %s", tostring(getRoomName(id) or id), o.cmd, EK.openers.LONG[dir] or dir)
      end
    end
  end
  local d = EK.db.one("SELECT count(*) AS n, max(killer) AS k FROM deaths WHERE area = " .. EK.db.q(name))
  if d and tonumber(d.n) and tonumber(d.n) > 0 then
    out[#out + 1] = string.format("you died here %d time%s (last: %s)", d.n, tonumber(d.n) == 1 and "" or "s", tostring(d.k))
  end
  local text = table.concat(out, "\n")
  Mp.legend_cache[aid] = { ts = t, text = text }
  return text
end

function Mp.legend_info(roomId, selectionSize, areaId, displayedAreaId)
  local ok, text = pcall(Mp.legend_text, displayedAreaId or areaId)
  if not ok then return "" end
  return text, false, false, 230, 220, 170
end

-- rooms you died in: an X where no place letter is (deaths table, room)
function Mp.mark_deaths()
  for _, r in ipairs(EK.db.query("SELECT DISTINCT room FROM deaths WHERE room IS NOT NULL") or {}) do
    local id = tonumber(r.room)
    if id and roomExists(id) then
      local ch = getRoomChar(id)
      if not ch or ch == "" or ch == " " or ch == "X" then
        setRoomChar(id, "X")
        pcall(setRoomCharColor, id, 255, 80, 80)
      end
    end
  end
end

-- 'ek map legend': the colours, printed in their own colour
function Mp.show_legend()
  local here = Mp.here and Mp.here.vnum
  local aid = here and getRoomArea(here)
  for _, t in ipairs(TERRAIN) do
    local r, g, b = t[2][1], t[2][2], t[2][3]
    if decho then
      decho(string.format("<%d,%d,%d>██<r> %s\n", r, g, b, #t[3] > 0 and table.concat(t[3], ", ") or "other terrain"))
    end
  end
  if decho then decho(string.format("<%d,%d,%d>██<r> not visited yet\n", UNSEEN_RGB[1], UNSEEN_RGB[2], UNSEEN_RGB[3])) end
  if aid then EK.echo(Mp.legend_text(aid)) end
end

function Mp.init()
  Mp.sent, Mp.block, Mp.walk = {}, { lines = 0 }, nil
  tempTimer(2, function() pcall(Mp.fix_refused_locks); pcall(Mp.fix_refused_dirs); pcall(Mp.fix_links); pcall(Mp.fix_darkness_names) end)
  EK.listen("input", Mp.on_input)
  EK.listen("fight_start", function() Mp.on_fight_start() end)
  EK.listen("line", Mp.on_line)
  EK.listen("prompt", Mp.on_prompt)
  EK.listen("plain_prompt", function() end_block() end)
  EK.listen("connect", function() Mp.sent, Mp.block = {}, { lines = 0 } end)
  -- a fight's commands (px) are answered inside round text that begins with an empty line (live: feed 78 of 185):
  -- once the fight is over they wait for nothing
  EK.listen("fight_end", function()
    local t = U.now()
    for i = #Mp.sent, 1, -1 do
      if not Mp.sent[i].dir and t - Mp.sent[i].ts > 0.3 then table.remove(Mp.sent, i) end
    end
  end)
  EK.on("onDisconnect", function() Mp.walk = nil; saveMap() end)
  EK.every("mapsync", 2, Mp.tick)
  EK.alias("mgo", function(a) Mp.go(a) end)
  EK.alias("rt", function(a) azmud.send("runto " .. a) end)
  EK.alias("mwhere", function() Mp.where() end)
  EK.alias("mnote", function(a) Mp.note(a) end)
  EK.alias("mstop", function() if Mp.walk_end() then EK.echo("Walk stopped.") end end)
  -- after the profile has finished loading (Mudlet loads the map and the window layout then)
  tempTimer(0.5, function() Mp.show_window(false) end)
  tempTimer(3, function()
    pcall(Mp.palette)
    local ok, err = pcall(Mp.paint_all, false)
    if not ok then EK.events.record("map_paint_error", tostring(err), nil) end
    pcall(Mp.mark_deaths)
    if registerMapInfo and enableMapInfo then
      pcall(registerMapInfo, "ErionKit", Mp.legend_info)
      pcall(enableMapInfo, "ErionKit")
    end
    pcall(updateMap)
  end)
  EK.listen("died", function() Mp.legend_cache = {}; tempTimer(5, function() pcall(Mp.mark_deaths) end) end)
  local n = 0
  for _ in pairs(getRooms() or {}) do n = n + 1; if n >= 50 then break end end
  local done = EK.db.one("SELECT v FROM meta WHERE k = 'map.imported'")
  if n < 50 and not done then
    EK.echo("Importing the community map once (this takes a few seconds)...")
    tempTimer(0.2, function() Mp.import(true) end)
  end
end

return Mp
