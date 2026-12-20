-- Fight analytics. The prompt is the ground truth (target name and health, hp, mana, xp, gold), so kills,
-- xp and gold are measured even when a message format is unknown. Damage comes from Erion's documented
-- "battlespam condensed" lines (help condensed). Every fight, kill, death and damage total is stored.
local F = {}
local U = EK.util

F.fight = nil
F.last = nil
F.sess = { start = 0, kills = 0, xp = 0, gold = 0, fights = 0, deaths = 0 }

-- ------------------------------------------------------------------ fights

local function new_fight(cur, prev, reason)
  local st = EK.state
  F.fight = {
    id = U.newid(), start = U.now(), room = cur.vnum or prev.vnum, area = cur.area or prev.area,
    level = cur.level or prev.level, hp_start = prev.hp or cur.hp, hp_min = cur.hp or prev.hp, hp_max = cur.maxhp,
    mana_start = prev.mana or cur.mana, kills = 0, xp = 0, gold = 0, qp = 0, prompts = 0,
    dmg = {}, dmg_out = 0, dmg_in = 0, dmg_pets = 0, targets = {}, first_target = nil, cur_target = nil,
    opener = EK.necro and EK.necro.last_opener or nil, reason = reason,
  }
  F.sess.fights = F.sess.fights + 1
  EK.emit("fight_start", F.fight)
  return F.fight
end

function F.ensure(reason)
  if F.fight then return F.fight end
  local st = EK.state
  return new_fight(st.cur or {}, st.prev or {}, reason)
end

local function event_source(src) return src == "msg" or src == "msdp" end

-- Records a kill. f: the fight (default the active one); a finished fight gets the row written at once.
function F.kill(mob, xp, gold, source, f)
  f = f or F.fight
  mob = U.trim(mob or "")
  if mob == "" then mob = (f and (f.cur_target or f.first_target)) or "?" end
  local now = U.now()
  local k = f and f.last_kill
  -- one kill can be reported three ways (death message, MSDP MOBDEATH, the xp jump on the prompt): merge them.
  -- A second xp jump, or a second event after the xp, inside 2.5 s is another mob.
  local is_event = event_source(source)
  local other_mob = source == "msg" and k and k.msg_name and k.msg_name ~= U.lower(mob)   -- an area spell killing two
  if k and not other_mob and now - k.ts < 2.5 and ((is_event and not k.events) or (is_event and k.events and not k.xp_seen) or (not is_event and not k.xp_seen and k.events)) then
    if is_event then k.events = true else k.xp_seen = true end
    if source == "msg" then k.msg_name = U.lower(mob) end
    if xp and xp > 0 then
      f.xp = f.xp + xp
      F.sess.xp = F.sess.xp + xp
      if f.stop then
        EK.db.exec("UPDATE fights SET xp = xp + " .. EK.db.q(xp) .. " WHERE id = " .. EK.db.q(f.id))
        EK.db.exec("UPDATE kills SET xp = xp + " .. EK.db.q(xp) .. " WHERE id = (SELECT max(id) FROM kills WHERE fight = " .. EK.db.q(f.id) .. ")")
      else
        k.row.xp = (k.row.xp or 0) + xp
      end
    end
    if not is_event and not f.stop then k.row.mob = mob end
    return
  end
  F.sess.kills = F.sess.kills + 1
  F.sess.xp = F.sess.xp + (xp or 0)
  local row = EK.state.base({ fight = f and f.id, mob = mob, room = EK.state.room(), area = EK.state.area(),
    xp = xp or 0, gold = gold or 0, level = EK.state.cur.level, source = source })
  if f then
    f.kills = f.kills + 1
    f.xp = f.xp + (xp or 0)
    f.last_kill = { row = row, ts = now, events = is_event, xp_seen = not is_event, msg_name = source == "msg" and U.lower(mob) or nil }
    if f.stop then
      EK.db.insert("kills", row)
      EK.db.exec("UPDATE fights SET kills = kills + 1, xp = xp + " .. EK.db.q(xp or 0) .. " WHERE id = " .. EK.db.q(f.id))
    else
      f.kill_rows = f.kill_rows or {}
      table.insert(f.kill_rows, row)
    end
  else
    EK.db.insert("kills", row)
  end
  EK.db.upsert("mob_rooms", { mob = mob, room = EK.state.room() or 0, area = EK.state.area(), seen = 1, last = now },
    { "mob", "room" }, "seen = seen + 1, last = excluded.last")
  EK.emit("kill", mob, xp)
