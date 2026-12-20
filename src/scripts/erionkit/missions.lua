-- missions: what the kit learns about Erion's missions. It reads; it starts nothing.
--
-- Mobs flagged (M) give missions (help on flags: "(Mission) (M): Mobile gives missions."); Erion's hints: "Type
-- 'mission nearby' to see what missions are available in this area and 'mission list' to see if there are any in the
-- room.", "Type 'mission' to see started missions and 'mission info <number>' for details on a particular mission.",
-- "ms = mission start". In a giver's room the kit offers 'mission list' as a link (once per room in
-- mission.list_hours, 12). Every answer to a mission command you send is kept (captures table; events
-- 'mission_answer' for each new kind of answer).
--   ek missions        what the kit knows: givers, the answers it has read, missions you have started
--   ek missions learn  one of 'help missions', 'mission', 'mission nearby' for each press
local MI = EK.keep("missions")
local U = EK.util

local function now() return U.now() end
local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end

MI.answers = MI.answers or {}     -- normalised answer -> true (one event per kind of answer)
MI.listed = MI.listed or {}       -- vnum -> when 'mission list' was sent there




-- every answer to a mission command (yours or the kit's)
function MI.on_answer(lines, cap)
  local text = table.concat(lines or {}, "\n")
  if text == "" then return end
  local cmd = U.lower(cap and cap.command or "")
  MI.last = MI.last or {}
  MI.last[cmd:match("^(%S+%s*%a*)") or cmd] = { ts = now(), text = text, cmd = cmd }
  local key = (cmd:match("^%S+%s*(%a*)") or "?") .. ":" .. U.lower(text):gsub("%d+", "#"):sub(1, 120)
  if not MI.answers[key] then
    MI.answers[key] = true
    EK.events.record("mission_answer", cmd, text:sub(1, 1500))
  end
end

-- 'ek missions learn': Erion's help and your missions, one reading command for each press
MI.READS = { "help missions", "mission", "mission nearby" }
function MI.research()
  MI.ri = (MI.ri or 0) % #MI.READS + 1
  azmud.send(MI.READS[MI.ri])
end

-- a giver in the room: what does it offer?
function MI.on_roomtext(lines, vnum)
  if not on("mission.learn") or not vnum or vnum <= 0 then return end
  local after, giver = false, nil
  for _, l in ipairs(lines or {}) do
    if l:find("%[Exits:") then after = true
    elseif after and not (EK.hunt and EK.hunt.is_object_line and EK.hunt.is_object_line(l)) then
      local body = U.trim(l)
      while true do
        local t, rest = body:match("^%(([^%)]*)%)%s*(.*)$")
        if not t then break end
        if t == "M" or t == "Mission" then giver = l end
        body = rest
      end
      if giver then break end
    end
  end
  if not giver then return end
  local hours = tonumber(S("mission.list_hours")) or 12
  if now() - (MI.listed[vnum] or 0) < hours * 3600 then return end
  MI.listed[vnum] = now()
  EK.db.upsert("meta", { k = "missionlist:" .. vnum, v = tostring(now()) }, { "k" }, "v = excluded.v")
  local text = "missions: a giver here (" .. U.trim(giver):sub(1, 60) .. ")"
  if EK.phrases and EK.phrases.link then EK.phrases.link(text, "mission list") else EK.echo(text .. ": 'mission list'.", "cyan") end
end

function MI.show()
  local out = { "missions (learning: the kit reads, it does not start any yet):" }
  local givers = EK.db.query("SELECT vnum, name, area, note FROM places WHERE kind = 'missions' ORDER BY area, vnum") or {}
  out[#out + 1] = string.format("  %d giver rooms on the map", #givers)
  for i, g in ipairs(givers) do
    if i > 15 then out[#out + 1] = "    ..."; break end
    out[#out + 1] = string.format("    %s, %s (%s): %s", tostring(g.area or "?"), tostring(g.name or "?"), tostring(g.vnum),
      tostring(g.note or ""))
  end
  local rows = EK.db.query("SELECT ts, detail, line FROM events WHERE kind = 'mission_answer' ORDER BY ts DESC LIMIT 8") or {}
  out[#out + 1] = string.format("  %d kinds of answer read (newest first):", #rows)
  for _, r in ipairs(rows) do
    out[#out + 1] = string.format("    %s  %s: %s", os.date("%H:%M", math.floor(tonumber(r.ts) or 0)), tostring(r.detail),
      tostring(r.line or ""):gsub("\n", " / "):sub(1, 160))
  end
  for _, l in ipairs(out) do EK.echo(l, "cyan") end
end

function MI.init()
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'missionlist:%'") or {}) do
    local v = tonumber(r.k:match("(%d+)$"))
    if v then MI.listed[v] = tonumber(r.v) or 0 end
  end
  EK.capture.register("mission", MI.on_answer, { "^mission$", "^mission%s", "^ms%s", "^ms$" })
  EK.listen("roomtext", function(lines, vnum) pcall(MI.on_roomtext, lines, vnum) end)
end

return MI
