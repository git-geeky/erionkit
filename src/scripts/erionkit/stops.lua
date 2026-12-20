-- stops: a walk stops where your quest's target is.
--
-- Every room you enter (a walk - mgo, a map double-click, ek goto, rt - or your own steps):
--   a mob Erion tags as yours - "[QUEST TARGET]", "[GQ TARGET]", "[EXPEDITION TARGET]" (live: "[QUEST TARGET](Level
--   55)(N) A retired priest still lives in the temple.") - stops the walk there and says so;
--   your recover quest's object lying there ("(QUEST)(G) The fabled sword of Erion lies here.") stops the walk, and
--   'get <word>' is offered as a link.
-- 'ek set stops.walk off' turns it off.
local St = EK.keep("stops")
local U = EK.util

local function now() return U.now() end
local function on(k) return EK.settings.on(k) end

St.TAGS = { "[QUEST TARGET]", "[GQ TARGET]", "[EXPEDITION TARGET]" }
St.said = St.said or {}

local SKIP = { a = true, an = true, the = true, of = true, ["in"] = true, some = true, pair = true }
local function words(s)
  local out = {}
  for w in U.lower(s or ""):gmatch("[%a%-']+") do if not SKIP[w] and #w >= 3 then out[#out + 1] = w end end
  return out
end

-- the open recover quest: { name, words } or nil
function St.quest_item()
  local Q = EK.quest
  local q = Q and Q.quest
  if not (q and q.verb == "recover" and q.mob and not q.done) then return nil end
  return { name = q.mob, words = words(q.mob) }
end

-- does an object line name the item? the item's last word (its main noun) and at least half its words, each a whole
-- word: live 'the fabled ring' was "found" in "sparring", "caring" and "adoringly" (6 of the 8 stop_item events, all
-- mob lines)
local function has_word(low, w)
  return low:find("%f[%a]" .. w:gsub("(%W)", "%%%1") .. "%f[%A]") ~= nil
end
St.has_word = has_word

-- Every word now, on a line Erion flags (QUEST) (live 00:3x: 'the fabled sword' was "found" in "The broken hilt of a
-- soldier's sword lies useless in the dirt.", room 13546, and 'get sword' took the hilt; all 52 (QUEST) lines in the
-- log, every fabled ring/ruby/sword/sceptre/crown among them, read "(QUEST)(G) The fabled sword of Erion lies
-- here.").
local function names_item(low, it)
  local ws = it.words
  if #ws == 0 then return nil end
  for _, w in ipairs(ws) do if not has_word(low, w) then return nil end end
  return ws[#ws]
end
St.names_item = names_item

local function stop_walk(why)
  local mp = EK.mapper
  local stopped = false
  if mp and mp.walk then mp.walk_end(nil); stopped = true end
  return stopped
end

local function say_once(key, text, style)
  if now() - (St.said[key] or 0) < 60 then return end
  St.said[key] = now()
  EK.echo(text, style or "bold yellow")
end

function St.on_roomtext(lines, vnum, entered)
  if not entered or not on("stops.walk") then return end
  local mp = EK.mapper
  local walking = mp and mp.walk ~= nil
  local after = false
  local seen_objects = {}         -- the object lines so far, for the number in "get 2.sword"
  local item = St.quest_item()
  local Q = EK.quest
  local junkyard = Q and Q.gq and Q.gq.kind == "junkyard" and Q.gq.state == "on"
  for _, l in ipairs(lines or {}) do
    if l:find("%[Exits:") then after = true
    elseif after then
      for _, tag in ipairs(St.TAGS) do
        if l:find(tag, 1, true) then
          local was = walking and stop_walk("your target is here")
          EK.events.record("stop_target", tostring(vnum), U.trim(l):sub(1, 150))
          say_once(vnum .. ":" .. tag, string.format("%s here (room %s, %s)%s: %s", tag, tostring(vnum),
            tostring(getRoomName(vnum) or "?"), was and "; walk stopped" or "", U.trim(l):sub(1, 140)))
          return
        end
      end
      -- an object of your recover quest: an object line (indented five spaces; mobs and players stand flush left)
      local low = U.lower(l)
      local H = EK.hunt
      local object
      if H and H.is_object_line then object = H.is_object_line(l) else object = not low:find("%(level %d+%)") end
      local flagged = object and low:find("(quest)", 1, true) ~= nil
      if object and not flagged then seen_objects[#seen_objects + 1] = low end
      if item and not junkyard and flagged then
        local kw = names_item(low, item)
        local main = item.words[#item.words]
        if not kw and main and has_word(low, main) then kw = main end
        if kw then
          -- the objects listed before it that answer to the same word come first for 'get' ("The broken hilt of a
          -- soldier's sword" lay in that room): '2.sword'
          local before = 0
          for _, o in ipairs(seen_objects) do if has_word(o, kw) then before = before + 1 end end
          local arg = before > 0 and string.format("%d.%s", before + 1, kw) or kw
          local was = walking and stop_walk("your quest's item is here")
          EK.events.record("stop_item", tostring(vnum), item.name .. " / " .. U.trim(l):sub(1, 120))
          local key = vnum .. ":item"
          if not (St.said[key] and now() - St.said[key] < 60) then
            St.said[key] = now()
            local text = string.format("your quest's %s is here (room %s)%s: 'get %s'", item.name, tostring(vnum),
              was and "; walk stopped" or "", arg)
            if EK.phrases and EK.phrases.link then EK.phrases.link(text, "get " .. arg) else EK.echo(text, "bold yellow") end
          end
          return
        end
      end
    end
  end
end


function St.init()
  EK.listen("roomtext", function(lines, vnum, entered) pcall(St.on_roomtext, lines, vnum, entered) end)
end

return St