end

local function damage_total(f)
  for key, d in pairs(f.dmg) do
    EK.db.upsert("fight_damage", { fight = f.id, actor = d.actor, ability = d.ability, target = d.target, hits = d.hits,
      total = d.total, maxhit = d.max, heal_hp = d.heal_hp, heal_mana = d.heal_mana },
      { "fight", "actor", "ability", "target" },
      "hits = hits + excluded.hits, total = total + excluded.total, maxhit = max(maxhit, excluded.maxhit)")
  end
end

-- The mob a fight was against when the prompt never named it: the one that took the most damage from you and your pets.
local function infer_target(f)
  local best, most = nil, 0
  for _, d in pairs(f.dmg) do
    local t = d.target and U.lower(d.target) or ""
    if t ~= "" and t ~= "you" and t ~= "someone" and U.lower(d.actor or "") ~= t and (d.total or 0) > most then
      best, most = d.target, d.total
    end
  end
  return best
end

function F.finish(outcome)
  local f = F.fight
  if not f then return end
  F.fight = nil
  local cur = EK.state.cur or {}
  f.stop = U.now()
  if not f.first_target and not f.cur_target then f.first_target = infer_target(f) end
  -- a few stray damage lines (an item's proc, a pet's swing as you walked off) with no mob behind them are not a fight
  if not f.first_target and not f.cur_target and f.kills == 0 then
    F.sess.fights = math.max(0, F.sess.fights - 1)
    EK.emit("fight_end", f)
    return
  end
  if not outcome then outcome = f.kills > 0 and "kill" or "ended" end
  f.outcome = outcome
  f.hp_end = cur.hp
  f.mana_end = cur.mana
  EK.db.insert("fights", { id = f.id, session = EK.state.session, char = EK.state.char, start = f.start, stop = f.stop,
    mob = f.first_target or f.cur_target, room = f.room, area = f.area, level = f.level, outcome = outcome,
    kills = f.kills, xp = f.xp, gold = f.gold, qp = f.qp, hp_start = f.hp_start, hp_min = f.hp_min, hp_end = f.hp_end,
    hp_max = f.hp_max, mana_start = f.mana_start, mana_end = f.mana_end, dmg_out = f.dmg_out, dmg_in = f.dmg_in,
    dmg_pets = f.dmg_pets, prompts = f.prompts, opener = f.opener })
  for _, row in ipairs(f.kill_rows or {}) do EK.db.insert("kills", row) end
  damage_total(f)
  F.last = f
  EK.emit("fight_end", f)
end

-- After the fight row is written, late gold (looting) is added to it and to its last kill.
local function late_gold(f, gold)
  f.gold = f.gold + gold
  F.sess.gold = F.sess.gold + gold
  EK.db.exec("UPDATE fights SET gold = gold + " .. EK.db.q(gold) .. " WHERE id = " .. EK.db.q(f.id))
  if f.last_kill then
    EK.db.exec("UPDATE kills SET gold = gold + " .. EK.db.q(gold) .. " WHERE id = (SELECT max(id) FROM kills WHERE fight = " .. EK.db.q(f.id) .. ")")
  end
end

-- An improvement can arrive mid-round, alone or alongside a real kill.
-- Keep this XP in the fight total without crediting the mob or emitting a kill.
function F.skill_award(amount)
  local n = U.num(amount) or 0
  if n <= 0 then return end
  local t = U.now()
  F.skill_pending = (t - (F.skill_ts or 0) < 6 and F.skill_pending or 0) + n
  F.skill_ts = t
end

