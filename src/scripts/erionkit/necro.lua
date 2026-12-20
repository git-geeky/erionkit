-- Necromancer aliases that never change as you level; the choice of spell behind them does.
--   ax [target]   area attack           px [target]   the whole fight on one key (tactics.lua)
--   pt [target]   pets attack           ph            heal the weakest undead pet
--   pb [pet id]   buff one pet          bf            your own buffs
--   rz [golem|demon|warrior|mage|vampire]  raise from a corpse (best you can)
--   db [target]   debuff                cx            corpse explosion       eatc   eat a corpse
-- Each press sends at most a couple of commands and only when you press it. There is no automation.
-- Spell data: Erion's class page (levels) and help files (targets, damage types, lag).
local N = {}
local U = EK.util

N.SPELLS = {
  ["chill touch"]          = { lvl = 1,   kind = "single", dtype = "cold",     tier = 30 },
  ["beginners luck"]       = { lvl = 1,   kind = "buff" },       -- Newbies house: +10 damage
  ["fast study"]           = { lvl = 1,   kind = "buff" },       -- Newbies house: +15% experience
  ["death guard"]          = { lvl = 1,   kind = "buff" },       -- back to 15% hp instead of dying
  ["animate"]              = { lvl = 2,   kind = "raise" },
  ["preserve"]             = { lvl = 5,   kind = "util" },
  ["wail of the banshee"]  = { lvl = 8,   kind = "area",   dtype = "sound",    tier = 60 },
  ["curse"]                = { lvl = 11,  kind = "debuff" },
  ["darkvision"]           = { lvl = 15,  kind = "buff" },
  ["feed"]                 = { lvl = 15,  kind = "feed",   skill = true }, -- vampire race skill, in fights: wounds, may daze, heals you
  ["rub eyes"]             = { lvl = 1,   kind = "cure",   skill = true }, -- prac list: "Rub eyes : 50% 1"
  ["infectious cloud"]     = { lvl = 20,  kind = "cloud",  nolag = true },
  ["ethereal bind"]        = { lvl = 22,  kind = "petheal" },
  ["true sight"]           = { lvl = 23,  kind = "buff" },
  ["hands of the dead"]    = { lvl = 25,  kind = "util" },
  ["summon warrior"]       = { lvl = 25,  kind = "raise",  corpse = true, max = 4, pet = "warrior" },
  ["unholy symbol"]        = { lvl = 34,  kind = "buff",   self = true },   -- help 834: +learned% experience
  ["disguise"]             = { lvl = 32,  kind = "buff" },   -- help 833: mobs you fled cannot track you (stays in fights)
  ["banshee aura"]         = { lvl = 37,  kind = "buff" },
  ["corpse explosion"]     = { lvl = 45,  kind = "corpse" },
  ["summon golem"]         = { lvl = 50,  kind = "raise",  max = 1, pet = "golem" },
  ["energy drain"]         = { lvl = 55,  kind = "single", dtype = "negative", tier = 70, heal = true },
  ["burial rite"]          = { lvl = 60,  kind = "util" },  -- 'bury <corpse>' (help 1628): a mob's profile, a sacrifice's gold
  ["slow"]                 = { lvl = 61,  kind = "debuff2" },
  ["confusion"]            = { lvl = 68,  kind = "debuff2" },
  ["corruption"]           = { lvl = 70,  kind = "dot",    dtype = "negative", nolag = true },
  ["fear"]                 = { lvl = 73,  kind = "debuff2" },
  ["summon mage"]          = { lvl = 80,  kind = "raise",  corpse = true, max = 3, pet = "mage" },
  ["doom"]                 = { lvl = 80,  kind = "debuff", nolag = true },
  ["malison"]              = { lvl = 85,  kind = "debuff2", nolag = true },
  ["death aura"]           = { lvl = 90,  kind = "buff",   petbuff = true },
  ["decay"]                = { lvl = 95,  kind = "dot",    dtype = "negative", nolag = true, notundead = true },
  ["trick death"]          = { lvl = 115, kind = "petbuff" },
  ["summon vampire"]       = { lvl = 130, kind = "raise",  corpse = true, max = 2, pet = "vampire" },
  ["shield of the dead"]   = { lvl = 135, kind = "corpsebuff" },
  ["death field"]          = { lvl = 140, kind = "area",   dtype = "negative", tier = 90 },
  ["scythe of the reaper"] = { lvl = 143, kind = "single", dtype = "slash",    tier = 90 },
  ["bone armor"]           = { lvl = 145, kind = "buff" },
  ["summon demon"]         = { lvl = 150, kind = "raise",  max = 1, pet = "demon" },
  ["lich touch"]           = { lvl = 151, kind = "single", dtype = "vuln",     tier = 100 },
  -- subclass spells (subclass levels, not character levels)
  ["bone shiver"]          = { sub = "bonecollector", kind = "single", dtype = "harm",   tier = 65 },
  ["bone shard"]           = { sub = "bonecollector", kind = "area",   dtype = "pierce", tier = 80 },
  ["bone graft"]           = { sub = "bonecollector", kind = "petbuff" },
  ["bone harden"]          = { sub = "bonecollector", kind = "buff" },
  ["focus death"]          = { sub = "voodooist",     kind = "petbuff" },
  ["boil blood"]           = { sub = "diabolist",     kind = "dot", dtype = "fire" },
}

