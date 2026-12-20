-- The 'ek' command and the typed-command hook (captures, command log).
local K = {}
local U = EK.util

K.HELP = {
  "ErionKit " .. EK.VERSION .. " - everything is stored in data/erionkit.db; 'ek help' has a page for each command",
  "rules:   the kit sends one action for each key you press (px, an ek command, a spell shortcut); reading commands",
  "         always; a walk you start moves you and nothing else; nothing acts while you are away (Erion's rule 3.3).",
  "         ek assist   what was held. Bot checks are alerted loudly and never answered for you.",
  "setup:   the kit sets its prompt once per character ('ek setup' does it by hand, 'ek set prompt.auto off' stops it)",
  "combat:  px [t]   one action a press: the opener (your pets first), then each press the best action of the round",
  "         (heal yourself or pets, slow, nuke) and where the race stands (LOSING: px out). Out of a fight: the next",
  "         chore (eat, bind, raise, buffs, pets), then the best mob here.  px next | px ? [mob] | px out",
  "         ek px [t]  what px would send now and why     ek set px.* tunes it     ax [t]  area attack",
  "         lifesaver: under px.save_hp it says flee, and your next px flees; after a flee, recall the same way",
  "pets:    ek pets   your pets' measured strength, Limbo, spare corpses",
  "         db [t]  debuff      pt [t]  pets attack      ph  heal weakest pet      pb [id]  buff a pet",
  "         rz [type]  raise    bf  your next buff       cx  corpse explosion      eatc  eat corpse",
  "         eb [t|n]  ethereal bind: on you, on a target, or 'eb 3' on pet 3",
  "         buffup [on|off|?]  casts the next buff that is off; a buff that wears off is said",
  "vampire: sd  sun dome (when sunlight burns you the kit says so: your next px casts it)",
  "map:     mgo <vnum|name>     walk there      rt <area>  Erion runto      mwhere   mnote <text>   mstop",
  "         a command that opens a hidden way ('part bushes') is learned, shown as O on the map and said when you",
  "         enter the room; a walk stops before it and offers it as a link. ek map openers lists them",
  "         ek map | ek mapinfo | ek map refused",
  "         ek places [kind]    shops, banks, questmasters, ... the kit has found; ek goto <kind> walks to the nearest",
  "         ek find <what>      every room, mob, item and shop the kit knows for it, with mgo rooms",
  "items:   ek loreall          lores every item you wear and carry (all fields stored: ek items)",
  "         ek gearcheck        is what you and your pets wear the best you own?",
  "         ek organize         what to wear, give your pets, let go and pack (the plan; nothing is moved)",
  "         ek shops            the upgrades the shops you have seen sell",
  "         ek scout [mob|zone] each mob here judged (certain death .. easy win) with the reasons; the zone's briefing",
  "         ek practice         one 'prac' of the next skill under 50%",
  "tasks:   ek quest | ek quest go (walks to the questmaster) | ek tasks | ek daily | ek pray | ek fetch",
  "games:   guess the phrase, scramble, hangman, scrabble: the fits as links (ek hangman, ek scrabble, ek dict)",
  "reports: ek stats [session|hour|today|week|month|all]   ek xp   ek fights [n]   ek dmg [last|session|today]",
  "         ek mob <name>   ek items [text]   ek loot [n]   ek comms help   ek tells   ek search <text>",
  "         ek rooms   ek zones   ek sql <SELECT ...>   ek status",
  "config:  ek set [key value]  ek reset <key>   ek spell <name> on|off   ek reload",
}

function K.set(args)
  local key, value = args:match("^(%S+)%s+(.+)$")
  if not key then
    if args ~= "" then
      EK.echo(args .. " = " .. tostring(EK.settings.get(args)))
      return
    end
    for _, k in ipairs(U.keys(EK.settings.defaults)) do
      local v = EK.settings.get(k)
      azmud.echo(string.format("  %-20s %s%s", EK.settings.display(k), tostring(v), EK.settings.values[k] ~= nil and "  (set)" or ""))
    end
    return
  end
  local ok, err = EK.settings.set(key, value)
  if ok then EK.echo(key .. " = " .. value) else EK.warn(err) end
