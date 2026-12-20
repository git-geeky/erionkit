-- px: one key for the whole fight, from level 1 to the top of the necromancer list.
--
-- Each press sends one short batch, and only when you press it:
--   free actions first (pet orders, no-lag debuffs and damage-over-time spells), then at most ONE action that costs a
--   round (a nuke, a heal for yourself or a pet, a lagged debuff, a raise...).
-- What it picks depends on what the kit can see: your level and the spells you have, the prompt (your hp/mana, the
-- target and its health, your pets and theirs), the mob's burial-rite profile, how long fights against that mob
-- usually last (the fights table), fresh corpses in the room, and what failed before (not enough mana, pet limits).
--
--   px <target>   out of combat: open the fight          px            in combat: the next best action
--   px            out of combat: raise / eat / heal pets / summon, else attack the last target again
--   ek px [t]     shows what px would send now, and why, without sending anything
--
-- It never presses itself: no loops, no timers, nothing sent without a key press.
local T = EK.keep("tactics")
local U = EK.util

T.ft = T.ft or nil                      -- the target being fought: { name, kw, done = {spell=true}, ordered, t }
T.inflight = T.inflight or {}           -- px commands sent and not answered yet: { cmd, ts, lag }
T.oom = T.oom or {}                     -- spell -> mana you had when Erion said there was not enough
T.backoff = T.backoff or {}             -- spell -> time it last failed for an unknown reason (skipped 10 minutes)
T.corpses = T.corpses or {}             -- vnum -> { n, mob, ts } corpses left by kills in that room
T.pets = T.pets or { kinds = {}, kindcap = {}, cap = nil, cap_ts = 0, present = {} }
T.ids = T.ids or {}                     -- pet ids on the last prompt
T.raisefail = T.raisefail or {}         -- "mob|spell" -> true: that corpse type cannot be raised with that spell
T.no_eat = T.no_eat or 0                -- time 'eat corpse' was refused
T.full_until = T.full_until or 0        -- "too full to eat": no eating until then
T.carrying = T.carrying or nil          -- { vnum, ts }: a corpse you picked up to raise
T.needs_get = T.needs_get or { animate = true }   -- raise spells that need the corpse in your inventory
T.pets_auto = T.pets_auto or false      -- your pets join fights without being ordered (Erion's 'toggle petattack')

local CORPSE_LIFE = 150                 -- seconds a fresh corpse is assumed to stay
local BACKOFF = 600
local UNDEAD_WORDS = { "skeleton", "skeletal", "zombie", "ghoul", "ghost", "wraith", "lich", "vampire", "spirit",
                       "spectre", "specter", "wight", "mummy", "banshee", "revenant", "undead", "phantom", "poltergeist" }
-- raises from a corpse, best first, with the most of each kind the help files allow when fully practiced
local RAISES = {
  { spell = "summon vampire", kind = "vampire", max = 2, hpcost = true },
  { spell = "summon mage",    kind = "mage",    max = 3 },
  { spell = "summon warrior", kind = "warrior", max = 4 },
  { spell = "animate",        kind = "animated" },
}
-- summons that need no corpse (one of each at a time)
local FREE = {
  { spell = "summon demon", kind = "demon", hpcost = true },
  { spell = "summon golem", kind = "golem" },
}

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function now() return U.now() end
local function cur() return EK.state.cur or {} end
local function hppct() return EK.state.hppct() or 100 end
local function manapct() return U.pct(cur().mana, cur().maxmana) or 100 end
local function N() return EK.necro end
local function P() return EK.pets end

-- ------------------------------------------------------------------ what you can cast right now

-- extra: a debuff or damage-over-time spell, worth its mana and round only when it usually works. Below px.min_pct
-- proficiency (your 'spells' list) or after 3 lost concentrations in a row it is skipped; your one nuke never is.
T.lost = T.lost or {}                   -- spell -> lost concentrations in a row
-- ------------------------------------------------------------------ lifesaver (every fight, px or not)
-- Live: a crystal dragon (L29) hit 156, 258 and 160 in three rounds; wimpy's flee failed twice ("PANIC! You
-- couldn't escape!") and nothing recalled: death, 13240 xp and 445 gold. Under px.save_hp (20%) in a fight, or when
-- the last round's damage would kill you in the next one below 40%, the kit flees; when a flee fails at that point,
-- it recalls (recalling in a fight costs experience, help recall: less than a death), then calls the pets.
-- Cull's own danger escape runs first while it is hunting. 'ek set px.save off' turns this off.
T.save = T.save or {}

function T.lifesaver(st)
  local s = T.save
  if s.recalled and now() - (s.recall_ts or 0) > 20 then s.recalled = nil end
  if s.recalled and EK.state.room() ~= s.recalled and not EK.state.fighting() then
    s.recalled = nil
    azmud.send("petcall")   -- held: your next px calls them
    EK.warn("Lifesaver: recalled out of that fight - press px to call your pets; rest before going back.")
  end
  if not EK.settings.on("px.save") or not EK.state.fighting() then s.last_hp, s.last_in, s.last_fight = nil, nil, nil; return end
  local hp = hppct()
  local abs = cur().hp or 0
  local drop = s.last_hp and (s.last_hp - hp) or 0
  local mob = U.lower(U.trim(cur().target or ""))
  -- the worst round each mob has dealt you, from the damage lines between two prompts (the opening round counts;
  -- live: a crystal dragon hit 258 of 547 hp in one round)
  local f = EK.combat and EK.combat.fight
  if f then
    if s.last_fight ~= f then s.last_fight, s.last_in = f, 0 end
    local d = (f.dmg_in or 0) - (s.last_in or 0)
    if d > 0 and mob ~= "" then T.note_round(mob, d) end
    s.last_in = f.dmg_in or 0
  end
  s.last_hp = hp
  local lim = S("px.save_hp") or 20
  local worst = mob ~= "" and T.worst[mob] or nil
  local doomed = worst and abs > 0 and abs <= worst and hp < 70
  -- one flee announced, not one each prompt
  if (hp < lim or doomed or (drop > 0 and hp < 40 and hp - drop <= 0)) and now() - (s.flee_ts or 0) > 1.5 then
    s.flee_ts = now()
    s.low = now()
    azmud.send("flee")      -- held by the gate (assist.lua): announced, and sent by your next px
    EK.warn(string.format("Lifesaver: %d%% hp - press px to flee.", hp))
  end
end

-- "You flee east!" (seen live) at low hp: recall is announced for your next px, then petcall on arrival. Live, 17 of
-- 30 fled fights had the same mob on you again within 2 minutes (one "tracked you down after you fled"), so a flee
-- alone does not end the danger. Recalling out of the fight costs no experience. 'ek set px.save_recall off'.
function T.on_fled()
  local s = T.save
  local f = EK.combat and EK.combat.fight
  local from = (f and f.mob) or cur().target
  if not on("px.save") or not on("px.save_recall") then return T.after_flee(from) end
  local lifesaver = now() - (s.flee_ts or 0) < 8
  if not lifesaver and hppct() >= (S("px.save_recall_hp") or 40) then return T.after_flee(from) end
  if now() - (s.recall_ts or 0) < 3 then return end
  s.recall_ts = now()
  s.recalled = EK.state.room()
  azmud.send("recall")       -- held by the gate: announced, and sent by your next px
  EK.warn(string.format("Lifesaver: fled at %d%% hp - press px to recall before it follows you.", hppct()))
  T.flee_record(U.lower(U.trim(from or "")), {}, { hp = hppct() }, "lifesaver: recall advised")
end

-- After a flee that does not recall: help 833, disguise: "mobs you fled cannot track you" (live: 17 of 30 fled fights
-- had the same mob back within 2 minutes); invisibility keeps the next room's mobs off you (aggressive ones attack
-- what they see) - offered as links when you are hurt, the room you fled into has mobs, or the mob you fled from has
-- tracked you before. Neither when you are fighting again, nor what is on you already. 'ek set px.flee_cover off'.
local function knows(spell)
  local n = N()
  if n.known and n.known[spell] == false then return false end
  return (n.known and n.known[spell] == true) or ((n.pct and n.pct[spell]) or 0) > 0
end

-- What to do after a flee, decided from what past flees led to. Each flee outside cull is kept (flees: hp, mana, mobs
-- in the room fled into, how often the mob tracked you before, what was done) with what followed within px.flee_watch
-- (120) s: 'tracked' (the mob you fled fought you again or tracked you down), 'attacked' (another mob started a fight
-- within 30 s, not you), 'died', or 'safe'. The choices, each by a rule until px.flee_min (5) flees with it and 5
-- without have an outcome - then by which did better (a bad outcome rate lower by 10 points or more: done whenever
-- possible; higher by 10: left out):
--   recall: hp under px.flee_recall_hp (50), or a mob that tracked you twice or more with no disguise to cast;
--   disguise (help 833: the mob you fled cannot track you): whenever known and not on;
--   invisibility: mobs in the room you fled into, under 60% hp, or a mob that has tracked you before.
-- 'ek flees' shows the record. 'ek set px.flee_cover off' turns it off.
T.flee_watch = T.flee_watch or nil
T.flee_stats_cache = T.flee_stats_cache or nil

local function flee_bad(o) return o == "tracked" or o == "attacked" or o == "died" end

function T.flee_stats()
  local c = T.flee_stats_cache
  if c and now() - c.ts < 120 then return c end
  c = { ts = now(), by = {} }
  for _, a in ipairs({ "recall", "disguise", "invisibility" }) do c.by[a] = { with = { n = 0, bad = 0 }, without = { n = 0, bad = 0 } } end
  for _, r in ipairs(EK.db.query("SELECT actions, outcome FROM flees WHERE outcome IS NOT NULL AND char = " .. EK.db.q(EK.state.char or "?")) or {}) do
    local acts = " " .. tostring(r.actions or "") .. " "
    for a, b in pairs(c.by) do
      local side = acts:find(" " .. a .. " ", 1, true) and b.with or b.without
      side.n = side.n + 1
      if flee_bad(r.outcome) then side.bad = side.bad + 1 end
    end
  end
  T.flee_stats_cache = c
  return c
end

-- what the record says of an action: "use", "skip" or nil (too few flees either way, or no clear difference)
function T.flee_verdict(a)
  local b = T.flee_stats().by[a]
  local min = tonumber(S("px.flee_min")) or 5
  if not b or b.with.n < min or b.without.n < min then return nil end
  local w, wo = b.with.bad / b.with.n, b.without.bad / b.without.n
  if w <= wo - 0.10 then return "use", w, wo end
  if w >= wo + 0.10 then return "skip", w, wo end
  return nil, w, wo
end

