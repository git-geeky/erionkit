-- buffup: your useful out-of-combat buffs, one press at a time.
--
--   buffup         reads 'aff', then casts the first buff of necro.buffs you know (at px.min_pct or better) that is
--                  not on you, and says which are still off: press it again for the next one
--   buffup ?       which buffs, which are on and for how long
-- When one wears off (its wear-off line, or the time 'aff' gave it runs out), out of a fight, the kit says so with
-- 'buffup' as a link (buffup.keep on). Nothing is cast for you. 'bf' (necro.lua) casts the first of the list too.
local B = EK.keep("buffup")
local U = EK.util

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function now() return U.now() end
local function N() return EK.necro end
local function H() return EK.hunt end
local function T() return EK.tactics end

B.expire = B.expire or {}     -- buff -> when 'aff' said it runs out (nil: permanent or unknown)
B.tries = B.tries or {}       -- buff -> times sent for an upkeep (last 10 minutes)

-- the buffs worth keeping: necro.buffs, the ones you know at px.min_pct or better
function B.list()
  local out = {}
  for name in tostring(S("necro.buffs") or ""):gmatch("[^,]+") do
    name = U.trim(U.lower(name))
    local s = N().SPELLS[name]
    -- known for sure ('prac' read it, or Erion cast it): N.has alone counts a spell of your level you never learned
    local known = N().known and N().known[name] == true or ((N().pct and N().pct[name]) or 0) > 0
    if s and known and N().has(name) and T().usable(name, true) then out[#out + 1] = name end
  end
  return out
end

-- Whether a buff is on you. 'aff' read after the buff's own line ("An unholy symbol binds its magic with your body.")
-- is the truth; a death after both takes every buff (live: killed 20 s after buffup, and unholy symbol, banshee aura
-- and death aura were not recast: their lines still counted for 10 minutes).
B.aff_seen = B.aff_seen or {}
local function is_on(name)
  local h = H()
  local applied = (h.applied and h.applied[name]) or 0
  local died = B.died_ts or 0
  if died > applied and died > (B.aff_ts or 0) then return false end
  if (B.aff_ts or 0) > applied then
    local e = B.expire[name]
    if e and now() >= e then return false end
    if h.worn and h.worn[name] and h.worn[name] > B.aff_ts then return false end
    return B.aff_seen[name] == true
  end
  return applied > 0 and now() - applied < 600
end

B.is_on = function(name) return is_on(name) end

-- the time left on each buff 'aff' shows: "darkvision           L.97  : see in the dark (1:22:30)"
function B.on_aff(lines)
  B.aff_ts = now()
  local seen = {}
  for _, l in ipairs(lines or {}) do
    local low = U.lower(l):gsub("'", "")
    local nm = low:match("^(%a[%a ]-)%s+l%.%d+")
    if nm then
      nm = U.trim(nm)
      local a, b, c = low:match("%((%d+):(%d+):?(%d*)%)")
      local secs
      if a then secs = (c ~= "" and (tonumber(a) * 3600 + tonumber(b) * 60 + tonumber(c))) or (tonumber(a) * 60 + tonumber(b)) end
      if low:find("permanent", 1, true) then secs = nil end
      seen[nm] = true
      B.expire[nm] = secs and (now() + secs) or nil
    end
  end
  B.aff_seen = seen
  for name in pairs(B.expire) do if not seen[name] then B.expire[name] = nil end end
end

local function cast(name)
  local s = N().SPELLS[name]
  local cmd = T().cmd_for(name, s and s.self and EK.state.char or nil)
  if EK.assist and EK.assist.allow then EK.assist.allow(cmd, 5) end
  azmud.send(cmd)
  return cmd
end

-- read 'aff', then call fn when its answer is in (or after 6 s)
-- read 'aff', then call fn when its answer is in; no answer in 10 s (a run of casts ahead of it): nothing is cast
-- blind (live: true sight and disguise were cast while on, after eight ethereal binds)
local function after_aff(fn)
  local t0 = now()
  if EK.assist and EK.assist.allow then EK.assist.allow("aff", 5) end
  azmud.send("aff")
  local function wait()
    if (B.aff_ts or 0) >= t0 then return fn() end
    if now() - t0 > 10 then
      B.running = false
      EK.events.record("buffup_noaff", "no answer to aff", nil)
      return
    end
    azmud.after(0.3, wait)
  end
  azmud.after(0.3, wait)
end

-- one press: aff, then the first buff that is off
function B.run(manual)
  if B.running then
    if manual then EK.echo("buffup: already on it.", "cyan") end
    return
  end
  B.running = true
  after_aff(function()
    B.running = false
    local missing = {}
    for _, name in ipairs(B.list()) do if not is_on(name) then missing[#missing + 1] = name end end
    if #missing == 0 then
      if manual then EK.echo("buffup: all your buffs are on (" .. table.concat(B.list(), ", ") .. ").", "cyan") end
      return
    end
    local name = missing[1]
    local t = now()
    local recent = {}
    for _, x in ipairs(B.tries[name] or {}) do if t - x < 600 then recent[#recent + 1] = x end end
    recent[#recent + 1] = t
    B.tries[name] = recent
    if H().worn then H().worn[name] = nil end
    cast(name)
    EK.echo("buffup: " .. name .. (#missing > 1 and ("  (still off: " .. table.concat(missing, ", ", 2) .. " - buffup again)") or ""), "cyan")
    EK.events.record("buffup", name, "you")
  end)
end

-- a buff that is off while you play: said (with 'buffup' as a link), at most once in 5 minutes
function B.due()
  if not on("buffup.keep") then return nil end
  if EK.state.fighting() or (EK.mapper and EK.mapper.walk) then return nil end
  if N().pos and N().pos ~= "stand" then return nil end
  for _, name in ipairs(B.list()) do
    if not is_on(name) then return name end
  end
  return nil
end

function B.tick()
  if B.running then return end
  local d = B.due()
  if not d or now() - (B.said or 0) < 300 then return end
  B.said = now()
  local text = "buffup: " .. d .. " is off"
  if EK.phrases and EK.phrases.link then EK.phrases.link(text, "buffup") else EK.echo(text .. " ('buffup').", "cyan") end
end

function B.status()
  local lines = { string.format("buffup: a buff that wears off is said %s", on("buffup.keep") and "(on; 'buffup off' stops it)" or "(off; 'buffup on')") }
  for _, name in ipairs(B.list()) do
    local e = B.expire[name]
    lines[#lines + 1] = string.format("  %-16s %s", name, is_on(name) and (e and string.format("on, %d min left", math.floor((e - now()) / 60))
      or "on") or "off")
  end
  local skipped = {}
  for name in tostring(S("necro.buffs") or ""):gmatch("[^,]+") do
    name = U.trim(U.lower(name))
    local ok = false
    for _, n in ipairs(B.list()) do if n == name then ok = true end end
    if not ok then skipped[#skipped + 1] = name end
  end
  if #skipped > 0 then lines[#lines + 1] = "  not cast (not known, or under px.min_pct): " .. table.concat(skipped, ", ") end
  lines[#lines + 1] = "  the list: ek set necro.buffs <spell,spell,...>"
  U.show(lines, "cyan")
end

function B.cmd(arg)
  local a = U.lower(U.trim(arg or ""))
  if a == "on" or a == "keep" then
    EK.settings.set("buffup.keep", "on")
    return EK.echo("buffup: a buff that wears off is said, with 'buffup' to cast it.", "cyan")
  elseif a == "off" then
    EK.settings.set("buffup.keep", "off")
    return EK.echo("buffup: buffs that wear off are no longer said.", "cyan")
  elseif a == "?" or a == "status" or a == "list" then
    return B.status()
  end
  if EK.state.fighting() then return EK.warn("buffup: not in a fight.") end
  B.run(true)
end

function B.init()
  B.running = false
  EK.alias("buffup", function(a) B.cmd(a) end)
  EK.listen("aff", function(lines) pcall(B.on_aff, lines) end)
  EK.listen("died", function() B.died_ts = now(); B.aff_seen = {}; B.expire = {} end)
  EK.every("buffup", 5, function() local ok, err = pcall(B.tick); if not ok then B.running = false; EK.events.record("buffup_error", tostring(err), nil) end end)
end

return B
