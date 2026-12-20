-- waypoints: saved by themselves, recall set to the best one, the weakest given up for a better one when full, and
-- used for travel (help 1213).
--
-- Erion (help waypoints): 'waypoint save' in a waypoint room saves it; 'waypoint recall' (in a saved one) makes it
-- where 'recall' takes you; 'waypoint remove <n>' when the list is full; 'waypoint <n>' travels there from any
-- waypoint room. Live, 'waypoint':
--     Waypoints you have set:
--       1 .. Waypoint at the Top of a Hill in Nokova Island (recall)
-- Only Nokova Island was saved, and every recall landed on that island, a sea crossing away from the mainland.
--
-- What makes a waypoint good: for recall, how near it is to the questmaster (quest.room) and the zones of your level;
-- for the list, how near it is to the zones of your level (map steps, up to 60). A waypoint room is any room whose
-- name has "Waypoint" in it (15 known: one on each highway, the Temple of Beginnings, Nokova Island).
--   ek waypoints        the list as the kit knows it, each one's worth, and the recall it wants
local W = EK.keep("waypoints")
local U = EK.util

local function now() return U.now() end
local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function M() return EK.mapper end
local function cur() return EK.state.cur or {} end

W.list = W.list           -- { { n, name, area, recall, vnum } } from the last 'waypoint'
W.value_cache = W.value_cache or {}

function W.is_waypoint(name) return U.lower(name or ""):find("waypoint", 1, true) ~= nil end

-- the map's room for a listed waypoint: by name in that area
function W.vnum_of(name, area)
  local hits = (searchRoom and searchRoom(name, true, true)) or {}
  local best
  for id, nm in pairs(hits) do
    id = tonumber(id)
    if id and U.lower(nm) == U.lower(name) then
      local an = getRoomAreaName(getRoomArea(id)) or ""
      if U.lower(an) == U.lower(area or "") then return id end
      best = best or id
    end
  end
  if best then return best end
  local r = EK.db.one("SELECT vnum FROM rooms_seen WHERE lower(name) = " .. EK.db.q(U.lower(name)) ..
    " AND lower(area) = " .. EK.db.q(U.lower(area or "")) .. " LIMIT 1")
  return r and tonumber(r.vnum) or nil
end