function F.on_prompt(cur, prev)
  local fighting = EK.state.fighting()
  local dxp = (cur.xp and prev.xp) and (cur.xp - prev.xp) or 0
  -- XP resets on level-up. The finishing blow earned the remainder of
  -- the old level plus the overflow shown in the new prompt.
  if prev.level and cur.level and cur.level ~= prev.level then
    if cur.level == prev.level + 1 and prev.tnl and prev.tnl > 0 and cur.xp and cur.xp >= 0 then
      dxp = prev.tnl + cur.xp
    else
      dxp = 0
    end
  end
  if F.skill_pending and (dxp ~= 0 or U.now() - F.skill_ts >= 6) then
    local award = F.skill_pending
    F.skill_pending = nil
    if U.now() - F.skill_ts < 6 and dxp >= award then
      dxp = dxp - award
      F.sess.xp = F.sess.xp + award
      if F.fight then F.fight.xp = F.fight.xp + award end
    end
  end
  local dgold = (cur.gold and prev.gold) and (cur.gold - prev.gold) or 0
  local dqp = (cur.qp and prev.qp) and (cur.qp - prev.qp) or 0
  if fighting and not F.fight then new_fight(cur, prev, "prompt") end
  local f = F.fight
  if f then
    f.pet_opening = nil
    f.prompts = f.prompts + 1
    if cur.hp and (f.hp_min == nil or cur.hp < f.hp_min) then f.hp_min = cur.hp end
    if dxp > 0 then F.kill(prev.target ~= "" and prev.target or f.cur_target, dxp, nil, "xp") end
    if dgold > 0 then
      f.gold = f.gold + dgold
      F.sess.gold = F.sess.gold + dgold
      if f.last_kill then f.last_kill.row.gold = (f.last_kill.row.gold or 0) + dgold end
    end
    if dqp > 0 then f.qp = f.qp + dqp end
    -- a prompt that keeps showing the same target and health with no damage for 20 s is not a fight
    if cur.tpct ~= f.last_tpct or f.dmg_seen then f.changed = U.now(); f.dmg_seen = false end
    if dxp > 0 then f.blind = false end
    if (cur.target or "") ~= "" then
      f.blind = false            -- the prompt names the target again: no longer blinded
      f.cur_target = cur.target
      f.first_target = f.first_target or cur.target
      f.targets[cur.target] = true
      f.last_tpct = cur.tpct
    end
    fighting = EK.state.fighting()
    if (prev.vnum or 0) > 0 and (cur.vnum or 0) > 0 and prev.vnum ~= cur.vnum then
      F.finish(f.kills > 0 and "kill" or "fled")
    elseif fighting and f.prompts >= 4 and U.now() - (f.changed or f.start) > 20 then
      F.finish("stale")
    elseif not fighting and f.prompts == 1 and f.kills == 0 and not f.first_target
        and f.dmg_pets > 0 and f.dmg_in == 0 and f.dmg_out == 0 and EK.hunt and EK.hunt.naming then
      -- The pet volley gets its own empty prompt just before you assist.
      -- Keep its damage and the pending room description with the actual fight.
      f.pet_opening = true
      azmud.after(1.5, function()
        if EK.combat == F and F.fight == f and f.pet_opening and not EK.state.fighting() then F.finish() end
      end)
    elseif not fighting then
      -- the target vanished at low health without an xp gain: count it (no-xp kills: level gap, noexp)
      if f.kills == 0 and f.last_tpct and f.last_tpct <= 15 then F.kill(f.cur_target, 0, nil, "hp") end
      F.finish()
    end
  elseif F.last and U.now() - F.last.stop < 6 and cur.vnum == F.last.room then
    if dgold > 0 then late_gold(F.last, dgold) end
    if dxp > 0 then F.kill(F.last.cur_target, dxp, nil, "xp", F.last) end
  elseif dxp > 0 then
    -- experience with no fight of yours: a quest's reward, or a corpse trap going off (tactics.lua, the trap test)
    EK.emit("xp_outside", dxp)
  end
end

-- ------------------------------------------------------------------ damage (battlespam condensed)

