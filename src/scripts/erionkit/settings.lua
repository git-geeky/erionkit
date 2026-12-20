-- Kit settings: defaults overridden by rows in the settings table ('ek set <key> <value>').
local S = {}
local U = EK.util

S.defaults = {
  ["prompt.display"] = "compact",    -- compact | raw
  ["prompt.auto"] = "on",            -- set the kit's prompt by itself, once per character and connection
  ["status"] = "on",                 -- status bar summary
  ["comms.window"] = "Comms",        -- azMUD only. Mudlet uses the main feed and ek comms
  ["map.strip"] = "on",              -- compact navigation strip above the main feed
  ["map.strip_base"] = 0,            -- pixels of top border of your own above that strip (it adds 42)
  ["map.marks"] = "on",              -- route, recent hazards and marked targets on the native map
  ["alert.sound"] = "off",           -- master switch: off = no beep or sound for anything, bot checks included; on: only what needs you sounds
  ["mudlet.mute"] = "on",            -- Mudlet's "Mute sounds from Mudlet" and "Mute sounds from the game" set at each load
  ["alert.tell"] = "beep",           -- off | echo | beep | sound:<file in the session's sounds folder>
  ["alert.say"] = "echo",
  ["alert.gtell"] = "echo",
  ["alert.yell"] = "echo",
  ["alert.whisper"] = "beep",
  ["alert.mention"] = "echo",        -- your name (or a word in alert.names) in any channel
  ["alert.channel"] = "off",
  ["alert.names"] = "",              -- extra comma-separated words that count as mentions
  ["alert.lowhp"] = 35,              -- percent of max hp; 0 turns it off
  ["alert.pethp"] = 30,              -- percent; 0 turns it off
  ["alert.event"] = "echo",          -- sprites, scheduled events, unique mobs (echo: highlighted, no sound)
  ["alert.xp"] = "off",              -- beep | off : "<<< X has killed the Nth monster! 2x EXP >>>" and other xp boosts (always highlighted)
  ["alert.botcheck"] = "loud",       -- loud | beep (never off: bot checks must be answered by you)
  ["log.lines"] = "all",             -- off | combat | all : raw MUD lines kept in the lines table
  ["log.days"] = 3,
  ["autoreload"] = "on",
  ["assist.window"] = 8,             -- seconds after your key in which what the kit sends for it counts as yours
  ["assist.present"] = 300,          -- seconds after your last key or typed line in which a reading run you started reads on
  ["practice.skip"] = "infravision", -- 'ek practice' leaves these out (vampires have infravision for free)
  ["items.lore_cmd"] = "lore",       -- 'lore' or 'identify' (loreall switches if Erion does not know the first)
  ["hunt.safe_hp"] = 35,             -- px leaves out mobs that took you under this hp % lately (px ? shows why)
  ["hunt.unskip_death"] = 6,         -- ... a mob that killed you comes back this many levels later
  ["hunt.unskip_hurt"] = 3,          -- ... one that took you under hunt.safe_hp, this many levels after those fights
  ["hunt.zone_max_danger"] = 10,     -- ek zones: zones with more player deaths per mapped room are left out
  ["hunt.zone_min_rooms"] = 25,      -- ... and zones the map knows fewer rooms of
  ["hunt.zone_skip"] = "",           -- ... zones never to suggest (names, commas)
  ["hunt.zone_below"] = 10,          -- ... a zone up to this many levels under you that paid well stays a choice
  ["log.prompts"] = "on",            -- the kit's prompt lines go into the line log too (sessions can be replayed)
  ["items.equip"] = "on",            -- ek gearcheck / organize: an item that scores better than what you wear is an upgrade
  ["items.equip_margin"] = 0.5,      -- ...by more than this
  ["items.drop"] = "on",             -- ek gearcheck / organize: items worth less than items.drop_below gold with no other use are junk
  ["items.drop_below"] = 150,        -- ...that have no other use
  ["items.pets"] = "on",             -- ...armor among them is suggested for a pet first
  ["log.commands"] = "on",           -- your typed commands (after login only)
  ["msdp"] = "on",                   -- ask Erion for its MSDP event stream (sound-pack variables)
  ["necro.opener"] = "auto",         -- auto | doom | curse | none : debuffs px may use (auto = all)
  ["necro.drain_below"] = 60,        -- px prefers energy drain below this hp %
  ["necro.dots"] = "on",             -- px adds corruption/decay/boil blood once per target on long fights
  ["px.pets"] = "auto",               -- auto (order until pets are seen assisting by themselves) | lead | assist | off
  ["px.min_pct"] = 40,               -- debuffs/DoTs below this proficiency are left out (your 'spells' list)
  ["px.ahead"] = 1,                  -- px actions allowed to wait in Erion's queue before px stops stacking more
  ["px.decay"] = "auto",             -- decay (95): auto (as px.doom: long fights, mobs that hurt you, a fight going badly) | always | long | off
  ["px.doom"] = "auto",              -- auto (long fights, mobs that hurt you before, a fight going badly) | always | long | off
  ["hunt.boss_below"] = 5,           -- a (Boss) mob is px's pick only this many levels under you or more
  ["px.pet_aura"] = "on",             -- death aura (90) on each undead pet between fights
  ["px.pet_aura_mana"] = 60,         -- ... from this mana % up
  ["px.doom_hurt"] = 25,             -- % of your hp: a mob that took this much on average, or a fight that has, gets doom
  ["px.doom_min"] = 8,               -- seconds
  -- Debuffs and DoTs cost mana that a short fight does not pay back: they only pay in long fights.
  ["px.long"] = 25,                  -- seconds: mobs whose won fights average this long get debuffs and DoTs
  ["px.mana_extras"] = 35,           -- mana % below which px only casts the one action (no debuffs/DoTs)
  ["px.panic"] = 25,                 -- hp %: fear (73+), else flee if px.flee is on, else energy drain
  ["px.flee"] = "off",               -- on: px flees at px.panic hp when fear is not available
  ["px.pet_heal"] = 40,              -- pet hp % that gets ethereal bind in combat
  ["px.pet_rest"] = 80,              -- pet hp % that gets ethereal bind out of combat (after a corpse to eat, if any)
  ["px.feed"] = "on",                -- vampire 'feed' in fights once you are under px.feed_hp
  ["px.qt"] = "on",                  -- px names your autoquest's target '@qt' (help 1192) instead of a keyword
  ["words.dict"] = "on",             -- the British word list (ESDB/SCOWL) read into dict_words for the word games
  ["words.dict_size"] = "60",        -- the largest ESDB size the word games use (35 common .. 70 large)
  ["hangman.plan_max"] = "200",      -- hangman: with this many words or fewer left, every guess is played out
  ["hangman.plan_ms"] = "250",       -- hangman: time for playing them out (ms); past it, the share decides
  ["tips.phoenix"] = "on",           -- once a session: you carry no phoenix down (help 299)
  ["px.combo"] = "on",               -- combos (help 1348): feed and energy drain take turns instead of repeating
  ["px.combo_share"] = 60,           -- ... when the other does at least this % of the best one's measured damage
  ["px.flee_recall_hp"] = 50,        -- after a flee: recall is advised under this hp % (until the record says otherwise)
  ["px.flee_min"] = 5,               -- ... flees with an action and without before the record decides over the rule
  ["px.flee_watch"] = 120,           -- ... seconds a flee's outcome is watched (tracked, attacked, died, safe)
  ["px.data_days"] = 7,              -- px's measured damage: the fights of the last this many days (all, under 20 hits)
  ["px.feed_hp"] = 95,
  ["px.tank"] = "pets",              -- pets: the opener only orders your pets in; your first spell on your next press (off = you open)
  ["px.rubeyes"] = "on",             -- "You are blinded!": rub eyes (if your prac list shows it)
  ["px.save"] = "on",                -- lifesaver in every fight: flee under px.save_hp, recall when the flee fails
  ["px.save_hp"] = 20,               -- ... this hp %
  ["px.save_recall"] = "on",         -- after the lifesaver's flee (or any flee under px.save_recall_hp): recall is your next px
  ["px.save_recall_hp"] = 40,
  ["px.hands"] = "auto",             -- auto | always | off : hands of the dead (25) against mobs that ran from you before
  ["px.bind_hp"] = 85,               -- out of combat (px): ethereal bind on you under this hp % (after eating a corpse)
  ["px.bind_fight"] = 45,            -- in combat: ethereal bind on you under this hp % when you have no energy drain
  ["px.bind_mana"] = 40,             -- ethereal bind between fights only with at least this mana %
  ["px.eat_hp"] = 95,                -- out of combat px eats a corpse under this hp % (the carried one first; 0 = never)
  ["px.upkeep"] = "on",              -- px without a target out of combat: eat / raise / heal pets / summon first
  ["px.summon"] = "on",              -- upkeep may summon a golem (50) / demon (150) when you have none
  ["pets.special"] = "on",           -- ... and at your pet limit an animated pet is dismissed to make room for it
  ["px.explode"] = "on",             -- corpse explosion on a spare corpse in a hard fight (help 813; not your pets)
  ["px.bury"] = "on",                -- burial rite (60) on the first spare corpse of a mob with no profile yet
  ["px.bury_hp"] = 60,               -- ... only with at least this hp % (else the corpse is a meal)
  ["px.area"] = "on",                -- area spells (wail of the banshee) when 2+ mobs fight you and none here is idle
  ["px.area_mana"] = 30,             -- ... with at least this mana %
  ["items.junk"] = "donate",         -- ek organize: what is not worth carrying is donated (help 1253), else dropped and
                                     -- sacrificed, else dropped | sacrifice | drop | keep (report only)
  ["organize.below"] = 2000,         -- ek organize: a piece with no use to you or a pet under this gold is let go
  ["organize.pet_spares"] = 1,       -- ek organize: of the pieces no pet takes now, this many a slot stay for new pets
  ["scout.room"] = "on",             -- on entering a room by hand: each mob's verdict and why (danger: only hard ones)
  ["scout.zone"] = "on",             -- on entering a zone: its levels, your deaths and escapes there, mobs that attack
                                     -- on sight or tracked you
  ["stops.walk"] = "on",             -- any walk stops where your quest/GQ/expedition target is, or your recover item lies
  ["shops.instore"] = "on",          -- in a shop: say which of its items beat what you or your pets wear
  ["shops.levelup"] = "on",          -- every level: the shop items that are upgrades now (ek shops)
  ["shops.ahead"] = 10,              -- ek shops later: upgrades up to this many levels above you
  ["shops.levelup_max"] = 8,         -- lines shown at a level-up
  ["scrabble.max"] = 10,             -- ek scrabble: at most this many entries listed
  ["phrases.help"] = "on",           -- Guess the Phrase / Scramble: the fits, each as the whole command to type
  ["phrases.max"] = 5,               -- ... at most this many
  ["facts.chunk"] = 20000,           -- the stored lines read into the metric tables, this many per step
  ["facts.every"] = 2,               -- ... a step every this many seconds (out of fights)
  ["px.flee_cover"] = "on",          -- after a flee that does not recall: disguise, and invisibility when it helps, offered as links
  ["scout.zone_wait"] = 3,           -- seconds in a zone before its briefing (a runto through highways tells nothing)
  ["scout.repeat"] = 300,            -- seconds before a mob's full reasons are shown again
  ["scout.levels"] = 3,              -- fights and escapes since this many levels under yours weigh fully; older ones less
  ["items.drop_heavy"] = 2000,       -- carrying over 85% of your weight or items: useless items under this gold go too
  ["quest.room"] = 13198,            -- the main questmaster (The Giver, Adventures Unlimited, Hillock Hills): marked on the map
  ["quest.max_above"] = 6,           -- a quest target over your level + this is not px's pick
  ["quest.escapes"] = 2,             -- escapes from a quest zone counted against it in ek quest
  ["zone.death_levels"] = 2,         -- a zone you died in is left out of ek zones until the level of the death + this
  ["zone.death_wait"] = 15,          -- ... and not gone back to (quests, zones coming back) within this many minutes of it
  ["zone.good"] = 8.5,               -- a zone choice scoring under this is not good: a left-out zone that proved itself may come back
  ["zone.escape_levels"] = 1,        -- ... one you escaped from (2 in 30 minutes, or 3 in 2 hours) until that level + this
  ["hunt.path_above"] = 2,           -- walks never cross a zone whose lowest level is over yours + this
  ["places.track"] = "on",           -- shops, banks, questmasters... from Erion's room map and mob flags, on the map
  ["places.say"] = "on",             -- ... a short line when a new one is found
  ["hunt.skip_empty"] = 5,           -- ek zones: a room never seen with a mob in this many visits counts as empty (0: off)
  ["hunt.explain"] = "on",           -- scout: each mob in a room you enter, and why
  ["mission.learn"] = "on",          -- missions: in a giver's room, 'mission list' offered as a link
  ["mission.list_hours"] = 12,       -- ... once a room in this many hours
  ["waypoint.auto"] = "on",          -- in a waypoint room you have not saved: 'waypoint save' offered as a link
  ["waypoint.reach"] = 60,           -- map steps a waypoint's worth looks out to
  ["places.appraise_max"] = 40,      -- at most this many appraisals read a shop visit
  ["px.repeat"] = "on",              -- px without a target, nothing to upkeep, no look at the room: attack the last target again
  ["px.pick"] = "on",                -- px without a target, nothing to upkeep: the best mob in the room (px ? shows the choice)
  ["px.race"] = "on",                -- px in a fight: where the race stands (seconds left for it and for you at these rates)
  ["px.summary"] = "on",             -- a line after each fight you fight by hand: time, xp, hp lost, the pets' share
  ["px.warn"] = "on",                -- a warning when a mob that killed you or nearly did arrives, or one tracks you
  ["px.say"] = "on",                 -- one line per press: what px sent and why
  ["necro.subclass"] = "",           -- bonecollector | voodooist | diabolist (detected from the MUD's messages)
  ["vamp.sundome"] = "on",           -- sunlight burns you ("The light sears your skin!"): sun dome is your next px
  ["vamp.night"] = "on",             -- at night ("The stars twinkle into existence.") a dome that ends is not recast
  ["buffup.keep"] = "on",            -- buffup on: a buff of necro.buffs that wears off is said (with 'buffup' as a link)
  ["necro.buffs"] = "unholy symbol,beginners luck,fast study,death guard,death aura,bone armor,banshee aura,true sight,darkvision,disguise",
  ["eq.weights"] = "",               -- JSON object of stat weights overriding the necromancer preset
  ["map.walk"] = "slow",             -- slow | fast : how 'go' walks
  ["map.window"] = "right",          -- Mudlet: right | left | top | bottom | float | off : the map window at start
  ["gauges"] = "on",                 -- Mudlet: hp / mana / target / xp / pet gauges above the status line
  ["pets.manage"] = "on",            -- px between fights: the pet chores (fade dead pets, raise, spares, swaps, feeding), one per press
  ["pets.dead"] = "fade",            -- fade | release | off : a pet in Limbo (release costs 100 gold x its level)
  ["pets.spares"] = 1,               -- preserved corpses kept in your inventory at your pet limit, for quick replacements
  ["pets.upgrade"] = "on",           -- swap your weakest pet for a preserved corpse pets.margin levels higher
  ["pets.margin"] = 3,               -- levels a spare corpse must be above your weakest pet before a swap
  ["pets.feed"] = 80,                -- pets under this % eat a corpse nobody needs (before ethereal bind; 0 = never)
  ["pets.roster"] = 15,              -- minutes between reads of the 'pets' list
  ["hunt.below"] = 12,               -- px and ek zones: the level window, your level minus this ...
  ["hunt.above"] = 3,                -- ... to your level plus this
  ["hunt.buffs"] = "on",             -- buffs wearing off are watched (buffup)
}

S.values = {}

function S.init()
  S.values = {}
  local rows = EK.db.query("SELECT k, v FROM settings")
  for _, r in ipairs(rows or {}) do S.values[r.k] = r.v end
end

local function storage(key) return key end
function S.display(key) return key end

function S.get(key)
  key = storage(key)
  local d = S.defaults[key]
  local v = S.values[key]
  if v == nil then return d end
  if type(d) == "number" then return U.num(v) or d end
  return v
end

function S.on(key)
  local v = U.lower(tostring(S.get(key) or ""))
  return v ~= "" and v ~= "off" and v ~= "0" and v ~= "false" and v ~= "no"
end

function S.set(key, value)
  key = storage(key)
  if S.defaults[key] == nil then return false, "unknown setting '" .. key .. "' (ek set lists them)" end
  if key == "alert.botcheck" and U.lower(value) == "off" then
    return false, "bot-check alerts cannot be turned off; use 'beep' for a quieter alert"
  end
  if type(S.defaults[key]) == "number" and U.num(value) == nil then return false, key .. " needs a number" end
  S.values[key] = tostring(value)
  EK.db.upsert("settings", { k = key, v = tostring(value) }, { "k" }, "v = excluded.v")
  EK.db.flush()
  return true
end

function S.reset(key)
  key = storage(key)
  S.values[key] = nil
  EK.db.exec("DELETE FROM settings WHERE k = " .. EK.db.q(key))
  EK.db.flush()
end

return S
