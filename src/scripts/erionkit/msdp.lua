-- Erion's MSDP event stream (the variables its official sound pack subscribes to with REPORT).
-- It gives format-independent signals: MOBDEATH, DIED, BOTCHECK, LEVELUP, PETDIED, UNIQUE_MOB, and the text
-- of tells/says/gtells. Everything received is logged; the text triggers stay the primary source.
local M = {}
local U = EK.util

M.REPORT = { "TELL", "SAY", "GTELL", "YELL", "WHISPER", "FCHAT", "SPOUSE", "GHOUSE", "AUCTION",
             "MOBDEATH", "DIED", "BOTCHECK", "LEVELUP", "FAUX_LEVEL", "PETDIED", "UNIQUE_MOB", "BOSS_HP_PERCENT",
             "SKILL_IMPROVE", "GOTMAIL", "ACHIEVEMENT", "QUEST_COMPLETE", "QUEST_FAIL", "EXPEDCOMPLETE", "SPRITE",
             "EVENT_START", "GOLD_PILE", "ENTER_AREA", "AREA_REPOP", "LEAVE_PET_BEHIND",
             -- standard MSDP room variables (not used by the sound pack): the map uses them if Erion sends them
             "ROOM_VNUM", "ROOM_NAME", "ROOM_EXITS", "AREA_NAME" }

-- logged only (msdp_log), not recorded as events
M.QUIET = { ROOM_VNUM = true, ROOM_NAME = true, ROOM_EXITS = true, AREA_NAME = true, REPORTABLE_VARIABLES = true,
            GOLD_PILE = true, ENTER_AREA = true, AREA_REPOP = true }

M.CHANNELS = { TELL = "tell", SAY = "say", GTELL = "gtell", YELL = "yell", WHISPER = "whisper", FCHAT = "fchat",
               SPOUSE = "spouse", GHOUSE = "ghouse", AUCTION = "auction" }

M.received = 0
M.sent = false
M.boss_hp = nil

function M.report()
  if not EK.settings.on("msdp") then return end
  for _, v in ipairs(M.REPORT) do
    -- IAC SB MSDP MSDP_VAR "REPORT" MSDP_VAL "<variable>" IAC SE
    zs.cmd.sendsb(69, "\1REPORT\2" .. v)
  end
  -- what Erion can report (answered as REPORTABLE_VARIABLES, kept in msdp_log)
  zs.cmd.sendsb(69, "\1LIST\2REPORTABLE_VARIABLES")
  M.sent = true
end

local function value_of(json)
  local v = U.unjson(json)
  if v == nil then v = json end
  if type(v) == "table" then return U.json(v) end
  return tostring(v)
end

function M.on_msdp(var, json)
  M.received = M.received + 1
  local value = value_of(json)
  EK.db.insert("msdp_log", { ts = U.now(), session = EK.state.session, var = var, value = value })
  local n = tonumber(value) or 0
  local chan = M.CHANNELS[var]
  if chan then
    if value == "" then return end
    -- the text trigger usually records the same message first; give it a moment, then fill gaps only
    azmud.after(0.6, function()
      local rec = EK.comms.classify(value) or { channel = chan, dir = (chan == "tell" or chan == "whisper") and "in" or "chan", msg = value }
      EK.comms.record(rec, value, "msdp")
    end)
  elseif var == "MOBDEATH" and n > 0 then
    -- only a death in your own fight (or the moment after it) counts as your kill
    local f = EK.combat.fight
    if f then EK.combat.kill(nil, 0, nil, "msdp")
    elseif EK.combat.last and U.now() - EK.combat.last.stop < 3 then EK.combat.kill(nil, 0, nil, "msdp", EK.combat.last) end
  elseif var == "DIED" and n > 0 then
    EK.combat.death("MSDP: DIED")
  elseif var == "BOTCHECK" and n > 0 then
    EK.alerts.botcheck("MSDP: BOTCHECK")
  elseif var == "LEVELUP" and n > 0 then
    EK.events.record("level_msdp", value, nil)
  elseif var == "PETDIED" and n > 0 then
    EK.events.record("pet_died", value, nil)
    EK.emit("pet_died")
    if EK.settings.on("pets.manage") and U.lower(EK.settings.get("pets.dead") or "fade") ~= "off" then
      EK.warn("One of your pets died: px out of combat fades it from Limbo and raises a new one.")
    else
      EK.warn("One of your pets died. 'pet fade <id>' frees its place; 'rz' raises another from a corpse.")
    end
  elseif var == "AREA_REPOP" and n > 0 then
    EK.emit("area_repop", EK.state.area())
  elseif var == "LEAVE_PET_BEHIND" and n > 0 then
    EK.emit("pets_left")
  elseif var == "UNIQUE_MOB" and n > 0 then
    EK.events.record("unique_mob", EK.state.cur.room, nil)
    EK.echo("A unique monster is here.", "bold cyan")
    if EK.settings.get("alert.event") == "beep" then azmud.beep() end
  elseif var == "BOSS_HP_PERCENT" then
    M.boss_hp = tonumber(value)
  elseif var == "GOTMAIL" and n > 0 then
    EK.echo("You have mail.", "bold cyan")
  elseif var == "ROOM_VNUM" or var == "ROOM_NAME" or var == "ROOM_EXITS" or var == "AREA_NAME" then
    EK.mapper.on_msdp(var, value)
  elseif not M.QUIET[var] then
    EK.events.record("msdp:" .. U.lower(var), value, nil)
  end
end

function M.init()
  M.sent = false
  EK.on("onMSDP", M.on_msdp)
  -- after telnet negotiation (the soundpack reports right after the server's WILL MSDP)
  EK.listen("connect", function() azmud.after(2, M.report) end)
  EK.listen("login", function() if not M.sent then M.report() end end)
  if azmud.isconnected() then azmud.after(1, M.report) end
end

return M
