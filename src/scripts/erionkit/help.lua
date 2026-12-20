-- help: one entry for every command the profile makes.
--
--   ek help                 every command by topic, one line each
--   ek help <command>       its usage, what it does, its settings (with their values now) and examples
--   ek help <topic>         every command of a topic in full: combat, quests, map, travel, items, shops, character,
--                           events, reports, settings, safety
--   ek help all             everything
--   ek help <word>          the commands whose help mentions it
-- Each command's own entry is kept here; a command added later gets an entry here too (the test checks every alias).
local Hp = EK.keep("help")
local U = EK.util

Hp.list = {}
Hp.by = {}

local function add(e)
  Hp.list[#Hp.list + 1] = e
  Hp.by[U.lower(e.name)] = e
  for _, a in ipairs(e.aliases or {}) do Hp.by[U.lower(a)] = e end
end

Hp.TOPICS = {
  { "combat", "fighting: px and the spell keys" },
  { "quests", "quests, expeditions, challenges, prayers, word games" },
  { "map", "the map, walking, hidden ways, finding things" },
  { "travel", "places, waypoints" },
  { "items", "equipment, bags, pets' gear, loot" },
  { "shops", "what shops sell, upgrades, parcels" },
  { "character", "practice, skills, pets, zones, buffs" },
  { "events", "Erion's games and events" },
  { "reports", "statistics and the database" },
  { "settings", "settings, the rules the kit keeps, reload" },
  { "safety", "what the kit does to keep you alive, and what it never does" },
}

-- ------------------------------------------------------------------ combat
add{ name = "px", topic = "combat", usage = "px [target]  |  px next  |  px ? [mob]  |  px out",
  brief = "one action a press: the best one for the round",
  text = {
    "Each press sends one action. In a fight: the best for this round - heal you or a pet, slow or debuff, the best",
    "attack - and where the race stands (it dies in ~N s, you in ~N s; LOSING: px out). The attack is chosen by what",
    "each has done: its measured damage a cast (fights of the last px.data_days days) times the share of casts that",
    "land; ratings and resistances only adjust an average or stand in for an attack never landed. Combos (help",
    "1348): feed and a spell take turns when the other does at least px.combo_share % of the best. Your quest",
    "target is named '@qt' (px.qt). Opening a fight: your pets go in first (px.tank pets), your spell on the next press.",
    "Out of a fight with no target: the next chore between fights (eat a corpse, ethereal bind, raise, a buff, your",
    "pets), then the best mob here (quest targets first; never one that killed you, nearly did, or gives no",
    "experience - those warn first: press again within 10 s to fight anyway).",
    "What the kit would do to save you (flee, recall, wake, rub eyes, sun dome, petcall) is announced and is what",
    "your next px sends. px next: the best mob here now. px ? [mob]: what each mob here cost you before, and px's",
    "choice. px out: flee (out of a fight: recall); the press after it, the next step. 'ek px [t]' shows what px",
    "would send and why, sending nothing." },
  settings = { "px.tank", "px.pick", "px.race", "px.summary", "px.warn", "px.save", "px.save_hp", "px.save_recall",
               "px.feed", "px.feed_hp", "px.rubeyes", "px.min_pct", "px.combo", "px.combo_share", "px.data_days",
               "px.qt", "px.flee_recall_hp", "px.flee_min", "px.flee_watch" },
  examples = { "px", "px orc", "px next", "px ? ", "px out" } }
add{ name = "ax", topic = "combat", usage = "ax [target]", brief = "area attack",
  text = { "Your best area spell for the mobs here (wail of the banshee and up). Out of a fight, infectious cloud",
           "first (once in 10 minutes a room), the area spell on the next press." } }
add{ name = "db", topic = "combat", usage = "db [target]", brief = "debuff",
  text = { "One debuff a press, taking turns: doom (curse before you have doom), then malison." } }
add{ name = "pt", topic = "combat", usage = "pt [target]", brief = "pets attack",
  text = { "'order all kill <target>': your fight's target, else the last one, else the one you name." } }
add{ name = "ph", topic = "combat", usage = "ph", brief = "heal your weakest pet",
  text = { "Ethereal bind on the pet with the lowest hp (from the prompt's pet field)." } }
add{ name = "eb", topic = "combat", usage = "eb  |  eb <target>  |  eb <pet number>", brief = "ethereal bind",
  text = { "cast 'ethereal bind' - on you with nothing after it, on a target you name, or on a pet by its number",
           "('eb 3' binds pet 3: 3.pet)." },
  examples = { "eb", "eb 3" } }
add{ name = "pb", topic = "combat", usage = "pb [pet id]", brief = "buff a pet",
  text = { "The next of the pet buffs you have (death aura, bone graft, focus death, trick death) on one pet, one per",
           "press; with no number, the next pet in turn." } }
add{ name = "rz", topic = "combat", usage = "rz [vampire|mage|warrior|golem|demon]", brief = "raise a pet",
  text = { "The strongest pet you can raise from what is here (corpses for the summons that need one); with a kind,",
           "that one." } }
add{ name = "bf", topic = "combat", usage = "bf", brief = "your next buff",
  text = { "The same as 'buffup': the first buff of necro.buffs that is off, one per press." } }
add{ name = "cx", topic = "combat", usage = "cx", brief = "corpse explosion", text = { "cast 'corpse explosion' corpse (level 45 and up)." } }
add{ name = "eatc", topic = "combat", usage = "eatc", brief = "eat a corpse", text = { "'eat corpse': hp back between fights." } }
add{ name = "sd", topic = "combat", usage = "sd", brief = "sun dome",
  text = { "cast 'sun dome'. When sunlight burns you (or your dome ends by day) the kit says so, and your next px",
           "casts it (asleep: px wakes you first, the next px casts)." }, settings = { "vamp.sundome", "vamp.night" } }
add{ name = "buffup", aliases = { "ek buffup" }, topic = "character", usage = "buffup  |  buffup on  |  buffup off  |  buffup ?",
  brief = "cast your next buff that is off",
  text = {
    "buffup: reads 'aff', then casts the first buff you know (necro.buffs, at px.min_pct or better) that is not on",
    "you, and names those still off - press it again for the next. buffup on (default): a buff that wears off (its",
    "wear-off line, or the time 'aff' gave it) is said, with 'buffup' as a link, at most every 5 minutes, out of a",
    "fight and standing; nothing is cast for you. buffup off: not said. buffup ?: which buffs, which are on and for",
    "how long." },
  settings = { "buffup.keep", "necro.buffs" }, examples = { "buffup", "buffup ?" } }
add{ name = "ek flees", aliases = { "ek flee", "flee" }, topic = "combat", usage = "ek flees", brief = "after-flee choices and what followed them",
  text = { "Every flee: hp, mobs where you fled to, what was done after it (recall, disguise, invisibility) and what",
           "followed within 2 minutes (tracked, attacked, died, safe). Per action, how often things went wrong with it",
           "and without; with 5 flees each way the record decides over the rule for px's advice after a flee." },
  settings = { "px.flee_cover", "px.flee_recall_hp", "px.flee_min", "px.flee_watch" } }

-- ------------------------------------------------------------------ quests
add{ name = "ek quest", aliases = { "ek quests", "ek gq", "ek gj" }, topic = "quests", usage = "ek quest",
  brief = "quests, expeditions, global quests: where they stand",
  text = {
    "Your quest (target, zone, time left), the expedition's targets, a global quest or junkyard and its targets,",
    "what each expedition size paid, and the last 24 hours' questpoints and gold. Read from Erion's own answers",
    "('quest info', 'expedition info', the [GQ] lines). The kit starts, joins and gives up nothing." },
  settings = { "quest.max_above" } }
add{ name = "ek quest go", topic = "quests", usage = "ek quest go", brief = "the next step of your quest, one press",
  text = {
    "No quest in hand: walks to the nearest questmaster (the walk only); there, 'quest request' is offered as a link.",
    "A target to find: says where ('ek find <mob>' lists where it was seen). Done: walks to the questmaster and offers",
    "'quest complete'. When the timer runs out ('QUEST: You may now quest again.') QUEST READY is shown." },
  examples = { "ek quest go" } }
add{ name = "ek tasks", aliases = { "ek task" }, topic = "quests", usage = "ek tasks", brief = "every quest kind at a glance",
  text = { "Your quest, expedition, prayer, daily, weekly and monthly challenges, Santa's present and fetch mission, and",
           "what the kit does not solve (crafting errands and challenges, scripted missions, pilgrimages)." } }
add{ name = "ek fetch", topic = "quests", usage = "ek fetch", brief = "missions that want items: where each one is",
  text = {
    "Read from 'mission info' (\"Fetch the following items for the Hermit:\" / \"You don't have a spear.\") or a giver",
    "saying what it needs (\"I think I need a crowbar\"). ek fetch: each item - yours already, sold where (price, mgo,",
    "steps, 'buy N'), seen lying where, dropped by whom - and the gold it all costs. In the giver's room, with every",
    "item on you, 'mission complete N' is offered as a link." },
  examples = { "mission info 3", "ek fetch" } }
add{ name = "ek daily", aliases = { "ek weekly", "ek monthly", "weekly", "monthly" }, topic = "quests",
  usage = "ek daily  |  ek weekly  |  ek monthly", brief = "the daily, weekly and monthly challenges",
  text = { "'daily start' lists 12 challenges, 5 of which pay in 22 hours; 'weekly start' 12, 5 in a week; 'monthly",
           "start' 3 of a smaller pool in 30 days (help 1428; account-wide). The kit keeps each list and its count, sorts",
           "them by how easy they are for you and says how to do each. When Erion offers one at login, its start",
           "command is shown as a link. Santa's present (Christmas, once every 18 hours): where Santa stands and the",
           "present is due, 'present' is offered as a link; the kit says when the 18 hours are up." } }
add{ name = "ek pray", aliases = { "ek prayer" }, topic = "quests", usage = "ek pray", brief = "the daily prayer: due, rooms, buffs left",
  text = { "Help 1101: once every 22 hours at a temple whose room says (Prayer) - double experience and gold. The kit",
           "keeps when you prayed (and score's 'Next Prayer'), says once an hour when it is due and where (mgo), and in",
           "a prayer room offers 'pray gods' as a link. ek pray: all that, with the prayer buffs 'aff' shows." } }
add{ name = "ek errand", topic = "quests", usage = "ek errand <letters>", brief = "the Luminati errand's word",
  text = { "The words the game has shown that use exactly those letters, most frequent first, each as 'errand solve <word>'",
           "to copy or click." }, examples = { "ek errand tsrpis" } }
add{ name = "ek scrabble", aliases = { "scrabble", "ek tiles", "tiles", "turnin", "tally" }, topic = "quests",
  usage = "ek scrabble  |  ek scrabble <tiles>  |  ek scrabble check [n]  |  ek scrabble learn  |  ek scrabble words  |  ek scrabble read",
  brief = "Scrabble tiles: the entries you can spell, best first, as turnin links",
  text = {
    "Reads your tiles ('scrabble inventory') and lists the entries the kit knows that you can spell now, best first,",
    "each as the whole 'turnin <entry>' command (a click turns it in; [tally] beside it asks Erion's figure). The",
    "worth shown is the letters' score plus the length bonus (7+ letters 50, 10+ 90, 14+ 125, 26+ 200); Erion's tally",
    "replaces it once asked. Also: the best set that shares no tile, the whole alphabet when you have it, the",
    "entries a 'scrabble trade <give> <get>' (3 for 1) would finish, and spare letters for 'turnin exchange'.",
    "The entries: zones, mobs you met, your skills and spells, mission titles, your name, and the socials, commands",
    "and races 'ek scrabble learn' reads. ek scrabble <tiles>: the same for letters you type ('?' a blank).",
    "check [n]: tallies the n best untried ones (reading only). words: the list's sources and Erion's verdicts.",
    "A tile that falls out of a corpse or lies in the room is shown as a 'get letter<x>' link." },
  settings = { "scrabble.max" }, examples = { "ek scrabble", "ek scrabble check 5", "ek scrabble zombie??" } }
add{ name = "stops", topic = "quests", usage = "(automatic)  ek set stops.walk on|off",
  brief = "walks stop at your quest's target",
  text = {
    "Every room you enter - a walk (mgo, a map double-click, ek goto) or your own steps: a mob Erion tags",
    "[QUEST TARGET], [GQ TARGET] or [EXPEDITION TARGET] stops the walk there and is named; your recover quest's",
    "object lying there (a line tagged (QUEST) with every word of its name) stops the walk, and 'get <word>' is",
    "offered as a link." },
  settings = { "stops.walk" } }

-- ------------------------------------------------------------------ map
add{ name = "mgo", topic = "map", usage = "mgo <vnum | room name>", brief = "walk to a room",
  text = {
    "Walks there one step per confirmed room; the walk only moves you. A hidden way on the path ends the walk before",
    "it, with its command as a link (ek help openers); the walk stops where your quest's target is (ek help stops).",
    "A name several rooms have: every one is listed with its zone and steps, grouped by the exits between them",
    "('next to: e 1302, s 1303'), and the nearest is walked to; 'mgo <number>' for another.",
    "Double-clicking a room on Mudlet's map walks there the same way. mstop stops it." },
  examples = { "mgo 3001", "mgo Temple of Beginnings Waypoint" } }
add{ name = "mstop", topic = "map", usage = "mstop", brief = "stop walking", text = { "Ends the walk in hand (mgo, a map click, ek goto)." } }
add{ name = "rt", topic = "map", usage = "rt <area>", brief = "Erion's runto", text = { "'runto <area>': Erion's own travel." } }
add{ name = "mwhere", topic = "map", usage = "mwhere", brief = "where the map thinks you are",
  text = { "The room, its vnum and zone as the map follows them (from the prompt's room number)." } }
add{ name = "mnote", topic = "map", usage = "mnote <text>", brief = "a note on this room",
  text = { "Kept on the room in Mudlet's map and said every time you enter it (with its hidden ways, if any)." } }
add{ name = "ek map", topic = "map",
  usage = "ek map | show | legend | refused | openers | opener <dir> <command|-> | lock <a-b> | unlock <a-b> | paint",
  brief = "the map: status, window, legend, refused moves, hidden ways, locks",
  text = {
    "ek map: what the map is following, and why. show: opens Mudlet's map window again. legend: the terrain colours",
    "and the zone's letters (Q questmaster, B bank, P post, $ shop, H healer, G trainer, M missions, W waypoint,",
    "O a hidden way, X you died). refused: moves Erion refused (an exit refused 3 times is locked).",
    "openers: every hidden way the kit knows. opener <dir> <command>: set one by hand in this room ('-' forgets it).",
    "lock/unlock 15007-15047: rooms walks keep out of. paint: repaint rooms by terrain." },
  settings = { "map.window", "map.strip", "map.marks" }, examples = { "ek map openers", "ek map opener n part bushes", "ek map lock 15007-15047" } }
add{ name = "openers", topic = "map", usage = "(automatic)  ek map openers  |  ek map opener <dir> <command>",
  brief = "hidden ways ('part bushes') learned and marked",
  text = {
    "A command answered in the same room by a prompt that lists a new exit opened a hidden way (live: 'part bushes'",
    "turned a room's exits from s to Ns). The kit keeps it, puts an O on the room, lists it in the zone's legend,",
    "unlocks the exit and says how to open it when you enter the room. A walk that reaches it stops there and offers",
    "the command as a link: you open it, then walk on. Refusals of a hidden way never lock it." } }
add{ name = "ek mapinfo", topic = "map", usage = "ek mapinfo", brief = "route, targets and danger",
  text = { "The route in hand, marked targets and recent dangers, as the map strip shows them." } }
add{ name = "ek mapimport", topic = "map", usage = "ek mapimport", brief = "import a map file",
  text = { "Reads erionkit/erion_map.tsv (not included: a tab-separated A/R/E room list) into Mudlet's map; rooms",
           "already on your map are never overwritten." } }
add{ name = "ek find", topic = "map", usage = "ek find <what> [in <zone>]", brief = "what the kit knows of something",
  text = { "Every room, zone, mob sighting, item seen on the ground, shop that sells it, mob that dropped it, and what you",
           "own of it - nearest first, with mgo rooms and steps. Nothing is sent." },
  examples = { "ek find crowbar", "ek find apple", "ek find orc thief" } }
add{ name = "ek scout", topic = "map", usage = "ek scout [mob | zone]", brief = "each mob here judged, with evidence",
  text = {
    "Each mob gets CERTAIN DEATH, DEADLY, HARD FIGHT, EVEN FIGHT, UNKNOWN, EASY WIN, TRIVIAL or NO XP, with reasons:",
    "its level against yours, the deaths and escapes it gave you, its worst round, what fights took, whether it",
    "attacks on sight, tracks you or blinds you, its pay a minute, quest target. Said when you enter a room by",
    "hand (from the room text: nothing is sent); a 'scan' you type judges the rooms around. Entering a zone gives",
    "the zone's briefing. ek scout zone: the zone again." },
  settings = { "scout.room", "scout.zone", "scout.repeat", "scout.levels", "scout.zone_wait" } }

-- ------------------------------------------------------------------ travel
add{ name = "ek places", aliases = { "ek place" }, topic = "travel", usage = "ek places [kind]", brief = "shops, banks, questmasters... found",
  text = { "The nearest place of each kind (or the ten nearest of one kind) with rooms and steps. Found from Erion's",
           "room maps, mob flags and answers while you play; shown as letters on Mudlet's map." } }
add{ name = "ek goto", topic = "travel", usage = "ek goto <kind>", brief = "walk to the nearest place of a kind",
  text = { "The walk only; never through zones far above you. Kinds: questmaster, bank, post, shop, hospital, tattoo,",
           "missions, pilgrimage, delivery, recharger, errands, trainer, donation, fishing, safe, regen (you recover",
           "faster there: map '+', slower '-', something hidden '?'). The others of the kind are listed too, nearest",
           "first, each an 'mgo <room>' link with its room, zone and steps." },
  examples = { "ek goto bank", "ek goto donation", "ek goto questmaster" } }
add{ name = "ek waypoints", aliases = { "ek wp" }, topic = "travel", usage = "ek waypoints", brief = "saved waypoints and their worth",
  text = { "The waypoints of your last 'waypoint' list, each one's worth (zones near it, the questmaster) and where",
           "recall would serve you best. In a waypoint room you have not saved, 'waypoint save' is offered as a link." },
  settings = { "waypoint.auto", "waypoint.reach" } }

-- ------------------------------------------------------------------ items
add{ name = "ek organize", aliases = { "ek org", "ek organise" }, topic = "items", usage = "ek organize",
  brief = "the plan for everything you own",
  text = {
    "Reads equipment, inventory and every bag (lores what the database lacks; reading only) and shows the plan:",
    "1. upgrades to wear  2. pieces for your pets  3. what is not worth carrying (donate, sacrifice or drop)",
    "4. bags that do not lighten what is inside  5. what to pack into the bag that lightens it most (pills, potions,",
    "food, keys, lights, wands, corpses and kept items stay at hand). Every piece kept is listed with why. Nothing",
    "is moved: the plan is yours to do." },
  settings = { "organize.below", "organize.pet_spares", "items.junk" } }
add{ name = "ek gearcheck", topic = "items", usage = "ek gearcheck", brief = "is what you and your pets wear the best?",
  text = { "Lores what is not lored (bags too; reading only), then: 1. what you should wear 2. what your pets should",
           "wear 3. what has no use 4. whether the database has it all. Nothing is worn or given." },
  settings = { "items.equip", "items.equip_margin", "items.drop", "items.drop_below", "items.pets" } }
add{ name = "ek loreall", topic = "items", usage = "ek loreall", brief = "lore everything you wear and carry",
  text = { "One lore after another (reading only, while you keep playing). Every field is stored (ek items shows them)." } }
add{ name = "ek items", aliases = { "ek item" }, topic = "items", usage = "ek items [text]", brief = "the item database",
  text = { "Items the kit has lored or appraised, with their stats and score; with text, those whose name has it." } }
add{ name = "ek loot", topic = "items", usage = "ek loot [n]", brief = "what you looted lately", text = { "The last n items looted and from whom." } }

-- ------------------------------------------------------------------ shops
add{ name = "ek shops", aliases = { "ek shop" }, topic = "shops", usage = "ek shops  |  ek shops later  |  ek shops all [word]  |  ek shops todo",
  brief = "known items for sale: upgrades for you and your pets",
  text = {
    "ek shops: every item the kit has seen for sale that is an upgrade now - for you (against the worst piece you",
    "wear in its slot: the kit's score, with a weapon only if you have its skill) or a pet (what it adds to a pet in",
    "melee) - best first, with the stats it adds and takes away, the price, its level, and the shop with its mgo",
    "room, zone and steps. later: upgrades a few levels ahead (shops.ahead). all [word]: everything known for sale,",
    "cheapest first. todo: shops with items not appraised yet. In a shop, after a 'list' or 'appraise' of yours:",
    "its upgrades said plainly with 'buy N'. At every level gained: ek shops, short. Nothing is bought for you." },
  settings = { "shops.instore", "shops.levelup", "shops.ahead", "shops.levelup_max", "items.equip_margin" },
  examples = { "ek shops", "ek shops later", "ek shops all bow", "ek shops todo" } }
add{ name = "ek parcels", aliases = { "parcels", "parcel", "ek parcel", "ek post" }, topic = "shops", usage = "ek parcels",
  brief = "your parcels",
  text = { "Away from a post office: walks to the nearest (the walk only). In one: lists and lores your parcels (reading",
           "only), then offers 'post accept all' as a link." } }

-- ------------------------------------------------------------------ character
add{ name = "ek pets", aliases = { "ek pet" }, topic = "character", usage = "ek pets", brief = "your pets: strength, Limbo, corpses",
  text = { "Your pets' measured strength, those in Limbo, spare corpses. px between fights does the pet chores one per",
           "press: fade a dead pet, raise a new one, keep a preserved spare corpse, feed or bind a hurt pet." },
  settings = { "pets.manage", "pets.feed", "pets.dead", "pets.spares", "pets.upgrade" } }
add{ name = "ek practice", topic = "character", usage = "ek practice", brief = "one practice of the next skill under 50%",
  text = { "One 'prac <skill>' for the skill on your prac list under 50% nearest to it (practice stops at 50%; use does",
           "the rest). Press again for the next." }, settings = { "practice.skip" } }
add{ name = "ek skillhelp", topic = "character", usage = "ek skillhelp", brief = "Erion's help on an unused skill",
  text = { "'help <skill>' for the next prac-list skill the kit does not use yet, one per press; answers are stored." } }
add{ name = "ek zones", topic = "character", usage = "ek zones [level]", brief = "zones for a level",
  text = { "The zones that suit a level, and the chain of zones from there up." } }
add{ name = "ek missions", aliases = { "ek mission" }, topic = "character", usage = "ek missions [learn]",
  brief = "what the kit knows of missions", text = { "Givers and Erion's answers; learn: one of 'help missions', 'mission',",
  "'mission nearby' for each press. In a giver's room, 'mission list' is offered as a link." } }
add{ name = "ek spell", topic = "character", usage = "ek spell <name> on|off", brief = "let the aliases use a spell or not",
  text = { "Marks a spell known or unknown for px, ax, db, buffup and the rest." }, examples = { "ek spell decay off" } }
add{ name = "learn here", topic = "character", usage = "learn here  (typed in the game)", brief = "players who teach",
  text = { "Its answer is read and each skill a player here can teach you is shown as a 'learn <player> <skill>' link." } }

-- ------------------------------------------------------------------ events
add{ name = "ek hangman", aliases = { "hangman" }, topic = "events", usage = "ek hangman  |  ek hangman <pattern> [<misses>]",
  brief = "hangman: the next letter to guess, as a link",
  text = {
    "Erion's hangman (help 1086: 'hangman play' pays 5 qp a letter, +50 with no wrong guess; 7 misses lose). After each",
    "answer the kit shows the pattern, your misses, the known words that fit and the three best letters, each a link",
    "('hangman guess <letter>'); nothing is guessed for you. ek hangman <pattern> [misses]: by hand, e.g. -a--e st.",
    "With 200 words or fewer left (hangman.plan_max) every guess is played out over them, each as likely, and the",
    "letter with the most questpoints to expect comes first (its chance to win shown). The guessed letters come from",
    "Erion's 'Pool:' line; the word of each finished game goes into the kit's word list." },
  examples = { "ek hangman", "ek hangman -a--e st" }, settings = { "hangman.plan_max", "hangman.plan_ms" } }
add{ name = "ek dict", aliases = { "dictionary", "words" }, topic = "events", usage = "ek dict  |  ek dict reload",
  brief = "the British word list the word games use (ESDB/SCOWL)",
  text = {
    "words_gb.tsv: 128,139 lower-case British words (-ise and -ize, inflections included) of the English Speller",
    "Database (the new SCOWL, github.com/en-wl/wordlist), each with its size (35 common .. 70 large). Read once into the",
    "kit's database; hangman, Guess the Phrase and Scrambled look there as well as in the words the game has shown.",
    "words.dict_size (60: 79,315 words) is the largest size they use. ek dict: how many; ek dict reload: read it again." },
  examples = { "ek dict", "ek dict reload" }, settings = { "words.dict", "words.dict_size" } }
add{ name = "ek phrase", aliases = { "ek phrases", "ek scramble", "ek guess", "phrases" }, topic = "events",
  usage = "(automatic)  ek phrase  |  ek phrase <puzzle>  |  ek phrase stats  |  ek phrase learn",
  brief = "Guess the Phrase and Scramble: the fits, as commands to copy or click",
  text = {
    "Each puzzle on the channels ('The phrase is: --g- --------- ------', 'The scrambled phrase is: ...') and each",
    "letter revealed: the room, zone, skill, item and mob names, dictionary words and earlier answers that fit, best",
    "first, each as the whole answer command - copy the line, or click it to send it. Nothing is answered for you.",
    "Erion's answer commands: 'guessphrase <phrase>' and 'unscramble <phrase>' (a wrong guess locks you out for a",
    "minute). ek phrase learn: reads them again from 'help guess the phrase' and 'help scrambled'. ek phrase <puzzle>:",
    "works one out (dashes: a guess pattern; else letters to unscramble). stats: games, and how often the kit had the",
    "answer. The letter-tile game is another thing: ek scrabble." },
  settings = { "phrases.help", "phrases.max" }, examples = { "ek phrase", "ek phrase --g- --------- ------", "ek phrase stats" } }
add{ name = "double experience", aliases = { "xp events" }, topic = "events", usage = "(automatic)", brief = "2x and 4x experience windows",
  text = { "'<<< X has killed the 2000th monster! 2x EXP +30 Minutes! >>>' and 'experience is quadrupled' are recorded",
           "(events double_xp, xp_event) and shown as alerts per alert.xp; Erion's scheduled events per alert.event." },
  settings = { "alert.xp", "alert.event" } }

-- ------------------------------------------------------------------ reports
add{ name = "ek helpall", aliases = { "helpall", "ek helpfiles", "helpfiles" }, topic = "reports",
  usage = "ek helpall  |  ek helpall find <word>  |  ek helpall <id>", brief = "the help files you read, searched offline",
  text = { "Every help file you read in the game ('help <topic>' or 'help <id>') is stored. find <word>: the stored",
           "files that have the word, keywords first. <id>: one stored file. Nothing is read for you." },
  examples = { "ek helpall", "ek helpall find scrabble", "ek helpall 389" } }
add{ name = "ek scarce", topic = "reports", usage = "ek scarce", brief = "scarce kill bonuses: which mobs and zones paid them",
  text = { "help 1091: a mob unkilled for over an hour pays a bonus. Every one is kept; the list shows the mobs that paid",
           "it most often and how long since your last kill of each." } }
add{ name = "ek tips", aliases = { "tips", "ek tip", "tip" }, topic = "reports", usage = "ek tips [word]",
  brief = "what Erion's help files say that matters, in short",
  text = { "Phoenix down, experience range, scarce kills, combos, hangman, @qt, loot keywords, explored, nearby, respawn,",
           "crystals, mudpies, practices, challenges, junkbin, botting: one line each with its help file." },
  settings = { "tips.phoenix", "px.combo", "px.qt" }, examples = { "ek tips", "ek tips xp" } }
add{ name = "ek data", aliases = { "ek facts" }, topic = "reports", usage = "ek data [spells|rewards|buys|xp|players|deaths]",
  brief = "the numbers the game lines give",
  text = {
    "Game lines are kept as tables (rewards, purchases, player_deaths, xp_windows, spell_fails, deaths.xp_lost,",
    "phrase_games) as they come. ek data shows: spells: which failed most (lost concentration) against the casts",
    "sent; rewards: qp, gold and experience by source; buys: gold spent by item; xp: the 2x/4x experience windows",
    "and whether you used them; players: what kills players around your level (Erion's [Player Deaths]); deaths:",
    "yours and the experience they cost. ek sql reads the tables directly." },
  settings = { "facts.chunk", "facts.every" }, examples = { "ek data", "ek data spells", "ek data players" } }
add{ name = "ek stats", topic = "reports", usage = "ek stats [session|hour|today|week|month|all]", brief = "kills, xp, gold, deaths",
  text = { "Totals and rates for the period." } }
add{ name = "ek xp", topic = "reports", usage = "ek xp", brief = "experience pace and time to level" , text = { "The pace now and the time to the next level." } }
add{ name = "ek fights", topic = "reports", usage = "ek fights [n]", brief = "the last fights", text = { "Each fight: mob, time, hp lost, damage, xp, how it ended." } }
add{ name = "ek dmg", aliases = { "ek damage" }, topic = "reports", usage = "ek dmg [last|session|today]", brief = "damage by ability",
  text = { "Who dealt what with which ability, yours and your pets'." } }
add{ name = "ek mob", topic = "reports", usage = "ek mob <name>", brief = "everything known of a mob",
  text = { "Its level, rooms, resistances, your fights with it, deaths and escapes." } }
add{ name = "ek comms", topic = "reports", usage = "ek comms [important] [channel|all] [n] [filters] [find words]  |  ek comms help",
  brief = "channel history, coloured by kind and importance",
  text = {
    "Stored channel lines, each coloured by its kind - tells magenta, group green, house orange, chat cyan, newbie",
    "blue, says white, yells yellow, auctions khaki, global quests and junkyards gold, events orange, deaths red,",
    "achievements and rankings orchid, word games teal - and marked by weight: !! for you (tells and says to you,",
    "your name, a bot check, your own death), ! matters (group, friends, house, your achievements, a global quest for",
    "your levels, double experience, events, copyovers), grey dot: noise (logins, levels, others' news).",
    "ek comms important: only !! and !. 'ek comms help' lists the filters (who:, last:, on:, find ...)." },
  examples = { "ek comms", "ek comms important", "ek comms tell last:7d", "ek comms all find level" } }
add{ name = "ek tells", topic = "reports", usage = "ek tells [text]", brief = "tells to you", text = { "The tells you received (and sent)." } }
add{ name = "ek search", topic = "reports", usage = "ek search <text>", brief = "search the game lines", text = { "Every stored line that has the text." } }
add{ name = "ek rooms", topic = "reports", usage = "ek rooms", brief = "rooms visited", text = { "Rooms seen, by zone and visits." } }
add{ name = "ek sql", topic = "reports", usage = "ek sql <SELECT ...>", brief = "query the database",
  text = { "Any SELECT on data/erionkit.db (tables: fights, kills, deaths, events, items, shop_items, mob_rooms,",
           "room_objects, openers, lines, commands, ...)." }, examples = { "ek sql SELECT mob, count(*) FROM kills GROUP BY mob" } }
add{ name = "ek status", topic = "reports", usage = "ek status", brief = "the kit's state", text = { "Modules, timers and what each is doing." } }
add{ name = "ek msdp", topic = "reports", usage = "ek msdp", brief = "ask Erion for MSDP reports", text = { "Sends MSDP REPORT requests." } }

-- ------------------------------------------------------------------ settings
add{ name = "ek set", topic = "settings", usage = "ek set  |  ek set <key>  |  ek set <key> <value>", brief = "settings",
  text = { "With nothing: every setting and its value ('(set)' marks yours). With a key: its value. ek reset <key>:",
           "back to the default. 'ek help <command>' lists the settings of each command. No setting makes the kit",
           "act for you (ek help ek assist)." } }
add{ name = "ek reset", topic = "settings", usage = "ek reset <key>", brief = "a setting back to its default", text = { "" } }
add{ name = "ek assist", aliases = { "ek mode" }, topic = "settings", usage = "ek assist",
  brief = "the rules the kit keeps, and what it held",
  text = {
    "Erion's rule 3.3 forbids automation that moves you and then acts, chained move-and-act commands, automated",
    "combat, quest or resource bots, play away from the keyboard, and scripts that give an advantage in seasonal or",
    "player events. The kit keeps it by construction: each key you press (px, an ek command, a spell key, a link you",
    "click) sends at most one game action; a walk you start moves you and nothing else; reading commands (look, eq,",
    "lore, help ...) go only as the answer to something you just did, or in a reading run you started while you",
    "keep playing; nothing is sent while you are away. ek assist: what was held, and what waits for your px." },
  settings = { "assist.window", "assist.present" } }
add{ name = "ek setup", topic = "settings", usage = "ek setup", brief = "set the kit's prompt",
  text = { "Sets the EK2 prompt (done once per character right after you log in; prompt.auto off stops that)." } }
add{ name = "ek reload", topic = "settings", usage = "ek reload", brief = "load the kit again", text = { "Reloads every module (the kit also reloads by itself when its files change)." } }
add{ name = "ek help", aliases = { "ek ?", "ek" }, topic = "settings", usage = "ek help [command | topic | all | word]", brief = "this help",
  text = { "ek help: every command by topic. ek help <command>: its full entry. ek help <topic>: a topic in full.",
           "ek help all: everything. ek help <word>: the commands that mention it." } }

-- ------------------------------------------------------------------ safety
add{ name = "lifesaver", topic = "safety", usage = "(automatic)", brief = "flee and recall, on your next px",
  text = {
    "In every fight: under px.save_hp (20%) the kit says FLEE and your next px flees; when that flee fails, the next",
    "px recalls; after a flee under px.save_recall_hp (40%) recall comes next. After a flee px suggests disguise",
    "(mobs you fled cannot track you) or invisibility as links (px.flee_cover). Blinded: rub eyes on your next px." },
  settings = { "px.save", "px.save_hp", "px.save_recall", "px.save_recall_hp", "px.flee_cover", "px.rubeyes" } }
add{ name = "botcheck", aliases = { "botcheck reply" }, topic = "safety", usage = "botcheck reply <answer>",
  brief = "bot checks are yours to answer",
  text = { "Bot checks are alerted loudly and never answered for you: read it and type botcheck reply <answer>." } }

-- ------------------------------------------------------------------ output

local function setting_lines(e)
  local out = {}
  for _, k in ipairs(e.settings or {}) do
    if EK.settings.defaults[k] ~= nil or (EK.settings.values and EK.settings.values[k] ~= nil) then
      out[#out + 1] = string.format("%s = %s", k, tostring(EK.settings.get(k)))
    end
  end
  return out
end

function Hp.entry(e)
  local lines = { string.format("%s - %s", e.name, e.brief or "") }
  lines[#lines + 1] = "  usage: " .. (e.usage or e.name)
  if e.aliases and #e.aliases > 0 then lines[#lines + 1] = "  also: " .. table.concat(e.aliases, ", ") end
  for _, l in ipairs(e.text or {}) do if l ~= "" then lines[#lines + 1] = "  " .. l end end
  local st = setting_lines(e)
  if #st > 0 then lines[#lines + 1] = "  settings: " .. table.concat(st, ", ") end
  if e.examples and #e.examples > 0 then lines[#lines + 1] = "  examples: " .. table.concat(e.examples, "  |  ") end
  return lines
end

function Hp.index()
  local lines = { "ErionKit " .. EK.VERSION .. " - 'ek help <command>' for one in full, 'ek help <topic>' for a topic, 'ek help all'" }
  for _, t in ipairs(Hp.TOPICS) do
    local names = {}
    for _, e in ipairs(Hp.list) do if e.topic == t[1] then names[#names + 1] = e end end
    if #names > 0 then
      lines[#lines + 1] = string.format("%s - %s:", t[1], t[2])
      for _, e in ipairs(names) do
        lines[#lines + 1] = string.format("  %-14s %s", e.name, e.brief or "")
      end
    end
  end
  lines[#lines + 1] = "Everything the kit sees is stored in data/erionkit.db (ek sql)."
  return lines
end

function Hp.show(arg)
  arg = U.lower(U.trim(arg or ""))
  if arg == "" then return U.show(Hp.index(), "cyan") end
  if arg == "all" then
    local lines = {}
    for _, e in ipairs(Hp.list) do for _, l in ipairs(Hp.entry(e)) do lines[#lines + 1] = l end end
    return U.show(lines, "cyan")
  end
  local e = Hp.by[arg] or Hp.by["ek " .. arg] or Hp.by[arg:gsub("^ek%s+", "")]
  if e then return U.show(Hp.entry(e), "cyan") end
  for _, t in ipairs(Hp.TOPICS) do
    if t[1] == arg then
      local lines = { string.format("%s - %s", t[1], t[2]) }
      for _, x in ipairs(Hp.list) do
        if x.topic == arg then for _, l in ipairs(Hp.entry(x)) do lines[#lines + 1] = l end end
      end
      return U.show(lines, "cyan")
    end
  end
  -- a word: the commands that mention it
  local hits = {}
  for _, x in ipairs(Hp.list) do
    local blob = U.lower(table.concat({ x.name, x.brief or "", x.usage or "", table.concat(x.text or {}, " "),
      table.concat(x.settings or {}, " ") }, " "))
    if blob:find(arg, 1, true) then hits[#hits + 1] = x end
  end
  if #hits == 0 then return EK.warn("ek help: nothing on '" .. arg .. "' (ek help lists every command).") end
  if #hits == 1 then return U.show(Hp.entry(hits[1]), "cyan") end
  local lines = { string.format("'%s' comes up in %d commands ('ek help <command>' for one):", arg, #hits) }
  for _, x in ipairs(hits) do lines[#lines + 1] = string.format("  %-14s %s", x.name, x.brief or "") end
  U.show(lines, "cyan")
end

function Hp.init() end

return Hp