function T.flee_decide(ctx)
  local out = {}
  local function pick(a, rule, why)
    local v, w, wo = T.flee_verdict(a)
    local data = w and string.format("; after %d%% of flees with it things went wrong, %d%% without", math.floor(w * 100 + 0.5), math.floor(wo * 100 + 0.5)) or ""
    if v == "skip" and not (a == "recall" and ctx.hp < 30) then return false end
    if v == "use" or rule then out[#out + 1] = { action = a, why = (why or "the record says it helps") .. data }; return true end
    return false
  end
  local can_dis = ctx.knows_disguise and not ctx.disguised
  pick("recall", ctx.hp < (tonumber(S("px.flee_recall_hp")) or 50) or (ctx.tracked >= 2 and not can_dis),
    ctx.hp < (tonumber(S("px.flee_recall_hp")) or 50) and string.format("%d%% hp", ctx.hp)
    or string.format("%s tracked you %d times", ctx.mob, ctx.tracked))
  if can_dis then pick("disguise", true, ctx.mob ~= "" and (ctx.mob .. " cannot track you") or "nothing you fled can track you") end
  if ctx.knows_invis and not ctx.invisible then
    local why = (ctx.others > 0 and string.format("%d mob%s here", ctx.others, ctx.others == 1 and "" or "s"))
      or (ctx.hp < 60 and string.format("%d%% hp", ctx.hp)) or (ctx.tracked > 0 and (ctx.mob .. " has tracked you before")) or nil
    pick("invisibility", why ~= nil, why)
  end
  return out
end


-- a flee to watch: kept now (with what you do about it in the next minute), its outcome filled in later
function T.flee_record(mob, actions, ctx, note)
  local id = U.newid and U.newid() or math.floor(now() * 1000)
  EK.db.insert("flees", { id = id, ts = now(), char = EK.state.char, mob = mob, hp = ctx and ctx.hp or hppct(),
    mana = manapct(), room = EK.state.room(), others = ctx and ctx.others or nil, tracked = ctx and ctx.tracked or nil,
    actions = table.concat(actions, " "), note = note })
  T.flee_watch = { id = id, ts = now(), mob = mob or "", room = EK.state.room(), actions = actions }
  local w = T.flee_watch
  azmud.after(tonumber(S("px.flee_watch")) or 120, function() if T.flee_watch == w then T.flee_outcome("safe") end end)
end

-- what you did after a flee (typed, clicked or px): recall, disguise, invisibility, within a minute of it
function T.flee_action(cmd)
  local w = T.flee_watch
  if not w or now() - w.ts > 60 then return end
  local low = U.lower(U.trim(cmd or ""))
  local a = low == "recall" and "recall" or low:find("disguise", 1, true) and "disguise"
    or low:find("invisibility", 1, true) and "invisibility" or nil
  if not a then return end
  for _, x in ipairs(w.actions) do if x == a then return end end
  w.actions[#w.actions + 1] = a
  EK.db.exec("UPDATE flees SET actions = " .. EK.db.q(table.concat(w.actions, " ")) .. " WHERE id = " .. EK.db.q(w.id))
end

function T.flee_outcome(o, detail)
  local w = T.flee_watch
  if not w then return end
  T.flee_watch = nil
  -- tracked down meanwhile (scout keeps "... has tracked you down" as an event 'hunted')
  if o == "safe" and w.mob ~= "" then
    local h = EK.db.one(string.format("SELECT 1 AS x FROM events WHERE kind = 'hunted' AND lower(detail) = %s AND ts > %.3f LIMIT 1",
      EK.db.q(w.mob), w.ts))
    if h then o, detail = "tracked", "tracked you down" end
  end
  EK.db.exec(string.format("UPDATE flees SET outcome = %s, detail = %s, secs = %.1f WHERE id = %s", EK.db.q(o), EK.db.q(detail),
    now() - w.ts, EK.db.q(w.id)))
  T.flee_stats_cache = nil
  EK.events.record("flee_outcome", o, w.mob)
end

-- a fight while a flee is watched: the mob you fled (tracked), another one you did not start (attacked)
function T.flee_on_fight(f)
  local w = T.flee_watch
  if not w then return end
  local started = now()
  azmud.after(2.5, function()
    if T.flee_watch ~= w then return end
    local who = U.lower(U.trim((f and (f.first_target or f.cur_target)) or cur().target or ""))
    if w.mob ~= "" and who ~= "" and (who:find(w.mob, 1, true) or w.mob:find(who, 1, true)) then
      T.flee_outcome("tracked", who)
    elseif started - w.ts < 30 and started - (T.typed_ts or 0) > 3 then
      T.flee_outcome("attacked", who ~= "" and who or "?")
    end
  end)
end

function T.after_flee(from)
  if not on("px.flee_cover") then return end
  local mob = U.lower(U.trim(from or ""))
  azmud.after(0.8, function()
    if EK.state.fighting() then return end
    local B = EK.buffup
    local is_on = function(sp) return B and B.is_on and B.is_on(sp) end
    local here = EK.state.room and EK.state.room()
    local X = EK.pxtools
    local others = X and X.room and here and X.room(here) or {}
    local tr = mob ~= "" and EK.db.one("SELECT count(*) AS n FROM events WHERE kind = 'hunted' AND lower(detail) = " .. EK.db.q(mob)) or {}
    local ctx = { mob = mob, hp = hppct(), others = #others, tracked = tonumber(tr.n) or 0,
      knows_disguise = N().has("disguise") and knows("disguise"), disguised = is_on("disguise"),
      knows_invis = knows("invisibility"), invisible = is_on("invisibility") }
    local plan = T.flee_decide(ctx)
    local sent, acts = {}, {}
    local recalling = false
    for _, p in ipairs(plan) do if p.action == "recall" then recalling = true end end
    for _, p in ipairs(plan) do
      -- recall first: the rest after it only where it still matters (disguise: tracking follows you anywhere)
      if not (recalling and p.action == "invisibility") then
        local cmd = p.action == "recall" and "recall" or p.action == "disguise" and T.cmd_for("disguise") or "cast invisibility"
        sent[#sent + 1] = { cmd = cmd, text = p.action .. " (" .. p.why .. ")" }
        acts[#acts + 1] = p.action
      end
    end
    for _, x in ipairs(sent) do
      local text = "fled: " .. x.text
      if EK.phrases and EK.phrases.link then EK.phrases.link(text, x.cmd) else EK.echo(text .. ": '" .. x.cmd .. "'", "yellow") end
    end
    if #sent > 0 then EK.events.record("flee_advice", mob, table.concat(acts, "; ")) end
    T.flee_record(mob, {}, ctx, #acts == 0 and "nothing to do" or ("advised: " .. table.concat(acts, " ")))
  end)
end

-- 'ek flees': the record - each action with and without, and the last flees
function T.flees_report()
  local st = T.flee_stats()
  local lines = { "flees and what followed within 2 minutes - wrong: tracked, attacked or died:" }
  for _, a in ipairs({ "recall", "disguise", "invisibility" }) do
    local b = st.by[a]
    local function rate(x) return x.n > 0 and string.format("%d%% of %d", math.floor(x.bad * 100 / x.n + 0.5), x.n) or "none" end
    local v = T.flee_verdict(a)
    lines[#lines + 1] = string.format("  %-13s went wrong after %s with it, %s without%s", a, rate(b.with), rate(b.without),
      v == "use" and " - the record says use it" or v == "skip" and " - the record says leave it out" or " - too few to tell: the rule decides")
  end
  local rows = EK.db.query("SELECT ts, mob, hp, others, actions, outcome, detail FROM flees WHERE char = " .. EK.db.q(EK.state.char or "?")
    .. " ORDER BY ts DESC LIMIT 10") or {}
  if #rows > 0 then lines[#lines + 1] = "  the last flees:" end
  for _, r in ipairs(rows) do
    lines[#lines + 1] = string.format("    %s  %-26s %3s%% hp, %s mob(s) here: %-30s -> %s%s", os.date("%m-%d %H:%M", tonumber(r.ts) or 0),
      tostring(r.mob or "?"):sub(1, 26), tostring(r.hp or "?"), tostring(r.others or "?"),
      (r.actions and r.actions ~= "") and r.actions or "nothing", tostring(r.outcome or "watching"),
      r.detail and (" (" .. tostring(r.detail) .. ")") or "")
  end
  U.show(lines, "cyan")
end

T.worst = T.worst or {}
function T.note_round(mob, dmg)
  if dmg <= (T.worst[mob] or 0) then return end
  T.worst[mob] = dmg
  EK.db.upsert("meta", { k = "worst:" .. mob, v = tostring(dmg) }, { "k" }, "v = excluded.v")
end

-- "PANIC! You couldn't escape!" while in danger: recall at once
function T.on_flee_failed()
  local s = T.save
  local hp = hppct()
  if not EK.settings.on("px.save") then return end
  if hp >= 40 and not (s.low and now() - s.low < 6) then return end
  if now() - (s.recall_ts or 0) < 3 then return end
  s.recall_ts = now()
  s.recalled = EK.state.room()
  azmud.send("recall")
  EK.warn(string.format("Lifesaver: no escape at %d%% hp: px recalls (costs some experience, a death costs more).", hp))
end

-- "+0 experience!" (live: the squirrel at Tree of Pixies at level 31): that mob gives nothing at your level. Kept in
-- meta 'noxp:<mob>' with your level; cull leaves it alone and px warns (press again to fight it anyway).
T.noxp = T.noxp or {}
function T.on_zero_xp()
  local d = T.last_dead
  local f = EK.combat and (EK.combat.fight or EK.combat.last)
  local name = (d and now() - d.ts < 3 and d.name) or (f and (f.cur_target or f.first_target))
  if not name or name == "" then return end
  name = U.lower(U.trim(name))
  local lv = EK.state.cur.level or 0
  if (T.noxp[name] or 999) <= lv then return end
  T.noxp[name] = lv
  EK.db.upsert("meta", { k = "noxp:" .. name, v = tostring(lv) }, { "k" }, "v = excluded.v")
  EK.echo(name .. " gave no experience at level " .. lv .. ": px leaves it out from now on.", "yellow")
end

function T.gives_no_xp(name)
  local lv = T.noxp[U.lower(U.trim(name or ""))]
  return lv ~= nil and (EK.state.cur.level or 0) >= lv
end

function T.noxp_note(kw)
  local k = U.lower(kw or ""):gsub("^%d+%.", "")
  if k == "" then return nil end
  local exact = T.name_here(k)
  if exact then
    for name, lv in pairs(T.noxp) do
      if name:find(exact, 1, true) and (EK.state.cur.level or 0) >= lv then
        return string.format("%s gave no experience at level %d", name, lv)
      end
    end
    return nil
  end
  for name, lv in pairs(T.noxp) do
    for w in name:gmatch("[%a']+") do
      if w:sub(1, #k) == k and (EK.state.cur.level or 0) >= lv then
        return string.format("%s gave no experience at level %d", name, lv)
      end
    end
  end
  return nil
end

-- The name a px keyword means here: the room line it hits (its learned name, else the words of its name: "A
-- Cradlenook child runs amok through the streets." -> "cradlenook child"). Live: 'px child' beside a Cradlenook child
-- warned about "a kitten loving child", another mob with the same keyword.
function T.name_here(kw)
  local k = U.lower(kw or ""):gsub("^%d+%.", "")
  if k == "" then return nil end
  local H = EK.hunt
  local e = H and H.mobs and H.mobs[EK.state.room() or -1]
  for _, m in ipairs((e and e.list) or {}) do
    if not m.pet and (m.kw == k or (m.low or ""):find("%f[%a]" .. k:gsub("%p", "%%%0"), 1) ) then
      local known = H.lines[m.body] and H.lines[m.body].name
      if known then return U.lower(known):gsub("^the ", ""):gsub("^an? ", "") end
      local words = H.name_words and H.name_words(m.body) or {}
      if #words > 0 then return table.concat(words, " ") end
    end
  end
  return nil
end

-- px on a mob that killed you, or that took you under 25%, warns first: press px again within 10 s to fight it
T.warned = T.warned or {}
function T.danger_note(kw)
  local name = U.lower(kw or ""):gsub("^%d+%.", "")
  if name == "" then return nil end
  name = T.name_here(name) or name
  local row = EK.db.one("SELECT killer, count(*) AS n FROM deaths WHERE char = " .. EK.db.q(EK.state.char or "?") ..
    " AND killer IS NOT NULL AND lower(killer) LIKE " .. EK.db.q("%" .. name .. "%") .. " GROUP BY killer ORDER BY n DESC LIMIT 1")
  if row then return string.format("%s killed you %s", row.killer, tonumber(row.n) == 1 and "once" or (row.n .. " times")) end
  row = EK.db.one("SELECT mob, min(hp_min * 100 / hp_max) AS low FROM fights WHERE char = " .. EK.db.q(EK.state.char or "?") ..
    " AND hp_max > 0 AND lower(mob) LIKE " .. EK.db.q("%" .. name .. "%") .. " GROUP BY mob ORDER BY low LIMIT 1")
  if row and tonumber(row.low) and tonumber(row.low) < 25 then
    return string.format("%s once took you down to %d%%", row.mob, tonumber(row.low))
  end
  return nil
end

-- ------------------------------------------------------------------ hands of the dead
-- help 'hands of the dead': hands at your feet grab anything in the room and keep it from leaving, fleeing or
-- recalling; one per room, 10 minutes, no experience from them. px.hands: auto (against mobs that have run from you:
-- their flee messages, or fights that ended with them alive and gone; cast once they are under 60%), always (at
-- the start of every fight), off.
T.hands_room = T.hands_room or {}     -- vnum -> time hands were raised there
T.escapes = T.escapes or {}           -- mob name -> times it got away

function T.hands_wanted(name, tp, opening)
  local mode = U.lower(S("px.hands") or "auto")
  if mode == "off" or not T.usable("hands of the dead", true) then return false end
  local room = EK.state.room() or -1
  if T.hands_room[room] and now() - T.hands_room[room] < 600 then return false end
  if mode == "always" then return opening == true end
  local n = name and T.escapes[U.lower(name)] or 0
  return n > 0 and (tp or 100) <= 60
end

-- Pets often hit before the first fighting prompt. An immediate empty
-- prompt after that volley is not evidence that the target escaped.
function T.load_escapes()
  T.escapes = {}
  local opening = {}
  for _, r in ipairs(EK.db.query([[SELECT lower(mob) AS name, count(*) AS n FROM fights
    WHERE outcome = 'ended' AND prompts <= 1 AND stop - start < 1
      AND dmg_out = 0 AND dmg_pets > 0 AND mob IS NOT NULL GROUP BY lower(mob)]]) or {}) do
    opening[r.name] = tonumber(r.n) or 0
  end
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'escape:%'") or {}) do
    local name = r.k:sub(8)
    T.escapes[name] = math.max(0, (tonumber(r.v) or 0) - (opening[name] or 0))
  end
  -- After the first real escape, its corrected total supersedes the legacy estimate.
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'escape2:%'") or {}) do
    T.escapes[r.k:sub(9)] = tonumber(r.v) or 0
  end
end

function T.on_escape(name)
  name = U.lower(U.trim(name or ""))
  if name == "" or name == "someone" then return end
  T.escapes[name] = (T.escapes[name] or 0) + 1
  EK.db.upsert("meta", { k = "escape2:" .. name, v = tostring(T.escapes[name]) }, { "k" }, "v = excluded.v")
end

function T.usable(spell, extra)
  if not N().has(spell) then return false end
  if extra then
    local pct = N().pct and N().pct[spell]
    if pct and pct < (S("px.min_pct") or 40) then return false end
    local l = T.lost[spell]
    if l and l.n >= 3 and now() - l.ts < BACKOFF then return false end
  end
  local m = T.oom[spell]
  if m and (cur().mana or 0) <= m then return false end
  local b = T.backoff[spell]
  if b and now() - b < BACKOFF then return false end
  return true
end

local function cmd_for(spell, target)
  local s = N().SPELLS[spell]
  if s and s.skill then return spell .. ((target and target ~= "") and (" " .. target) or "") end
  return "cast '" .. spell .. "'" .. ((target and target ~= "") and (" " .. target) or "")
end
T.cmd_for = cmd_for

-- "a snow owl" -> "owl": the last word of a mob's name is nearly always one of its keywords
function T.keyword(name)
  local low = U.lower(U.trim(name or ""))
  local w = low:match("([%a%-']+)%s*$")
  -- a word your own name begins with would aim at you ("a strong man" and the character): the word before it
  if w and EK.hunt and EK.hunt.is_self and EK.hunt.is_self(w) then
    local words = {}
    for x in low:gmatch("[%a%-']+") do words[#words + 1] = x end
    for k = #words - 1, 1, -1 do
      if not ({ a = true, an = true, the = true })[words[k]] and not EK.hunt.is_self(words[k]) then return words[k] end
    end
  end
  -- no hyphenated word is a keyword in Erion (hunt.lua's unhyphen; live: every action of the Will-o-the-Wisp fight by
  -- 'will-o-the-wisp' was answered "They aren't here.")
  if w and EK.hunt and EK.hunt.unhyphen then
    local u = EK.hunt.unhyphen(w)
    if u ~= w and not (EK.hunt.is_self and EK.hunt.is_self(u)) then return u end
  end
  return w
end

-- the burial-rite profile, else a guess from the name for obvious undead
function T.profile(name)
  if name == "@qt" then name = T.qt_alt end
  if not name or name == "" then return nil end
  local p = EK.mobs.profile(name)
  if p then return p end
  local low = U.lower(name)
  for _, w in ipairs(UNDEAD_WORDS) do
    if low:find("%f[%a]" .. w) then return { res = {}, vuln = {}, imm = {}, undead = true, guessed = true } end
  end
  return nil
end

-- How a damage spell does against a profile (nil: immune, do not use).
function T.rate(spell, p, tpct)
  local s = N().SPELLS[spell]
  local r = s.tier or 0
  if spell == "scythe of the reaper" and tpct and tpct < 50 then r = r + 15 end   -- 5% slay chance below half health
  if not p then return r end
  local t = s.dtype
  if t == "vuln" then
    if p.vuln.cold or p.vuln.fire or p.vuln.light then return r + 30 end
    t = "negative"
  end
  if t and p.imm[t] then return nil end
  if p.imm.magic then return nil end
  if t and p.res[t] then r = r - 50 end
  if t and p.vuln[t] then r = r + 30 end
  if t == "negative" and p.undead then r = r - 20 end
  return r
end

-- ------------------------------------------------------------------ what your attacks do, measured
-- Every fight keeps each ability's hits and damage per target (fight_damage), and every cast lost to concentration
-- (spell_fails). A use's expected damage is its average hit times the share of casts that land - against this mob
-- when you have hit it 3 times or more with it, else your average over the last px.data_days (7) days (all of them
-- when that is under 20 hits). The ratings in necro.lua (tier, resistances) only adjust an average to this mob's
-- profile, and stand in for an attack you have never landed (scaled to the measured ones). Live: feed 92 a hit
-- (3,727 hits), energy drain 121 (955).
T.ABILITY = { ["chill touch"] = "chilling touch" }
T.dstats_cache = T.dstats_cache or nil

function T.dmg_stats()
  local c = T.dstats_cache
  if c and now() - c.ts < 300 then return c end
  c = { ts = now(), all = {}, tg = {}, fails = {} }
  local ch = EK.db.q(EK.state.char or "?")
  local since = now() - (tonumber(S("px.data_days")) or 7) * 86400
  local function load(where)
    local all, tg = {}, {}
    for _, r in ipairs(EK.db.query("SELECT d.ability AS a, lower(d.target) AS tg, sum(d.hits) AS h, sum(d.total) AS t FROM fight_damage d "
        .. "JOIN fights f ON f.id = d.fight WHERE d.actor = 'you' AND f.char = " .. ch .. where .. " GROUP BY d.ability, lower(d.target)") or {}) do
      local h, t = tonumber(r.h) or 0, tonumber(r.t) or 0
      local a = all[r.a] or { h = 0, t = 0 }
      a.h, a.t = a.h + h, a.t + t
      all[r.a] = a
      tg[tostring(r.a) .. "|" .. tostring(r.tg)] = { h = h, t = t }
    end
    return all, tg
  end
  local all, tg = load(string.format(" AND f.start > %.0f", since))
  local all2, tg2 = load("")
  for a, v in pairs(all2) do if not all[a] or all[a].h < 20 then all[a] = v end end
  for k, v in pairs(tg2) do if not tg[k] then tg[k] = v end end
  c.all, c.tg = all, tg
  for _, r in ipairs(EK.db.query("SELECT spell, count(*) AS n FROM spell_fails WHERE ts > " .. string.format("%.0f", since)
      .. " GROUP BY spell") or {}) do c.fails[r.spell] = tonumber(r.n) or 0 end
  T.dstats_cache = c
  return c
end

-- one use's expected damage: { dmg, n (hits behind it), src }, or nil with too little to go on
function T.expected(spell, name)
  local c = T.dmg_stats()
  local ab = T.ABILITY[spell] or spell
  local all = c.all[ab]
  if not all or all.h < 5 then return nil end
  local fails = math.min(c.fails[spell] or 0, all.h)
  local land = all.h / (all.h + fails)
  local key = name and name ~= "" and U.lower(U.trim(name)) or nil
  local t = key and c.tg[ab .. "|" .. key]
  if t and t.h >= 3 and t.t > 0 then return { dmg = t.t / t.h * land, n = t.h, src = "against it", mob = true } end
  return { dmg = all.t / all.h * land, n = all.h, src = "your average" }
end

-- the best single-target spell against a profile: spell, why, expected damage (nil: none usable)
function T.nuke(p, tpct, name)
  local cands = {}
  for spell, s in pairs(N().SPELLS) do
    if s.kind == "single" and T.usable(spell) then
      local r = T.rate(spell, p, tpct)
      if r then cands[#cands + 1] = { spell = spell, r = r, base = s.tier or 0, e = T.expected(spell, name) } end
    end
  end
  -- measured damage per rating point, so an attack never landed is compared in the same units
  local sum, w = 0, 0
  for _, c in ipairs(cands) do
    if c.e and c.base > 0 then sum = sum + c.e.dmg / c.base; w = w + 1 end
  end
  local per = w > 0 and sum / w or nil
  local pick, score, why = nil, -1e9, nil
  for _, c in ipairs(cands) do
    local v, src
    if c.e then
      v = c.e.dmg
      -- an average (not this mob's own record) is moved by its profile: resistance, vulnerability, the slay chance
      if not c.e.mob and c.base > 0 then v = v * c.r / c.base end
      src = string.format("%d a cast, %s", math.floor(v + 0.5), c.e.src)
    elseif per then
      v = c.r * per
      src = "never landed: rated by its tier"
    else
      v = c.r
    end
    if v > score then pick, score, why = c.spell, v, src end
  end
  return pick, why, pick and score or nil
end

-- feed (a skill: no mana) or the best spell for this round, by expected damage; hurt: feed's and drain's healing
-- are what the round is for, so a spell is only chosen with mana to spare. Combos (help 1348): a different attack
-- after another is boosted, the same one twice starts over - so the other is used when it does at least
-- px.combo_share (60) % of the best's damage. Returns spell, why.
function T.choose_hit(name, p, tp, immneg, rich, f, hurt)
  local opts = {}
  if T.feed_ok(name) then
    local e = T.expected("feed", name)
    opts[#opts + 1] = { spell = "feed", v = e and e.dmg, why = e and string.format("%d a hit, %s", math.floor(e.dmg + 0.5), e.src) }
  end
  if rich or not hurt then
    local nuke, nwhy, nv = T.nuke(p, tp, name)
    -- a bare rating (nothing measured at all) is not damage: no value to compare
    if nuke and not (immneg and nuke == "energy drain") then opts[#opts + 1] = { spell = nuke, v = nwhy and nv or nil, why = nwhy } end
  end
  if #opts == 0 then return nil end
  local best = opts[1]
  if #opts == 2 then
    local a, b = opts[1], opts[2]          -- feed, the spell
    if hurt and not rich then best = a     -- mana to keep: the free attack
    elseif a.v and b.v then best = (b.v > a.v) and b or a
    else best = hurt and a or b end        -- no record of one: the old rule (hurt: feed; whole: the spell)
  end
  -- combos: not the same attack twice when the other does enough
  if on("px.combo") and f and f.last_hit == best.spell and #opts == 2 then
    local other = (best == opts[1]) and opts[2] or opts[1]
    local share = (tonumber(S("px.combo_share")) or 60) / 100
    if not (best.v and other.v) or other.v >= best.v * share then
      return other.spell, "combo: a different attack after " .. best.spell .. " is boosted" .. (other.why and (" (" .. other.why .. ")") or "")
    end
  end
  return best.spell, best.why
end

-- Average length (seconds) of your won fights against this mob, and how many there were (last 20).
T.expect_cache = T.expect_cache or {}
function T.expect(name, kw)
  local key = U.lower((name and name ~= "") and name or (kw or ""))
  if key == "" then return nil, 0 end
  local c = T.expect_cache[key]
  if c then return c[1], c[2] end
  local where
  if name and name ~= "" then where = "lower(mob) = " .. EK.db.q(U.lower(name))
  else where = "lower(mob) LIKE " .. EK.db.q("%" .. U.lower(kw:gsub("^%d+%.", "")) .. "%") end
  local row = EK.db.one("SELECT avg(d) AS a, count(*) AS n FROM (SELECT stop - start AS d FROM fights WHERE char = " ..
    EK.db.q(EK.state.char or "?") .. " AND outcome = 'kill' AND kills = 1 AND stop IS NOT NULL AND " .. where ..
    " ORDER BY start DESC LIMIT 20)")
  local a = row and tonumber(row.a) or nil
  local n = row and tonumber(row.n) or 0
  T.expect_cache[key] = { a, n }
  return a, n
end

-- A fight is "long" (worth debuffs and damage over time) when it usually lasts px.long seconds or more, or when you
-- have never won against this mob.
local function long_fight(name, kw)
  if kw == "@qt" then kw = T.qt_alt or kw end
  local a, n = T.expect(name, kw)
  if n == 0 then return true, "first fight with it" end
  return a >= (S("px.long") or 10), string.format("%.0fs average over %d fight%s", a, n, n == 1 and "" or "s")
end

-- ------------------------------------------------------------------ pets

local function idset(pets)
  local s = {}
  for _, p in ipairs(pets or {}) do s[p.id] = p.pct end
  return s
end

-- pets of a kind you have: those on the prompt, and those the pets roster lists elsewhere (left behind, not in Limbo)
local function count_kind(kind)
  local n, seen = 0, {}
  for id, k in pairs(T.pets.kinds) do
    if k == kind and (T.ids[id] or (P().names[id] and not P().limbo[id])) then n = n + 1; seen[id] = true end
  end
  for id, nm in pairs(P().names or {}) do
    if not seen[id] and not P().limbo[id] and P().kind_of_name(nm) == kind then n = n + 1 end
  end
  return n
end

local function lowest_pet()
  local low
  for _, p in ipairs(P().live()) do if not low or p.pct < low.pct then low = p end end
  return low
end

function T.save_pets()
  local parts = { "cap=" .. tostring(T.pets.cap or ""), "um=" .. tostring(T.pets.cap_um or "") }
  for id, k in pairs(T.pets.kinds) do parts[#parts + 1] = id .. "=" .. k end
  for k, v in pairs(T.pets.kindcap) do parts[#parts + 1] = "max." .. k .. "=" .. v end
  EK.db.upsert("meta", { k = "pets:" .. (EK.state.char or "?"), v = table.concat(parts, ";") }, { "k" }, "v = excluded.v")
end

function T.load_pets()
  T.pets = { kinds = {}, kindcap = {}, cap = nil, cap_ts = 0, present = {} }
  local row = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("pets:" .. (EK.state.char or "?")))
  if not row then return end
  for k, v in tostring(row.v):gmatch("([^=;]+)=([^;]*)") do
    if k == "cap" then T.pets.cap = tonumber(v)
    elseif k == "um" then T.pets.cap_um = tonumber(v)
    elseif k:find("^max%.") then T.pets.kindcap[k:sub(5)] = tonumber(v)
    elseif tonumber(k) then T.pets.kinds[tonumber(k)] = v end
  end
end

-- Total pet limit (Limbo pets count): 1 + undead mastery (+1 per 20%), or what Erion said when it refused a raise.
-- A flee can leave every familiar behind. A refusal is authoritative even
-- with an empty prompt. Avoid interpreting that as permission to replace a pet.
function T.raise_blocked()
  local b = T.pet_limit
  if not b then return false end
  if now() - b.ts >= 90 or P().count() >= b.cap then
    T.pet_limit = nil
    return false
  end
  return true
end

local function pets_full()
  return P().full()
end

local function corpse_here()
  local c = T.corpses[EK.state.room() or -1]
  if not c or c.n <= 0 or now() - c.ts > CORPSE_LIFE then return nil end
  return c
end


-- The raise to do now and its corpse: a fresh one here, or one you carry (picked up for it, or a preserved spare).
-- How many of a kind your practice allows (help 'summon warrior': 50% one, 65% two, 85% three, 100% four; the same
-- steps are assumed for mages and vampires up to their own maximum), or what Erion said when it refused.
function T.kind_cap(r)
  local learned = T.pets.kindcap[r.kind]
  local pct = N().pct[r.spell]
  if r.kind == "animated" then return learned end
  if pct then
    local n = pct >= 100 and 4 or pct >= 85 and 3 or pct >= 65 and 2 or pct >= 50 and 1 or 0
    n = math.min(n, r.max or n)
    if learned then n = math.min(n, learned) end
    return n
  end
  return learned or r.max
end

-- The raise to do now: of the spells you can cast with room for their kind, the one giving the highest-level pet from
-- the corpse at hand (an animated mob keeps the corpse's level, even above yours; a skeleton or vampire gets the
-- corpse's level up to yours). Equal levels: the order of RAISES (vampire, mage, warrior, then animate).
local function raise_plan(c)
  if pets_full() or T.raise_blocked() then return nil, nil, "your pet limit is reached" end
  local best, bsrc, bv
  for _, r in ipairs(RAISES) do
    local cap = T.kind_cap(r)
    if T.usable(r.spell) and not (cap and count_kind(r.kind) >= cap) and not (r.hpcost and hppct() < 50) then
      local src = P().raise_source(c, r.spell)
      if src then
        local e = P().estimate(src.mob, src.level, r.spell)
        local v = e and e.v or -1
        if not best or v > bv then best, bsrc, bv = r, src, v end
      end
    end
  end
  if best then return best, bsrc end
  return nil, nil, c and "no raise spell fits this corpse" or nil
end

local function free_summon()
  if pets_full() or T.raise_blocked() then return nil end
  for _, r in ipairs(FREE) do
    if T.usable(r.spell) and count_kind(r.kind) == 0 and not (T.pets.present[r.kind] and now() - T.pets.present[r.kind] < BACKOFF)
       and not (r.hpcost and hppct() < 60) then
      return r
    end
  end
  return nil
end

-- ------------------------------------------------------------------ the plan

local function new_ft(kw, name)
  return { kw = kw, name = name, done = {}, ordered = 0, t = now(), qt_alt = kw == "@qt" and T.qt_alt or nil }
end

-- Combos (help 1348): a different skill or spell after another boosts the 2nd, 3rd and 4th of a series; the same one
-- twice starts the series over. Live (fight_damage to): feed 3,727 hits at 92 average, energy drain 955 at 121 - px
-- fed round after round when hurt, and drained round after round otherwise, so no attack was ever boosted. f.last_hit
-- is the fight's last attack; px.combo (on) swaps a repeat for the other attack when that one is usable.
T.HITS = { feed = true, ["energy drain"] = true, ["chill touch"] = true, ["scythe of the reaper"] = true,
           ["lich touch"] = true, ["bone shiver"] = true }

local function cast_act(acts, spell, target, why, lag, f)
  acts[#acts + 1] = { cmd = cmd_for(spell, target), why = why, lag = lag, spell = spell, f = f }
  if f and T.HITS[spell] then f.last_hit = spell end
end


-- Doom (help 814: slowed, poisoned, cursed and 10% more damage taken for 10 minutes, no lag, 27 mana) only where it
-- pays. Live (89 kills in 2 hours at 84-85): fights took 9.4 s on average with the pets doing 85% of the damage, so
-- +10% saved ~1 s, while its 27 mana cost ~10 s asleep (165 mana a minute). Cast when the fight is long (usually
-- px.long (25) s or more, or a first fight with the mob), when the mob has hurt you before (an escape or a death
-- against it, or px.doom_hurt (25) % of your hp lost on average over its last fights), or when this fight is going
-- badly (px.doom_hurt % of your hp gone since it began).
T.hard_cache = T.hard_cache or {}
function T.hard(name, kw)
  local key = U.lower((name and name ~= "") and name or (kw or ""))
  if key == "" then return false end
  local c = T.hard_cache[key]
  if c ~= nil then return c end
  local where
  if name and name ~= "" then where = "lower(mob) = " .. EK.db.q(U.lower(name))
  else where = "lower(mob) LIKE " .. EK.db.q("%" .. U.lower(kw:gsub("^%d+%.", "")) .. "%") end
  local row = EK.db.one("SELECT sum(CASE WHEN outcome IN ('fled', 'death') THEN 1 ELSE 0 END) AS bad, " ..
    "avg(CASE WHEN hp_max > 0 THEN (hp_start - hp_min) * 100.0 / hp_max END) AS hurt FROM (SELECT outcome, hp_start, " ..
    "hp_min, hp_max FROM fights WHERE char = " .. EK.db.q(EK.state.char or "?") .. " AND outcome IN ('kill', 'fled', " ..
    "'death') AND " .. where .. " ORDER BY start DESC LIMIT 20)")
  local bad, hurt = row and tonumber(row.bad) or 0, row and tonumber(row.hurt) or nil
  c = bad > 0 or (hurt ~= nil and hurt >= (tonumber(S("px.doom_hurt")) or 25))
  T.hard_cache[key] = c
  return c
end

function T.doom_wanted(name, kw, hurting, key)
  local mode = U.lower(S("necro.opener") or "auto")
  if mode == "none" or (mode == "curse" and not key) then return false end
  local dm = U.lower(tostring(S(key or "px.doom") or "auto"))
  if dm == "off" then return false end
  if dm == "always" then return true end
  if dm == "long" then return (long_fight(name, kw)) end
  if hurting then return true end
  local a, n = T.expect(name, kw)
  if n and n >= 2 and a and a < (tonumber(S("px.doom_min")) or 8) then return false end
  if long_fight(name, kw) then return true end
  return T.hard(name, kw)
end

local function doom_act(acts, f, target, p, name, kw, hurting)
  if f.done.doom or not T.usable("doom", true) or (p and p.imm.magic) then return end
  if not T.doom_wanted(name, kw, hurting) then return end
  cast_act(acts, "doom", target, "no lag: slows, poisons, curses, +10% damage taken", false, f)
end

-- decay (95, help 825): no lag, harm every 3 s for a minute, nothing on undead or what resists negative magic. Cast
-- where doom is (px.decay auto: long fights, mobs that hurt you before, a fight going badly), not only with the other
-- DoTs in long fights
local function decay_act(acts, f, target, p, name, kw, hurting)
  if f.done.decay or not target or not on("necro.dots") or not T.usable("decay", true) then return end
  if p and (p.undead or p.imm.negative or p.imm.magic) then return end
  if not T.doom_wanted(name, kw, hurting, "px.decay") then return end
  cast_act(acts, "decay", target, "no lag: harm every 3 s for a minute (not on undead)", false, f)
end

-- no-lag debuffs and damage over time, once per target
local function free_debuffs(acts, f, target, p)
  local mode = U.lower(S("necro.opener") or "auto")
  if mode == "auto" and T.usable("malison", true) and not f.done.malison and not (p and p.imm.magic) then
    cast_act(acts, "malison", target, "no lag: +10% magic damage taken", false, f)
  end
  if on("necro.dots") then
    if T.usable("corruption", true) and not f.done.corruption and not (p and (p.imm.negative or p.imm.magic)) then
      cast_act(acts, "corruption", target, "no lag: damage every 3s for 3 minutes", false, f)
    end
    local queued = false
    for _, a in ipairs(acts) do if a.spell == "decay" then queued = true end end
    if not queued and T.usable("decay", true) and not f.done.decay and not (p and (p.undead or p.imm.negative or p.imm.magic)) then
      cast_act(acts, "decay", target, "no lag: damage every 3s for a minute (not on undead)", false, f)
    end
    if T.usable("boil blood", true) and not f.done["boil blood"] and not (p and (p.imm.fire or p.imm.magic or p.undead)) then
      cast_act(acts, "boil blood", target, "damage that grows every 3s", false, f)
    end
  end
end

-- px.pets: auto (order until your pets are seen fighting without orders) | lead | assist | off
local function want_orders()
  local mode = U.lower(S("px.pets") or "auto")
  if mode == "off" then return false end
  if mode == "auto" and T.pets_auto then return false end
  return true
end

-- '@qt' is your quest target, not your pets': they are ordered by the mob's own keyword (pxtools X.pick's alt)
local function order_act(acts, kw, why, f)
  if kw == "@qt" then kw = (f and f.qt_alt) or T.qt_alt or kw end
  acts[#acts + 1] = { cmd = "order all kill " .. kw, why = why, lag = false, order = #(cur().pets or {}), f = f }
end

-- px.tank pets (try-out; off by default): the opener only orders your pets in, and your first spell follows a round
-- later, so the mob may take a pet as its target instead of you. Live you took 48,430 damage and your pets 8,280.
-- Whether Erion's mobs stay on the first attacker is not known yet: compare 'ek fights' (damage taken) with it on and
-- off. The fight's opener is logged as "pets first".
T.tank = T.tank or {}


local function opener(acts, notes, kw)
  local c = cur()
  if U.lower(S("px.tank") or "off") == "pets" and #(c.pets or {}) > 0 and now() - (T.tank.skip or 0) > 5 then
    local f = new_ft(kw, nil)
    acts.ft = f
    order_act(acts, kw, "pets first (px.tank): you join next round", f)
    notes[#notes + 1] = "opener on '" .. kw .. "' (pets first)"
    acts.pet_opener = kw
    return
  end
  local p = T.profile(kw)
  local long, why_long = long_fight(nil, kw)
  local rich = manapct() >= (S("px.mana_extras") or 35)
  local f = new_ft(kw, nil)
  local npets = #(c.pets or {})
  local mode = U.lower(S("px.pets") or "auto")
  acts.ft = f
  notes[#notes + 1] = "opener on '" .. kw .. "'" .. (long and (" (long: " .. why_long .. ")") or (" (short: " .. why_long .. ")"))
  if hppct() < (S("px.panic") or 25) then notes[#notes + 1] = string.format("warning: you start at %d%% hp", hppct()) end
  if npets > 0 and mode ~= "assist" and want_orders() then order_act(acts, kw, "your pets attack it", f) end
  if T.hands_wanted(kw, 100, true) then
    cast_act(acts, "hands of the dead", nil, "hands hold it: it cannot flee (px.hands always)", true, f)
  end
  if rich then doom_act(acts, f, kw, p, nil, kw) end
  if rich then decay_act(acts, f, kw, p, nil, kw) end
  if long and rich then free_debuffs(acts, f, kw, p) end
  local omode = U.lower(S("necro.opener") or "auto")
  if long and rich and (omode == "auto" or omode == "curse") and T.usable("curse", true) and not T.usable("doom", true)
     and not (p and p.imm.magic) then
    cast_act(acts, "curse", kw, "a round: less damage from it, more taken", true, f)
  end
  local nuke, nwhy = T.nuke(p, nil, kw)
  if nuke then
    cast_act(acts, nuke, kw, "your best single-target spell" .. (nwhy and (": " .. nwhy) or (p and " against its profile" or "")), true, f)
  else
    notes[#notes + 1] = "no damage spell is usable (mana or immunity)"
    if npets > 0 and mode == "assist" and want_orders() then order_act(acts, kw, "your pets fight instead", f) end
  end
  if npets > 0 and mode == "assist" and want_orders() and nuke then order_act(acts, kw, "your pets join in", f) end
end

-- ------------------------------------------------------------------ feed (vampire race skill)
-- help feed: "In the throes of battle Vampires sink their teeth into their victim and feed on them, wounding and
-- possibly dazing the victim, and healing themselves by drinking their blood." px feeds once you are under px.feed_hp
-- (95%) and nothing more urgent is due; at full health the best nuke is cast as before. Mobs Erion will not let you
-- feed on are remembered ('nofeed:<mob>'). Combat prompts sometimes precede the actual reply.
T.nofeed = T.nofeed or {}
T.feed_seen = T.feed_seen or {}

function T.feed_ok(name)
  -- 59 refusals below 10% target health and no successful feeds there.
  -- Use the normal finisher before wasting a round on a suspicious victim.
  if cur().tpct and cur().tpct < 10 then return false end
  if T.ft and T.ft.feed_refused then return false end
  if not on("px.feed") or not T.usable("feed", true) then return false end
  return not (name and T.nofeed[U.lower(name)])
end

-- Classify the response itself. A general combat line or a channel message
-- in the same capture must not train the tactics or disable the skill.
local function feed_result(text)
  if text:find("^your feed ") or text == "feed on whom?"
      or text:find("^.+ is hurt and suspicious .*you can't get close enough%.$") then return "result" end
  if text == "huh?" or text:find("^you don't know how") or text:find("^you do not know how")
      or text:find("^you are not a vampire") or text:find("^only vampires") then return "unknown" end
  local target = U.lower(U.trim(cur().target or ""))
  if target ~= "" and text:sub(1, #target + 1) == target .. " " then
    local rest = text:sub(#target + 2)
    if rest:find("^has no blood") or rest:find("^is bloodless") then return "immune" end
  end
  if text:find("^you can't feed") or text:find("^you cannot feed") or text:find("^you can not feed")
      or text:find("^you are unable to feed") or text:find("^it has no blood")
      or text:find("^it is bloodless") then return "immune" end
end

function T.on_feed_answer(lines, cap)
  local first, result
  for _, line in ipairs(lines) do
    first = U.trim(line)
    result = feed_result(U.lower(first))
    if result then break end
  end
  if not result then return end
  local key = U.lower(first):gsub("%d+", "#")
  if not T.feed_seen[key] then
    T.feed_seen[key] = true
    EK.events.record("feed_answer", cap.command or "feed", first)
  end
  if result == "result" then return end
  if result == "unknown" then
    N().last_cast = "feed"
    N().forget_last("Erion: " .. first)
    return
  end
  local name = U.lower(U.trim(cur().target or "")) ~= "" and U.lower(U.trim(cur().target)) or nil
  if name then
    T.nofeed[name] = true
    EK.db.upsert("meta", { k = "nofeed:" .. name, v = "1" }, { "k" }, "v = excluded.v")
    EK.echo("px: no feeding on " .. name .. " (" .. first .. "); the nuke instead.", "yellow")
  end
end

-- ------------------------------------------------------------------ targets that share a name with your pets
-- Live: 'cast chill touch queen' hit your own pet, the Queen Wasp ("The Queen Wasp is safe from all acts of
-- aggression."), and '2.wasp' reached the wild one: your pets come first in the room. A keyword that also names N of
-- your pets becomes "N+1.keyword"; a "safe from all acts of aggression" answer to the opener tries the next number.
function T.past_pets(kw)
  if not kw or kw == "" or kw:find("^%d+%.") or kw:find("%s") then return kw end
  local k = U.lower(kw)
  local n = 0
  for _, p in ipairs(cur().pets or {}) do
    local name = P().names and P().names[p.id]
    if name then
      for w in U.lower(name):gmatch("[%a']+") do
        if w:sub(1, #k) == k then n = n + 1; break end
      end
    end
  end
  return n > 0 and ((n + 1) .. "." .. kw) or kw
end

T.opened = T.opened or nil
function T.on_safe(name)
  local o = T.opened
  if not o or now() - o.ts > 4 or (o.tries or 0) >= 3 then return end
  -- only when the safe one is your own pet (a shopkeeper stays a shopkeeper)
  local mine = false
  local ln = U.lower(U.trim(name or ""))
  for _, n in pairs(P().names or {}) do
    local pn = U.lower(U.trim(n))
    if pn ~= "" and (ln == pn or ln:sub(1, #pn) == pn) then mine = true end
  end
  if not mine then return end
  local idx, bare = o.kw:match("^(%d+)%.(.+)$")
  idx, bare = tonumber(idx) or 1, bare or o.kw
  o.tries = (o.tries or 0) + 1
  local nxt = (idx + 1) .. "." .. bare
  T.inflight = {}
  EK.echo(string.format("px: %s is safe (one of yours?): trying %s.", name, nxt), "yellow")
  local tries = o.tries
  T.px(nxt, o.label)
  if T.opened then T.opened.tries = tries end
end

-- ------------------------------------------------------------------ area spells
-- Corpse explosion and the area spells (wail of the banshee at 8, death field at 140, the BoneCollector's bone shard)
-- hit every attackable mob in the room (help 813). Live, Lierknay Forest: an explosion on a guard also hit
-- three chained slaves; they joined in and the character died the next round. So one goes off only when the room
-- holds no other attackable mob, or when a look made in this fight shows every one of them fighting you or your pets
-- and nothing has arrived since. Erion's look says who fights whom (live, Darnok's Citadel): "(Wounded by the
-- character)(Level 52)(N) An invading thuggish orc is here, fighting YOU!", "(E)(S)(C)(Z)(6) A golem is here,
-- fighting an invading thuggish orc." Your pets and (S) safe mobs (shopkeepers, guides) do not count; players are
-- never hit.
T.aoe = T.aoe or { look = 0 }

-- the room as the kit last read it: { mobs, fighting (you or a pet of yours), idle, fresh (read in this fight, 30 s
-- or less ago, nothing arrived since), known (a whole reading), since_arrival }
function T.room_fight()
  local H = EK.hunt
  local here = EK.state.room()
  local e = H and here and H.mobs and H.mobs[here]
  local out = { mobs = 0, fighting = 0, idle = 0, fresh = false, known = false, since_arrival = false }
  if not e then return out end
  out.known = not e.stale
  local ours = {}
  for _, m in ipairs(e.list or {}) do
    if m.pet and m.short then ours[U.lower(m.short)] = true end
  end
  for _, n in pairs(P().names or {}) do ours[U.lower(U.trim(n))] = true end
  -- your pets show (Z) and their id (live); where none does, their lines are known by your pets' names (hunt.lua)
  local tagged = false
  for _, m in ipairs(e.list or {}) do if m.pet then tagged = true end end
  local is_pet = (not tagged and H.pet_line_filter) and H.pet_line_filter() or function() return false end
  for _, m in ipairs(e.list or {}) do
    if m.npc and not m.pet and not m.safe and not is_pet(m) then
      out.mobs = out.mobs + 1
      local foe = m.fighting and U.lower(U.trim(m.fighting))
      if foe and (foe == "you" or ours[foe]) then out.fighting = out.fighting + 1 else out.idle = out.idle + 1 end
    end
  end
  local f = EK.combat and EK.combat.fight
  local ts = e.ts or 0
  local arrived = (H.arrived and H.arrived[here]) or 0
  out.ts = ts
  out.since_arrival = ts > arrived
  out.fresh = out.known and f ~= nil and ts >= (f.start or 0) - 0.5 and ts > arrived and now() - ts <= 30
  return out
end

-- how many different mobs hit you in this fight (Erion's damage lines)
function T.attackers()
  local f = EK.combat and EK.combat.fight
  local n = 0
  for _ in pairs(f and f.attackers or {}) do n = n + 1 end
  return n
end

-- corpse explosion in this fight? (px.explode) A fresh corpse here that you do not need for a pet or a meal, and the
-- room safe for it (above). With two or more mobs fighting you it always pays: each takes the whole blast (live, 81%:
-- 1069 on each of four). Against one mob: in a long fight or with you under 70% hp, the mob above 40%. Returns ok,
-- and "look" when only a look in this fight can tell.
function T.explode_ok(f, tp, hp, long, rf)
  if not on("px.explode") or f.done["corpse explosion"] or not T.usable("corpse explosion", true) then return false end
  local c = corpse_here()
  if not c then return false end
  if not pets_full() then return false end                        -- the corpse is a pet first
  if c.n < 2 and hp < 60 then return false end                    -- the only corpse is your next meal
  rf = rf or T.room_fight()
  if rf.fresh then
    if rf.idle > 0 then return false end                          -- a mob here is out of the fight: it would join
    if rf.fighting >= 2 then return true end
  elseif rf.mobs > 1 or not rf.known or not rf.since_arrival or T.attackers() > 1 then
    return false, "look"
  end
  if tp < 40 then return false end
  return long or hp < 70
end

-- the area spell for this round, and on how many mobs: two or more fight you and none stands idle (a fresh look),
-- px.area on, mana at px.area_mana% or more, and it beats your best single-target spell once counted per mob (the
-- target's immunities count). Wail of the banshee at 56 is the only one; its damage is measured from its first casts.
function T.area_pick(p, tp, rf)
  if not on("px.area") then return nil end
  rf = rf or T.room_fight()
  if not (rf.fresh and rf.idle == 0 and rf.fighting >= 2) then return nil end
  if manapct() < (tonumber(S("px.area_mana")) or 30) then return nil end
  local best, score = nil, -1e9
  for name, s in pairs(N().SPELLS) do
    if s.kind == "area" and T.usable(name, true) then
      local r = T.rate(name, p, tp)
      if r and r * rf.fighting > score then best, score = name, r * rf.fighting end
    end
  end
  if not best then return nil end
  local nuke = T.nuke(p, tp)
  if nuke and (T.rate(nuke, p, tp) or 0) >= score then return nil end
  return best, rf.fighting
end

-- would an area spell be cast if the kit knew the room? (two or more mobs listed or hitting you)
function T.area_wanted(rf)
  if not on("px.area") or manapct() < (tonumber(S("px.area_mana")) or 30) then return false end
  local any = false
  for name, s in pairs(N().SPELLS) do
    if s.kind == "area" and T.usable(name, true) then any = true; break end
  end
  return any and (rf.mobs >= 2 or T.attackers() >= 2)
end

-- look in the fight (no lag) so the next round knows who stands idle; at most every 6 s
local function aoe_look(acts, why)
  if now() - (T.aoe.look or 0) < 6 then return false end
  T.aoe.look = now()
  acts[#acts + 1] = { cmd = "look", why = why, lag = false, look = true }
  return true
end


-- Cradlenook ghosts ignore pierce, slash and claw. Compare actual
-- per-hit damage (including misses) for the named target before replacing
-- Feed. Sample Energy Drain just once when it lacks a damage history.
function T.prefer_drain(name, profile, ft)
  local fight = EK.combat and EK.combat.fight
  if not name or not fight or fight.physical_immune ~= U.lower(name)
      or not EK.hunt or not EK.hunt.on or EK.hunt.paused
      or manapct() < math.max(40, S("px.mana_extras") or 35)
      or not T.usable("energy drain", true) then return false end
  if profile and (profile.imm.magic or profile.imm.negative or profile.res.negative) then return false end
  if ft.drain_better == nil then
    local rows = EK.db.query([[SELECT d.ability, sum(d.hits) AS hits, sum(d.total) AS damage
      FROM fight_damage d JOIN fights f ON f.id = d.fight
      WHERE d.actor = 'you' AND d.ability IN ('energy drain','feed')
      AND lower(d.target) = ]] .. EK.db.q(U.lower(name)) .. " AND f.char = " .. EK.db.q(EK.state.char or "?") ..
      " AND f.level >= " .. tostring((cur().level or 1) - 5) .. " GROUP BY d.ability")
    local feed, drain = nil, nil
    for _, row in ipairs(rows or {}) do
      local hits = tonumber(row.hits) or 0
      if row.ability == "feed" and hits >= 4 then feed = tonumber(row.damage) / hits end
      if row.ability == "energy drain" and hits > 0 then drain = tonumber(row.damage) / hits end
    end
    ft.drain_better = feed ~= nil and drain ~= nil and drain > feed * 1.15
    if feed and not drain and not ft.done["energy drain"] then return true end
  end
  return ft.drain_better
end

-- Help 657: a chance to redirect melee for 12 seconds. Spend a round
-- only on a known long opponent with time left for several attacks.
function T.confusion_wanted(name, f, p, tp)
  if not name or tp < 65 or f.done.confusion or U.lower(S("necro.opener") or "auto") ~= "auto"
      or not N().known or N().known.confusion ~= true or not T.usable("confusion", true)
      or (p and (p.imm.magic or p.imm.mental or p.res.mental or p.res.magic)) then return false end
  local seconds, n = T.expect(name)
  return n >= 2 and seconds and seconds >= 15 and seconds * tp / 100 >= 10
end

local function combat(acts, notes, arg)
  local c = cur()
  local name = (c.target and c.target ~= "") and c.target or nil
  local f = T.ft
  if not f or (name and f.name and f.name ~= name) then f = new_ft(T.past_pets(T.keyword(name)), name); acts.ft = f end
  if arg then f.kw = arg; f.kw_bad = nil end
  local kw = f.kw
  local target = (arg or (kw and not f.kw_bad)) and kw or nil
  local p = T.profile(name or kw)
  local long, why_long = long_fight(name, kw)
  local rich = manapct() >= (S("px.mana_extras") or 35)
  local tp = c.tpct or 100
  local hp = hppct()
  local npets = #(c.pets or {})
  -- your pets are not fighting (two rounds without a blow from them): they were left behind. Live,
  -- Cradlenook: the run there left all five behind, and the character fought woodpeckers (61) alone down to 20% hp.
  -- Call them (no lag) and order them in again.
  local cf = EK.combat and EK.combat.fight
  if npets > 0 and cf and EK.combat.pet_lines and not f.petcalled and now() - (cf.start or now()) > 4.5
     and (cf.dmg_pets or 0) == 0 and (cf.dmg_in or 0) + (cf.dmg_out or 0) > 0 then
    f.petcalled = true
    f.ordered = 0
    acts[#acts + 1] = { cmd = "petcall", why = "your pets are not fighting: left behind?", lag = false }
  end
  if npets > (f.ordered or 0) and want_orders() and kw then
    order_act(acts, kw, f.ordered == 0 and "your pets attack it" or "new pets join in", f)
  end
  local hurting = cf and tonumber(cf.hp_start) and tonumber(c.hp) and tonumber(c.maxhp) and c.maxhp > 0
    and (cf.hp_start - c.hp) * 100 / c.maxhp >= (tonumber(S("px.doom_hurt")) or 25)
  if rich and tp >= 40 and target then doom_act(acts, f, target, p, name, kw, hurting) end
  if rich and tp >= 40 and target then decay_act(acts, f, target, p, name, kw, hurting) end
  if long and rich and tp >= 50 then free_debuffs(acts, f, target, p) end
  local low = lowest_pet()
  local immneg = p and (p.imm.negative or p.imm.magic)
  -- area spells: the room as last read, and a look first when only that can tell whether one is safe
  local rf = T.room_fight()
  local exok, exwhy = T.explode_ok(f, tp, hp, long, rf)
  local area, narea = T.area_pick(p, tp, rf)
  if not rf.fresh and (exwhy == "look" or T.area_wanted(rf)) then
    aoe_look(acts, "an area spell hits every mob here: who is in this fight?")
  end
  -- infectious cloud (help 809): no lag, harm every 3 s to everyone who breathes it here (not you, your pets or
  -- peaceful players); it stays in the room, so only once all the mobs here are in the fight (10 a zone at most)
  local here = EK.state.room()
  if area and on("px.area") and T.usable("infectious cloud", true) and here
     and now() - (N().cloud_rooms[here] or 0) > 600 then
    N().cloud_rooms[here] = now()
    cast_act(acts, "infectious cloud", nil, string.format("no lag: every one of the %d mobs here breathes it", narea), false, f)
  end
  if hp < (S("px.panic") or 25) then
    if T.usable("fear") and not (p and p.imm.magic) then
      cast_act(acts, "fear", target, string.format("you are at %d%% hp: fear makes it break off the fight", hp), true, f)
    elseif on("px.flee") then
      acts[#acts + 1] = { cmd = "flee", why = string.format("you are at %d%% hp", hp), lag = true }
    elseif T.usable("energy drain") and not immneg then
      cast_act(acts, "energy drain", target, string.format("you are at %d%% hp: drain heals you", hp), true, f)
    elseif T.usable("ethereal bind") then
      cast_act(acts, "ethereal bind", nil, string.format("you are at %d%% hp: ethereal bind heals you", hp), true, f)
    else
      notes[#notes + 1] = string.format("you are at %d%% hp and have nothing that saves you: flee yourself", hp)
      local nuke = T.nuke(p, tp, name or kw)
      if T.feed_ok(name) then cast_act(acts, "feed", target, "feed heals you a little", true, f)
      elseif nuke then cast_act(acts, nuke, target, "best damage", true, f) end
    end
  elseif hp < (S("necro.drain_below") or 60) and T.usable("energy drain") and not immneg then
    cast_act(acts, "energy drain", target, string.format("you are at %d%% hp: drain damages and heals", hp), true, f)
  elseif hp < (S("px.bind_fight") or 45) and tp > 15 and T.usable("ethereal bind") then
    cast_act(acts, "ethereal bind", nil, string.format("you are at %d%% hp: ethereal bind heals you", hp), true, f)
  elseif low and low.pct < (S("px.pet_heal") or 40) and tp > 25 and T.usable("ethereal bind") then
    cast_act(acts, "ethereal bind", low.id .. ".pet", string.format("pet %d is at %d%%", low.id, low.pct), true, f)
  elseif exok then
    -- help 813: made explosive in a fight, the corpse goes off at once, hurting (and maybe dazing) every attackable
    -- mob here; it does not touch pets or peaceful players
    local cc = corpse_here()
    if cc then cc.n = cc.n - 1 end
    cast_act(acts, "corpse explosion", "corpse", rf.fresh and rf.fighting >= 2
      and string.format("a spare corpse and %d mobs here, all fighting you: it blasts each of them", rf.fighting)
      or "a spare corpse here: it explodes at once, hurting and maybe dazing every mob here", true, f)
  elseif area then
    cast_act(acts, area, nil, string.format("%d mobs here, all fighting you: %s hits each of them", narea, area), true, f)
  elseif not f.done["hands of the dead"] and T.hands_wanted(name, tp) then
    cast_act(acts, "hands of the dead", nil, string.format("%s has run from you before: hands keep it here", name or kw or "it"), true, f)
  -- not after doom, which slows already (live: "The male svirfneblin can't get any slower than that.", 21 mana for
  -- nothing)
  elseif long and rich and tp >= 50 and T.usable("slow", true) and not f.done.slow and not f.done.doom and not (p and p.imm.magic) then
    cast_act(acts, "slow", target, "a round: it attacks less for the rest of the fight", true, f)
  elseif long and rich and tp >= 60 and T.usable("curse", true) and not T.usable("doom", true) and not f.done.curse
     and U.lower(S("necro.opener") or "auto") ~= "none" and not (p and p.imm.magic) then
    cast_act(acts, "curse", target, "a round: less damage from it, more taken", true, f)
  elseif long and rich and hp >= 70 and target and T.confusion_wanted(name, f, p, tp) then
    cast_act(acts, "confusion", target, "a long fight: confuse it to divert melee attacks", true, f)
  elseif hp < (S("px.feed_hp") or 95) and T.feed_ok(name) and long and T.prefer_drain(name, p, f) then
    cast_act(acts, "energy drain", target, "physical attacks failed: try stronger magic and heal", true, f)
  else
    -- feed or a spell, by what each has done (T.choose_hit)
    local hurt = hp < (S("px.feed_hp") or 95)
    local pick, why = T.choose_hit(name or kw, p, tp, immneg, rich, f, hurt)
    if pick == "feed" then
      cast_act(acts, "feed", target, (hurt and string.format("you are at %d%% hp: feed wounds it and heals you", hp) or "feed")
        .. (why and ("; " .. why) or ""), true, f)
    elseif pick then
      cast_act(acts, pick, target, why and (why:find("^combo") and why or ("best damage: " .. why)) or ("best damage" .. (p and " against its profile" or "")), true, f)
    else notes[#notes + 1] = "no damage spell is usable now (mana or immunity): your pets fight on" end
  end
end

-- a mob worth a burial rite: no profile yet, under 3 tries, the last one 30 minutes ago or more
T.bury_tries = T.bury_tries or {}
function T.bury_wanted(mob)
  if not mob or mob == "" or (EK.mobs and EK.mobs.profile(mob)) then return false end
  local key = U.lower(mob)
  local b = T.bury_tries[key]
  if not b then
    local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("burytry:" .. key))
    local n, ts = r and tostring(r.v):match("^(%d+)|([%d%.]+)$")
    b = { n = tonumber(n) or 0, ts = tonumber(ts) or 0 }
    T.bury_tries[key] = b
  end
  return b.n < 3 and now() - b.ts > 1800
end

local function upkeep(acts, notes)
  local c = corpse_here()
  local hp = hppct()
  local eat = S("px.eat_hp") or 95
  local carried = #P().carried > 0
  -- necromancers and vampires heal by eating corpses (help 'eat'): the one you carry first, else a fresh one here
  local can_eat = (c or carried) and eat > 0 and now() - T.no_eat > 3600 and now() > T.full_until
  local what = carried and "the corpse you carry" or "a corpse here"
  -- Erion eats the corpse you carry first: the kit must know whether you carry one
  local function check_inv()
    if P().inv_known() or not on("pets.manage") then return false end
    local ia = P().inv_act("eat the corpse you carry first, if any")
    if ia then acts[#acts + 1] = ia end
    return true
  end
  -- below half health that comes before a new pet
  if can_eat and hp < math.min(50, eat) then
    if check_inv() then return #acts > 0 end
    acts[#acts + 1] = { cmd = "eat corpse", why = string.format("you are at %d%% hp: eat %s", hp, what), lag = true, eat = true }
    return true
  end
  -- a pet in Limbo still counts against your limit: fade it (pets.dead)
  local a = P().limbo_act(notes)
  if a then acts[#acts + 1] = a; return true end
  -- a golem (50) / demon (150) before any raise: a free slot gets it, and at your limit an animated pet makes room
  if on("px.summon") then
    local fr = free_summon()
    if fr then
      acts[#acts + 1] = { cmd = cmd_for(fr.spell), why = "no " .. fr.kind .. " with you", lag = true, raise = fr }
      return true
    end
    for _, x in ipairs(FREE) do
      if pets_full() and T.usable(x.spell) and count_kind(x.kind) == 0
         and not (T.pets.present[x.kind] and now() - T.pets.present[x.kind] < BACKOFF) and not (x.hpcost and hppct() < 60) then
        a = P().room_for(x.kind)
        if a then acts[#acts + 1] = a; return true end
      end
    end
  end
  local r, src, why = raise_plan(c)
  -- room for a pet, no corpse here, and the kit does not know what you carry: a corpse you carry can be raised
  if not r and EK.hunt and EK.hunt.on and on("pets.manage") and not P().inv_known() and not pets_full()
     and T.usable("animate") and T.needs_get.animate then
    a = P().inv_act("room for a pet: do you carry a corpse to raise?")
    if a then acts[#acts + 1] = a; return true end
  end
  if r then
    if src.from == "carried" then
      acts[#acts + 1] = { cmd = cmd_for(r.spell, P().target(src.idx)), lag = true, raise = r, src = src,
                          why = "the " .. (src.mob or "?") .. " corpse you carry, and room for a " .. r.kind }
      return true
    elseif T.needs_get[r.spell] then
      if c.noget then
        notes[#notes + 1] = "the corpse is too heavy to pick up for " .. r.spell
      elseif not P().inv_known() and on("pets.manage") then
        local ia = P().inv_act("a corpse you already carry is raised before another is picked up")
        if ia then acts[#acts + 1] = ia; return true end
      else
        acts[#acts + 1] = { cmd = "get corpse", why = r.spell .. " needs the corpse in your inventory", lag = false, getcorpse = "raise" }
        return true
      end
    else
      acts[#acts + 1] = { cmd = cmd_for(r.spell, "corpse"), why = "a fresh corpse (" .. (c.mob or "?") .. ") and room for a " .. r.kind,
                          lag = true, raise = r, src = src }
      return true
    end
  elseif c and why then
    notes[#notes + 1] = "corpse here, no raise: " .. why
  end
  -- eat regularly (under px.eat_hp), the corpse you carry before picking up another
  if can_eat and hp < eat then
    if check_inv() then return #acts > 0 end
    acts[#acts + 1] = { cmd = "eat corpse", why = string.format("you are at %d%% hp: eat %s", hp, what), lag = true, eat = true }
    return true
  end
  -- burial rite (60, help 1628): the first corpse of a mob with no profile yet is buried when no pet needs it, after
  -- any meal, above px.bury_hp: its resistances, vulnerabilities and immunities go into the mob's profile, and px leaves out
  -- what it shrugs off (live, a praying mantis: "immune to curse", "unaffected by your energy drain"). It pays a
  -- sacrifice's gold and the skill improves with use. Three tries a mob at most, 30 minutes apart.
  if c and c.mob and on("px.bury") and T.usable("burial rite") and hp >= (tonumber(S("px.bury_hp")) or 60)
     and not EK.state.fighting() and T.bury_wanted(c.mob) then
    local key = U.lower(c.mob)
    local b = T.bury_tries[key]
    b.n, b.ts = b.n + 1, now()
    EK.db.upsert("meta", { k = "burytry:" .. key, v = string.format("%d|%.0f", b.n, b.ts) }, { "k" }, "v = excluded.v")
    c.n = c.n - 1
    T.burying = { mob = c.mob, ts = now() }
    acts[#acts + 1] = { cmd = "bury corpse", why = "no profile yet for " .. c.mob .. ": burial rite reads its resistances",
                        lag = true }
    return true
  end
  -- at your pet limit: keep one preserved spare, swap a weak pet for a stronger corpse
  a = P().keep_act(c, notes) or P().upgrade_act(notes)
  if a then acts[#acts + 1] = a; return true end
  -- not close to full health and no corpse to eat: ethereal bind heals you (necromancers and undead only)
  local mp = manapct()
  T.bind_review(hp)
  -- cull sleeping through a repop wait heals you and your pets without casts
  local sleep_heal = EK.hunt and EK.hunt.on and not EK.hunt.paused and EK.hunt.wait_rest
  if not sleep_heal and hp < (S("px.bind_hp") or 85) and mp >= (S("px.bind_mana") or 40) and T.usable("ethereal bind") and T.bind_ok() then
    acts[#acts + 1] = { cmd = cmd_for("ethereal bind"), why = string.format("you are at %d%% hp: ethereal bind heals you", hp),
                        lag = true, spell = "ethereal bind", bind = { before = hp } }
    return true
  end
  a = P().feed_act(c, notes)
  if a then acts[#acts + 1] = a; return true end
  local low = lowest_pet()
  if not sleep_heal and low and low.pct < (S("px.pet_rest") or 80) and mp >= (S("px.bind_mana") or 40) and T.usable("ethereal bind") and T.bind_ok() then
    acts[#acts + 1] = { cmd = cmd_for("ethereal bind", low.id .. ".pet"), why = string.format("pet %d is at %d%%", low.id, low.pct), lag = true,
                        spell = "ethereal bind", bind = { before = low.pct, pet = low.id } }
    return true
  end
  if on("px.summon") then
    local r = free_summon()
    if r then
      acts[#acts + 1] = { cmd = cmd_for(r.spell), why = "no " .. r.kind .. " with you", lag = true, raise = r }
      return true
    end
  end
  a = EK.hunt and EK.hunt.rebuff_act and EK.hunt.rebuff_act()
  if a then acts[#acts + 1] = a; return true end
  if not sleep_heal then
    a = T.pet_aura_act()
    if a then acts[#acts + 1] = a; return true end
  end
  a = P().roster_act()
  if a then acts[#acts + 1] = a; return true end
  return false
end

-- Death aura on the pets (help 816, you: "add death aura spell to spells used on the character and/or pets as
-- appropriate"): resistance to damage, for necromancers and undead pets; on you it is kept up with necro.buffs. Each
-- live pet gets it between fights from px.pet_aura_mana (60) % mana up, renewed after the aura's length (read from
-- 'aff' when you cast it on yourself, 30 minutes until then, less a tenth). A pet Erion refuses it for is not asked
-- again for 6 hours; a lost cast is tried again after a minute. A pet is known by its number and name, so a new pet
-- in the same slot gets its own. px.pet_aura on/off.
T.pet_aura = T.pet_aura or {}        -- "id:name" -> when it got the aura (or a time far ahead: refused)
T.pet_aura_try = T.pet_aura_try or {}
local function pet_key(id) return tostring(id) .. ":" .. U.lower(tostring(P().names and P().names[id] or "?")) end
function T.aura_secs()
  local r = EK.db.one("SELECT v FROM meta WHERE k = 'aura_secs'")
  return r and tonumber(r.v) or 1800
end
function T.pet_aura_act()
  if not on("px.pet_aura") or not T.usable("death aura", true) then return nil end
  if manapct() < (tonumber(S("px.pet_aura_mana")) or 60) then return nil end
  local t = now()
  local renew = T.aura_secs() * 0.9
  for _, p in ipairs(P().live()) do
    local k = pet_key(p.id)
    if t - (T.pet_aura[k] or 0) > renew and t - (T.pet_aura_try[k] or 0) > 60 then
      T.pet_aura_try[k] = t
      T.pet_aura_sent = { key = k, id = p.id, ts = t }
      return { cmd = cmd_for("death aura", p.id .. ".pet"), lag = true, spell = "death aura",
               why = string.format("pet %d (%s): death aura, resistance to damage", p.id, tostring(P().names and P().names[p.id] or "?")) }
    end
  end
  return nil
end
function T.on_pet_aura_answer(lines, cap)
  local sent = T.pet_aura_sent
  local id = tonumber(tostring(cap and cap.command or ""):match("(%d+)%.pet"))
  if not sent or sent.id ~= id then return end
  T.pet_aura_sent = nil
  local text = U.lower(table.concat(lines or {}, " "))
  if text:find("concentration", 1, true) or text:find("enough mana", 1, true) then return end
  if text:find("undead", 1, true) or text:find("can't", 1, true) or text:find("cannot", 1, true)
     or text:find("not here", 1, true) or text:find("no one", 1, true) or text:find("they aren't", 1, true) then
    T.pet_aura[sent.key] = now() + 6 * 3600
    EK.events.record("pet_aura_refused", sent.key, table.concat(lines or {}, " "):sub(1, 140))
    return
  end
  T.pet_aura[sent.key] = now()
  EK.events.record("pet_aura", sent.key, table.concat(lines or {}, " "):sub(1, 140))
end

-- Builds what px would send now. Returns acts (each { cmd, why, lag }) and notes.
-- user: a press of yours (not cull's). next: the best mob here now, chores or not.
function T.plan(arg, user, next_mob)
  arg = U.trim(arg or "")
  if arg == "" then arg = nil end
  local acts, notes = {}, {}
  local X = EK.pxtools
  if EK.state.fighting() then
    combat(acts, notes, arg)
    -- where the race stands, after the round (pxtools.lua)
    if user and X and on("px.race") then
      local rn = X.race_note()
      if rn then notes[#notes + 1] = rn end
    end
  elseif arg then
    opener(acts, notes, T.past_pets(arg))
  elseif not next_mob and on("px.upkeep") and upkeep(acts, notes) then
    if user then acts.chores = true end
  else
    -- the best mob in this room (pxtools.lua X.pick): quest targets first, never one that killed you, put you in
    -- danger or gives no experience; with no look at the room yet, the last target as before (px.repeat)
    local pick, why
    if user and X and on("px.pick") then pick, why = X.pick(EK.state.room()) end
    if pick then
      T.qt_alt = pick.alt
      opener(acts, notes, pick.kw)
      notes[#notes + 1] = string.format("picked %s (%s%s)", tostring(pick.name), pick.a.verdict,
        pick.a.xpm and (", " .. U.short(pick.a.xpm) .. " xp/min") or "")
    elseif why and why ~= "no look at this room yet" then
      notes[#notes + 1] = why
    else
      local last = N().last_target
      if last and on("px.repeat") then opener(acts, notes, T.past_pets(last))
      else notes[#notes + 1] = "nothing to do: 'px <target>' starts a fight" end
    end
  end
  return acts, notes
end

-- ------------------------------------------------------------------ pressing px

local function waiting_lagged()
  local n, t = 0, now()
  for i = #T.inflight, 1, -1 do
    local e = T.inflight[i]
    if t - e.ts > 10 then table.remove(T.inflight, i) elseif e.lag then n = n + 1 end
  end
  return n
end

-- Ethereal bind between fights is watched: when two casts in a row (lost concentrations aside) heal under 3%, the
-- kit stops binding for 3 minutes and eats corpses or rests instead (live: 44 binds in 75 s that did not get you
-- to 85%).
T.bind = T.bind or { nogain = 0 }

function T.bind_ok()
  local b = T.bind
  if b.sent and EK.prompt.count <= (b.pc or 0) and now() - b.sent < 10 then return false end   -- still unanswered
  return not (b.off_until and now() < b.off_until)
end

function T.bind_review(hp)
  local b = T.bind
  if not b.sent or (EK.prompt.count <= (b.pc or 0) and now() - b.sent < 10) then return end
  local lost = T.lost["ethereal bind"]
  local was_lost = lost and (lost.ts or 0) >= b.sent - 0.5
  local gain
  if b.pet then
    for _, p in ipairs(cur().pets or {}) do if p.id == b.pet then gain = p.pct - (b.before or p.pct) end end
  else
    gain = hp - (b.before or hp)
  end
  b.sent = nil
  if was_lost or gain == nil then return end
  b.last_gain = gain
  if gain < 3 then b.nogain = b.nogain + 1 else b.nogain = 0 end
  if b.nogain >= 2 then
    b.nogain = 0
    b.off_until = now() + 180
    EK.echo(string.format("Ethereal bind healed only %d%% twice: eating corpses or resting instead for 3 minutes.", gain), "yellow")
  end
end

local function send_acts(acts, notes, label)
  -- one action for each press: what else the plan had waits for the next press (T.queue: out of a fight, for 12 s;
  -- in a fight each press plans its round afresh)
  T.queue = nil
  if #acts > 1 then
    local rest, names = {}, {}
    for i = 2, #acts do rest[#rest + 1] = acts[i]; names[#names + 1] = acts[i].spell or acts[i].cmd end
    for i = #acts, 2, -1 do table.remove(acts, i) end
    notes[#notes + 1] = "next px: " .. table.concat(names, " > ")
    local kw = acts.ft and acts.ft.kw and U.lower(acts.ft.kw):gsub("^%d+%.", "") or nil
    if not EK.state.fighting() then
      T.queue = { acts = rest, ts = now(), label = label, kw = kw, room = EK.state.room() }
    end
  end
  if acts.ft then T.ft = acts.ft end
  local shown = {}
  for _, a in ipairs(acts) do
    if a.f and a.spell then a.f.done[a.spell] = true end
    if a.order then T.last_order = now() end
    if a.order and a.f then a.f.ordered = a.order end
    if a.spell then N().last_cast = a.spell end
    if a.raise then
      local src = a.src or {}
      T.raising = { kind = a.raise.kind, spell = a.raise.spell, mob = src.mob or (corpse_here() or {}).mob,
                    level = src.level, idx = src.from == "carried" and src.idx or nil, vnum = EK.state.room() }
    end
    if a.getcorpse then
      local c = corpse_here() or {}
      T.getting = { purpose = a.getcorpse, mob = c.mob, level = c.level }
    end
    if a.sentkey then P().sent[a.sentkey] = now() end
    if a.spell == "hands of the dead" then T.hands_room[EK.state.room() or -1] = now() end
    if a.rebuff and EK.hunt then EK.hunt.worn[a.rebuff] = nil end
    if a.bind then T.bind.sent = now(); T.bind.before = a.bind.before; T.bind.pet = a.bind.pet; T.bind.pc = EK.prompt.count end
    T.inflight[#T.inflight + 1] = { cmd = a.cmd, ts = now(), lag = a.lag }
    azmud.send(a.cmd)
    shown[#shown + 1] = (a.spell or a.cmd)
  end
  if acts.ft and acts.ft.kw and not EK.state.fighting() then
    EK.events.record("px_open", acts.ft.kw, label)
    N().last_target = (acts.ft.kw:gsub("^%d+%.", ""))
    T.opened = { kw = acts.ft.kw, ts = now(), label = label }
    N().last_opener = table.concat(shown, "+")
    N().dotted = {}
  end
  if on("px.say") and not acts.quiet and (#shown > 0 or label == "px") then
    local msg = #shown > 0 and (label .. ": " .. table.concat(shown, " > ")) or (label .. ": nothing sent")
    if #notes > 0 then msg = msg .. "  (" .. table.concat(notes, "; ") .. ")" end
    if #shown > 0 then EK.echo(msg, "cyan") else EK.warn(msg) end
  end
  return #shown > 0
end


-- Bash can reject every command immediately. Each rejection gives us a
-- fresh prompt, not a new round. Try again on the next round while pets
-- keep fighting. Manual commands and emergency flee/recall stay available.
function T.stunned()
  return T.stun_until ~= nil and now() < T.stun_until and EK.state.fighting()
end


function T.px(arg, label)
  -- your own words to px (pxtools.lua): px ? [mob], px out, px next
  local next_mob = false
  if not label then
    local a = U.lower(U.trim(arg or ""))
    local X = EK.pxtools
    if X and (a == "?" or a:find("^%?%s") or a == "info" or a:find("^info%s")) then
      X.info((a:gsub("^%?%s*", ""):gsub("^info%s*", "")))
      return false
    elseif X and (a == "out" or a == "escape") then X.out(); return true
    elseif a == "next" then next_mob, arg = true, nil end
  end
  -- assistant mode (assist.lua): what the kit held for you goes first - a flee or recall alone, the rest before
  -- the round's plan (before anything that could hold this press back)
  if not label and EK.assist then
    local rx = EK.assist.take_reflexes()
    if #rx > 0 then
      -- one action for this press: the most urgent of what was held
      local r = rx[1]
      azmud.send(r.cmd)
      EK.echo("px: " .. r.cmd .. "  (held for you: " .. r.why .. ")", "cyan")
      return true
    end
  end
  if label == "pets first" and T.stunned() then return false end
  -- the rest of the last press's plan (an opener: pets in, then your spell) while no fight has started yet
  local q = T.queue
  -- ('px troll' again for the same troll goes on with it too)
  local named = arg ~= nil and U.trim(arg) ~= ""
  local same = named and q and q.kw and U.lower(U.trim(arg)):gsub("^%d+%.", "") == q.kw
  if not label and q and (not named or same) and not next_mob and not EK.state.fighting() and now() - q.ts < 12
     and #q.acts > 0 and q.room == EK.state.room() then
    local a = table.remove(q.acts, 1)
    local rest = q.acts
    local ok = send_acts({ a }, {}, "px")
    if #rest > 0 then T.queue = { acts = rest, ts = now(), label = q.label, kw = q.kw, room = q.room } end
    return ok
  end
  local ahead = S("px.ahead") or 1
  local waiting = waiting_lagged()
  if waiting >= ahead then
    if label then return false end
    EK.warn(string.format("px: %d action%s still waiting for Erion; not stacking more (ek set px.ahead %d allows more).",
      waiting, waiting == 1 and " is" or "s are", ahead + 1))
    return false
  end
  local acts, notes = T.plan(arg, not label, next_mob)
  -- a new fight against a mob that killed you or nearly did: warn, and fight on a second px within 10 s
  local kw
  for _, n in ipairs(notes) do kw = kw or n:match("^opener on '(.-)'") end
  if kw and not label and EK.settings.on("px.save") then
    local key = U.lower(kw)
    if not (T.warned[key] and now() - T.warned[key] < 10) then
      local note = T.danger_note(kw) or T.noxp_note(kw)
      if note then
        T.warned[key] = now()
        EK.warn("px: " .. note .. ". Press px again within 10 s to fight it anyway.")
        return false
      end
    end
  end
  return send_acts(acts, notes, label or "px")
end
T.send_acts = send_acts


-- Live: 9 of 217 ethereal binds went out twice within 0.6 s, eat corpse and animate too: the same upkeep command is
-- not sent again until two prompts have come since, or 3 s.
T.last_upkeep = T.last_upkeep or {}
local function upkeep_repeat(acts)
  local a = acts[1]
  local l = T.last_upkeep
  if a and l.cmd == a.cmd and now() - (l.ts or 0) < 3 and EK.prompt.count - (l.pc or 0) < 2 then return true end
  if a then T.last_upkeep = { cmd = a.cmd, ts = now(), pc = EK.prompt.count } end
  return false
end
T.upkeep_repeat = upkeep_repeat




T.waiting = function() return waiting_lagged() end

function T.explain(arg)
  local acts, notes = T.plan(arg, true)
  local lines = { "px would send now" .. (EK.state.fighting() and " (in combat):" or ":") }
  for i, a in ipairs(acts) do lines[#lines + 1] = string.format("  %d. %-34s %s%s", i, a.cmd, a.lag and "[round] " or "", a.why or "") end
  if #acts == 0 then lines[#lines + 1] = "  nothing" end
  for _, n in ipairs(notes) do lines[#lines + 1] = "  note: " .. n end
  local w = waiting_lagged()
  if w > 0 then lines[#lines + 1] = string.format("  %d earlier action(s) still waiting for Erion", w) end
  U.show(lines, "cyan")
end

-- ------------------------------------------------------------------ what Erion answered

local function spell_of(cmd)
  if not cmd then return nil end
  local low = U.lower(cmd)
  return low:match("^c%a*%s+'([^']+)'") or low:match("^c%a*%s+(%a+)")
end

local function answering()
  return EK.mapper and EK.mapper.answering and EK.mapper.answering() or nil
end


function T.on_answered(cmd)
  for i, e in ipairs(T.inflight) do
    if e.cmd == cmd then table.remove(T.inflight, i); return end
  end
end

function T.on_oom()
  local spell = spell_of(answering()) or N().last_cast
  if not spell then return end
  T.oom[spell] = cur().mana or 0
  EK.warn(string.format("Not enough mana for %s (at %s mana): px skips it until you have more.", spell, tostring(cur().mana or "?")))
end

function T.on_not_here()
  local cmd = answering()
  local f = T.ft
  if f and cmd and f.kw and U.lower(cmd):find(" " .. U.lower(f.kw), 1, true) then
    f.kw_bad = true
    if EK.state.fighting() then EK.echo("px: '" .. f.kw .. "' did not match; it casts at whatever you are fighting now.") end
  end
end

-- the answer to a raise (or summon), seen at its prompt: a new pet id means it worked
function T.on_raise_answer(lines, cap)
  local spell = spell_of(cap.command)
  local kind
  for _, r in ipairs(RAISES) do if r.spell == spell then kind = r.kind end end
  for _, r in ipairs(FREE) do if r.spell == spell then kind = r.kind end end
  if not kind then return end
  local after = idset(cur().pets)
  local new = {}
  for id in pairs(after) do if not T.ids[id] then new[#new + 1] = id end end
  local pend = T.raising or {}
  T.raising = nil
  local c = T.corpses[EK.state.room() or -1]
  if #new > 0 then
    pend.kind = pend.kind or kind
    for _, id in ipairs(new) do T.pets.kinds[id] = kind; P().on_raised(id, pend) end
    if c and not pend.idx and (cap.command or ""):find("corpse") and not T.needs_get[spell] then c.n = c.n - 1 end
    T.carrying = nil
    T.save_pets()
    return
  end
  local text = U.lower(table.concat(lines, " "))
  if text:find("enough mana") or text:find("concentration") then return end
  -- "The mayor does not allow animating the dead in the city limits.": nothing to do with the corpse
  if text:find("mayor") or text:find("city limits") or text:find("does not allow") then
    P().no_raise_here(spell)
    local held = pend.idx and P().carried[pend.idx]
    if held and held.purpose == "raise" then held.purpose = "keep"; P().save_carried() end
    return
  end
  if text:find("not carrying") then
    -- the spell wants the corpse in your inventory: pick it up first from now on
    if not T.needs_get[spell] then
      T.needs_get[spell] = true
      EK.db.upsert("meta", { k = "raiseget:" .. spell, v = "1" }, { "k" }, "v = excluded.v")
    end
    T.carrying = nil
    P().forget_carried(pend.idx and "Erion says you do not carry it" or nil)
    EK.echo(spell .. " needs the corpse in your inventory: the next px picks it up first.")
    return
  end
  if text:find("already") or text:find("only one") then
    T.pets.present[kind] = now()
  elseif text:find("more") or text:find("many") or text:find("maximum") or text:find("control") then
    -- "You have reached your maximum of 3 familiars."
    T.pets.cap = tonumber(text:match("maximum of (%d+)")) or P().count()
    local held = pend.idx and P().carried[pend.idx]
    if held and held.purpose == "raise" then held.purpose = "keep"; P().save_carried() end   -- kept as a spare
    T.pets.cap_um = N().pct["undead mastery"]
    T.pets.cap_ts = now()
    T.save_pets()
    EK.echo("Pet limit: " .. T.pets.cap .. " (undead mastery adds one per 20%; the kit follows it).")
  elseif text:find("here") or text:find("find") or text:find("see ") or text:find("no corpse") then
    if pend.idx then P().forget_carried("Erion cannot find it") elseif c then c.n = 0 end
  elseif text:find("level") or text:find("weak") or text:find("%f[%a]low%f[%A]") or text:find("power") then
    local mob = pend.mob or (c and c.mob) or "?"
    T.raisefail[mob .. "|" .. spell] = true
    EK.db.upsert("meta", { k = "raisefail:" .. mob .. "|" .. spell, v = "1" }, { "k" }, "v = excluded.v")
    local held = pend.idx and P().carried[pend.idx]
    if held then held.bad = true end
  else
    T.backoff[spell] = now()
    EK.warn("px: " .. spell .. " did not give a pet (" .. (lines[1] or "?") .. "); skipped for 10 minutes.")
  end
  if pend.level and text:find("level") then P().learn_gap(pend.level, false) end
end

function T.on_get_answer(lines)
  local text = U.lower(table.concat(lines, " "))
  local c = T.corpses[EK.state.room() or -1]
  local g = T.getting or {}
  T.getting = nil
  if text:find("can't carry") or text:find("cannot carry") or text:find("heavy") or text:find("weight") or text:find("can't take")
     or text:find("too many") or text:find("hands are full") then
    if c then c.noget = true end
    if g.purpose == "keep" then P().no_carry = now() + 600 end
    return
  end
  if text:find("you get") or text:find("you pick") or text:find("you take") then
    T.carrying = { vnum = EK.state.room(), ts = now() }
    P().on_got(g.purpose or "raise", g.mob or (c and c.mob), g.level or (c and c.level))
    if c then c.n = c.n - 1 end
  else
    -- "You do not see that here." or an answer the kit could not pair with the command (other lines arrived first):
    -- no corpse here as far as the kit knows, and what you carry is checked again before the next pickup
    if c then c.n = 0 end
    P().inv_ts = nil
  end
end

function T.on_lost(spell)
  spell = U.lower(spell or "")
  local l = T.lost[spell] or { n = 0, ts = 0 }
  if now() - l.ts > BACKOFF then l.n = 0 end
  l.n, l.ts = l.n + 1, now()
  T.lost[spell] = l
  if l.n == 3 and N().SPELLS[spell] then
    EK.warn(string.format("%s failed 3 times in a row: px leaves it out for 10 minutes (practice it: %s%%).", spell,
      tostring(N().pct[spell] or "?")))
  end
end

-- a pet hitting the mob you fight when nothing was ordered for half a minute: your pets assist by themselves
function T.on_damage(actor, ability, target, amount)
  if T.pets_auto or actor == "you" or target == "you" then return end
  if now() - (T.last_order or 0) < 30 or #(cur().pets or {}) == 0 then return end
  local f = EK.combat and EK.combat.fight
  local name = U.lower((cur().target ~= "" and cur().target) or (f and (f.cur_target or f.first_target)) or "")
  if name == "" or U.lower(target) ~= name or U.lower(actor) == name then return end
  T.pets_auto = true
  EK.db.upsert("meta", { k = "petsauto:" .. (EK.state.char or "?"), v = "1" }, { "k" }, "v = excluded.v")
  EK.echo("Your pets attack without orders (Erion's 'toggle petattack'): px stops ordering them ('ek set px.pets lead' to order anyway).")
end

-- "You consume the corpse of a quacking duck.\nYour body feels replenished. (52hp, 80%)" (seen live), or
-- "... You are already full health."; "You do not have that item." when there was no corpse after all.
function T.on_eat_answer(lines)
  local text = U.lower(table.concat(lines, " "))
  local c = T.corpses[EK.state.room() or -1]
  if text:find("you consume") or text:find("you eat") or text:find("replenished") then
    T.eat_gain = tonumber(text:match("%((%d+)%s*hp")) or T.eat_gain
    if not P().on_eat(text, c) and c then c.n = c.n - 1 end
    T.carrying = nil
    return
  end
  if text:find("too full") or text:find("stuffed") or text:find("no room") then
    T.full_until = now() + 180      -- too full: try again in 3 minutes
    return
  end
  if text:find("do not have") or text:find("don't have") or text:find("do not see") or text:find("don't see")
     or text:find("nothing") then
    if c then c.n = 0 end
    P().forget_carried(#P().carried > 0 and "Erion found no corpse to eat" or nil)
    return
  end
  if text:find("can't") or text:find("cannot") or text:find("what") then T.no_eat = now() end
end

function T.on_prompt(st)
  local name = (st.target and st.target ~= "") and st.target or nil
  local f = T.ft
  if EK.state.fighting() then
    if f and not f.name and name and now() - f.t < 30 then f.name = name
    elseif name and (not f or (f.name and f.name ~= name)) then T.ft = new_ft(T.keyword(name), name) end
  end
  local ids = idset(st.pets)
  for id in pairs(T.pets.kinds) do
    if not ids[id] and T.ids[id] then T.pets.kinds[id] = nil; T.save_pets() end
  end
  T.ids = ids
end

function T.on_kill(mob)
  local v = EK.state.room()
  if not v then return end
  local c = T.corpses[v]
  if c and now() - c.ts <= CORPSE_LIFE and c.n > 0 then c.n = c.n + 1 else c = { n = 1 } ; T.corpses[v] = c end
  c.mob = U.lower(U.trim(mob or "?"))
  c.level = P().mob_level(c.mob)
  c.ts = now()
  T.expect_cache = {}
end

function T.load_flags()
  T.needs_get = { animate = true }
  for _, r in ipairs(EK.db.query("SELECT k FROM meta WHERE k LIKE 'raiseget:%'") or {}) do T.needs_get[r.k:sub(10)] = true end
  T.pets_auto = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("petsauto:" .. (EK.state.char or "?"))) ~= nil
end

function T.init()
  T.inflight, T.oom, T.backoff, T.lost = {}, {}, {}, {}
  T.expect_cache = {}
  T.dstats_cache, T.flee_stats_cache, T.flee_watch = nil, nil, nil
  EK.listen("fight_start", function(f) pcall(T.flee_on_fight, f) end)
  EK.listen("died", function() if T.flee_watch then pcall(T.flee_outcome, "died") end end)
  EK.listen("input", function(cmd) pcall(T.flee_action, cmd) end)
  EK.listen("typed", function() T.typed_ts = now() end)
  T.load_pets()
  T.raisefail = {}
  for _, r in ipairs(EK.db.query("SELECT k FROM meta WHERE k LIKE 'raisefail:%'") or {}) do T.raisefail[r.k:sub(11)] = true end
  T.load_escapes()
  -- a mob running away (ROM-style messages; Erion's own wording is not confirmed) ...
  EK.trigger("mobflees", [[^(.+?) (?:flees (?:north|south|east|west|up|down|northeast|northwest|southeast|southwest)|has fled|panics and flees|runs away)]],
    function(name) if not tostring(name):find("^You") then T.on_escape(name) end end)
  -- ... or a fight that ended with it alive and gone while you stayed
  EK.listen("fight_end", function(f)
    if f.outcome == "ended" and (f.kills or 0) == 0 and f.cur_target
       and (f.dmg_out or 0) + (f.dmg_pets or 0) > 0 and f.first_target then
      T.on_escape(f.cur_target)
    end
  end)
  EK.listen("prompt", T.on_prompt)
  EK.listen("answered", T.on_answered)
  EK.listen("kill", T.on_kill)
  -- the rest of an opener is for the fight it opens: a kill or a death ends it
  EK.listen("kill", function() T.queue = nil end)
  EK.listen("died", function() T.queue = nil end)
  EK.listen("fight_end", function() T.ft = nil; T.tank.pending = nil; T.expect_cache = {}; T.hard_cache = {}; T.stun_until = nil end)
  EK.trigger("combat_stun", [[^(?:You are stunned!|You're still a little woozy\.)$]], function()
    T.stun_until = now() + 3
  end)
  EK.listen("login", function() T.load_pets(); T.load_flags(); T.oom = {}; T.corpses = {} end)
  EK.listen("damage", T.on_damage)
  T.load_flags()
  EK.trigger("lostconc", [[^You lost your concentration while trying to cast '(.+)'\.]], function(sp) T.on_lost(sp) end)
  EK.capture.register("getcorpse", T.on_get_answer, { "^get corpse$" })
  EK.trigger("oom", [[^You (?:don't|do not) have enough mana]], function() T.on_oom() end)
  EK.trigger("fleefail", [[^PANIC! You couldn't escape!]], function() T.on_flee_failed() end)
  EK.trigger("fled", [[^You flee (?:north|south|east|west|up|down|northeast|northwest|southeast|southwest)!]], function() T.on_fled() end)
  EK.trigger("deadmob", [[^(.+) is dead! R\.I\.P\.$]], function(name) T.last_dead = { name = name, ts = now() } end)
  EK.trigger("zeroxp", [[^\+0 experience!]], function() T.on_zero_xp() end)
  T.noxp = {}
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'noxp:%'") or {}) do T.noxp[r.k:sub(6)] = tonumber(r.v) end
  T.worst = {}
  for _, r in ipairs(EK.db.query("SELECT k, v FROM meta WHERE k LIKE 'worst:%'") or {}) do T.worst[r.k:sub(7)] = tonumber(r.v) end
  EK.trigger("safemob", [[^(.+) is safe from all acts of aggression\.$]], function(name) T.on_safe(name) end)
  EK.listen("prompt", function(st) T.lifesaver(st) end)
  EK.trigger("familiar_limit", [[^You have reached your maximum of (\d+) familiars\.$]], function(n)
    if not T.raise_blocked() then T.pet_limit = { cap = tonumber(n), ts = now() } end
  end)
  EK.trigger("target_gone", [[^(?:They aren't here\.|Feed on whom\?|Cast energy drain on whom\?)$]], function() T.target_gone = now() end)
  EK.trigger("nothere", [[^They aren't here\.]], function() T.on_not_here() end)
  EK.capture.register("raise", T.on_raise_answer, { "^c%a*%s+'?animate", "^c%a*%s+'summon %a+'" })
  EK.capture.register("petaura", T.on_pet_aura_answer, { "^c%a*%s+'death aura' %d+%.pet$" })
  EK.capture.register("eat", T.on_eat_answer, { "^eat corpse" })
  EK.trigger("physical_immune", [[^(.+) is unaffected by your (?:pierce|slash|claw|smash)!$]], function(name)
    local f = EK.combat and EK.combat.fight
    if f then f.physical_immune = U.lower(name) end
  end)
  EK.trigger("attack_answer", [[^Your (?:feed|energy drain) .+]], function()
    local f = EK.combat and EK.combat.fight
    if f and f.start and now() - f.start >= 4.5 then f.attack_answer = now() end
  end)
  EK.trigger("feed_refused", [[^.+ is hurt and suspicious .*You can't get close enough\.$]], function()
    if T.ft then T.ft.feed_refused = true end
  end)
  EK.capture.register("feed", T.on_feed_answer, { "^feed$", "^feed %S+$" })
  T.nofeed = {}
  for _, r in ipairs(EK.db.query("SELECT k FROM meta WHERE k LIKE 'nofeed:%'") or {}) do T.nofeed[r.k:sub(8)] = true end
end

return T