end

function K.spell(args)
  local name, onoff = args:match("^(.-)%s+(%a+)$")
  if not name or not EK.necro.SPELLS[U.lower(name)] then EK.warn("ek spell <spell name> on|off"); return end
  name = U.lower(name)
  local on = U.lower(onoff) == "on"
  EK.necro.known[name] = on
  EK.db.upsert("spells_known", { char = EK.state.char or "?", spell = name, pct = on and 100 or 0, ok = on and 1 or 0, ts = U.now() },
    { "char", "spell" }, "ok = excluded.ok, ts = excluded.ts")
  EK.echo(name .. (on and " enabled" or " disabled") .. " for the aliases.")
end

function K.run(args)
  local cmd, rest = args:match("^(%S+)%s*(.*)$")
  cmd = U.lower(cmd or "help")
  local R = EK.reports
  if cmd == "help" or cmd == "?" then
    if EK.help and EK.help.show then EK.help.show(rest) else U.show(K.HELP, "cyan") end
  elseif cmd == "setup" then EK.prompt.setup()
  elseif cmd == "stats" then R.stats(U.lower(rest))
  elseif cmd == "xp" then R.xp()
  elseif cmd == "fights" then R.fights(rest)
  elseif cmd == "dmg" or cmd == "damage" then R.damage(U.lower(rest))
  elseif cmd == "mob" then R.mob(rest)
  elseif cmd == "items" or cmd == "item" then R.items(rest)
  elseif cmd == "mapinfo" then EK.gauges.map_info()
  elseif cmd == "comms" then R.comms(rest)
  elseif cmd == "tells" then R.comms("tell " .. rest)
  elseif cmd == "search" then R.search(rest)
  elseif cmd == "rooms" then R.rooms()
  elseif cmd == "loot" then R.loot(rest)
  elseif cmd == "sql" then R.sql(rest)
  elseif cmd == "status" then R.status()
  elseif cmd == "set" then K.set(rest)
  elseif cmd == "reset" then EK.settings.reset(rest); EK.echo(rest .. " reset to " .. tostring(EK.settings.get(rest)))
  elseif cmd == "spell" then K.spell(rest)
  elseif cmd == "reload" then EK.reload()
  elseif cmd == "msdp" then EK.msdp.report(); EK.echo("MSDP REPORT requests sent.")
  elseif cmd == "map" then
    if U.lower(rest) == "show" and EK.mapper.show_window then EK.mapper.show_window(true)
    elseif U.lower(rest) == "refused" and EK.mapper.refused_report then EK.mapper.refused_report()
    elseif U.lower(rest) == "legend" and EK.mapper.show_legend then EK.mapper.show_legend()
    elseif U.lower(rest) == "openers" and EK.openers then EK.openers.report()
    elseif U.lower(rest):match("^opener%s") and EK.openers then EK.openers.cmd(rest:match("^%S+%s+(.*)$"))
    elseif U.lower(rest):match("^lock%s") or U.lower(rest):match("^unlock%s") then
      -- 'ek map lock 15007-15047': rooms walks and sweeps keep out of (hostiles there); 'ek map unlock ...' opens
      -- them again
      local verb, a, b = U.lower(rest):match("^(%a+)%s+(%d+)%s*%-?%s*(%d*)$")
      a, b = tonumber(a), tonumber(b) or tonumber(a)
      local n = 0
      if a and b and b >= a and b - a <= 500 then
        for id = a, b do if roomExists(id) then lockRoom(id, verb == "lock"); n = n + 1 end end
        updateMap()
      end
      EK.events.record("map_" .. verb, tostring(a) .. "-" .. tostring(b), tostring(n))
      EK.echo(string.format("map: %d room%s %sed.", n, n == 1 and "" or "s", verb))
    elseif U.lower(rest) == "paint" and EK.mapper.paint_all then
      EK.echo(string.format("map: %d rooms painted by terrain.", EK.mapper.paint_all(true) or 0))
    else EK.mapper.status() end
  elseif cmd == "px" then EK.tactics.explain(rest)
  elseif cmd == "assist" or cmd == "mode" then U.show(EK.assist.status(), "cyan")
  elseif cmd == "pets" or cmd == "pet" then EK.pets.report()
  elseif cmd == "skillhelp" then EK.necro.skill_help()
  elseif cmd == "practice" then EK.necro.practice()
  elseif cmd == "loreall" then EK.items.lore_all()
  elseif cmd == "gearcheck" then EK.items.gearcheck()
  elseif cmd == "organize" or cmd == "organise" or cmd == "org" then EK.organize.go(rest)
  elseif cmd == "scout" then EK.scout.cmd(rest)
  elseif cmd == "buffup" then EK.buffup.cmd(rest)
  elseif cmd == "find" then EK.seek.find(rest)
  elseif cmd == "shops" or cmd == "shop" then EK.shops.cmd(rest)
  elseif cmd == "phrase" or cmd == "phrases" or cmd == "scramble" or cmd == "guess" then EK.phrases.cmd(rest)
  elseif cmd == "data" or cmd == "facts" then EK.facts.cmd(rest)
  elseif cmd == "waypoints" or cmd == "wp" then EK.waypoints.show()
  elseif cmd == "missions" or cmd == "mission" then
    if U.lower(rest or "") == "learn" then EK.missions.research()
    else EK.missions.show() end
  elseif cmd == "zones" then EK.zones.show(rest)
  elseif (cmd == "quest" or cmd == "quests") and U.lower(rest):match("^go") then EK.tasks.quest_go()
  elseif cmd == "quest" or cmd == "quests" or cmd == "gj" or cmd == "gq" then EK.quest.status()
  elseif cmd == "fetch" then EK.tasks.fetch_show()
  elseif cmd == "daily" then EK.tasks.daily_show()
  elseif cmd == "weekly" or cmd == "monthly" then EK.tasks.daily_show(cmd)
  elseif cmd == "pray" or cmd == "prayer" then EK.tasks.pray_show()
  elseif cmd == "errand" then EK.tasks.errand(rest)
  elseif cmd == "scrabble" or cmd == "tiles" then EK.scrabble.cmd(rest)
  elseif cmd == "helpall" or cmd == "helpfiles" then EK.helpfiles.cmd(rest)
  elseif cmd == "hangman" then EK.hangman.cmd(rest)
  elseif cmd == "dict" or cmd == "dictionary" or cmd == "words" then EK.dictionary.command(rest)
  elseif cmd == "flees" or cmd == "flee" then EK.tactics.flees_report()
  elseif cmd == "scarce" then EK.gamefacts.scarce_report()
  elseif cmd == "tips" or cmd == "tip" then EK.gamefacts.tips(rest)
  elseif cmd == "tasks" or cmd == "task" then EK.tasks.overview()
  elseif cmd == "places" or cmd == "place" then EK.places.show(rest)
  elseif cmd == "goto" then EK.places.go(rest)
  elseif cmd == "parcels" or cmd == "parcel" or cmd == "post" then EK.places.parcels(rest)
  elseif cmd == "mapimport" and EK.mapper.import then EK.mapper.import()
  else EK.warn("Unknown: ek " .. cmd .. "  (ek help)") end