-- "  1 .. Waypoint at the Top of a Hill in Nokova Island (recall)"
function W.on_list(lines)
  local list = {}
  local seen_header = false
  for _, l in ipairs(lines) do
    if l:find("Waypoints you have set", 1, true) then seen_header = true end
    local n, rest = l:match("^%s*(%d+)%s*%.%.%s*(.-)%s*$")
    if n then
      local recall = rest:find("%(recall%)%s*$") ~= nil
      rest = U.trim((rest:gsub("%s*%(recall%)%s*$", "")))
      local name, area = rest:match("^(.-) in (.+)$")
      -- a room name with " in " in it: the area is the longest tail the zone list knows
      if name and EK.zones and EK.zones.area_id then
        local a, b = 1, nil
        while true do
          local s2, e2 = rest:find(" in ", a, true)
          if not s2 then break end
          local tail = rest:sub(e2 + 1)
          if EK.zones.area_id(tail) then name, area = rest:sub(1, s2 - 1), tail; break end
          a = s2 + 1
        end
      end
      list[#list + 1] = { n = tonumber(n), name = name or rest, area = area, recall = recall }
    end
  end
  if not seen_header and #list == 0 then return end
  for _, w in ipairs(list) do w.vnum = W.vnum_of(w.name, w.area) end
  W.list, W.list_ts = list, now()
  local parts = {}
  for _, w in ipairs(list) do parts[#parts + 1] = string.format("%d %s/%s%s", w.n, w.name, tostring(w.area), w.recall and " (recall)" or "") end
  EK.db.upsert("meta", { k = "waypoints:" .. (EK.state.char or "?"), v = table.concat(parts, "; ") }, { "k" }, "v = excluded.v")
  if W.pending and W.pending.after_list then
    local f = W.pending.after_list
    W.pending.after_list = nil
    azmud.after(0.5, f)
    return
  end
  -- still in a waypoint room after a change: the next step (recall, say) without walking out and in again
  local here = M().here
  if here and here.vnum and W.is_waypoint(here.name or getRoomName(here.vnum)) then
    azmud.after(1, function() pcall(W.on_room, here.vnum, here.name or getRoomName(here.vnum), here.area) end)
  end
end

-- answers to save / remove / recall: kept whole until the kit knows Erion's words; "limit"/"maximum" teach the limit
function W.on_cmd(lines, cap)
  local text = table.concat(lines, " ")
  local low = U.lower(text)
  local cmd = U.lower(cap and cap.command or "")
  W.answers = W.answers or {}
  local key = (cmd:match("^waypoint (%a+)") or "?") .. ":" .. low:gsub("%d+", "#"):sub(1, 80)
  if not W.answers[key] then W.answers[key] = true; EK.events.record("waypoint_answer", cmd, text:sub(1, 300)) end
  if cmd:find("^waypoint save") and (low:find("limit", 1, true) or low:find("maximum", 1, true) or low:find("no more", 1, true)
      or low:find("full", 1, true) or low:find("too many", 1, true)) then
    local n = #(W.list or {})
    if n > 0 then
      W.limit = n
      EK.db.upsert("meta", { k = "waypointlimit", v = tostring(n) }, { "k" }, "v = excluded.v")
    end
    W.pending = W.pending or {}
    W.pending.full = true
  end
  -- a save that was not answered (you moved on first: live, 'waypoint save' at the Twilight Crossroads during a runto
  -- came back as the next room's lines) may be tried again the next time you pass
  if cmd:find("^waypoint save") and not (low:find("save", 1, true) and (low:find("waypoint", 1, true) or low:find("room", 1, true)))
     and not low:find("already", 1, true) then
    local v = W.saving
    if v and W.tried then W.tried[v] = nil end
  end
  W.saving = nil
  W.busy_until = now() + 1
  -- the list again after any change
  azmud.after(1, function() W.ask_list() end)
end

function W.ask_list()
  W.list_asked = now()
  azmud.send("waypoint")
end

-- map steps from a room to every room within maxd (all areas): { [vnum] = steps }
local function dist_from(start, maxd)
  local dist, queue, qi = { [start] = 0 }, { start }, 1
  while qi <= #queue do
    local id = queue[qi]
    qi = qi + 1
    if dist[id] < maxd then
      for dir, to in pairs(getRoomExits(id) or {}) do
        to = tonumber(to)
        if to and dist[to] == nil and roomExists(to) then
          local ok, locked = pcall(hasExitLock, id, dir)
          if not (ok and locked) and not roomLocked(to) then
            dist[to] = dist[id] + 1
            queue[#queue + 1] = to
          end
        end
      end
    end
  end
  return dist
end
W.dist_from = dist_from

-- zones of your level: { name = area id }
local function level_zones()
  local lv = cur().level or 1
  local out = {}
  for key, z in pairs((EK.zones and EK.zones.by) or {}) do
    if z.lo <= lv + 5 and z.hi >= lv - 4 then
      local id = EK.zones.area_id(z.name)
      if id then out[z.name] = id end
    end
  end
  return out
end

-- worth of a waypoint room: for the list (zones of your level near it) and for recall (the questmaster near it, then
-- the zones). Cached for 30 minutes and per level.
function W.value(vnum)
  if not vnum or not roomExists(vnum) then return nil end
  local lv = cur().level or 1
  local c = W.value_cache[vnum]
  if c and c.lv == lv and now() - c.ts < 1800 then return c end
  local maxd = tonumber(S("waypoint.reach")) or 60
  local d = dist_from(vnum, maxd)
  local zones, zv, near = level_zones(), 0, {}
  for name, aid in pairs(zones) do
    local best
    for id, steps in pairs(d) do
      if getRoomArea(id) == aid and (not best or steps < best) then best = steps end
    end
    if best then
      zv = zv + (1 - best / maxd)
      near[#near + 1] = string.format("%s %d", name, best)
    end
  end
  table.sort(near)
  local qm = tonumber(S("quest.room")) or 13198
  local qd = d[qm]
  local rv = (qd and (maxd - qd) / maxd * 10 or 0) + zv
  c = { lv = lv, ts = now(), list = zv, recall = rv, qm = qd, near = near }
  W.value_cache[vnum] = c
  return c
end

-- the saved waypoint recall should go to: the best recall value among the saved ones (and the room you are in)
function W.best_recall(extra)
  local best, bv
  local cands = {}
  for _, w in ipairs(W.list or {}) do if w.vnum then cands[#cands + 1] = w.vnum end end
  if extra then cands[#cands + 1] = extra end
  for _, v in ipairs(cands) do
    local val = W.value(v)
    if val and (not bv or val.recall > bv) then best, bv = v, val.recall end
  end
  return best, bv
end

local function saved(vnum, name, area)
  for _, w in ipairs(W.list or {}) do
    if (w.vnum and w.vnum == vnum) or (U.lower(w.name) == U.lower(name or "") and U.lower(w.area or "") == U.lower(area or "")) then
      return w
    end
  end
  return nil
end

local function busy()
  if EK.state.fighting() or (EK.state.blind and EK.state.blind()) then return true end
  if now() < (W.busy_until or 0) then return true end
  local h = EK.hunt
  if h and (h.rescue or h.trapped) then return true end
  if EK.items and (EK.items.pass or EK.items.loring) then return true end
  return false
end

-- In a waypoint room you have not saved (by your last 'waypoint' list): 'waypoint save' offered as a link, once an
-- hour a room.
function W.on_room(vnum, name, area)
  if not on("waypoint.auto") or not W.is_waypoint(name) or busy() then return end
  if not W.list then return end
  if saved(vnum, name, area) then return end
  W.tried = W.tried or {}
  if W.tried[vnum] and now() - W.tried[vnum] < 3600 then return end
  W.tried[vnum] = now()
  local text = "waypoints: " .. name .. " is not saved"
  if EK.phrases and EK.phrases.link then EK.phrases.link(text, "waypoint save") else EK.echo(text .. " ('waypoint save').", "cyan") end
end



function W.show()
  local out = { "waypoints (limit " .. tostring(W.limit or "not known yet") .. "):" }
  for _, w in ipairs(W.list or {}) do
    local v = w.vnum and W.value(w.vnum)
    out[#out + 1] = string.format("  %d %s, %s%s: zones near %.2f, recall %.1f (questmaster %s steps)%s", w.n, w.name,
      tostring(w.area), w.recall and " (recall)" or "", v and v.list or 0, v and v.recall or 0, tostring(v and v.qm or "-"),
      v and #v.near > 0 and (" - " .. table.concat(v.near, ", ")) or "")
  end
  local b = W.best_recall()
  if b then out[#out + 1] = "  recall should be: " .. tostring(getRoomName(b)) .. " (" .. b .. ")" end
  for _, l in ipairs(out) do EK.echo(l, "cyan") end
end

function W.init()
  W.value_cache = {}
  W.pending = nil
  local lim = EK.db.one("SELECT v FROM meta WHERE k = 'waypointlimit'")
  W.limit = lim and tonumber(lim.v) or nil
  EK.capture.register("waypoints", W.on_list, { "^waypoint$", "^waypoints$" })
  EK.capture.register("wpcmd", W.on_cmd, { "^waypoint save", "^waypoint remove", "^waypoint recall", "^waypoint swap" })
  EK.listen("room", function(here, prev, dir)
    if not here or not here.vnum then return end
    local name = here.name or (getRoomName and getRoomName(here.vnum))
    pcall(W.on_room, here.vnum, name, here.area)
  end)
end

return W
