-- Game events worth keeping: levels, quests, expeditions, junkyards, world events, area changes, deaths.
-- Line formats follow the community ErionUI package's triggers.
local E = {}
local U = EK.util

function E.record(kind, detail, line)
  EK.db.insert("events", EK.state.base({ kind = kind, detail = detail, line = line, room = EK.state.room() }))
end

local function ev(name, pattern, kind, fn)
  EK.trigger("ev_" .. name, pattern, function(...)
    local line = azmud.line and azmud.line.text or ""
    local detail
    if fn then detail = fn(...) else
      local parts = {}
      for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil and v ~= "" then parts[#parts + 1] = tostring(v) end
      end
      detail = table.concat(parts, " | ")
    end
    E.record(kind, detail, line)
  end)
end

-- ------------------------------------------------------------------ bonuses running now
-- Experience and questpoint bonuses running now (shown in 'ek quest' and the alerts).
-- Live: "<<< X has killed the 2000th monster! 2x EXP +30 Minutes! >>>" (every 1-4 hours), "<[mudevent]> We just
-- got another vote on MudVault! That's vote #1350 -- 15-minute +100% experience bonus incoming!", "<[mudevent]>
-- Experience gains from 2000 Monster Deaths will end in 10 minutes!" / "... have ended.", "* Event 'Experience Mania'
-- has started! *" (erionmud.com/events: doubles experience, Wednesdays and Saturdays every 3 hours from 4:00 EST, an
-- hour each), "<[mudevent]> The dusk zone experience will end in 5 minutes." / "... experience event has ended."
-- Doubled Questpoints runs on Sundays. A reload reads the last 70 minutes of events again.
E.bonus = {}      -- name -> { kind = "xp" | "qp", ends = time, sched = a scheduled event }

local function set_bonus(name, kind, ends, sched)
  local b = E.bonus[name]
  E.bonus[name] = { kind = kind, ends = math.max(ends, b and b.ends or 0), sched = sched }
end

-- one of Erion's lines about a bonus (seen now, or read back from the log at time t): true if it was one
function E.bonus_line(text, t)
  t = t or U.now()
  local s = U.trim((text or ""):gsub("^<%[mudevent%]>%s*", ""))
  local n = s:match("^<<< .- has killed the %S+ monster! 2x EXP %+(%d+) Minutes! >>>")
  if n then
    local b = E.bonus["2000 Monster Deaths"]
    local from = (b and b.ends > t) and b.ends or t          -- "+30 Minutes": a second one adds to the first
    set_bonus("2000 Monster Deaths", "xp", from + tonumber(n) * 60)
    return true
  end
  n = s:match("(%d+)%-minute %+%d+%% experience bonus incoming")
  if n then set_bonus("MudVault Vote Bonus", "xp", t + tonumber(n) * 60); return true end
  local name, m = s:match("^Experience gains from (.-) will end in (%d+) minutes?")
  if name then E.bonus[name] = { kind = "xp", ends = t + tonumber(m) * 60 }; return true end
  name = s:match("^Experience gains from (.-) have ended")
  if name then E.bonus[name] = nil; return true end
  local ev = s:match("^%*%s*Event '(.+)' has started!%s*%*$")
  if ev then
    local low = ev:lower()
    if low:find("experience", 1, true) or low:find("%f[%a]xp%f[%A]") or low:find("mania", 1, true) then
      set_bonus(ev, "xp", t + 3600, true)
    elseif low:find("questpoint", 1, true) or low:find("quest point", 1, true) then
      set_bonus(ev, "qp", t + 3600, true)
    end
    return true
  end
  m = s:match("^The .- experience will end in (%d+) minutes?")
  if m then
    for _, b in pairs(E.bonus) do if b.sched and b.kind == "xp" then b.ends = t + tonumber(m) * 60 end end
    return true
  end
  if s:match("^The .- experience event has ended") then
    for k, b in pairs(E.bonus) do if b.sched and b.kind == "xp" then E.bonus[k] = nil end end
    return true
  end
  m = s:match("For the next (%d+) minutes, experience is")
  if m then set_bonus("experience event", "xp", t + tonumber(m) * 60); return true end
  return false
end

-- the bonus of a kind running now, the one lasting longest: name, end time; or nil
function E.bonus_on(kind)
  local t, best, bname = U.now(), nil, nil
  for name, b in pairs(E.bonus) do
    if b.kind == kind and b.ends > t and (not best or b.ends > best.ends) then best, bname = b, name end
  end
  if best then return bname, best.ends end
  return nil
end

-- key: "alert.event" (sprites, scheduled events) or "alert.xp" (2x exp kills, xp boosts)
local function world_alert(key)
  if azmud.line then pcall(function() azmud.line:colorall(EK.alerts.STYLE.event) end) end
  local mode = U.lower(tostring(EK.settings.get(key or "alert.event") or "off"))
  if mode == "beep" then azmud.beep() end