end

-- What the kit sends is marked, so a line you type (or one of your own aliases sends) can be told apart in the
-- command log. Marks expire after 3 s. If the client does not let the kit wrap its send function, nothing
-- counts as typed.
EK.kit_sent = EK.kit_sent or {}
function EK.mark_kit(cmd)
  local k = U.trim(cmd or "")
  local m = EK.kit_sent[k]
  if m and U.now() - m.ts < 3 then m.n, m.ts = m.n + 1, U.now() else EK.kit_sent[k] = { n = 1, ts = U.now() } end
end

function K.typed(cmd)
  if not EK.typed_detect then return false end
  local m = EK.kit_sent[cmd]
  if m and U.now() - m.ts < 3 and m.n > 0 then
    m.n = m.n - 1
    return false
  end
  return true
end

-- Every command the kit sends passes the gate first (what you type never does). Version 3 looks the gate up at
-- each send (EK.kit_gate, set by every load): version 2 kept the K of the load that wrapped, so a reload's gate never
-- ran. A wrapper from an older load already marks commands, so it is kept inside and not marked twice.
function K.wrap_send()
  local ok = pcall(function()
    if EK.send_wrapper and azmud.send == EK.send_wrapper and EK.send_wrapper_v == 3 then return end
    local inner = azmud.send
    local marks = EK.send_wrapper ~= nil and inner == EK.send_wrapper
    EK.send_wrapper = function(c)
      local okg, drop = pcall(EK.kit_gate or K.gate, c)
      if okg and drop then return end
      if not marks then EK.mark_kit(c) end
      return inner(c)
    end
    EK.send_wrapper_v = 3
    azmud.send = EK.send_wrapper
  end)
  EK.typed_detect = ok and azmud.send == EK.send_wrapper
