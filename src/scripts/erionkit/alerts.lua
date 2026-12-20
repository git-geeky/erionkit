-- Alerts: highlight, beep or play a sound by setting. Bot checks get a loud, repeating alert and are never answered.
local A = EK.keep("alerts")
local U = EK.util

A.STYLE = {
  tell = "bold magenta", whisper = "bold magenta", mention = "bold yellow", gtell = "bold green",
  say = "bold white", yell = "yellow", channel = "default", lowhp = "bold red", pethp = "bold red",
  event = "bold cyan", botcheck = "bold yellow on red",
}

A.counts = {}
A.botcheck_until = A.botcheck_until or 0

local function sound_or_beep(mode)
  if mode == "beep" then azmud.beep()
  elseif mode:find("^sound:") then
    local file = U.trim(mode:sub(7))
    local ok = pcall(azmud.sound, file)
    if not ok then azmud.beep() end
  end
end

-- kind: tell, whisper, mention, gtell, say, yell, channel, lowhp, pethp, event
function A.fire(kind, text)
  local mode = U.lower(tostring(EK.settings.get("alert." .. kind) or "off"))
  if mode == "off" then return end
  A.counts[kind] = (A.counts[kind] or 0) + 1
  if azmud.line then pcall(function() azmud.line:colorall(A.STYLE[kind] or "bold") end) end
  if text and not azmud.line then EK.echo(text, A.STYLE[kind]) end
  sound_or_beep(mode)
end

-- Banner for things that need you now (low hp, bot check).
function A.banner(text, style, more)
  azmud.echo(string.rep("!", 70), style)
  azmud.echo("!!  " .. text, style)
  for _, l in ipairs(more or {}) do azmud.echo("!!  " .. l, style) end
  azmud.echo(string.rep("!", 70), style)
end

-- Only the clip volume changes. Preserve pending alerts across a kit reload.
local volumes = {25, 45, 70, 100}
function A.attention(reason)
  if A.pending and (A.pending.reason == reason or A.pending.reason == "bot check") then return end
  A.pending = { reason = reason, step = 0, due = U.now() }
  EK.events.record("attention", reason)
  A.remind()
end
function A.ack()
  if A.pending then EK.events.record("attention_ack", A.pending.reason) end
  A.pending = nil