end

function E.init()
  ev("level", [[^You are now a level (\d+) (\w+)!!]], "level", function(level, class)
    EK.echo("Level " .. level .. " " .. class .. "!", "bold green")
    return level .. " " .. class
  end)
  ev("faux", [[^You raise a faux level]], "faux", function() return "faux level" end)

  ev("quest_ask", [[^You ask (.+) for a quest\.$]], "quest_start")
  ev("quest_info", [[^You are on a quest to (slay|recover|spar with) (.+?) in (?:in )?(?:the vicinity of )?(.+) of (.+?)\.$]], "quest_target")
  ev("quest_bonus", [[^Finish the quest in under (\d+) minutes? and (\d+) seconds for a bonus reward]], "quest_timer")
  ev("quest_done", [[^You inform (.+) you have completed your quest\.$]], "quest_done")
  ev("quest_fail", [[^You shamefully fail your quest]], "quest_fail")
  ev("quest_item", [[^You have found your quest item]], "quest_item")
  ev("quest_near", [[^You have almost completed your QUEST]], "quest_progress")
  ev("quest_reward_xp", [[As a reward, I am giving you (\d+) experience and (\d+) gold\.]], "quest_reward",
    function(xp, gold) return "xp " .. xp .. " gold " .. gold end)
  ev("quest_reward_qp", [[As a reward, I am giving you (\d+) questpoints and (\d+) gold\.]], "quest_reward",
    function(qp, gold) return "qp " .. qp .. " gold " .. gold end)

  ev("exped_target", [[^Find and (kill|spar with) (.+) in (.+)\.]], "expedition_target")
  ev("exped_part", [[^You have completed a part of your EXPEDITION]], "expedition_progress")
  ev("exped_done", [[^You inform (.+) you have completed (\w+) expedition]], "expedition_done")
  ev("exped_fail", [[^You have failed your expedition]], "expedition_fail")

  ev("junk_start", [[^You ask The Giver for a junkyard quest]], "junkyard_start")
  ev("junk_item", [[\[\s*(\d+)\]\s+(.+?)\s+in\s+(.+?)\s+in\s+(.+)]], "junkyard_item")
  ev("junk_done", [[^You inform The Giver you have finished eliminating]], "junkyard_done")
  ev("junk_fail", [[^You have failed your junkyard quest]], "junkyard_fail")
  ev("junk_reward", [[Your reward is (\d+) experience and (\d+) gold!]], "junkyard_reward")

  ev("area", [[^You have passed into (.+)\.$]], "area", function(area) return area end)

  EK.trigger("ev_mudevent", [[^<\[mudevent\]>\s*(.*)$]], function(text)
    E.record("mudevent", text, azmud.line and azmud.line.text)
    pcall(E.bonus_line, text)
    if text:find("sprite") then world_alert("alert.event")
    elseif text:find("[Ee]xperience") then world_alert("alert.xp") end
  end)
  EK.trigger("ev_announce", [[^<\[announce\]>\s*(.*)$]], function(text) E.record("announce", text, azmud.line and azmud.line.text) end)
  EK.trigger("ev_doublexp", [[^<<< (.+) has killed the (.+)! 2x EXP \+30 Minutes! >>>]], function(who, what)
    E.record("double_xp", who .. " killed " .. what, azmud.line and azmud.line.text)
    pcall(E.bonus_line, azmud.line and azmud.line.text)
    world_alert("alert.xp")
  end)
  EK.trigger("ev_xpevent", [[For the next 30 minutes, experience is (\w+)]], function(mult)
    E.record("xp_event", mult, azmud.line and azmud.line.text)
    pcall(E.bonus_line, azmud.line and azmud.line.text)
    world_alert("alert.xp")
  end)
  EK.trigger("ev_scheduled", [[^\*\s+Event '(.+)' has started!\s+\*$]], function(name)
    E.record("event_start", name, azmud.line and azmud.line.text)
    pcall(E.bonus_line, azmud.line and azmud.line.text)
    world_alert()
  end)
  EK.trigger("ev_legend", [[^A Legend has been born!]], function() E.record("legend", "", azmud.line and azmud.line.text) end)
  -- bonuses still running after a reload: the last 70 minutes of the log, in order
  E.bonus = {}
  local ok, rows = pcall(EK.db.query, string.format("SELECT ts, line FROM events WHERE kind IN ('mudevent', 'double_xp', " ..
    "'event_start', 'xp_event') AND ts > %.0f ORDER BY ts", U.now() - 4200))
  for _, r in ipairs(ok and rows or {}) do pcall(E.bonus_line, r.line, tonumber(r.ts)) end
end

return E