N.known = {}          -- spell -> true/false learned from the MUD (spells list, failures)
N.pct = {}            -- spell -> proficiency % from your 'spells'/'practice' list
N.last_cast = nil
N.last_target = nil
N.last_opener = nil
N.dotted = {}         -- target -> true, for the current fight
N.pet_rotation = 0
N.cloud_rooms = {}    -- vnum -> time infectious cloud was cast

local function level() return EK.state.cur.level or 0 end
local function subclass() return U.lower(EK.settings.get("necro.subclass") or "") end

function N.has(spell)
  local s = N.SPELLS[spell]
  if not s then return false end
  if N.known[spell] == false then return false end
  if N.known[spell] == true then return true end
  if s.skill then return false end            -- race skills (feed): only once your 'prac' list has shown them
  if s.sub then return subclass() == s.sub end
  return level() >= (s.lvl or 999)
end

local function cast(spell, target)
  N.last_cast = spell
  local cmd = "cast '" .. spell .. "'" .. ((target and target ~= "") and (" " .. target) or "")
  azmud.send(cmd)
  return cmd
end

-- How good a damage spell is against this profile (nil = do not use).
local function rate(spell, profile)
  local s = N.SPELLS[spell]
  local r = s.tier or 0
  if not profile then return r end
  local t = s.dtype
  if t == "vuln" then
    -- lich touch picks cold/fire/light vulnerabilities, else negative
    if profile.vuln.cold or profile.vuln.fire or profile.vuln.light then return r + 30 end
    t = "negative"
  end
  if t and profile.imm[t] then return nil end
  if t and profile.res[t] then r = r - 50 end
  if t and profile.vuln[t] then r = r + 30 end
  if t == "negative" and profile.undead then r = r - 20 end
  return r
end

local function best(kind, profile)
  local pick, score = nil, -1e9
  for name, s in pairs(N.SPELLS) do
    if s.kind == kind and N.has(name) then
      local r = rate(name, profile)
      if r and r > score then pick, score = name, r end
    end
  end
  return pick
end

local function target_of(arg)
  if arg and arg ~= "" then return arg end
  return nil
end

local function profile_for(target)
  local name = target or EK.state.cur.target
  if not name or name == "" then return nil end
  return EK.mobs.profile(name)
end

-- ------------------------------------------------------------------ attacks (px lives in tactics.lua)

function N.ax(arg)
  local target = target_of(arg)
  local p = profile_for(target)
  local fighting = EK.state.fighting()
  local vnum = EK.state.room()
  -- one cast a press: out of a fight, the cloud first (once in 10 minutes a room), the next press the area spell
  if not fighting and N.has("infectious cloud") and vnum and (U.now() - (N.cloud_rooms[vnum] or 0)) > 600 then
    N.cloud_rooms[vnum] = U.now()
    return cast("infectious cloud")
  end
  local spell = best("area", p)
  if not spell then EK.warn("No area spell yet (wail of the banshee comes at level 8)."); return end
  if not fighting then N.last_opener = spell; N.dotted = {} end
  cast(spell)
end