end
function A.remind()
  local p, t = A.pending, U.now()
  if not p or t < p.due then return end
  if p.reason == "bot check" and t >= A.botcheck_until then A.ack(); return end
  p.step = math.min(#volumes, p.step + 1)
  p.due = t + (p.step == #volumes and 45 or 20)
  EK.warn("Attention needed / " .. p.reason)
  if azmud.silent and azmud.silent() then
    pcall(alert, 3)          -- alert.sound off: the taskbar flashes, no sound
  elseif EK.HOST == "mudlet" then
    local ok, played = pcall(playSoundFile, getMudletHomeDir():gsub("\\", "/") .. "/erionkit/sounds/beep.wav", volumes[p.step])
    if not ok or played == false then azmud.beep() end
    pcall(alert, 3)
  else azmud.beep() end
end

A.botcheck_last = A.botcheck_last or 0
function A.botcheck(line)
  if azmud.line then pcall(function() azmud.line:colorall(A.STYLE.botcheck) end) end
  EK.events.record("botcheck", line, line)
  if U.now() - A.botcheck_last < 15 then return end   -- one alert per bot check (two lines announce it)
  A.botcheck_last = U.now()
  A.counts.botcheck = (A.counts.botcheck or 0) + 1
  A.botcheck_until = U.now() + 300
  EK.emit("botcheck", line)
  local mode = U.lower(tostring(EK.settings.get("alert.botcheck") or "loud"))
  A.banner("BOT CHECK: a player is asking you a question. Answer it yourself within 5 minutes:  botcheck reply <answer>   ('botcheck' shows the question)", A.STYLE.botcheck)
  EK.comms.window("BOT CHECK: " .. tostring(line))
  azmud.status("BOT CHECK - answer with: botcheck reply <answer>")
  if mode == "loud" then A.attention("bot check") else azmud.beep() end
end

function A.botcheck_answered()
  A.botcheck_until = 0
  if A.pending and A.pending.reason == "bot check" then A.ack() end
end

-- hp / pet hp thresholds, edge-triggered (one alert per drop below the line)
local low_armed, pet_armed = true, {}
function A.on_prompt(cur, prev)
  local limit = EK.settings.get("alert.lowhp") or 0
  local pct = U.pct(cur.hp, cur.maxhp)
  if limit > 0 and pct then
    if pct < limit and low_armed then
      low_armed = false
      A.counts.lowhp = (A.counts.lowhp or 0) + 1
      A.banner(string.format("LOW HP: %d%% (%s/%s)", pct, U.commas(cur.hp), U.commas(cur.maxhp)), A.STYLE.lowhp)
      azmud.beep()
    elseif pct >= limit + 10 then
      low_armed = true
    end
  end
  local plimit = EK.settings.get("alert.pethp") or 0
  if plimit > 0 then
    for _, p in ipairs(cur.pets or {}) do
      local armed = pet_armed[p.id] ~= false
      if p.pct < plimit and armed then
        pet_armed[p.id] = false
        A.counts.pethp = (A.counts.pethp or 0) + 1
        azmud.beep()
        EK.echo(string.format("Pet %d is at %d%% - 'ph' heals the weakest undead pet.", p.id, p.pct), A.STYLE.pethp)
      elseif p.pct >= plimit + 15 then
        pet_armed[p.id] = true
      end
    end
  end
end

-- All of Mudlet's audio off: Mudlet 5's own switches, the same as the Options menu's "Mute sounds from Mudlet"
-- (muteMediaAPI: every script's sound, the kit's beep included) and "Mute sounds from the game (MCMP, MSP)"
-- (muteMediaGame), set at every load while mudlet.mute is on; what plays now is stopped; and the kit's own master
-- switch alert.sound goes off once. Alerts still highlight and flash the taskbar.
function A.mute_all(first)
  if EK.HOST ~= "mudlet" or not EK.settings.on("mudlet.mute") then return false end
  local ok, err = pcall(setConfig, { muteMediaAPI = true, muteMediaGame = true })
  if not ok then
    local a1 = pcall(setConfig, "muteMediaAPI", true)
    local a2 = pcall(setConfig, "muteMediaGame", true)
    ok = a1 and a2
  end
  local got = "?"
  pcall(function() got = tostring(getConfig("muteMediaAPI")) .. "/" .. tostring(getConfig("muteMediaGame")) end)
  pcall(stopSounds)
  pcall(stopMusic)
  if first then
    EK.settings.set("alert.sound", "off")
    EK.events.record("audio_off", "mudlet", string.format("muteMediaAPI/muteMediaGame now %s (setConfig %s), alert.sound off%s",
      got, ok and "ok" or "refused", (not ok and err) and ("; " .. tostring(err)) or ""))
  end
  return true
end

function A.init()
  A.counts = {}
  local done = EK.db.one("SELECT v FROM meta WHERE k = 'migr:mute0207'")
  pcall(A.mute_all, not done)
  if not done then EK.db.upsert("meta", { k = "migr:mute0207", v = "1" }, { "k" }, "v = excluded.v") end
  EK.trigger("botcheck_ask", [[^Another player is inquiring if you are botting]], function() A.botcheck(azmud.line and azmud.line.text) end)
  EK.trigger("botcheck_banner", [[\*\*\* ?Bot Check! ?\*\*\*]], function() A.botcheck(azmud.line and azmud.line.text) end)
  EK.listen("prompt", A.on_prompt)
  EK.every("attention", 2, A.remind)
end

return A