end

-- Blind (state.lua): what cannot work is not sent. From the live log, 48 blind spells since then: 'look' 436 times
-- ("You can't see a thing!"), 'eat corpse' 23 ("You do not have that item."), 'get corpse' ("You don't see corpse
-- here."), 'runto' ("But you can't see anything!"), 'buff self' ("You could not use any of your buffs."), the
-- inventory as "something." (wrong for the item lists). Moving, fleeing, recall and fighting stay.
K.BLIND_SKIP = { "^look$", "^l$", "^look ", "^exits$", "^scan", "^eat corpse", "^get .*corpse", "^get all",
  "^bury", "^lore ", "^identify", "^i$", "^inv", "^eq$", "^equip", "^list$", "^appraise", "^sell ", "^buy ",
  "^buff", "^runto ", "^dirs ", "^consider ", "^con ", "^order all kill ", "^kill ", "^murder ", "^cast '[^']+' corpse",
  "^cast 'preserve'", "^cast 'summon warrior'", "^drop ", "^wear ", "^remove ", "^give ", "^put " }
function K.gate(c)
  -- assist.lua: the kit's own game actions go only for a key you pressed, one for each press
  if EK.assist and EK.assist.hold(c) then return true end
  if not (EK.state.blind and EK.state.blind()) then return false end
  local low = U.lower(U.trim(c or ""))
  local hit
  for _, p in ipairs(K.BLIND_SKIP) do if low:find(p) then hit = p; break end end
  -- out of a fight a spell aimed at someone else by name cannot find them
  if not hit and not EK.state.fighting() then
    local who = low:match("^cast '[^']+' (%S+)")
    if who and who ~= U.lower(EK.state.char or "") and who ~= "self" then hit = "cast at a name" end
  end
  if not hit then return false end
  local b = EK.state.blind_info
  if b then
    local k = low:match("^(%S+)") or low
    b.skipped[k] = (b.skipped[k] or 0) + 1
  end
  return true
end

-- Typed commands: start response captures, close bot-check reminders, keep a command log.
-- Every line sent to Erion passes here (typed, from aliases, walks, or the kit), Enter alone included.
function K.on_input(text)
  local cmd = U.trim(text)
  K.last_input = U.now()
  local typed = K.typed(cmd)
  if typed and EK.assist then EK.assist.touch(cmd) end
  EK.emit("input", cmd, typed)
  if typed and cmd ~= "" then EK.emit("typed", cmd) end
  if cmd == "" then return end
  local low = U.lower(cmd)
  EK.capture.on_input(cmd)
  if low:find("^botcheck%s+reply") then EK.alerts.botcheck_answered() end
  if EK.settings.on("log.commands") and EK.state.logged_in and not low:find("^pas") and not low:find("password", 1, true) then
    EK.db.insert("commands", { ts = U.now(), session = EK.state.session, char = EK.state.char, room = EK.state.room(), cmd = cmd })
  end
end

function K.init()
  EK.kit_gate = K.gate
  K.wrap_send()
  EK.alias("ek", K.run)
  EK.trigger("input", [[^(.*)$]], function(text) K.on_input(text) end, { type = "input" })
end

return K
