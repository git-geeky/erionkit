-- openers: commands that open a hidden way out of a room ('part bushes'), learned, marked on the map, and said when
-- you enter the room.
--
-- Learned by itself: a command answered, in the same room, by a prompt whose exits (%e) list a direction the prompt
-- before did not. Live at the Accursed Ruins' Rock Wall (28883): 'part bushes' was answered "You carefully part the
-- bushes and open up the passageway in the rock wall." and the exits went from "s" to "Ns"; the bushes closed again 6
-- s later. In the whole log that is the only time a room's exits grew while you stood in it. Reading commands,
-- spells, doors (the keyring opens those) and light sources do not count.
--
-- On the map: room data ek.open.<dir> = the command, an O on the room (where no place letter is), the zone's legend
-- lists them, and the exit is unlocked (the refusals before the way was opened had locked it).
-- A walk stops before the step through it and gives you the command as a link: one click opens the way, and a
-- walk you start in the minute after goes through it.
-- Entering the room says how to open the way, and so do your room notes ('mnote').
--   ek map openers                  every way the kit knows to open
--   ek map opener <dir> <command>   set one by hand in this room;  ek map opener <dir> -   forget it
local Op = EK.keep("openers")
local U = EK.util

local SHORT = { n = "n", north = "n", e = "e", east = "e", s = "s", south = "s", w = "w", west = "w", u = "u", up = "u",
                d = "d", down = "d", ne = "ne", northeast = "ne", nw = "nw", northwest = "nw", se = "se",
                southeast = "se", sw = "sw", southwest = "sw" }
local LONG = { n = "north", e = "east", s = "south", w = "west", u = "up", d = "down", ne = "northeast",
               nw = "northwest", se = "southeast", sw = "southwest" }
Op.SHORT, Op.LONG = SHORT, LONG