-- one debuff a press, taking turns: doom (or curse before doom), then malison
function N.db(arg)
  local target = target_of(arg) or (not EK.state.fighting() and N.last_target) or nil
  local p = profile_for(target)
  if p and p.imm.magic then return EK.warn("db: " .. tostring(target) .. " is immune to magic.") end
  local list = {}
  for _, d in ipairs({ "doom", "malison", "curse" }) do
    if N.has(d) and not (d == "curse" and N.has("doom")) then list[#list + 1] = d end
  end
  if #list == 0 then return EK.warn("No debuff available yet (curse at 11, doom at 80).") end
  N.db_i = (N.db_i or 0) % #list + 1
  cast(list[N.db_i], target)
end

-- ------------------------------------------------------------------ pets

local function pets() return EK.state.cur.pets or {} end

function N.pt(arg)
  local target = target_of(arg) or EK.state.cur.target
  if not target or target == "" then target = N.last_target end
  if not target then EK.warn("pt <target>"); return end
  azmud.send("order all kill " .. target)
end

function N.ph()
  if not N.has("ethereal bind") then EK.warn("Ethereal bind comes at level 22."); return end
  local weakest
  for _, p in ipairs(pets()) do if not weakest or p.pct < weakest.pct then weakest = p end end
  if not weakest then EK.warn("No pets in the room (the prompt's %P is empty)."); return end
  cast("ethereal bind", weakest.id .. ".pet")
end

-- eb [target | pet number]: ethereal bind; on you unless a target is named ("eb 3" binds pet 3). (typed by hand
-- 1,000+ times in the log).
function N.eb(arg)
  if not N.has("ethereal bind") then EK.warn("Ethereal bind comes at level 22."); return end
  arg = U.trim(arg or "")
  local id = arg:match("^(%d+)$")
  cast("ethereal bind", id and (id .. ".pet") or arg)
end

function N.pb(arg)
  local list = pets()
  -- one buff a press: the next of the pet's buffs you have; with no number, the same pet until it has had them all,
  -- then the next pet
  local have = {}
  for _, b in ipairs({ "death aura", "bone graft", "focus death", "trick death" }) do
    if N.has(b) then have[#have + 1] = b end
  end
  if #have == 0 then return EK.warn("No pet buffs yet (death aura at 90).") end
  local id = U.int(arg)
  if not id then
    if #list == 0 then EK.warn("No pets in the room."); return end
    if N.pb_id and (N.pb_i or 0) < #have then
      id = N.pb_id
    else
      N.pet_rotation = N.pet_rotation % #list + 1
      id = list[N.pet_rotation].id
    end
  end
  if N.pb_id ~= id then N.pb_id, N.pb_i = id, 0 end
  N.pb_i = (N.pb_i or 0) % #have + 1
  cast(have[N.pb_i], id .. ".pet")
  EK.echo(string.format("pet %s: %s (%d of %d)", tostring(id), have[N.pb_i], N.pb_i, #have))
end

function N.rz(arg)
  local want = U.lower(arg or "")
  local order = { "summon vampire", "summon mage", "summon warrior", "animate" }
  if want ~= "" then
    order = {}
    for name, s in pairs(N.SPELLS) do if s.kind == "raise" and (s.pet == want or name == want) then order = { name } end end
    if #order == 0 then EK.warn("rz [vampire|mage|warrior|golem|demon]"); return end
  end
  for _, spell in ipairs(order) do
    if N.has(spell) then
      local s = N.SPELLS[spell]
      if spell == "animate" or s.corpse then cast(spell, "corpse") else cast(spell) end
      return
    end
  end
  EK.warn("No raise spell available.")
end

-- bf: the first buff of necro.buffs that you have, one per press ('buffup' knows which are on)
function N.bf()
  if EK.buffup and EK.buffup.run then return EK.buffup.run(true) end
  local list = EK.settings.get("necro.buffs")
  for name in tostring(list):gmatch("[^,]+") do
    name = U.trim(U.lower(name))
    if N.has(name) then
      local s = N.SPELLS[name]
      return cast(name, s.self and EK.state.char or nil)
    end
  end
  EK.warn("None of your buffs are available yet (ek set necro.buffs ... to change the list).")
end

-- ------------------------------------------------------------------ learning what you know

-- skills whose proficiency the kit uses besides the spells (undead mastery sets your pet limit)
-- skills whose % the kit reads from your prac list without casting them in px (cull trains some while it waits)
N.TRACK = { suicidal = true, ["undead mastery"] = true, ["invisibility"] = true, ["sun dome"] = true, ["protection cold"] = true }

function N.on_spells(lines, cap, quiet)
  local found = 0
  local cmd = U.lower(U.trim(cap and cap.command or ""))
  local prac = cmd:match("^prac%a*$")
  if prac then
    -- A channel update can have its own prompt before the actual
    -- practice list. Keep the capture open for the real answer.
    local text = table.concat(lines, "\n")
    if not text:find("Skill/Spell%s+Prac%s+Level") or not text:find("practice sessions? available%.")
        or not text:find(":%s*%d+%%%s+%d+") then return "again" end
    N.listed, N.levels = {}, {}
    if not quiet then N.listed_ts = U.now() end
  end
  for _, l in ipairs(lines) do
    local row = l
    if prac and not l:match("^%s*[%a' ]+:%s*%d+%%%s+%d+%s*$") then row = "" end
    for name, pct, lvl in row:gmatch("([%a][%a' ]-[%a])%s*:?%s+(%d+)%%%s*(%d*)") do
      local key = U.lower(U.trim(name))
      N.listed = N.listed or {}
      -- A cached list can predate improvements from combat. Do not
      -- rewrite spells_known or make an old capture look like a new one.
      N.listed[key] = (quiet and N.pct[key]) or tonumber(pct)
      N.levels = N.levels or {}
      if tonumber(lvl) then N.levels[key] = tonumber(lvl) end
      if (N.SPELLS[key] or N.TRACK[key]) and not (quiet and N.pct[key] ~= nil) then
        N.known[key] = tonumber(pct) > 0
        N.pct[key] = tonumber(pct)
        EK.db.upsert("spells_known", { char = EK.state.char or "?", spell = key, pct = tonumber(pct), ok = N.known[key] and 1 or 0, ts = U.now() },
          { "char", "spell" }, "pct = excluded.pct, ok = excluded.ok, ts = excluded.ts")
        found = found + 1
      end
    end
  end
  if found > 0 and not quiet then EK.echo(string.format("Learned %d spell proficiencies.", found)) end
end

function N.forget_last(reason)
  if not N.last_cast then return end
  N.known[N.last_cast] = false
  EK.db.upsert("spells_known", { char = EK.state.char or "?", spell = N.last_cast, pct = 0, ok = 0, ts = U.now() },
    { "char", "spell" }, "pct = 0, ok = 0, ts = excluded.ts")
  EK.warn(string.format("'%s' is not available to you (%s); the aliases will skip it. 'ek spell %s on' re-enables it.",
    N.last_cast, reason, N.last_cast))
end

-- ------------------------------------------------------------------ vampire: sunlight

-- "The light sears your skin!" (seen live) means sunlight is burning you, and "The sun is no longer blocked by a
-- dome." (seen live) that your dome just ended. Sun dome shields the whole area from it (help 'sun dome': permanent
-- once mastered, until a reboot): the kit says so, and your next px casts it (at most once every 20 seconds).
-- 'ek set vamp.sundome off' stops it; 'sd' casts it by hand. Asleep you cannot cast ("You are dreaming." seen live;
-- resting or sitting may block it too): px wakes you first, then the next px casts.
N.sun = N.sun or { last = 0, burns = 0 }

-- Your position, from the commands you send (Erion's prompt does not show it) and from "You are dreaming.".
N.pos = N.pos or "stand"
local POS = { sleep = "sleep", rest = "rest", sit = "sit", wake = "stand", stand = "stand" }

function N.on_input_pos(cmd)
  local w = U.lower(cmd or ""):match("^%s*(%a+)")
  if w and POS[w] then N.pos = POS[w] end
end

-- wake if needed, then cast (each goes out on a press of yours: assist.lua holds them for px; 'sd' is a press)
local function sun_cast()
  local down = N.pos ~= "stand"
  if down then azmud.send("wake") end
  cast("sun dome")
  return down
end

-- Day and night. "The stars twinkle into existence." (seen live) starts the night; a burn ("The light sears your
-- skin!") proves it is day, and so do common sunrise lines (not seen on Erion yet: the first burn of a day may come
-- before the dome). At night a dome that ends is not recast; a burn always is.
N.sun.night = N.sun.night or false
function N.on_night() N.sun.night = true; N.sun.night_ts = U.now() end
function N.on_day() N.sun.night = false end

-- "You are blinded!" (seen live: names turn to "someone" and the prompt loses its target): 'rub eyes' (on your prac
-- list) at once, up to 3 times 3 s apart while the blindness lasts. Its answers are logged ('rubeyes_answer') until
-- the kit knows them. 'ek set px.rubeyes off' stops it.
N.blind = N.blind or {}
function N.on_blinded()
  if not EK.settings.on("px.rubeyes") or not N.has("rub eyes") then return end
  local b, t = N.blind, U.now()
  if t - (b.start or 0) > 30 then b.start, b.tries = t, 0 end
  -- once a blindness: live, 10 answers "You don't need to rub your eyes." and not one blindness shortened by it in 48
  -- (all lasted 180 s); after 3 of those answers in a day it is not tried for a day
  if t < (N.rub_off_until or 0) then return end
  if b.tries >= 1 or t - (b.last or 0) < 3 then return end
  b.tries, b.last = b.tries + 1, t
  N.last_cast = "rub eyes"
  azmud.send("rub")              -- help rub eyes: "Syntax: rub"
end

function N.on_rub_answer(lines)
  local first = ""
  for _, l in ipairs(lines) do if U.trim(l) ~= "" then first = U.trim(l); break end end
  local key = U.lower(first):gsub("%d+", "#")
  N.rub_seen = N.rub_seen or {}
  if first ~= "" and not N.rub_seen[key] then N.rub_seen[key] = true; EK.events.record("rubeyes_answer", "rub eyes", first) end
  local text = U.lower(table.concat(lines, " "))
  if text:find("^%s*huh%?") or text:find("you don't know how") then N.forget_last("Erion: " .. first) end
  if text:find("can see") or text:find("not blind") then N.blind.tries = 99 end
end

-- why: "burn" (the sun is burning you) or "down" (your dome just ended: recast before the sun gets you)
function N.sun_reflex(why)
  if why == "burn" then N.sun.burns = N.sun.burns + 1; N.on_day() end
  if not EK.settings.on("vamp.sundome") then return end
  if why == "down" and N.sun.night and EK.settings.on("vamp.night") then
    EK.events.record("sundome_night", EK.state.area() or "", nil)
    return
  end
  if N.known["sun dome"] == false then
    if why == "burn" and not N.sun.warned then
      N.sun.warned = true
      EK.warn("Sunlight is burning you and 'sun dome' is not available ('ek spell sun dome on' if it is): get indoors.")
    end
    return
  end
  local now = U.now()
  if now - N.sun.last < 20 then return end
  N.sun.last = now
  N.sun.retried = false
  local what = why == "down" and "Your sun dome ended" or "Sunlight burns you"
  EK.echo(what .. (N.pos ~= "stand" and ": px wakes you, the next px casts sun dome." or ": px casts sun dome."), "bold yellow")
  EK.events.record("sundome", EK.state.area() or "", nil)
  sun_cast()
end

function N.on_sunburn() N.sun_reflex("burn") end

-- "You lost your concentration while trying to cast 'sun dome'.": px casts it again. More than 5 failures within a
-- minute stop that with a warning.
function N.on_sun_lost()
  if not EK.settings.on("vamp.sundome") then return end
  local s, t = N.sun, U.now()
  if t - (s.fail_ts or 0) > 60 then s.fails = 0 end
  s.fails, s.fail_ts = (s.fails or 0) + 1, t
  if s.fails > 5 then
    if s.fails == 6 then EK.warn("Sun dome: 5 lost casts in a minute; the kit stops recasting it ('sd' casts it). Get indoors.") end
    return
  end
  s.last = t
  s.retried = false
  EK.echo("Lost concentration on sun dome: px casts it again.", "bold yellow")
  sun_cast()
end

-- A move answered "You are dreaming." (live: five moves typed while asleep): the kit says to wake.
N.MOVES = {}
for _, d in ipairs({ "n", "s", "e", "w", "u", "d", "ne", "nw", "se", "sw", "north", "south", "east", "west", "up", "down",
    "northeast", "northwest", "southeast", "southwest" }) do N.MOVES[d] = true end

-- "You are dreaming.": you were asleep. If that refused the sun dome (you fell asleep before the kit knew, e.g.
-- before it was loaded), px wakes you and the next px casts, once.
function N.on_dreaming()
  local was = N.pos
  N.pos = "sleep"
  local cmd = EK.mapper and EK.mapper.answering and EK.mapper.answering()
  if cmd and N.MOVES[U.lower(U.trim(cmd))] then
    if U.now() - (N.wake_said or 0) > 10 then N.wake_said = U.now(); EK.warn("You are asleep: 'wake' first.") end
    return
  end
  if cmd and cmd ~= "cast 'sun dome'" then return end
  if was ~= "stand" or N.sun.retried or U.now() - N.sun.last > 10 then return end
  if not EK.settings.on("vamp.sundome") then return end
  N.sun.retried = true
  EK.echo("You are asleep: px wakes you, the next px casts sun dome.", "bold yellow")
  sun_cast()
end

-- 'prac' lists read before the kit understood their "Name : 50%" layout (undead mastery sets your pet limit)
-- 'ek skillhelp': 'help <name>' for the next skill on your prac list the kit does not use yet (weapon skills left
-- out), one for each press. Erion's answers are stored (captures, kind 'help').
local WEAPONS = { club = true, dagger = true, staves = true, wands = true, sword = true, mace = true, axe = true,
                  spear = true, whip = true, flail = true, polearm = true, exotic = true, scrolls = true, recall = true,
                  teach = true }
function N.skill_help()
  N.reparse_prac(true)
  local list = {}
  for name in pairs(N.listed or {}) do
    if not N.SPELLS[name] and not N.TRACK[name] and not WEAPONS[name] then list[#list + 1] = name end
  end
  table.sort(list)
  if #list == 0 then EK.echo("skillhelp: nothing new on your prac list (type 'prac' first if the kit has not seen it)."); return end
  N.shi = (N.shi or 0) % #list + 1
  EK.echo(string.format("skillhelp: %s (%d of %d; 'ek skillhelp' again for the next)", list[N.shi], N.shi, #list))
  azmud.send("help " .. list[N.shi])
end

-- 'ek practice': practise every skill on your prac list under 50% up to 50% (live: practice stops at 50%, the rest
-- comes from use; 8 'prac undead mastery' took it 49 -> 50 for 1 session). One 'prac <skill>' at a time; a skill
-- stops on an answer that is not a successful practice, or at 50%. Answers are logged ('prac_answer') until the
-- kit knows Erion's wording. 'prac' at the end refreshes the percentages.
N.pq = N.pq or nil
function N.practice()
  N.reparse_prac(true)
  local list = {}
  local skip = {}
  for s in tostring(EK.settings.get("practice.skip") or ""):gmatch("[^,]+") do skip[U.lower(U.trim(s))] = true end
  for name, pct in pairs(N.listed or {}) do
    -- live: 9 'prac' took a skill from 1% to 50% (about 6% each)
    if pct < 50 and not skip[name] then list[#list + 1] = { name = name, pct = pct, sent = 0, need = math.ceil((50 - pct) / 5) + 1 } end
  end
  table.sort(list, function(a, b) return a.pct > b.pct end)
  if #list == 0 then EK.echo("practice: nothing under 50% on your prac list (type 'prac' first if the kit has not seen it)."); return end
  local names = {}
  for _, e in ipairs(list) do names[#names + 1] = e.name .. " " .. e.pct .. "%" end
  -- one 'prac' for each press of 'ek practice'
  EK.echo("practice: " .. table.concat(names, ", ") .. " (to 50%; 'ek practice' again for the next).", "cyan")
  azmud.send("prac " .. list[1].name)
end

function N.prac_next()
  local q = N.pq
  if not q then return end
  local e = q.list[q.i]
  if not e then
    N.pq = nil
    EK.echo("practice: done; your prac list follows.", "cyan")
    azmud.send("prac")
    return
  end
  if e.sent >= (e.need or 12) then q.i = q.i + 1; return N.prac_next() end
  e.sent = e.sent + 1
  q.ts = U.now()
  azmud.send("prac " .. e.name)
end

function N.on_prac_answer(lines, cap)
  local q = N.pq
  if not q then return end
  local e = q.list[q.i]
  if not e then return end
  local first = ""
  for _, l in ipairs(lines) do if U.trim(l) ~= "" then first = U.trim(l); break end end
  local key = U.lower(first):gsub("%d+", "#")
  N.prac_seen = N.prac_seen or {}
  if first ~= "" and not N.prac_seen[key] then N.prac_seen[key] = true; EK.events.record("prac_answer", e.name, first) end
  local text = U.lower(table.concat(lines, " "))
  local pct = tonumber(text:match("(%d+)%%"))
  if pct then
    e.pct = pct
    if (N.SPELLS[e.name] or N.TRACK[e.name]) and pct > (N.pct[e.name] or 0) then
      N.on_improve(0, e.name, pct)
    end
  end
  -- Erion's wording is not known yet: keep going (up to the sessions 50% needs) unless the answer refuses
  local stop = text:find("already") or text:find("as much as") or text:find("can't") or text:find("cannot")
            or text:find("no practice") or text:find("^%s*huh") or text:find("don't") or text:find("do not")
            or text:find("not enough") or text:find("no one") or text:find("nobody") or (pct and pct >= 50)
  if text:find("not near a guildmaster") then
    N.pq = nil
    EK.warn("practice: Erion says you are not near a guildmaster (live: the Elder's Dwelling, room 1695, worked). Stopped.")
    EK.events.record("prac_no_master", EK.state.room() or "", first)
    return
  end
  if stop then q.i = q.i + 1 end
  azmud.after(0.6, N.prac_next)
end

-- 'train' lists costs and ends "You have 0 training sessions left." (live); 'train con all' answers are logged
-- Live 'train' (level 42): "Constitution :        3 196    171      175" = cost, total, trained, max; then "You have
-- 19 training sessions left." and "You have 4301 practice sessions left."
N.train_table = N.train_table or {}
function N.on_train(lines, cap)
  local text = table.concat(lines, "\n")
  -- A second match capture becomes tonumber's base argument. Match only
  -- the count, including zero, for both stat and HP/mana confirmations.
  local n = tonumber(text:match("You have (%d+) training sessions? left")
      or text:match("You have (%d+) training sessions? remaining")
      or text:match("and (%d+) trains? left")
      or text:match("and (%d+) trains? remaining"))
  local pr = tonumber(text:match("You have (%d+) practice sessions? left"))
  local listing = cap and U.lower(U.trim(cap.command or "")) == "train"
  local rows = {}
  for _, l in ipairs(lines) do
    local name, cost, total, trained, max = l:match("^%s*(%a+)%s*:%s*(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s*$")
    if name then
      rows[U.lower(name)] = { cost = tonumber(cost), total = tonumber(total), trained = tonumber(trained),
                                       max = tonumber(max) }
    end
  end
  local first = ""
  for _, l in ipairs(lines) do if U.trim(l) ~= "" then first = U.trim(l); break end end
  if listing then
    -- Discard interrupted responses as a unit. Never combine yesterday's
    -- costs with a new balance, or count a stray prompt as a fresh list.
    if not n or not pr or not rows.constitution or not rows.hp or not rows.mana then return "again" end
    N.train_table = rows
  elseif first:find("^%[") then
    return "again"
  end
  if n then N.trains = n end
  if pr then N.practices = pr end
  if cap and cap.command and cap.command:lower():find("^train%s+%a") then
    N.train_answer = first
    EK.events.record("train_answer", cap.command, first)
  end
end



-- ------------------------------------------------------------------ players who teach (help learnskills)
-- 'learn here' (live, Temple of Beginnings): "<Name> can teach you the following:", "Skill Name  Cost  Max",
-- "Banshee aura            12    51% to 80%", ... "None." Each 'learn <player> <skill>' raises it ~6% for a few
-- practice sessions up to the teacher's limit. The kit lists what is offered, each as a link to click
-- (practice.skip left out); the teacher with the highest limit first.
function N.on_learn_here(lines, cap)
  local teacher, offers = nil, {}
  for _, l in ipairs(lines) do
    local t = l:match("^(%S+) can teach you the following:")
    if t then teacher = t
    elseif teacher then
      local name, cost, have, max = l:match("^(.-)%s%s+(%d+)%s+(%d+)%% to (%d+)%%")
      if name and tonumber(have) < tonumber(max) then
        offers[#offers + 1] = { teacher = teacher, skill = U.lower(U.trim(name)), cost = tonumber(cost),
                                have = tonumber(have), max = tonumber(max) }
      end
    end
  end
  local skip = {}
  for x in tostring(EK.settings.get("practice.skip") or ""):gmatch("[^,]+") do skip[U.lower(U.trim(x))] = true end
  table.sort(offers, function(a, b) if a.skill ~= b.skill then return a.skill < b.skill end return a.max > b.max end)
  local seen = {}
  for _, o in ipairs(offers) do
    if not seen[o.skill] and not skip[o.skill] then
      seen[o.skill] = true
      local text = string.format("learn: %s %d%% -> %d%% from %s", o.skill, o.have, o.max, o.teacher)
      local cmd = "learn " .. U.lower(o.teacher) .. " " .. o.skill
      if EK.phrases and EK.phrases.link then EK.phrases.link(text, cmd) else EK.echo(text .. " ('" .. cmd .. "')", "cyan") end
    end
  end
end

-- "You gain 400 experience as unholy symbol improves! (51%)" (live): the new % at once, and an event
function N.on_improve(xp, spell, pct)
  local key = U.lower(U.trim(spell or ""))
  pct = tonumber(pct)
  if key == "" or not pct then return end
  N.pct[key] = pct
  if (N.SPELLS[key] or N.TRACK[key]) and pct > 0 then
    N.known[key] = true
    EK.db.upsert("spells_known", { char = EK.state.char or "?", spell = key, pct = pct, ok = 1, ts = U.now() },
      { "char", "spell" }, "pct = excluded.pct, ok = 1, ts = excluded.ts")
  end
  -- only a skill already on the list (the level-up routine compares lists to find new skills)
  if N.listed and N.listed[key] ~= nil then N.listed[key] = pct end
  if EK.combat then EK.combat.skill_award(xp) end
  EK.events.record("skill_up", key, tostring(pct) .. "% (+" .. tostring(xp) .. " xp)")
end

-- The level-up routine's 'help <skill>': when Erion answers with a list of help files instead (live at 40, 'help
-- poison': cure poison, poison spell, poison arrow, poison cloud ...), read the one that is the skill: its words, and
-- "spell" in its keywords first.
N.research = N.research or {}
function N.on_help(lines, cap)
  local topic = U.lower(U.trim((cap and cap.command or ""):match("^help%s+(.+)$") or ""))
  if topic == "" or not N.research[topic] then return end
  N.research[topic] = nil
  local text = table.concat(lines, "\n")
  if not text:find("To view a helpfile", 1, true) then
    EK.events.record("research_read", topic, (text:match("Keywords:%s*([^\n]+)") or ""):sub(1, 120))
    return
  end
  local best, bs
  local words = {}
  for w in topic:gmatch("%a+") do words[#words + 1] = w end
  for _, l in ipairs(lines) do
    local id, kw = l:match("^%[%s*(%d+)%]%s+(.+)$")
    if id then
      local k = " " .. U.lower(kw) .. " "
      local sc = 0
      local all = true
      for _, w in ipairs(words) do if not k:find(" " .. w .. " ", 1, true) then all = false end end
      if all then sc = sc + 2 end
      if k:find(" spell ", 1, true) or k:find(" spells ", 1, true) then sc = sc + 1 end
      if U.trim(U.lower(kw)) == topic then sc = sc + 3 end
      if sc >= 2 and (not bs or sc > bs) then best, bs = id, sc end
    end
  end
  if best then
    EK.events.record("research_pick", topic, "help " .. best)
    azmud.after(1, function() azmud.send("help " .. best) end)
  end
end

function N.reparse_prac(force)
  if not EK.state.char then return end
  if not force and N.pct["undead mastery"] ~= nil and N.pct.feed ~= nil
      and (level() < 65 or N.pct.suicidal ~= nil) then return end
  local row = EK.db.one("SELECT raw FROM captures WHERE kind = 'spells' AND command LIKE 'prac%' AND char = " ..
    EK.db.q(EK.state.char) .. " AND raw LIKE '%Skill/Spell%Prac%Level%' AND raw LIKE '%practice session% available.%' ORDER BY ts DESC LIMIT 1")
  if row and row.raw then pcall(N.on_spells, U.split(row.raw, "\n", true), {command="prac"}, true) end
end

function N.init()
  N.known, N.pct, N.dotted, N.cloud_rooms = {}, {}, {}, {}
  local rows = EK.db.query("SELECT spell, ok, pct FROM spells_known WHERE char = " .. EK.db.q(EK.state.char or "?"))
  for _, r in ipairs(rows or {}) do N.known[r.spell] = tonumber(r.ok) == 1; N.pct[r.spell] = tonumber(r.pct) end
  EK.listen("fight_end", function() N.dotted = {} end)
  EK.listen("login", function()
    N.known, N.pct = {}, {}
    N.listed, N.levels, N.listed_ts = nil, nil, nil
    local rs = EK.db.query("SELECT spell, ok, pct FROM spells_known WHERE char = " .. EK.db.q(EK.state.char or "?"))
    for _, r in ipairs(rs or {}) do N.known[r.spell] = tonumber(r.ok) == 1; N.pct[r.spell] = tonumber(r.pct) end
    N.reparse_prac()
  end)
  EK.capture.register("toggles", function(lines)
    for _, line in ipairs(lines) do
      if U.lower(line):find("%f[%a]tank%f[%A]") then
        EK.events.record("tank_status", "familiar interception", U.trim(line):sub(1, 160))
        break
      end
    end
  end, { "^toggle list$" })
  EK.capture.register("spells", N.on_spells, { "^spells?%s*", "^skills?%s*", "^prac%a*%s*$", "^showclass necro" })
  N.reparse_prac()
  EK.trigger("nospell", [[^You don't know any spells? of that name]], function() N.forget_last("you don't know it") end)
  -- live (cull's buff list): "You don't know any spell named 'beginners luck'." every few minutes
  EK.trigger("nospell_named", [[^You don't know any spell named '(.+)'\.]], function(sp)
    N.last_cast = U.lower(sp)
    N.forget_last("Erion: you don't know it")
  end)
  EK.trigger("subclass", [[^(?:You are now targeting the|You switch into the|Congratulations! You have added the) (\w+) subclass]],
    function(sc)
      local key = U.lower(sc)
      if key == "bonecollector" or key == "voodooist" or key == "diabolist" then EK.settings.set("necro.subclass", key) end
    end)
  EK.alias("px", function(a) EK.tactics.px(a) end)
  EK.alias("ax", N.ax)
  EK.alias("db", N.db)
  EK.alias("pt", N.pt)
  EK.alias("ph", function() N.ph() end)
  EK.alias("eb", function(a) N.eb(a) end)
  EK.alias("pb", N.pb)
  EK.alias("rz", N.rz)
  EK.alias("bf", function() N.bf() end)
  EK.alias("cx", function() if N.has("corpse explosion") then cast("corpse explosion", "corpse") else EK.warn("Corpse explosion comes at 45.") end end)
  EK.alias("eatc", function() azmud.send("eat corpse") end)
  EK.alias("sd", function() N.sun.last = U.now(); N.sun.retried = false; sun_cast() end)
  EK.trigger("sunburn", [[^The light sears your skin!]], function() N.on_sunburn() end)
  EK.trigger("domedown", [[^The sun is no longer blocked by a dome\.]], function() N.sun_reflex("down") end)
  EK.trigger("blinded", [[^You are blinded!]], function() N.on_blinded() end)
  EK.trigger("rub_useless", [[^You don't need to rub your eyes\.]], function()
    N.blind.tries = 99
    EK.events.record("rub_useless", "rub eyes", nil)
    local r = EK.db.one("SELECT count(*) AS n FROM events WHERE kind = 'rub_useless' AND ts > " .. string.format("%.0f", U.now() - 86400))
    if r and tonumber(r.n) >= 3 then N.rub_off_until = U.now() + 86400 end
  end)
  EK.capture.register("rubeyes", N.on_rub_answer, { "^rub eyes$", "^rub$" })
  EK.capture.register("help", N.on_help, { "^help %S" })
  EK.capture.register("pracone", N.on_prac_answer, { "^prac %a" })
  EK.trigger("skill_unlock", [[^New (skill|spell): '(.+)' set to (\d+)%!$]], function(kind, name, pct)
    -- Keep the previous practice list intact for the level-up comparison.
    EK.events.record("skill_unlocked", U.lower(name), kind .. " at " .. pct .. "%")
  end)
  EK.trigger("skillup", [[^You gain ([\d,]+) experience as (.+) improves! \((\d+)%\)]], function(xp, spell, pct) N.on_improve(xp, spell, pct) end)
  EK.capture.register("train", N.on_train, { "^train%s*$", "^train%s+%a" })
  EK.capture.register("learnhere", N.on_learn_here, { "^learn here$" })
  -- learning from a player who teaches (help learnskills): "Your new skill in unholy symbol is 61%." and, at the
  -- teacher's limit, "You are now learned at unholy symbol with 80%."
  EK.trigger("learned", [[^(?:Your new skill in|You are now learned at) (.+?) (?:is|with) (\d+)%\.]], function(spell, pct) N.on_improve(0, spell, pct) end)
  EK.trigger("nightfall", [[^The stars twinkle into existence\.]], function() N.on_night() end)
  EK.trigger("daybreak", [[^(The sun rises|The day has begun|The sky (?:lightens|brightens)|Dawn breaks)]], function() N.on_day() end)
  EK.trigger("dreaming", [[^You are dreaming\.]], function() N.on_dreaming() end)
  EK.trigger("sunlost", [[^You lost your concentration while trying to cast 'sun dome'\.]], function() N.on_sun_lost() end)
  EK.listen("input", N.on_input_pos)
  EK.listen("fight_start", function() N.pos = "stand" end)
  EK.listen("login", function() N.pos = "stand" end)
  EK.capture.register("sundome", function() end, { "^cast 'sun dome'", "^c 'sun dome'" })
end

return N