local function add_damage(actor, ability, target, amount, hits, tail)
  -- fights end on the kit's prompt; without it (before 'ek setup') a fight would never close
  if EK.prompt.count == 0 then return end
  local f = F.ensure("damage")
  f.dmg_seen = true
  f.last_dmg = U.now()
  if U.lower(actor) == "someone" or U.lower(target) == "someone" then f.blind = true end   -- blinded: no names, no target
  local key = actor .. "\0" .. ability .. "\0" .. target
  local d = f.dmg[key]
  if not d then
    d = { actor = actor, ability = ability, target = target, hits = 0, total = 0, max = 0, heal_hp = 0, heal_mana = 0 }
    f.dmg[key] = d
  end
  d.hits = d.hits + (hits or 1)
  d.total = d.total + amount
  if amount > d.max then d.max = amount end
  if tail then
    d.heal_hp = d.heal_hp + (U.int(tail:match("%((%d+)h%)")) or 0)
    d.heal_mana = d.heal_mana + (U.int(tail:match("%((%d+)m%)")) or 0)
  end
  if actor == "you" then f.dmg_out = f.dmg_out + amount
  elseif target == "you" then
    f.dmg_in = f.dmg_in + amount
    -- who attacks you in this fight (area spells, tactics.lua): "A goblin guard's slash grazes you."
    f.attackers = f.attackers or {}
    if U.lower(actor) ~= "someone" then f.attackers[U.lower(actor)] = U.now() end
  else
    f.dmg_pets = f.dmg_pets + amount
    F.pet_lines = true          -- Erion shows your pets' blows (tactics.lua: pets that stop showing up were left behind)
  end
  EK.emit("damage", actor, ability, target, amount)
end