-- first words that never open a way: reading, spells, fighting, items, doors (Erion's keyring opens them on the move),
-- light (a lit room shows its exits), talking to people, the kit's own aliases
Op.SKIP = {}
for w in ([[cast c look l glance exits scan sc score i inv inventory eq equipment aff affects affect where who
  quaff eat drink rub wear hold remove rem wield light open unlock pick close lock order petcall ek px ax ph pb bf db pt
  rz cx eb eatc sd kill k get put drop give sac sacrifice junk bury recall runto rt mgo mstop mnote quest gq consider
  con time weather rest sleep wake stand sit save tell reply gt chat ooc newbie emote prac practice train gain help
  lore identify buffup cull cullhere keyring list buy sell value appraise prompt map flee wimpy follow group]]):gmatch("%S+") do
  Op.SKIP[w] = true
end

Op.by = Op.by or {}     -- [vnum] = { [dir] = { cmd, msg, to } }

local function q(v) return EK.db.q(v) end

function Op.load()
  Op.by = {}
  for _, r in ipairs(EK.db.query("SELECT vnum, dir, cmd, msg, to_vnum FROM openers") or {}) do
    local v = tonumber(r.vnum)
    if v and r.dir and r.cmd then
      Op.by[v] = Op.by[v] or {}
      Op.by[v][r.dir] = { cmd = r.cmd, msg = r.msg, to = tonumber(r.to_vnum) }
    end
  end
end

function Op.get(vnum, dir)
  local t = Op.by[tonumber(vnum) or -1]
  return t and dir and t[SHORT[U.lower(dir)] or dir] or nil
end

-- the map: the command on the room, an O where no place letter is, the exit open to walks
function Op.mark(vnum)
  if not roomExists(vnum) then return end
  local t = Op.by[vnum]
  local any = false
  for dir, o in pairs(t or {}) do
    any = true
    pcall(setRoomUserData, vnum, "ek.open." .. dir, o.cmd)
    pcall(lockExit, vnum, dir, false)
  end
  local ch = getRoomChar(vnum)
  if any and (not ch or ch == "" or ch == " " or ch == "X") then
    setRoomChar(vnum, "O")
    pcall(setRoomCharColor, vnum, 120, 220, 255)
  elseif not any and ch == "O" then
    setRoomChar(vnum, "")
  end
  if EK.mapper and EK.mapper.legend_cache then EK.mapper.legend_cache = {} end
end

function Op.mark_all()
  for v in pairs(Op.by) do pcall(Op.mark, v) end
end

function Op.set(vnum, dir, cmd, msg, quiet)
  dir = SHORT[U.lower(dir or "")]
  if not vnum or not dir or not cmd or U.trim(cmd) == "" then return end
  cmd = U.trim(cmd)
  local ex = roomExists(vnum) and (getRoomExits(vnum) or {}) or {}
  local to = tonumber(ex[LONG[dir]])
  local old = Op.get(vnum, dir)
  EK.db.upsert("openers", { vnum = vnum, dir = dir, cmd = cmd, msg = msg, to_vnum = to, ts = U.now(), uses = 0 },
    { "vnum", "dir" }, "cmd = excluded.cmd, msg = coalesce(excluded.msg, msg), to_vnum = coalesce(excluded.to_vnum, to_vnum), ts = excluded.ts")
  Op.by[vnum] = Op.by[vnum] or {}
  Op.by[vnum][dir] = { cmd = cmd, msg = msg or (old and old.msg), to = to or (old and old.to) }
  Op.mark(vnum)
  if not old or old.cmd ~= cmd then
    EK.events.record("opener_learned", vnum .. ":" .. dir, cmd)
    if not quiet then
      EK.echo(string.format("Map: '%s' opens the way %s here (room %d). It is on the map now, and walks will use it.",
        cmd, LONG[dir], vnum), "cyan")
    end
  end
end

function Op.forget(vnum, dir)
  dir = SHORT[U.lower(dir or "")]
  if not dir or not Op.get(vnum, dir) then return false end
  EK.db.exec("DELETE FROM openers WHERE vnum = " .. tonumber(vnum) .. " AND dir = " .. q(dir))
  Op.by[vnum][dir] = nil
  pcall(setRoomUserData, vnum, "ek.open." .. dir, "")
  Op.mark(vnum)
  return true
end

-- the answer's first line of its own (what the command did)
local function said(block)
  for _, l in ipairs((block and block.text) or {}) do
    local t = U.trim(l)
    if t ~= "" and not t:find("^<EK2") then return t end
  end
  return nil
end

-- mapper_mudlet: in this room, 'cmd' was answered by a prompt with more exits (gained: long direction names)
function Op.on_gained(vnum, gained, cmd, block)
  local verb = U.lower(U.trim(cmd or "")):match("^(%S+)")
  if not verb or Op.SKIP[verb] or SHORT[verb] then return end
  for _, d in ipairs(gained) do
    local s = SHORT[U.lower(d)]
    if s then Op.set(vnum, s, cmd, said(block)) end
  end
end


-- the notes of a room: the ways to open and your own 'mnote'
function Op.notes(vnum)
  local out = {}
  local t = Op.by[vnum]
  if t then
    local dirs = {}
    for d in pairs(t) do dirs[#dirs + 1] = d end
    table.sort(dirs)
    for _, d in ipairs(dirs) do
      local o = t[d]
      local where = o.to and roomExists(o.to) and getRoomName(o.to) or nil
      out[#out + 1] = string.format("'%s' opens the way %s%s", o.cmd, LONG[d] or d, where and (" (" .. where .. ")") or "")
    end
  end
  local ok, note = pcall(getRoomUserData, vnum, "note")
  if ok and note and U.trim(note) ~= "" then out[#out + 1] = "your note: " .. U.trim(note) end
  return out
end

-- entering a room: its notes, once per visit (not during the kit's own quiet walks)
function Op.on_room(here, prev, dir)
  local v = here and here.vnum
  if not v or v == Op.last_noted then return end
  Op.last_noted = v
  -- the way you came through: its far side is known now
  local s = dir and SHORT[U.lower(dir)]
  if prev and s then
    local o = Op.get(prev, s)
    if o and o.to ~= v then
      o.to = v
      EK.db.exec("UPDATE openers SET to_vnum = " .. v .. " WHERE vnum = " .. tonumber(prev) .. " AND dir = " .. q(s))
    end
  end
  local mp = EK.mapper
  if mp and mp.walk and mp.walk.quiet then return end
  local notes = Op.notes(v)
  if #notes > 0 then EK.echo("Here: " .. table.concat(notes, ";  ") .. ".", "cyan") end
end

-- you sent a room's opening command there: walks go through that way for the next minute
Op.opened = Op.opened or {}
function Op.on_input(cmd)
  local here = EK.mapper and EK.mapper.here and EK.mapper.here.vnum
  local t = here and Op.by[here]
  if not t then return end
  local low = U.lower(U.trim(cmd or ""))
  for d, o in pairs(t) do
    if U.lower(o.cmd) == low then
      Op.opened[here .. ":" .. d] = U.now()
      EK.db.exec("UPDATE openers SET uses = coalesce(uses, 0) + 1 WHERE vnum = " .. tonumber(here) .. " AND dir = " .. q(d))
    end
  end
end

function Op.is_open(vnum, dir)
  return U.now() - (Op.opened[tostring(vnum) .. ":" .. dir] or 0) < 60
end

-- 'ek map openers'
function Op.report()
  local rows = EK.db.query("SELECT o.vnum, o.dir, o.cmd, o.to_vnum, o.uses, r.name, r.area FROM openers o " ..
    "LEFT JOIN rooms_seen r ON r.vnum = o.vnum ORDER BY r.area, o.vnum") or {}
  if #rows == 0 then return EK.echo("No hidden ways known yet. The kit learns one when a command of yours opens an exit.") end
  EK.echo(string.format("%d hidden way%s:", #rows, #rows == 1 and "" or "s"))
  for _, r in ipairs(rows) do
    EK.echo(string.format("  %s, %s (mgo %s): '%s' opens %s%s%s", tostring(r.area or "?"), tostring(r.name or "?"),
      tostring(r.vnum), r.cmd, LONG[r.dir] or r.dir, r.to_vnum and (" to " .. r.to_vnum) or "",
      tonumber(r.uses) and tonumber(r.uses) > 0 and string.format(", used %d time%s", r.uses, tonumber(r.uses) == 1 and "" or "s") or ""))
  end
end

-- 'ek map opener <dir> <command|->' in this room
function Op.cmd(arg)
  local here = EK.mapper and EK.mapper.here and EK.mapper.here.vnum
  if not here then return EK.warn("The map does not know where you are yet.") end
  local dir, rest = U.trim(arg or ""):match("^(%S+)%s*(.*)$")
  if not dir or not SHORT[U.lower(dir)] then return EK.warn("ek map opener <dir> <command>   (or '-' to forget it)") end
  rest = U.trim(rest or "")
  if rest == "" then
    local o = Op.get(here, dir)
    return EK.echo(o and string.format("'%s' opens the way %s here.", o.cmd, LONG[SHORT[U.lower(dir)]]) or "Nothing known for that way here.")
  end
  if rest == "-" then
    if Op.forget(here, dir) then EK.echo("Forgotten.") else EK.echo("Nothing known for that way here.") end
    return
  end
  Op.set(here, dir, rest, nil)
end

-- seen live before this module learned them (see the top)
Op.SEEN = {
  { 28883, "n", "part bushes", "You carefully part the bushes and open up the passageway in the rock wall." },
}

function Op.init()
  Op.load()
  if not EK.db.one("SELECT v FROM meta WHERE k = 'migr:openers'") then
    for _, s in ipairs(Op.SEEN) do
      if not Op.get(s[1], s[2]) then Op.set(s[1], s[2], s[3], s[4], true) end
    end
    EK.db.upsert("meta", { k = "migr:openers", v = "1" }, { "k" }, "v = excluded.v")
  end
  EK.listen("room", function(here, prev, dir) pcall(Op.on_room, here, prev, dir) end)
  EK.listen("input", function(cmd) pcall(Op.on_input, cmd) end)
  tempTimer(3.5, function() pcall(Op.mark_all); pcall(updateMap) end)
end

return Op
