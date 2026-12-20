-- Pet manager: keeps your undead as strong as the corpses around you allow. px's between-fight upkeep asks it what
-- to do next, one action per press; it never sends anything by itself.
--
--   dead pets     a pet that dies goes to Limbo and still counts against your limit: the kit fades it ('pet fade <id>',
--                 its belongings come back in a bag) and raises a new one from the best corpse at hand
--                 (pets.dead fade | release | off; release costs 100 gold x the pet's level).
--   spare corpses  at your pet limit, the best corpse of the zone is picked up and preserved ('preserve', level 5), so a
--                 dead pet is replaced at once and a weak one can be swapped (pets.spares, 1).
--   upgrades      at your limit, a preserved corpse 2+ levels above your weakest pet replaces it: 'dismiss <id>.pet
--                 confirm' (its items come back to you), then the raise (pets.upgrade on, pets.margin 2 levels).
--   feeding       undead pets heal by eating corpses: below pets.feed % a pet eats a corpse nobody needs.
--
-- How strong is a pet? Its level (Erion's 'pets' list: damage grows with level, hp is 500 until level 39). An
-- animated mob comes back at the corpse's level, even above yours, as far as animate allows (learned); so the best
-- corpse is the highest-level one you can animate. Corpse levels come from the room's "(Level N)" tags and your
-- inventory ("the corpse of an irate bee (20)").
local P = EK.keep("pets")
local U = EK.util

P.names = P.names or {}        -- id -> pet name (from the kit's raise, else from Erion's 'pets' list)
P.levels = P.levels or {}      -- id -> level (from 'pets', else the level it was raised at)
P.raised = P.raised or {}      -- id -> time the kit raised it
P.limbo = P.limbo or {}        -- id -> time it was seen dead (Limbo)
P.carried = P.carried or {}    -- corpses in your inventory, newest first: { mob, level, preserved, ts, purpose, tries }
P.sent = P.sent or {}          -- "fade:3" -> time sent, so nothing is repeated while Erion answers
P.refused = P.refused or {}    -- what Erion refused: feed / release / dismiss -> time
P.prev_ids = P.prev_ids or {}
P.notlimbo = P.notlimbo or {}  -- id -> time Erion said it was not in Limbo
P.dam = P.dam or {}            -- id -> { min, max } damage from Erion's 'pets' list
P.gear = P.gear or {}          -- id -> { slot -> item name } the kit gave it (items.pets)

local KINDWORDS = { { "skeletal warrior", "warrior" }, { "skeletal mage", "mage" }, { "vampire", "vampire" },
                    { "demon", "demon" }, { "golem", "golem" } }
local SUMMONED = { warrior = true, mage = true, vampire = true }
local REFUSE_WORDS = { "can't", "cannot", "won't", "don't", "do not", "not ", "isn't", "no such", "huh", "what?",
                       "nothing", "refuse", "unable", "must " }

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function now() return U.now() end
local function cur() return EK.state.cur or {} end
local function T() return EK.tactics end
local function N() return EK.necro end
local function char() return EK.state.char or "?" end
local function lvl() return cur().level or 0 end
local function low(s) return U.lower(U.trim(s or "")) end

local function refused(text)
  for _, w in ipairs(REFUSE_WORDS) do if text:find(w, 1, true) then return true end end
  return false
end

function P.kind_of_name(name)
  local n = low(name)
  for _, kw in ipairs(KINDWORDS) do if n:find(kw[1], 1, true) then return kw[2] end end
  return "animated"
end

function P.kind(id)
  return (T().pets.kinds or {})[id] or (P.names[id] and P.kind_of_name(P.names[id])) or nil
end

-- ------------------------------------------------------------------ counting

-- Live pets on the prompt (a pet in Limbo is left out even if the prompt still lists it).
function P.live()
  local out = {}
  for _, p in ipairs(cur().pets or {}) do
    if not P.limbo[p.id] and p.pct > 0 then out[#out + 1] = p end
  end
  return out
end

-- Every pet that counts against your limit: the prompt's, plus Limbo pets the prompt no longer shows.
function P.count()
  local n, shown = 0, {}
  for _, p in ipairs(cur().pets or {}) do n = n + 1; shown[p.id] = true end
  for id in pairs(P.limbo) do if not shown[id] then n = n + 1 end end
  return n
end

-- Your pet limit: 1 + undead mastery (+1 per 20%, help 'undead mastery'), or what Erion said when it refused.
function P.cap()
  local pets = T().pets
  local um = N().pct and N().pct["undead mastery"]
  if pets.cap and (um == nil or pets.cap_um == um) then return pets.cap end
  if um then return 1 + math.min(5, math.floor(um / 20)) end
  return pets.cap
end

function P.full()
  local cap = P.cap()
  return cap ~= nil and P.count() >= cap
end

-- ------------------------------------------------------------------ strength

-- Damage per second dealt by an actor over its last 15 recorded fights (each fight counts at least 3 s, one round).
-- role "pet": its hits on the mob you fought; role "mob": a mob's hits on you and your pets. Shown in 'ek pets'.
P.cache = P.cache or {}
function P.dps(name, role)
  name = low(name)
  if name == "" then return nil, 0 end
  local key = role .. "|" .. name
  local c = P.cache[key]
  if c and now() - c.ts < 60 then return c.v, c.n end
  local q = EK.db.q(name)
  local where
  if role == "pet" then
    where = "lower(d.actor) = " .. q .. " AND lower(d.target) = lower(f.mob)"
  else
    where = "lower(d.actor) = " .. q .. " AND lower(f.mob) = " .. q .. " AND lower(d.target) <> " .. q
  end
  local row = EK.db.one("SELECT sum(t) AS t, sum(s) AS s, count(*) AS n FROM (SELECT f.id, sum(d.total) AS t, " ..
    "max(max(f.stop - f.start, 3.0)) AS s FROM fight_damage d JOIN fights f ON f.id = d.fight WHERE " .. where ..
    " AND f.stop > f.start AND f.char = " .. EK.db.q(char()) .. " GROUP BY f.id ORDER BY f.id DESC LIMIT 15)")
  local t, sec, n = row and tonumber(row.t), row and tonumber(row.s), row and tonumber(row.n) or 0
  local v = (t and sec and sec > 0) and t / sec or nil
  P.cache[key] = { v = v, n = n, ts = now() }
  return v, n
end

-- A pet's strength is its level (seen live in 'pets': L21 does 37-42, L22 39-44, L23 41-46, L26 46-52; hp is 500 for
-- all until level 39). { v = level, basis = "level" }
function P.strength(id)
  local l = P.levels[id]
  return l and { v = l, basis = "level", n = 1 } or nil
end

-- What a corpse gives: an animated mob comes back at the corpse's level, even above yours (live: a level-26 kangaroo
-- pet raised at level 22); summoned skeletons and vampires at the corpse's level up to yours (help).
function P.estimate(mob, level, spell)
  if not level then return nil end
  if spell and spell ~= "animate" then return { v = math.min(level, lvl()), basis = "level", n = 1 } end
  return { v = level, basis = "level", n = 1 }
end

-- How far above your level animate still works: learned from Erion (the highest gap that worked, the lowest that
-- was refused for its level). +4 was seen live; higher gaps are tried only into a free slot, never by a swap.
P.gap = P.gap or { ok = 4, fail = nil }
function P.learn_gap(level, ok)
  if not level or lvl() <= 0 then return end
  local g = level - lvl()
  if ok then
    if g > (P.gap.ok or -99) then P.gap.ok = g end
    if P.gap.fail and P.gap.fail <= g then P.gap.fail = nil end
  elseif not P.gap.fail or g < P.gap.fail then
    P.gap.fail = g
  end
  EK.db.upsert("meta", { k = "animgap:" .. char(), v = tostring(P.gap.ok or "") .. "|" .. tostring(P.gap.fail or "") }, { "k" }, "v = excluded.v")
end

-- known to work (swaps), or worth a try (free slot: up to 3 levels past what worked, below what failed)
function P.gap_ok(level, trying)
  if not level then return trying == true end     -- unknown level: worth a try into a free slot, never a swap
  local g = level - lvl()
  if P.gap.fail and g >= P.gap.fail then return false end
  if g <= (P.gap.ok or 4) then return true end
  return trying and g <= (P.gap.ok or 4) + 3
end

-- The mob's level: room tags seen by cull ("(Level 29)"), else the mobs table.
function P.mob_level(name)
  local n = low(name)
  if n == "" then return nil end
  for _, l in pairs((EK.hunt and EK.hunt.lines) or {}) do
    if l.level and low(l.name) == n then return l.level end
  end
  local row = EK.db.one("SELECT level FROM mob_lines WHERE lower(name) = " .. EK.db.q(n) .. " AND level IS NOT NULL ORDER BY last DESC LIMIT 1")
  if row and tonumber(row.level) then return tonumber(row.level) end
  row = EK.db.one("SELECT level FROM mobs WHERE lower(name) = " .. EK.db.q(n) .. " AND level IS NOT NULL")
  return row and tonumber(row.level) or nil
end

-- Rooms where raising is refused ("The mayor does not allow animating the dead in the city limits.", seen live in
-- one room of Kyeldor Zoo while the rest of the zoo allows it): marked per room.
P.noraise = P.noraise or {}
function P.no_raise_here(spell)
  local room = EK.state.room()
  if not room then return end
  if not P.noraise[room] then
    P.noraise[room] = true
    EK.db.upsert("meta", { k = "noraiseroom:" .. room, v = "1" }, { "k" }, "v = excluded.v")
    EK.echo("No raising the dead in this room (city limits): the kit does not pick corpses up for it here.")
  end
end

function P.raise_allowed()
  return not P.noraise[EK.state.room() or -1]
end

-- Can this corpse be raised with the spell (as far as the kit knows)?
function P.raisable(mob, level, spell, trying)
  if not P.raise_allowed() then return false end
  if T().raisefail[(mob or "?") .. "|" .. spell] then return false end
  local s = N().SPELLS[spell]
  if s and s.corpse and level and level < (s.lvl or 0) then return false end   -- "no lower than the level of the spell"
  if spell == "animate" and not P.gap_ok(level, trying ~= false) then return false end
  return true
end

local function animatable_for_swap(mob, level)
  return level ~= nil and P.raisable(mob, level, "animate", false)
end

-- ------------------------------------------------------------------ carried corpses

local function act(cmd, why, extra)
  local a = { cmd = cmd, why = why, lag = false }
  for k, v in pairs(extra or {}) do a[k] = v end
  return a
end

local function once(key, secs)
  local t = P.sent[key]
  if t and now() - t < (secs or 20) then return false end
  return true
end


function P.target(idx)
  return (idx or 1) <= 1 and "corpse" or (idx .. ".corpse")
end

function P.save_carried()
  local parts = {}
  for _, c in ipairs(P.carried) do
    parts[#parts + 1] = table.concat({ (c.mob or "?"):gsub("[|;]", " "), tostring(c.level or ""), c.preserved and "1" or "0",
      c.purpose or "keep", string.format("%.0f", c.ts or 0) }, "|")
  end
  EK.db.upsert("meta", { k = "corpses:" .. char(), v = table.concat(parts, ";") }, { "k" }, "v = excluded.v")