-- Erion's full battle output (battlespam not condensed), seen live:
--   "Your chilling touch grazes a snow owl. [25]"     "A snow owl's claw grazes you. [22] [slash]"
--   "A billy goat's bite injures a fly! [44]"         "Your vampiric drain tickles a fuzzy chick. [5]"
-- The ability can be several words and the verb varies with the damage, so the split is: the target is the part after
-- the verb that starts with an article, 'you' or a capital letter.
local ARTICLE = { a = true, an = true, the = true, you = true }
local function verbose(text)
  local body, n = text:match("^(.-)[%.!] %[%s*(%d+)%]")
  -- The leading number already includes the combo bonus ("142 +8, combo 2").
  if not body then body, n = text:match("^(.-)[%.!] %[%s*(%d+) %+%d+, combo %d+%]") end
  if not body then return false end
  local actor, rest
  if body:sub(1, 5) == "Your " then actor, rest = "you", body:sub(6)
  else actor, rest = body:match("^(.-)'s (.+)$") end
  if not actor or not rest then return false end
  local words = {}
  for w in rest:gmatch("%S+") do words[#words + 1] = w end
  -- Erion writes its big damage verbs in capitals: "Your corpse explosion BUTCHERS a slave. [1069]" (live). A capital
  -- word is a name only when it is not all capitals, else 0.9.40 read ability "corpse", target "BUTCHERS a slave"
  -- (and fights against "BUTCHERS Someone").
  for i = 2, #words - 1 do
    local verb, first = words[i], words[i + 1]
    local shout = first:match("^%u%u+[%p]*$") ~= nil
    if verb:match("^%a+$") and (ARTICLE[first:lower()] or (first:match("^%u") and not shout)) then
      local ability = table.concat(words, " ", 1, i - 1)
      local target = table.concat(words, " ", i + 1)
      if U.lower(target) == "you" then target = "you" end
      add_damage(actor, ability, target, U.int(n) or 0, 1)
      return true
    end
  end
  return false
end

function F.parse_damage(text)
  local ab, n, tgt, tail, hits
  ab, n, tgt, tail = text:match("^Your (.-) deals ([%d,]+) damage to (.-)%.(.*)$")
  if ab then add_damage("you", ab, tgt, U.int(n), 1, tail); return true end
  ab, hits, n, tgt, tail = text:match("^Your (.-) hits (%d+)x, dealing ([%d,]+) damage to (.-)%.(.*)$")
  if ab then add_damage("you", ab, tgt, U.int(n), U.int(hits), tail); return true end
  local who
  who, ab, n, tail = text:match("^(.-)'s (.-) deals ([%d,]+) damage to you%.(.*)$")
  if who then add_damage(who, ab, "you", U.int(n), 1, tail); return true end
  who, ab, hits, n, tail = text:match("^(.-)'s (.-) hits (%d+)x, dealing ([%d,]+) damage to you%.(.*)$")
  if who then add_damage(who, ab, "you", U.int(n), U.int(hits), tail); return true end
  who, n = text:match("^(.-) hits you for ([%d,]+) damage%.")
  if who then add_damage(who, "attack", "you", U.int(n), 1); return true end
  who, ab, n, tgt, tail = text:match("^(.-)'s (.-) deals ([%d,]+) damage to (.-)%.(.*)$")
  if who then add_damage(who, ab, tgt, U.int(n), 1, tail); return true end
  who, ab, hits, n, tgt, tail = text:match("^(.-)'s (.-) hits (%d+)x, dealing ([%d,]+) damage to (.-)%.(.*)$")
  if who then add_damage(who, ab, tgt, U.int(n), U.int(hits), tail); return true end
  who, tgt, n = text:match("^(.-) hits (.-) for ([%d,]+) damage%.")
  if who then add_damage(who, "attack", tgt, U.int(n), 1); return true end
  return verbose(text)
end

-- ------------------------------------------------------------------ deaths

function F.death(line, killer)
  -- one death, however many lines say so (live: "[Player Deaths] ..." and MSDP DIED: two deaths, two re-wears)
  if U.now() - (F.last_death or 0) < 15 then return end
  F.last_death = U.now()
  F.sess.deaths = F.sess.deaths + 1
  local f = F.fight
  killer = killer or (f and (f.cur_target or f.first_target))
  EK.db.insert("deaths", EK.state.base({ room = EK.state.room(), area = EK.state.area(), killer = killer, line = line }))
  EK.events.record("death", killer, line)
  if f then F.finish("death") end
  EK.alerts.banner("You died" .. (killer and (" (killer: " .. killer .. ")") or "") .. ".", "bold red")
  EK.emit("died", killer)
end

-- "[Player Deaths] the character (L. 91) has been killed by the burned samurai (L. 91)." -> "the burned samurai"
function F.killer_in(line)
  local k = tostring(line or ""):match("has been killed by (.-) %(L%.%s*%d+%)")
  if k and k ~= "" then return U.trim(k) end
  return nil
end

-- the last death of this character gets Erion's name for its killer
function F.name_killer(killer)
  local r = EK.db.one("SELECT max(id) AS id FROM deaths WHERE char = " .. EK.db.q(EK.state.char or "?"))
  if r and tonumber(r.id) then
    EK.db.exec("UPDATE deaths SET killer = " .. EK.db.q(killer) .. " WHERE id = " .. tonumber(r.id))
  end
end

-- once (0.9.170): deaths kept with no killer get it from the "[Player Deaths]" line archived within 20 s after
function F.fix_killers()
  if EK.db.one("SELECT v FROM meta WHERE k = 'migr:killers0170'") then return end
  EK.db.upsert("meta", { k = "migr:killers0170", v = "1" }, { "k" }, "v = excluded.v")
  for _, d in ipairs(EK.db.query("SELECT id, ts, char FROM deaths WHERE killer IS NULL OR killer = ''") or {}) do
    local l = EK.db.one(string.format("SELECT text FROM lines WHERE ts BETWEEN %.3f AND %.3f AND text LIKE %s ORDER BY ts LIMIT 1",
      (tonumber(d.ts) or 0) - 2, (tonumber(d.ts) or 0) + 20, EK.db.q("%[Player Deaths] " .. tostring(d.char) .. " (L.%")))
    local k = l and F.killer_in(l.text)
    if k then EK.db.exec("UPDATE deaths SET killer = " .. EK.db.q(k) .. " WHERE id = " .. tonumber(d.id)) end
  end
end

-- ------------------------------------------------------------------ line archive and status

-- 0.8.0: every line is kept (log.lines all), for log.days (3) days: answers outside fights (sun dome, binds, buffs,
-- moves) were missing from the last reviews. The kit's own prompt line is left out.
function F.on_line(text)
  local parsed = F.parse_damage(text)
  local mode = EK.settings.get("log.lines")
  if text:find("^<EK2 ") then return end
  if mode == "all" or (mode == "combat" and (F.fight or parsed)) then
    EK.db.insert("lines", { ts = U.now(), session = EK.state.session, fight = F.fight and F.fight.id,
      room = EK.state.room(), text = text })
  end
end

function F.status_text()
  local s = F.sess
  local hours = math.max((U.now() - s.start) / 3600, 1 / 60)
  return string.format("K %d  XP/h %s  G/h %s", s.kills, U.short(s.xp / hours), U.short(s.gold / hours))
end

-- Items taken from corpses (Erion's 'toggle loot' does it for you). Coins are counted from the prompt's gold.
function F.loot(item, mob, line)
  if item:find("^[%d,]+ gold coins?$") or item:find("^a gold coin$") then return end
  local f = F.fight or F.last
  EK.db.insert("loot", { ts = U.now(), fight = f and f.id, char = EK.state.char, item = U.trim(item), source = U.trim(mob),
    room = EK.state.room(), line = line })
  EK.emit("loot", U.trim(item), U.trim(mob))
end

function F.reset_session()
  F.sess = { start = U.now(), kills = 0, xp = 0, gold = 0, fights = 0, deaths = 0 }
end

function F.prune_lines()
  local days = tonumber(EK.settings.get("log.days")) or 3
  if days > 0 then EK.db.exec("DELETE FROM lines WHERE ts < " .. string.format("%.0f", U.now() - days * 86400)) end
end

function F.init()
  F.fight = nil
  F.last = nil
  F.reset_session()
  pcall(F.prune_lines)
  F.pruned = U.now()
  EK.listen("fight_end", function()
    if U.now() - (F.pruned or 0) > 3600 then F.pruned = U.now(); pcall(F.prune_lines) end
  end)
  EK.listen("prompt", F.on_prompt)
  EK.listen("line", F.on_line)
  EK.listen("connect", F.reset_session)
  EK.trigger("mob_dead", [[^(.+) is DEAD!!$]], function(mob) F.kill(mob, 0, nil, "msg") end)
  EK.trigger("mob_rip", [[^(.+) is dead! R\.I\.P\.$]], function(mob) F.kill(mob, 0, nil, "msg") end)
  -- "+750 scarce kill experience!": help 'scarce kills' was read as "unkilled for over an hour", but live 348 of 362
  -- kills got it, repeat kills a minute apart included
  EK.trigger("scarce", [[^\+([\d,]+) scarce kill experience!]], function(n)
    local f = F.fight or F.last
    EK.emit("scarce", f and (f.cur_target or f.first_target), U.int(n))
  end)
  EK.trigger("you_died", [[^(You have been KILLED!!|You are DEAD!!|You have died|You die! R\.I\.P\.)]], function()
    F.death(azmud.line and azmud.line.text)
  end)
  -- blinded in a fight: the prompt then shows no target and no room, and the kit took the fight for over (live,
  -- Lierknay Forest: "A slave jabs you in the eye and blinds you!" at 2 of 841 hp; no flee, no recall, a death)
  EK.trigger("blind_hit", [[(blinds you!|^You are blinded|^You can't see a thing!)]], function()
    local f = F.fight
    if f then f.blind = true; f.last_dmg = U.now() end
  end)
  EK.trigger("loot", [[^You get (.+?) from (?:the )?corpse of (.+?)\.$]], function(item, mob)
    F.loot(item, mob, azmud.line and azmud.line.text)
  end)
  EK.listen("player_death", function(line)
    if EK.state.char and line:find(EK.state.char, 1, true) then
      local killer = F.killer_in(line)
      -- Erion's line names the killer: it comes after "You die!" and fills in a death recorded without one (live: the
      -- burned samurai killed her right after a flee, before the kit saw a fight, and the death was kept with no
      -- killer - so quests and cull could not know he had killed her twice)
      if killer and U.now() - (F.last_death or 0) < 15 then F.name_killer(killer) end
      F.death(line, killer)
    end
  end)
  pcall(F.fix_killers)
end

return F