end

function P.load_carried()
  P.carried = {}
  local row = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("corpses:" .. char()))
  if not row then return end
  for e in tostring(row.v):gmatch("[^;]+") do
    local mob, level, pres, purpose, ts = e:match("^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if mob and pres == "1" then   -- unpreserved corpses rot: only preserved ones are assumed still there
      P.carried[#P.carried + 1] = { mob = mob, level = tonumber(level), preserved = true, purpose = purpose, ts = tonumber(ts) or 0, tries = 0 }
    end
  end
end

local function keeps()
  local out = {}
  for i, c in ipairs(P.carried) do if c.purpose == "keep" and not c.bad then out[#out + 1] = { i = i, c = c } end end
  return out
end

-- 'get corpse' answered: the corpse is now first in your inventory
function P.on_got(purpose, mob, level)
  table.insert(P.carried, 1, { mob = mob, level = level, preserved = false, ts = now(), purpose = purpose or "raise", tries = 0 })
  P.save_carried()
end

function P.forget_carried(why)
  if #P.carried > 0 and why then EK.echo("Pets: lost track of the corpses you carry (" .. why .. "); checking your inventory.") end
  P.carried = {}
  P.inv_ts = nil
  P.save_carried()
end

-- Your inventory's corpses ('inventory search corpse', or any 'i'/'inventory' you type), in the order Erion lists
-- them (newest first). The kit checks once per session before it picks a corpse up, so corpses you already carry
-- are eaten or raised first and never joined by a second.
function P.on_inventory(lines, cap)
  if EK.items and EK.items.on_inventory and not (cap.command or ""):find("search") then pcall(EK.items.on_inventory, lines) end
  local all = U.lower(table.concat(lines, " "))
  if (cap.command or ""):find("search") and not all:find("corpse of", 1, true)
     and (all:find("huh", 1, true) or all:find("syntax", 1, true) or all:find("invalid", 1, true) or all:find("unknown", 1, true)) then
    P.inv_plain = true      -- no 'inventory search' here: the plain list next time
    return
  end
  local list, saw = {}, false
  for _, raw in ipairs(lines) do
    local l = U.trim((raw or ""):gsub("\27%[[%d;]*m", ""))
    local ll = l:lower()
    local mob = ll:match("corpse of (.+)$")
    if mob then
      saw = true
      local n = tonumber(ll:match("^[%(%[]%s*(%d+)%s*[%)%]]") or ll:match("^(%d+)%s*x%s") or ll:match("%sx%s*(%d+)%s*$") or "1") or 1
      mob = U.trim(mob:gsub("%s*[%(%[].*$", ""):gsub("%s+x%s*%d+%s*$", ""))
      local pres = ll:find("preserv", 1, true) ~= nil
      -- what the kit knew of it (preserved, why it is carried) carries over by name
      local known
      for _, k in ipairs(P.carried) do if low(k.mob) == mob and not k.used then known = k; k.used = true; break end end
      for _ = 1, math.min(n, 20) do
        list[#list + 1] = { mob = mob, level = known and known.level or P.mob_level(mob), preserved = pres or (known and known.preserved) or false,
                            purpose = known and known.purpose or "keep", ts = known and known.ts or now(), tries = 0 }
      end
    end
  end
  for _, k in ipairs(P.carried) do k.used = nil end
  -- an inventory with no corpse line: none carried (a search answer may say "nothing" / "no items")
  if saw or #lines > 0 then
    P.carried = list
    P.inv_ts = now()
    P.save_carried()
  end
end

function P.inv_known()
  return P.inv_ts ~= nil
end

function P.inv_act(why)
  if not once("inventory", 20) then return nil end
  return act(P.inv_plain and "inventory" or "inventory search corpse", why or "which corpses you carry", { sentkey = "inventory" })
end

-- ------------------------------------------------------------------ what to do next (upkeep asks, in order)




-- 1. a pet in Limbo: fade (or release) it. Also: pets left behind come back with 'petcall'.
function P.limbo_act(notes)
  if not on("pets.manage") then return nil end
  if P.left and now() - P.left < 120 and #(cur().pets or {}) > 0 and once("petcall", 30) then
    P.left = nil
    return act("petcall", "your pets were left behind", { sentkey = "petcall" })
  end
  local mode = U.lower(S("pets.dead") or "fade")
  if mode == "off" then return nil end
  local ids = {}
  for id in pairs(P.limbo) do ids[#ids + 1] = id end
  table.sort(ids)
  for _, id in ipairs(ids) do
    if mode == "release" and not (P.refused.release and now() - P.refused.release < 3600) then
      if once("release:" .. id) then
        return act("pet release " .. id, string.format("pet %d is in Limbo: release it (%d gold)", id, 100 * (P.levels[id] or lvl())),
          { sentkey = "release:" .. id })
      end
    elseif once("fade:" .. id) then
      return act("pet fade " .. id, string.format("pet %d (%s) is in Limbo: fade it to raise a new one", id, P.names[id] or "?"),
        { sentkey = "fade:" .. id })
    end
  end
  -- a pet died and the kit could not tell which: Erion's pets list shows Limbo
  if P.died and now() - P.died < 120 and once("roster", 30) then
    return act("pets", "a pet died: which one is in Limbo?", { sentkey = "roster" })
  end
  return nil
end

-- 2. where the next raise comes from: { from = "room"|"carried", idx, mob, level } (room corpse = T's corpse_here())
function P.raise_source(c, spell)
  local needs_get = T().needs_get[spell]
  -- a corpse just picked up to be raised
  local first = P.carried[1]
  if needs_get and first and first.purpose == "raise" and not first.bad and now() - first.ts < 120 then
    return { from = "carried", idx = 1, mob = first.mob, level = first.level }
  end
  local room
  if c and c.n > 0 and P.raisable(c.mob, c.level, spell) then room = { from = "room", mob = c.mob, level = c.level } end
  if not needs_get then return room end
  -- a corpse you already carry is used before another is picked up (the best one, if you carry several)
  local best, bv
  for _, k in ipairs(keeps()) do
    if P.raisable(k.c.mob, k.c.level, spell) then
      local e = P.estimate(k.c.mob, k.c.level, spell)
      local v = e and e.v or -1
      if not best or v > bv then best, bv = k, v end
    end
  end
  if best then return { from = "carried", idx = best.i, mob = best.c.mob, level = best.c.level } end
  return room
end

-- 3. at your limit: keep the best corpse of the zone as a preserved spare
function P.keep_act(c, notes)
  if not on("pets.manage") then return nil end
  local spares = S("pets.spares") or 1
  -- carried corpses that still need preserving
  for i, k in ipairs(P.carried) do
    if k.purpose == "keep" and not k.preserved and not k.bad and N().has("preserve") then
      if (k.tries or 0) >= 3 then k.bad = true
      elseif once("preserve:" .. i, 8) then
        return act("cast 'preserve' " .. P.target(i), "keep the " .. (k.mob or "?") .. " corpse from rotting",
          { lag = true, spell = "preserve", sentkey = "preserve:" .. i, preserve = i })
      end
    end
  end
  -- too many: drop the worst (or a corpse that could not be preserved / raised)
  local ks = keeps()
  for i, k in ipairs(P.carried) do
    if k.bad or (k.purpose == "raise" and now() - k.ts > 120) then
      if once("drop:" .. i, 8) then
        return act("drop " .. P.target(i), "the " .. (k.mob or "?") .. " corpse is of no use", { sentkey = "drop:" .. i, drop = i })
      end
    end
  end
  if #ks > spares then
    local worst, wv
    for _, k in ipairs(ks) do
      local e = P.estimate(k.c.mob, k.c.level, "animate")
      local v = e and e.v or -1
      if not worst or v < wv then worst, wv = k, v end
    end
    if worst and once("drop:" .. worst.i, 8) then
      return act("drop " .. P.target(worst.i), "a better spare corpse replaced the " .. (worst.c.mob or "?"),
        { sentkey = "drop:" .. worst.i, drop = worst.i })
    end
  end
  -- a fresh corpse worth keeping? Only while you carry fewer than pets.spares (1): never a second one beside it, and
  -- not while you are too full to eat (it would only pile up).
  if spares <= 0 or not c or c.n <= 0 or c.noget or not c.mob then return nil end
  if now() < (T().full_until or 0) then return nil end
  if not (T().usable("animate") and T().needs_get.animate) then return nil end
  if (P.no_carry or 0) > now() then return nil end
  if not P.raisable(c.mob, c.level, "animate", true) then return nil end
  local margin = S("pets.margin") or 2
  local _, ws = P.weakest()
  if c.level and c.level < lvl() - 2 and not (ws and c.level >= ws.v + margin) then return nil end
  local lv = c.level and (" (level " .. c.level .. ")") or ""
  if #P.carried >= spares then
    -- one corpse at most: a corpse 2+ levels better replaces your spare, which you eat first
    local best
    for _, k in ipairs(P.carried) do if not best or (k.level or 0) > (best.level or 0) then best = k end end
    if c.level and best and (best.level or 0) + margin <= c.level and now() - (T().no_eat or 0) > 3600 then
      return act("eat corpse", string.format("eat your %s corpse to make room for the %s%s", best.mob or "?", c.mob, lv),
        { lag = true, eat = true })
    end
    return nil
  end
  if not P.inv_known() then return P.inv_act("check for corpses you already carry before picking one up") end
  return act("get corpse", "a spare " .. c.mob .. " corpse" .. lv .. " for your next pet", { getcorpse = "keep" })
end

-- The live pet of the lowest known level (a golem or demon never: there is only one of each, help 828 / 831).
P.SPECIAL = { golem = true, demon = true }
function P.weakest()
  local w, ws
  for _, p in ipairs(P.live()) do
    local s = not P.SPECIAL[P.kind(p.id) or ""] and P.strength(p.id)
    if s and (not w or s.v < ws.v) then w, ws = p, s end
  end
  return w, ws
end

-- 4. at your limit: swap the weakest pet for a clearly stronger preserved corpse
function P.upgrade_act(notes)
  if not (on("pets.manage") and on("pets.upgrade")) then return nil end
  if not P.full() or next(P.limbo) then return nil end
  if (P.refused.dismiss or 0) > 0 and now() - P.refused.dismiss < 86400 then return nil end
  if P.last_swap and now() - P.last_swap < 600 then return nil end
  if not T().usable("animate") then return nil end
  local margin = S("pets.margin") or 2
  for _, k in ipairs(keeps()) do
    if k.c.preserved and animatable_for_swap(k.c.mob, k.c.level) then
      local w, ws = P.weakest()
      local cmd = w and P.dismiss_cmd(w.id)
      if cmd and k.c.level >= ws.v + margin and once("dismiss:" .. w.id, 30) then
        return act(cmd, string.format("your level-%d %s corpse beats pet %d, %s (level %d): swap",
          k.c.level, k.c.mob, w.id, P.names[w.id] or "?", ws.v), { sentkey = "dismiss:" .. w.id, dismiss = w.id })
      end
    end
  end
  return nil
end

-- Pets the roster knows that the prompt does not show (left behind in another room, not in Limbo).
function P.away()
  local shown, out = {}, {}
  for _, p in ipairs(cur().pets or {}) do shown[p.id] = true end
  for id in pairs(P.names or {}) do
    if not shown[id] and not P.limbo[id] then out[#out + 1] = id end
  end
  return out
end

-- At your limit with no golem (or demon): an animated pet goes to make room. Help 828: a golem resists magic,
-- weapons, negative, cold and bash, is immune to disease and poison and hits for +constitution/20 (help 831: a demon
-- +constitution/10); live, every pet of the same level has the same hp and damage (level 50: 952 hp, 90-100), so
-- an animated sheep only adds its level. The animated pet that did the least damage in recent fights goes.
function P.room_for(kind)
  if not (on("pets.manage") and on("pets.special")) then return nil end
  if not P.full() or next(P.limbo) then return nil end
  if (P.refused.dismiss or 0) > 0 and now() - P.refused.dismiss < 86400 then return nil end
  if P.last_swap and now() - P.last_swap < 120 then return nil end
  -- never while a pet is away: the golem may be one of them (live: pets 5 and 6, the golem among them, were left in
  -- another room; the clergy member was dismissed to make room and "You already have the maximum number of golems."
  -- followed). Call them instead, and decide with a fresh roster.
  if #P.away() > 0 then
    if once("petcall:away", 60) then return act("petcall", "pets " .. table.concat(P.away(), ", ") .. " are away") end
    return nil
  end
  if not P.roster_ts or now() - P.roster_ts > 600 then P.want_roster = true; return nil end
  for id, k in pairs(T().pets.kinds or {}) do
    if k == kind and P.names[id] and not P.limbo[id] then return nil end       -- the roster has one
  end
  for id, nm in pairs(P.names or {}) do
    if P.kind_of_name(nm) == kind and not P.limbo[id] then return nil end
  end
  local best, bv
  for _, p in ipairs(P.live()) do
    if P.kind(p.id) == "animated" and P.names[p.id] then
      local v = P.dps(P.names[p.id], "pet") or 0
      if not best or v < bv then best, bv = p, v end
    end
  end
  local cmd = best and P.dismiss_cmd(best.id)
  if not cmd or not once("dismiss:" .. best.id, 30) then return nil end
  -- twice in an hour is the most: a summon that keeps failing must not cost a pet every few minutes
  P.room_log = P.room_log or {}
  local log, n = P.room_log[kind] or {}, 0
  for _, ts in ipairs(log) do if now() - ts < 3600 then n = n + 1 end end
  if n >= 2 then return nil end
  log[#log + 1] = now()
  P.room_log[kind] = log
  EK.events.record("pet_make_room", kind, string.format("pet %d %s", best.id, tostring(P.names[best.id])))
  return act(cmd, string.format("room for a %s: pet %d (%s) goes", kind, best.id, tostring(P.names[best.id])),
    { sentkey = "dismiss:" .. best.id, dismiss = best.id })
end

-- Erion dismisses by name and asks for 'confirm' (live: 'dismiss goat confirm' worked, 'dismiss 3.chick confirm' and
-- 'dismiss 4' did not): a word of the pet's name that no other pet of yours has ("crystal", not "dragon", beside an
-- emerald dragon). Names match by prefix on MUDs like this, so "lion" is not unique beside a "lioness".
-- nil when the kit does not know the pet's name or no word is unique.
local ARTICLES = { a = true, an = true, the = true, some = true }
function P.dismiss_cmd(id)
  local name = P.names[id]
  if not name then return nil end
  local words = {}
  for w in low(name):gmatch("[%a']+") do if not ARTICLES[w] then words[#words + 1] = w end end
  local function unique(w)
    for _, p in ipairs(cur().pets or {}) do
      if p.id ~= id and P.names[p.id] then
        for x in low(P.names[p.id]):gmatch("[%a']+") do if x:sub(1, #w) == w then return false end end
      end
    end
    return true
  end
  for i = #words, 1, -1 do
    if unique(words[i]) then return "dismiss " .. words[i] .. " confirm" end
  end
  -- twins (live: four "a very normal sheep", all level 35): any one of them will do, Erion takes the first
  local w = words[#words]
  local mine, lvl0 = low(name), P.levels[id]
  for _, p in ipairs(cur().pets or {}) do
    if p.id ~= id and P.names[p.id] then
      local shares = false
      for x in low(P.names[p.id]):gmatch("[%a']+") do if x:sub(1, #w) == w then shares = true end end
      if shares and (low(P.names[p.id]) ~= mine or P.levels[p.id] ~= lvl0) then return nil end
    end
  end
  return w and ("dismiss " .. w .. " confirm") or nil
end

-- 5. a hurt pet eats a corpse nobody needs (undead pets heal by eating corpses)
function P.feed_act(c, notes)
  if not on("pets.manage") then return nil end
  local feed = S("pets.feed") or 80
  if feed <= 0 or not c or c.n <= 0 then return nil end
  if P.refused.feed and now() - P.refused.feed < 3600 then return nil end
  local lowp
  for _, p in ipairs(P.live()) do
    if p.pct < feed and (not lowp or p.pct < lowp.pct) then lowp = p end
  end
  if not lowp or not once("feed:" .. lowp.id, 10) then return nil end
  return act("order " .. lowp.id .. ".pet eat corpse", string.format("pet %d is at %d%%: undead pets heal by eating corpses", lowp.id, lowp.pct),
    { sentkey = "feed:" .. lowp.id, feed = lowp.id })
end

-- 6. while culling: Erion's pets list (names, levels, Limbo) when the kit does not know them, and now and then
function P.roster_act()
  if not on("pets.manage") or #(cur().pets or {}) == 0 and not next(P.limbo) then return nil end
  if not (EK.hunt and EK.hunt.on) then return nil end      -- px keeps its key for fighting; cull reads the list
  local stale = (S("pets.roster") or 15) * 60
  local need = P.want_roster or not P.roster_ts
  if not need and EK.hunt and EK.hunt.on and now() - (P.roster_ts or 0) > stale then need = true end
  if not need then
    for _, p in ipairs(cur().pets or {}) do if not P.names[p.id] then need = true end end
    if need and P.roster_ts and now() - P.roster_ts < stale then need = false end
  end
  if need and once("roster", 30) then return act("pets", "your pets' names and levels", { sentkey = "roster" }) end
  return nil
end

-- ------------------------------------------------------------------ what Erion answered

-- Erion's 'pets' list. Its layout is not documented, so each line is read loosely: a leading id, the pet's name
-- (matched against the names your pets have in fights when possible), a level, and the word Limbo.
function P.parse_roster(lines)
  local known = {}
  for _, r in ipairs(EK.db.query("SELECT DISTINCT lower(d.actor) AS a FROM fight_damage d JOIN fights f ON f.id = d.fight " ..
      "WHERE lower(d.target) = lower(f.mob) AND d.actor <> 'you' AND lower(d.actor) <> lower(f.mob) AND f.char = " ..
      EK.db.q(char())) or {}) do known[#known + 1] = r.a end
  for _, n in pairs(P.names) do known[#known + 1] = low(n) end
  table.sort(known, function(a, b) return #a > #b end)
  local out = {}
  for _, raw in ipairs(lines) do
    local l = U.trim((raw or ""):gsub("\27%[[%d;]*m", ""))
    -- Erion's layout (seen live): "[3:an escape artist kan] L 26,   500/500   hp, dam  46 to 52  [Here]"
    -- (names cut to 20 characters; completed from the names the kit knows)
    local eid, ename, elvl, ehp, emax, edmin, edmax, ewhere =
      l:match("^%[%s*(%d+)%s*:%s*(.-)%s*%]%s*L%s*(%d+)%s*,%s*(%d+)%s*/%s*(%d+)%s*hp%s*,%s*dam%s*(%d+)%s*to%s*(%d+)%s*%[(.-)%]")
    if eid then
      local name = low(ename)
      for _, n in ipairs(known) do
        if n:sub(1, #name) == name then name = n; break end
      end
      local where = low(ewhere)
      out[#out + 1] = { id = tonumber(eid), name = name, level = tonumber(elvl), hp = tonumber(ehp), maxhp = tonumber(emax),
                        dmin = tonumber(edmin), dmax = tonumber(edmax), where = where,
                        limbo = where:find("limbo", 1, true) ~= nil, line = l }
    else
      P.parse_loose(l, known, out)
    end
  end
  return out
end

-- Any other layout: a leading id, a name, a level, the word Limbo.
function P.parse_loose(l, known, out)
  do
    local id, rest = l:match("^[%[%(#]?%s*(%d+)%s*[%]%.%):|-]?%s+(.+)$")
    if not id then
      -- "a grass snake (1) ...", "[id 1]": a known pet name with an id near it
      local ll = l:lower()
      for _, n in ipairs(known) do
        if ll:find(n, 1, true) then
          id = ll:match("%((%d+)%)") or ll:match("%[(%d+)%]") or ll:match("id:?%s*(%d+)") or ll:match("#(%d+)")
          if id then rest = l end
          break
        end
      end
    end
    if id and not l:lower():find("^%d+%s*pets?") then
      local e = { id = tonumber(id), line = l }
      local ll = rest:lower()
      for _, n in ipairs(known) do
        if ll:find(n, 1, true) then e.name = n; break end
      end
      if not e.name then
        local n = rest:match("^(.-)%s%s") or rest:match("^(.-)%s*[%[%(]") or rest:match("^([%a' %-]+)")
        e.name = n and U.trim(n) or nil
        if e.name == "" then e.name = nil end
      end
      e.level = tonumber(ll:match("le?ve?l%.?%s*:?%s*(%d+)") or ll:match("%f[%a]l(%d+)%f[%A]") or "")
      if not e.level and e.name then
        local after = ll:sub((ll:find(e.name, 1, true) or 0) + #e.name)
        e.level = tonumber(after:match("^%s+(%d+)%s") or "")
      end
      e.limbo = ll:find("limbo", 1, true) ~= nil
      e.dmin, e.dmax = ll:match("(%d+)%s*%-%s*(%d+)")
      out[#out + 1] = e
    end
  end
end

function P.on_roster(lines)
  local list = P.parse_roster(lines)
  P.roster_ts = now()
  P.want_roster = false
  P.died = nil
  if #list == 0 then
    -- not a pets list (an answer that belonged to another command, or nothing): ask again later
    P.roster_ts = nil
    return
  end
  local seen = {}
  for _, e in ipairs(list) do
    seen[e.id] = true
    if e.name then P.names[e.id] = e.name end
    if e.level then P.levels[e.id] = e.level end
    if e.dmin and e.dmax then P.dam[e.id] = { tonumber(e.dmin), tonumber(e.dmax) } end
    -- an animated pet above your level shows how far animate reaches (live: level-29 pets at level 25)
    if e.level and lvl() > 0 and e.level - lvl() > (P.gap.ok or -99) and e.level > lvl()
        and P.kind_of_name(e.name or "") == "animated" then P.learn_gap(e.level, true) end
    if e.limbo then P.limbo[e.id] = P.limbo[e.id] or now() else P.limbo[e.id] = nil end
  end
  for id in pairs(P.limbo) do if not seen[id] then P.limbo[id] = nil end end
  -- a pet the roster no longer lists is gone (dead or dismissed out of sight)
  for id in pairs(P.names) do if not seen[id] then P.names[id], P.levels[id], P.gear[id] = nil, nil, nil end end
  P.save()
  -- one pet is trying a weapon (items.lua): this list against the one before it
  if EK.items and EK.items.trial and EK.items.trial_check then pcall(EK.items.trial_check) end
end

function P.on_fade_answer(lines, cap)
  local id = tonumber((cap.command or ""):match("(%d+)"))
  local text = U.lower(table.concat(lines, " "))
  if not id then return end
  local ok = text:find("bag", 1, true) or text:find("belonging", 1, true) or text:find("fades", 1, true)
    or text:find("faded", 1, true) or text:find("vanish", 1, true) or text:find("disappear", 1, true)
  if refused(text) and not ok then
    -- not in Limbo after all (or no such pet): the roster will tell; its 0% on the prompt is not trusted for a while
    P.limbo[id] = nil
    P.notlimbo[id] = now()
    P.want_roster = true
    return
  end
  P.forget(id)
  EK.echo(string.format("Pet %d faded; its belongings are in a bag in your inventory. A new pet comes from the next good corpse.", id))
end

function P.on_release_answer(lines, cap)
  local id = tonumber((cap.command or ""):match("(%d+)"))
  local text = U.lower(table.concat(lines, " "))
  if not id then return end
  if text:find("gold", 1, true) and refused(text) or text:find("afford", 1, true) or text:find("enough", 1, true) then
    P.refused.release = now()
    EK.warn("Pets: not enough gold to release pet " .. id .. "; fading it instead.")
    return
  end
  if refused(text) then P.limbo[id] = nil; P.want_roster = true; return end
  P.limbo[id] = nil
  P.save()
end

function P.on_dismiss_answer(lines, cap)
  local text = U.lower(table.concat(lines, " "))
  -- live: "You dismiss a lazy lion, your loyal protector, and set him free."
  local who = text:match("you dismiss (.-), your loyal protector")
  if not who then
    if refused(text) then
      P.refused.dismiss = now()
      EK.warn("Pets: Erion refused '" .. tostring(cap.command) .. "' (" .. (lines[1] or "?") .. "); no swaps for a day.")
    end
    return                                   -- not the answer (another command's text came first)
  end
  local ids = {}
  for pid, name in pairs(P.names) do if low(U.trim(name)) == U.trim(who) or U.trim(who):sub(1, #U.trim(low(name))) == U.trim(low(name)) then ids[#ids + 1] = pid end end
  P.last_swap = now()
  if #ids == 1 then
    P.forget(ids[1])
    EK.echo(string.format("Pet %d dismissed (its items come back to you); raising the stronger one next.", ids[1]))
  elseif #ids > 1 then
    P.dismissing = { ids = ids, ts = now() }    -- twins: the one missing from the next prompt
  end
end

function P.resolve_dismiss(st)
  local d = P.dismissing
  if not d then return end
  if now() - d.ts > 10 then P.dismissing = nil; return end
  local present = {}
  for _, p in ipairs(st.pets or {}) do present[p.id] = true end
  for _, id in ipairs(d.ids) do
    if not present[id] then
      P.dismissing = nil
      P.forget(id)
      EK.echo(string.format("Pet %d dismissed (its items come back to you); raising the stronger one next.", id))
      return
    end
  end
end

function P.on_preserve_answer(lines, cap)
  local idx = tonumber((cap.command or ""):match("(%d+)%.corpse")) or 1
  local k = P.carried[idx]
  if not k then return end
  local text = U.lower(table.concat(lines, " "))
  if text:find("concentration", 1, true) or text:find("enough mana", 1, true) or text:find("fail", 1, true) then
    k.tries = (k.tries or 0) + 1
    return
  end
  if text:find("not carrying", 1, true) or text:find("don't have", 1, true) or text:find("do not have", 1, true) then
    P.forget_carried("Erion says you do not carry it")
    return
  end
  if refused(text) and not text:find("already", 1, true) then
    k.tries = (k.tries or 0) + 1
    return
  end
  -- live: "You preserve the corpse of a very normal sheep." Other text was another command's answer.
  if not text:find("you preserve", 1, true) and not text:find("already", 1, true) then return end
  k.preserved = true
  P.save_carried()
end

function P.on_feed_answer(lines, cap)
  local text = U.lower(table.concat(lines, " "))
  if refused(text) or text:find("huh", 1, true) then
    P.refused.feed = now()
    return
  end
  local c = T().corpses[EK.state.room() or -1]
  if c then c.n = c.n - 1 end
end

function P.on_drop_answer(lines, cap)
  local idx = tonumber((cap.command or ""):match("(%d+)%.corpse")) or 1
  local text = U.lower(table.concat(lines, " "))
  if refused(text) then P.forget_carried("Erion did not drop it"); return end
  if not text:find("you drop", 1, true) then return end           -- live: "You drop the corpse of ..."
  table.remove(P.carried, idx)
  P.save_carried()
end

-- 'eat corpse' answered. Erion eats from your inventory first (the corpse you carry); only when the answer names the
-- corpse here and not the one you carry was it the room's. True when the carried one was eaten.
function P.on_eat(text, c)
  local k = P.carried[1]
  if not k then return false end
  local km, rm = low(k.mob), c and low(c.mob) or ""
  if rm ~= "" and rm ~= km and text:find(rm, 1, true) and not (km ~= "" and text:find(km, 1, true)) then
    return false
  end
  table.remove(P.carried, 1)
  P.save_carried()
  return true
end

-- a corpse you carry rotted away (unpreserved)
function P.on_rot(mob)
  mob = low(mob)
  for i, k in ipairs(P.carried) do
    if not k.preserved and low(k.mob) == mob then table.remove(P.carried, i); P.save_carried(); return end
  end
end

-- a raise worked: the new pet came from this corpse
function P.on_raised(id, pend)
  P.raised[id] = now()
  if pend.mob then
    if pend.kind == "animated" then P.names[id] = pend.mob end
    EK.db.upsert("meta", { k = "raiseok:" .. low(pend.mob), v = "1" }, { "k" }, "v = excluded.v")
  end
  if SUMMONED[pend.kind or ""] then P.levels[id] = math.min(pend.level or lvl(), lvl())
  elseif pend.level then
    P.levels[id] = pend.level        -- an animated mob keeps its corpse's level, even above yours
    if pend.spell == "animate" then P.learn_gap(pend.level, true) end
  end
  if pend.idx and P.carried[pend.idx] then table.remove(P.carried, pend.idx); P.save_carried() end
  P.want_roster = true
  P.save()
end

function P.forget(id)
  P.limbo[id], P.names[id], P.levels[id], P.raised[id], P.dam[id], P.gear[id] = nil, nil, nil, nil, nil, nil
  if T().pets.kinds then T().pets.kinds[id] = nil end
  P.save()
end

function P.on_pet_died()
  P.died = now()
  P.want_roster = true
end

-- the prompt after a death: the pet that vanished (or shows 0%) is the one in Limbo
function P.on_prompt(st, prev)
  -- A shadow guardian can teleport you without your entire party. The
  -- destination prompt has no pets, even though they still fill every slot.
  local h = EK.hunt
  if not h or not h.on or h.paused or h.rescue or h.ending or not on("pets.manage")
      or #(st.pets or {}) > 0 or (P.died and now() - P.died < 15) then
    P.separated = nil
  elseif prev and prev.vnum and st.vnum and prev.vnum ~= st.vnum and not P.dismissing then
    for _, p in ipairs(prev.pets or {}) do
      if p.pct > 0 and not P.limbo[p.id] then P.separated = now(); break end
    end
  end
  P.resolve_dismiss(st)
  local ids = {}
  for _, p in ipairs(st.pets or {}) do
    ids[p.id] = p.pct
    -- 0% out of combat (or right after Erion's pet-died signal) is a pet in Limbo
    if p.pct <= 0 and not P.limbo[p.id] and (not EK.state.fighting() or (P.died and now() - P.died < 15))
       and not (P.notlimbo[p.id] and now() - P.notlimbo[p.id] < 600) then
      P.limbo[p.id] = now()
    end
    if p.pct > 0 and P.limbo[p.id] and now() - P.limbo[p.id] > 5 then P.limbo[p.id] = nil end   -- back (released)
  end
  if P.died and now() - P.died < 15 then
    for id in pairs(P.prev_ids) do
      if ids[id] == nil and not P.limbo[id] then P.limbo[id] = now() end
    end
  end
  P.prev_ids = ids
end

-- ------------------------------------------------------------------ persistence and report

function P.save()
  local parts = {}
  for id, n in pairs(P.names) do parts[#parts + 1] = "n" .. id .. "=" .. tostring(n):gsub("[;=]", " ") end
  for id, l in pairs(P.levels) do parts[#parts + 1] = "l" .. id .. "=" .. l end
  for id, t in pairs(P.raised) do parts[#parts + 1] = "r" .. id .. "=" .. string.format("%.0f", t) end
  for id, t in pairs(P.limbo) do parts[#parts + 1] = "x" .. id .. "=" .. string.format("%.0f", t) end
  EK.db.upsert("meta", { k = "petinfo:" .. char(), v = table.concat(parts, ";") }, { "k" }, "v = excluded.v")
  -- what the kit gave each pet, kept across restarts (0.9.45: after a restart 'ek gearcheck' said every pet had
  -- nothing, though 18 pieces were handed over that day)
  local pg = {}
  for id, g in pairs(P.gear or {}) do if next(g) then pg["p" .. tostring(id)] = g end end
  EK.db.upsert("meta", { k = "petgear:" .. char(), v = next(pg) and U.json(pg) or "{}" }, { "k" }, "v = excluded.v")
end

function P.load()
  P.names, P.levels, P.raised, P.limbo = {}, {}, {}, {}
  local row = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("petinfo:" .. char()))
  if row then
    for t, id, v in tostring(row.v):gmatch("(%a)(%d+)=([^;]*)") do
      id = tonumber(id)
      if t == "n" then P.names[id] = v
      elseif t == "l" then P.levels[id] = tonumber(v)
      elseif t == "r" then P.raised[id] = tonumber(v)
      elseif t == "x" then P.limbo[id] = tonumber(v) end
    end
  end
  P.gear = {}
  local pg = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("petgear:" .. char()))
  local js = pg and U.unjson(pg.v)
  if type(js) == "table" then
    for id, slots in pairs(js) do
      local n = tonumber(tostring(id):match("^p?(%d+)$"))
      if n and type(slots) == "table" then P.gear[n] = slots end
    end
  end
  P.load_carried()
  P.cache = {}
  P.dam = {}
  P.gap = { ok = 4 }
  local g = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("animgap:" .. char()))
  if g then
    local ok, fail = tostring(g.v):match("^([^|]*)|([^|]*)$")
    P.gap.ok, P.gap.fail = tonumber(ok) or 4, tonumber(fail)
  end
  P.noraise = {}
  -- 0.7.0: whole areas were marked from one room's refusal; marks are per room now
  EK.db.exec("DELETE FROM meta WHERE k LIKE 'noraise:%'")
  for _, r in ipairs(EK.db.query("SELECT k FROM meta WHERE k LIKE 'noraiseroom:%'") or {}) do
    local v = tonumber(r.k:sub(13))
    if v then P.noraise[v] = true end
  end
  -- 0.6.0: "does not allow" was read as a level refusal (al-LOW), marking good corpses unraisable: forget those marks
  if not EK.db.one("SELECT v FROM meta WHERE k = 'migr:raisefail060'") then
    EK.db.exec("DELETE FROM meta WHERE k LIKE 'raisefail:%'")
    EK.db.upsert("meta", { k = "migr:raisefail060", v = "1" }, { "k" }, "v = excluded.v")
    if T() and T().raisefail then for key in pairs(T().raisefail) do T().raisefail[key] = nil end end
  end
end

function P.report()
  local lines = { string.format("Pets: %d of %s (undead mastery %s%%), you are level %d%s", P.count(), tostring(P.cap() or "?"),
    tostring(N().pct["undead mastery"] or "?"), lvl(), on("pets.manage") and "" or "  [pets.manage off]") }
  for _, p in ipairs(cur().pets or {}) do
    local d = P.dam[p.id]
    local v = P.dps(P.names[p.id] or "", "pet")
    lines[#lines + 1] = string.format("  %d. %-24s %3d%%  %-9s level %s%s%s%s", p.id, P.names[p.id] or "?", p.pct, P.kind(p.id) or "?",
      tostring(P.levels[p.id] or "?"), d and string.format(", dam %d-%d", d[1], d[2]) or "",
      v and string.format(", %.0f dmg/s in your fights", v) or "", P.limbo[p.id] and "  [LIMBO]" or "")
  end
  for id in pairs(P.limbo) do
    local shown = false
    for _, p in ipairs(cur().pets or {}) do if p.id == id then shown = true end end
    if not shown then lines[#lines + 1] = string.format("  %d. %-24s Limbo", id, P.names[id] or "?") end
  end
  if #P.carried == 0 then lines[#lines + 1] = "  carried corpses: none"
  else
    for i, c in ipairs(P.carried) do
      lines[#lines + 1] = string.format("  corpse %d: %s%s, %s", i, c.mob or "?", c.level and (" (level " .. c.level .. ")") or " (level unknown)",
        c.preserved and "preserved" or "not preserved")
    end
  end
  local noraise = {}
  for a in pairs(P.noraise) do noraise[#noraise + 1] = "room " .. tostring(a) end
  lines[#lines + 1] = string.format("  animate worked up to %s levels above you%s; no raising in: %s",
    tostring(P.gap.ok or "?"), P.gap.fail and (", refused at +" .. P.gap.fail) or "", #noraise > 0 and table.concat(noraise, ", ") or "-")
  lines[#lines + 1] = string.format("  dead pets: %s; swaps %s at +%d levels; spares %d; pets eat corpses under %d%%",
    S("pets.dead") or "fade", on("pets.upgrade") and "on" or "off", S("pets.margin") or 2, S("pets.spares") or 1, S("pets.feed") or 80)
  U.show(lines, "cyan")
end

function P.init()
  P.load()
  P.sent, P.refused = {}, {}
  EK.listen("prompt", P.on_prompt)
  EK.listen("pet_died", P.on_pet_died)
  EK.listen("pets_left", function() P.left = now() end)
  -- a run (runto) can leave your pets behind (live: after a long run all five stayed behind): 'petcall' offered as a
  -- link at the end of every run ("All 5 pets are here." when they kept up)
  EK.trigger("pets_runend", [[^You stop running\.]], function()
    if not on("pets.manage") or #(cur().pets or {}) == 0 then return end
    if now() - (P.run_call or 0) < 20 then return end
    P.run_call = now()
    if EK.phrases and EK.phrases.link then EK.phrases.link("your pets may have stayed behind", "petcall") end
  end)
  EK.listen("login", function() P.load(); P.roster_ts = nil; P.inv_ts = nil; P.want_roster = true end)
  EK.listen("fight_end", function() P.cache = {} end)
  EK.capture.register("roster", P.on_roster, { "^pets%s*$" })
  EK.capture.register("petfade", P.on_fade_answer, { "^pet fade %d+" })
  EK.capture.register("petrelease", P.on_release_answer, { "^pet release %d+" })
  EK.capture.register("dismiss", P.on_dismiss_answer, { "^dismiss %S+ confirm$" })
  EK.capture.register("preserve", P.on_preserve_answer, { "^c%a*%s+'?preserve" })
  EK.capture.register("petfeed", P.on_feed_answer, { "^order %d+%.pet eat corpse" })
  EK.capture.register("dropcorpse", P.on_drop_answer, { "^drop %d*%.?corpse$" })
  EK.capture.register("inventory", P.on_inventory, { "^i$", "^inv%a*$", "^inv%a*%s+search%s+corpse" })
  EK.trigger("corpserot", [[^(?:The )?corpse of (.+?) (?:decays|rots|crumbles|withers|disintegrates|turns to dust)]],
    function(mob) P.on_rot(mob) end)
end

return P
