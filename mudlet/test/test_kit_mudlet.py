"""ErionKit end to end in the real Mudlet 5.1.2 (headless, Xvfb) against a scripted Erion."""
import json, os, re, sqlite3, sys, time
import pytest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mharness import kit_mudlet
from fake_erion import FakeErion, KIT, BUFF_WEAROFF, MAP_FILE

# the fake Erion's world is the community map, which is not part of the kit (README: Tests)
if not os.path.isfile(MAP_FILE):
    pytest.skip("no community map: set EK_TEST_MAP to an erion_map.tsv (tools/map_to_tsv.py)", allow_module_level=True)

VERSION = re.search(r'EK.VERSION = "([^"]+)"', open(os.path.join(KIT, "init.lua")).read()).group(1)
LOADED = "ErionKit %s loaded" % VERSION



def went_to(m, s, zone):
    """a zone change by Erion's runto or by the kit's own walk (0.9.96: the map's way first when it has one)"""
    return ("runto " + zone.lower()) in s.received or \
        m.sql("SELECT count(*) FROM events WHERE kind = 'zone_enter' AND detail = '%s'" % zone.replace("'", "''")) > 0

def start(server, **kw):
    m = kit_mudlet(server, **kw)
    try:
        m.wait(lambda: m.lua("return 1") == "1", "Mudlet and the test driver", 90)
        m.wait(lambda: LOADED in m.shown(), "kit loaded", 30)
        m.wait(lambda: m.lua("return EK.prompt.last_kind") == "ek", "the kit's prompt in use", 30)
    except Exception:
        m.close()
        raise
    return m


def presses(m, s, until, n=12, gap=0.7, what="presses of px", cmd="px"):
    """one action a press: press px (or cmd) until the condition holds"""
    for _ in range(n):
        if until():
            return
        m.type(cmd)
        time.sleep(gap)
    m.wait(until, what, 10)


def rooms(m):
    return int(m.lua("local n = 0 for _ in pairs(getRooms()) do n = n + 1 end return n"))


def here(m):
    return m.lua("return EK.mapper.here and EK.mapper.here.vnum or 'none'")


def no_errors(m):
    bad = [l for l in m.shown().splitlines() if "[EK]" in l and ("failed" in l or "error" in l.lower() or ": attempt" in l)]
    bad += [l for l in m.shown().splitlines() if "[ErionKit]" in l]
    assert not bad, bad


@pytest.fixture
def mud():
    made = []
    def make(server, tank=False, buffs=False, combo=False, dictw=False, **kw):
        m = start(server, **kw)
        made.append(m)
        m.wait(lambda: m.lua("return tostring(EK ~= nil and EK.settings ~= nil and EK.dictionary ~= nil and EK.buffup ~= nil)") == "true",
               "kit loaded", 60)
        # the British word list is read 20 s after the kit loads: only in the test about it
        if not dictw:
            m.lua("EK.settings.set('words.dict', 'off') return 1")
        # px's combos and '@qt' change the commands the older tests expect: only where a test is about them
        if not combo:
            m.lua("EK.settings.set('px.combo', 'off') EK.settings.set('px.qt', 'off') return 1")
        # a buff that wears off is said (buffup.keep): only where a test is about it
        if not buffs:
            m.lua("EK.settings.set('buffup.keep', 'off') return 1")
        # px.tank is "pets" by default; most fights in these tests were written with your own spell as the opener
        if not tank:
            m.lua("EK.settings.set('px.tank', 'off') return 1")
        return m
    yield make
    for m in made:
        m.close()


def test_loads_sets_its_prompt_imports_the_map_and_stores_data(mud):
    s = FakeErion()
    m = mud(s)
    assert any(c.startswith("prompt <EK2 ") for c in s.received)
    m.wait(lambda: rooms(m) >= 12435, "community map imported", 30)
    m.wait(lambda: here(m) == "4500", "located from the prompt")
    assert m.lua("return getRoomAreaName(getRoomArea(4500))") == "Snow Spire"
    assert m.lua("return getRoomName(4501)") == "Snow Spire 1st Floor"
    assert m.sql("SELECT count(*) FROM sessions") >= 1
    assert m.sql("SELECT char FROM sessions ORDER BY id DESC LIMIT 1") == "Morbius"
    assert m.sql("SELECT visits FROM rooms_seen WHERE vnum = 4500") >= 1
    m.wait(lambda: "TELL" in s.reports and "MOBDEATH" in s.reports, "MSDP REPORT requests", 15)
    # Mudlet's map window is opened at start (docked right the first time) and 'ek map show' brings it back
    m.wait(lambda: m.sql("SELECT v FROM meta WHERE k = 'map.docked'") == "r", "map window opened and docked")
    assert m.lua("return tostring(closeMapWidget())") == "true", "the map window was showing"
    m.type("ek map show")
    m.wait(lambda: m.lua("return tostring(closeMapWidget())") == "true", "shown again by ek map show")
    no_errors(m)


def test_map_draws_new_rooms_and_walks(mud):
    s = FakeErion()
    s.add_room(990001, "A Hidden Crevice", "Snow Spire", {"w": 4500}, back={"e": 4500} and {})
    s.rooms[4500]["exits"]["e"] = 990001
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("e")
    m.wait(lambda: here(m) == "990001", "new room entered")
    assert m.lua("return getRoomName(990001)") == "A Hidden Crevice"
    assert m.lua("local x, y, z = getRoomCoordinates(990001) local a, b, c = getRoomCoordinates(4500) "
                 "return (x - a) .. ',' .. (y - b) .. ',' .. (z - c)") == "1,0,0"
    assert m.lua("return getRoomExits(4500).east") == "990001"
    assert m.lua("return getRoomExits(990001).west") == "4500"
    m.type("w")
    m.wait(lambda: here(m) == "4500", "back")
    # a refused step ends a walk; a clear path arrives
    target = int(m.lua("return getRoomExits(4501).north or getRoomExits(4501).east or getRoomExits(4501).west"))
    m.type("mgo %d" % target)
    m.wait(lambda: s.vnum == target, "walked there", 20)
    m.wait(lambda: "Arrived" in m.shown(), "arrival told")
    blocked = {"on": True}
    def refuse(cmd, srv):
        if blocked["on"] and cmd in ("s", "south"):
            blocked["on"] = False
            srv.respond("Alas, you cannot go south.")
            return True
        return False
    s.handlers.append(refuse)
    m.type("mgo 4500")
    m.wait(lambda: "Walk stopped: a step was refused" in m.shown(), "refusal stops the walk", 20)
    assert m.lua("return tostring(EK.mapper.walk)") == "nil"
    print("walk commands:", s.received[s.received.index("e"):])
    no_errors(m)


def test_one_action_per_key_nothing_after_a_step_and_nothing_while_you_are_away(mud):
    """Erion's rule 3.3: the kit sends a game action only for a key you pressed, one per press; reading commands only
    in answer to what you did; a walk only walks; nothing while you are away; no setting changes that."""
    s = FakeErion(level=60, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    away = "local A = EK.assist A.key_ts, A.typed_ts, A.any_ts, A.credit, A.read_until = 0, 0, 0, 0, 0 "
    # away from the keyboard: neither an action nor a reading command goes out
    m.lua(away + "azmud.send('get all corpse') azmud.send('score') return 1")
    time.sleep(0.5)
    assert "get all corpse" not in s.received and "score" not in s.received
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'assist_held'") >= 1
    # a key: one action answers it, the second is held; reading answers it too
    m.lua(away + "EK.assist.key() azmud.send('get all corpse') azmud.send('get all') azmud.send('score') return 1")
    m.wait(lambda: "get all corpse" in s.received and "score" in s.received, "one action and a read for the key")
    time.sleep(0.3)
    assert "get all" not in [c.strip() for c in s.received]
    # a save the kit would make is announced and goes out with your next px
    m.lua(away + "azmud.send('rub') return 1")
    m.wait(lambda: "press px" in m.shown(), "announced")
    assert "rub" not in [c.strip() for c in s.received]
    m.type("px")
    m.wait(lambda: "rub" in [c.strip() for c in s.received], "px sends the save")
    # a walk you started: its steps go while you are here, and not once you are away
    r = m.lua("local A, mp = EK.assist, EK.mapper local w0 = mp.walk mp.walk = { user = true } "
              "A.typed_ts = EK.util.now() local a = A.hold('n') "
              + away + "mp.walk = { user = true } local b = A.hold('n') mp.walk = w0 return tostring(a) .. tostring(b)")
    assert r == "falsetrue", r
    # after a step of yours nothing reads for you; after another typed line it may
    r = m.lua(away + "A.touch('n') local a = A.hold('scan') A.touch('quest info') local b = A.hold('quest time') "
              "return tostring(a) .. tostring(b)")
    assert r == "truefalse", r
    # a reading run you started reads on while you are present, and stops once you are away
    r = m.lua(away + "A.any_ts = EK.util.now() A.reading(60) local a = A.hold('lore sword') "
              "A.any_ts = 0 local b = A.hold('lore sword') A.reading(0) return tostring(a) .. tostring(b)")
    assert r == "falsetrue", r
    # no setting stretches the windows: a key 20 s ago gives no action, whatever assist.window says
    m.type("ek set assist.window 99999")
    r = m.lua(away + "A.key_ts, A.credit = EK.util.now() - 20, 1 return tostring(A.hold('get all corpse'))")
    assert r == "true", r
    m.type("ek assist")
    m.wait(lambda: "the kit sends one action for each key you press" in m.shown(), "ek assist explains")
    no_errors(m)

def test_px_picks_the_best_mob_here_tells_what_each_cost_and_gets_you_out(mud):
    s = FakeErion(level=60, pets=((1, 100),))
    s.add_mob(4500, "a snow owl", "owl", 200, level=60, desc="A snow owl perches on a ledge.")
    s.add_mob(4500, "a frost giant", "giant", 200, level=61, desc="A frost giant guards the stairs.")
    s.add_mob(4500, "a gnome toddler", "toddler", 50, level=2, desc="A gnome toddler wriggles across the floor.")
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("look")
    m.wait(lambda: m.lua("local e = EK.hunt.mobs[4500] return tostring(e and #e.list)") == "3", "room read")
    # the giant killed you an hour ago: left out; the toddler is under your window; the owl it is
    m.lua("EK.db.insert('deaths', EK.state.base({ room = 4500, area = 'Snow Spire', killer = 'a frost giant', line = 'x' })) return 1")
    m.type("px ?")
    m.wait(lambda: "px would open on: a snow owl" in m.shown(), "assessment shown")
    shown = m.shown()
    assert "killed you in the last day" in shown and "more than 10 below you, no experience" in shown, shown[-1500:]
    m.lua("EK.settings.set('px.upkeep', 'off') return 1")
    m.type("px")
    m.wait(lambda: any(c.endswith(" owl") and (c.startswith("order all kill") or c.startswith("cast")) for c in s.received), "opened on the owl")
    assert not any("giant" in c or "toddler" in c for c in s.received), [c for c in s.received if "kill" in c or "cast" in c]
    assert "picked a snow owl" in m.shown()
    # each press in the fight says where the race stands; a line after it
    for _ in range(25):
        if m.sql("SELECT count(*) FROM kills WHERE mob = 'a snow owl'") == 1:
            break
        m.type("px")
        time.sleep(0.6)
    m.wait(lambda: m.sql("SELECT count(*) FROM kills WHERE mob = 'a snow owl'") == 1, "owl killed", 30)
    m.wait(lambda: "px: a snow owl dead in" in m.shown(), "fight summary")
    # out of a fight, px out recalls
    m.type("px out")
    m.wait(lambda: "recall" in s.received, "recalled")
    no_errors(m)


def test_px_adds_decay_where_doom_goes_at_95(mud):
    s = FakeErion(level=95)
    s.add_mob(4500, "an ancient treant", "treant", 600)
    m = mud(s)
    m.type("ek set px.summon off")
    m.type("px treant")
    presses(m, s, lambda: "cast 'decay' treant" in s.received, what="opener")
    time.sleep(1)
    i = s.received.index("order all kill treant")
    assert "cast 'decay' treant" in s.received[i:i + 7], s.received[i:i + 7]
    assert s.received.index("cast 'doom' treant") < s.received.index("cast 'decay' treant")
    assert s.received.count("cast 'decay' treant") == 1
    no_errors(m)


def test_px_runs_the_fight_and_raises_from_the_corpse(mud):
    s = FakeErion(level=90)
    s.add_mob(4500, "an ancient treant", "treant", 600)
    m = mud(s)
    m.type("ek set px.summon off")          # the golem comes before any raise (0.9.29); this test is about the raise
    m.type("px treant")
    presses(m, s, lambda: "cast 'energy drain' treant" in s.received, what="opener")
    # one action a press: the pets first, then doom before the first nuke
    i = s.received.index("order all kill treant")
    assert s.received[i + 1] == "cast 'doom' treant", s.received[i:i + 6]
    assert s.received.index("cast 'doom' treant") < s.received.index("cast 'energy drain' treant")
    for _ in range(25):
        if s.fighting is None and "an ancient treant" not in str([x.name for x in s.mobs.get(4500, [])]):
            break
        m.type("px")
        time.sleep(0.6)
    m.wait(lambda: m.sql("SELECT count(*) FROM kills WHERE mob = 'an ancient treant'") == 1, "kill stored")
    assert m.sql("SELECT outcome FROM fights") == "kill"
    assert s.received.count("cast 'doom' treant") == 1
    # doom only where it pays: a long or first fight, a mob that hurt you before, or
    # a fight going badly; not a quick easy one
    m.lua("local c = EK.state.char "
          "for i = 1, 3 do EK.db.exec(string.format(\"INSERT INTO fights (char, start, stop, mob, outcome, kills) VALUES ('%s', %d, %d, 'a quick rat', 'kill', 1)\", c, 1000 + i * 100, 1003 + i * 100)) end "
          "for i = 1, 3 do EK.db.exec(string.format(\"INSERT INTO fights (char, start, stop, mob, outcome, kills) VALUES ('%s', %d, %d, 'a placid sheep', 'kill', 1)\", c, 2000 + i * 100, 2009 + i * 100)) end "
          "for i = 1, 3 do EK.db.exec(string.format(\"INSERT INTO fights (char, start, stop, mob, outcome, kills, hp_start, hp_min, hp_max) VALUES ('%s', %d, %d, 'a mean goat', 'kill', 1, 1000, 600, 1000)\", c, 3000 + i * 100, 3009 + i * 100)) end "
          "for i = 1, 3 do EK.db.exec(string.format(\"INSERT INTO fights (char, start, stop, mob, outcome, kills) VALUES ('%s', %d, %d, 'a slow ox', 'kill', 1)\", c, 4000 + i * 100, 4030 + i * 100)) end "
          "EK.tactics.expect_cache = {} EK.tactics.hard_cache = {} return 1")
    assert m.lua("return tostring(EK.tactics.doom_wanted('a quick rat'))") == "false"
    assert m.lua("return tostring(EK.tactics.doom_wanted('a placid sheep'))") == "false"
    assert m.lua("return tostring(EK.tactics.doom_wanted('a placid sheep', nil, true))") == "true"
    assert m.lua("return tostring(EK.tactics.doom_wanted('a mean goat'))") == "true"
    assert m.lua("return tostring(EK.tactics.doom_wanted('a slow ox'))") == "true"
    assert m.lua("return tostring(EK.tactics.doom_wanted('a never seen mob'))") == "true"
    # decay (95) follows the same rule with its own setting, px.decay
    assert m.lua("return tostring(EK.tactics.doom_wanted('a quick rat', nil, nil, 'px.decay'))") == "false"
    assert m.lua("return tostring(EK.tactics.doom_wanted('a mean goat', nil, nil, 'px.decay'))") == "true"
    m.lua("EK.settings.set('px.decay', 'always') return 1")
    assert m.lua("return tostring(EK.tactics.doom_wanted('a quick rat', nil, nil, 'px.decay'))") == "true"
    m.lua("EK.settings.set('px.decay', 'off') return 1")
    assert m.lua("return tostring(EK.tactics.doom_wanted('a mean goat', nil, nil, 'px.decay'))") == "false"
    m.lua("EK.settings.reset('px.decay') return 1")
    presses(m, s, lambda: "cast 'summon mage' corpse" in s.received, what="raise from the fresh corpse")
    m.wait(lambda: "=mage" in (m.sql("SELECT v FROM meta WHERE k = 'pets:Morbius'") or ""), "pet kind kept")
    # death aura on each pet between fights, renewed after the aura's length read from 'aff'
    r = m.lua("local T, P, H = EK.tactics, EK.pets, EK.hunt local lv, nm = P.live, P.names "
              "P.live = function() return { { id = 1, pct = 100 }, { id = 2, pct = 100 } } end P.names = { [1] = 'Bob', [2] = 'Ann' } "
              "local has, pct = EK.necro.has, EK.necro.pct['death aura'] EK.necro.has = function(sp) return true end EK.necro.pct['death aura'] = 80 "
              "T.pet_aura, T.pet_aura_try = {}, {} "
              "local a1 = T.pet_aura_act() "
              "T.on_pet_aura_answer({ 'A dark aura surrounds Bob.' }, { command = a1.cmd }) "
              "local a2 = T.pet_aura_act() "
              "T.on_pet_aura_answer({ 'Ann is not undead.' }, { command = a2.cmd }) "
              "local a3 = T.pet_aura_act() "
              "H.on_aff({ 'death aura           L.' .. EK.state.cur.level .. '  : resistance to damage +10% (1:10:24)' }) "
              "local secs = EK.db.one(\"SELECT v FROM meta WHERE k = 'aura_secs'\") "
              "P.live, P.names, EK.necro.has, EK.necro.pct['death aura'] = lv, nm, has, pct "
              "return a1.cmd .. '|' .. a2.cmd .. '|' .. tostring(a3) .. '|' .. tostring(secs and secs.v)")
    assert r == "cast 'death aura' 1.pet|cast 'death aura' 2.pet|nil|4224", r
    no_errors(m)


def test_comms_lore_and_reload(mud):
    s = FakeErion()
    m = mud(s)
    s.push("Zed tells you, 'hello there'")
    m.wait(lambda: m.sql("SELECT count(*) FROM comms WHERE who = 'Zed'") == 1, "tell stored")
    # Mudlet keeps comms in the main feed (comms.lua C.window and C.init): no Comms window is made
    assert m.lua("return tostring(azmud.host.windows['Comms'])") != "true"
    m.type("lore staff")
    m.wait(lambda: m.sql("SELECT count(*) FROM items") == 1, "lore stored")
    name, raw, item_id = (m.sql("SELECT name FROM items"), m.sql("SELECT raw FROM items"), m.sql("SELECT id FROM items"))
    h = 0xcbf29ce484222325
    for b in (name + "\0" + raw).encode("utf-8"):
        h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    assert item_id == h & 0xFFFFFFFFFFFFF, "Lua 5.1 hash equals azMUD's (Lua 5.4) hash"
    ntrig = m.lua("return #azmud.host.triggers")
    m.type("ek reload")
    m.wait(lambda: m.shown().count(LOADED) >= 2, "reloaded")
    assert m.lua("return #azmud.host.triggers") == ntrig
    # after a reload every line is still handled once: one prompt, one count; one 'px', one command
    before = int(m.lua("return EK.prompt.count"))
    s.respond()
    m.wait(lambda: int(m.lua("return EK.prompt.count")) > before, "prompt after reload")
    time.sleep(0.5)
    assert int(m.lua("return EK.prompt.count")) == before + 1
    sent = len(s.received)
    m.type("ek reload")
    m.wait(lambda: m.shown().count(LOADED) >= 3, "reloaded twice")
    m.type("rt somewhere")
    m.wait(lambda: "runto somewhere" in s.received, "alias after two reloads")
    time.sleep(0.5)
    assert s.received[sent:].count("runto somewhere") == 1
    s.push("Zed tells you, 'again'")
    m.wait(lambda: m.sql("SELECT count(*) FROM comms WHERE who = 'Zed'") == 2, "second tell stored once")
    time.sleep(1)
    assert m.sql("SELECT count(*) FROM comms WHERE who = 'Zed'") == 2
    no_errors(m)


def test_existing_azmud_database_carries_over(mud, tmp_path):
    db = tmp_path / "erionkit.db"
    con = sqlite3.connect(db)
    con.execute("CREATE TABLE settings (k TEXT PRIMARY KEY, v TEXT)")
    con.execute("INSERT INTO settings VALUES ('px.pets', 'assist')")
    con.execute("CREATE TABLE mobs (name TEXT PRIMARY KEY, area TEXT, level INTEGER, resists TEXT, vulns TEXT, immunes TEXT,"
                " skills TEXT, spells TEXT, offense TEXT, undead INTEGER, raw TEXT, first_seen REAL, last_seen REAL)")
    con.execute("INSERT INTO mobs (name, resists, vulns, immunes, undead) VALUES ('a fire imp', 'fire', 'cold', '', 0)")
    con.commit(); con.close()
    s = FakeErion(level=151)
    s.add_mob(4500, "a fire imp", "imp", 5000)
    m = mud(s, db=str(db))
    assert m.lua("return EK.settings.get('px.pets')") == "assist"
    m.type("px imp")
    presses(m, s, lambda: "cast 'lich touch' imp" in s.received, what="profile from the carried-over database")
    # px.pets assist: you open, your pets follow by themselves
    assert "order all kill imp" not in s.received or \
        s.received.index("cast 'lich touch' imp") < s.received.index("order all kill imp"), "assist: you open"
    no_errors(m)


def test_sunburn_while_asleep_is_announced_and_px_wakes_you_then_casts_sun_dome(mud):
    s = FakeErion()
    m = mud(s)
    m.type("sleep")
    m.wait(lambda: getattr(s, "sleeping", False), "asleep")
    start = len(s.received)
    s.push("The light sears your skin!")
    m.wait(lambda: "px wakes you, the next px casts sun dome" in m.shown(), "announced")
    time.sleep(0.5)
    assert s.received[start:] == [], "nothing is sent for you"
    m.type("px")
    m.wait(lambda: "wake" in s.received[start:], "px wakes you")
    m.type("px")
    m.wait(lambda: "cast 'sun dome'" in s.received[start:], "the next px casts")
    time.sleep(0.3)
    assert s.received[start:] == ["wake", "cast 'sun dome'"], s.received[start:]
    # a lost cast: px casts it again; more than 5 in a minute and the kit stops offering it
    start = len(s.received)
    s.push("You lost your concentration while trying to cast 'sun dome'.")
    m.wait(lambda: "px casts it again" in m.shown(), "lost cast announced")
    m.type("px")
    m.wait(lambda: s.received[start:] == ["cast 'sun dome'"], "recast by px")
    for _ in range(6):
        s.push("You lost your concentration while trying to cast 'sun dome'.")
    m.wait(lambda: "5 lost casts in a minute" in m.shown(), "capped")
    no_errors(m)

def test_px_reads_full_battle_output_skips_weak_spells_and_learns_pets_assist(mud):
    s = FakeErion(level=30)
    s.verbose = True
    owl = s.add_mob(4500, "a snow owl", "owl", 5000, level=30)
    m = mud(s)
    m.lua("EK.db.upsert('spells_known', { char = 'Morbius', spell = 'curse', pct = 7, ok = 1, ts = 0 }, {'char','spell'}, 'pct = excluded.pct') "
          "EK.db.flush() EK.necro.pct.curse = 7 return true")
    # an aggressive mob starts the fight and a pet hits it before anything was ordered
    s.fighting = owl
    s.push(*s.round("claw", 10))
    time.sleep(0.3)
    s.push(*s.round("claw", 10))
    m.wait(lambda: m.lua("return tostring(EK.tactics.pets_auto)") == "true", "pets assist by themselves")
    start = len(s.received)
    m.type("px")
    m.wait(lambda: len(s.received) > start, "a round")
    time.sleep(0.5)
    sent = s.received[start:]
    assert not any(c.startswith("order") for c in sent), sent
    assert not any("curse" in c for c in sent), "curse at 7% is left out"
    s.fighting = None
    owl.hp = 0
    s.mobs[4500].remove(owl)
    s.respond()
    m.wait(lambda: m.sql("SELECT count(*) FROM fights") >= 1, "fight stored")
    m.wait(lambda: (m.sql("SELECT count(*) FROM fight_damage WHERE actor = 'you'") or 0) >= 1, "your damage recorded")
    assert m.sql("SELECT sum(total) FROM fight_damage WHERE target = 'you'") >= 40
    assert m.sql("SELECT count(*) FROM fight_damage WHERE actor = 'A billy goat'") == 1
    no_errors(m)


def test_px_upkeep_reads_limbo_from_the_prompt_feeds_pets_and_follows_undead_mastery(mud):
    s = FakeErion(level=21, pets=((1, 40), (2, 100), (3, 100)))
    s.cap = 3
    s.limbo_in_prompt = True
    s.pet_names = {1: "a snow owl", 2: "a cave bat", 3: "a frost wolf"}
    s.add_mob(4500, "a frost troll", "troll", 200, level=21)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # undead mastery 40%: 1 + 2 pets
    m.lua("EK.necro.pct['undead mastery'] = 40 return true")
    assert m.lua("return tostring(EK.pets.cap())") == "3"
    m.type("ek set pets.spares 0")
    for _ in range(25):
        if not any(x.name == "a frost troll" for x in s.mobs.get(4500, [])):
            break
        m.type("px troll" if s.fighting is None else "px")
        time.sleep(0.4)
    m.wait(lambda: m.sql("SELECT count(*) FROM kills WHERE mob = 'a frost troll'") == 1, "kill stored")
    # at the limit, no spares wanted: the hurt pet eats the corpse
    start = len(s.received)
    m.type("px")
    m.wait(lambda: "order 1.pet eat corpse" in s.received[start:], "hurt pet fed")
    assert not any(c.startswith("get corpse") or "animate" in c for c in s.received[start:])
    # a pet shown at 0% out of combat is in Limbo: faded, then its place is free
    s.pets = [p for p in s.pets if p[0] != 3]
    s.limbo[3] = "a frost wolf"
    s.respond()
    m.wait(lambda: m.lua("return tostring(EK.pets.limbo[3] ~= nil)") == "true", "Limbo seen on the prompt")
    start = len(s.received)
    m.type("px")
    m.wait(lambda: "pet fade 3" in s.received[start:], "faded")
    m.wait(lambda: m.lua("return tostring(EK.pets.limbo[3])") == "nil", "fade answered")
    assert m.lua("return tostring(EK.pets.full())") == "false"
    no_errors(m)


def test_eats_the_carried_corpse_first_and_never_carries_a_second(mud):
    s = FakeErion(level=21, pets=((1, 100), (2, 100), (3, 100)))
    s.cap = 3
    s.inv = [{"mob": "a snow owl", "preserved": False}]
    s.hp = 1000
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.necro.pct['undead mastery'] = 50 return true")

    def kill(name):
        s.add_mob(4500, name, "troll", 200, level=21)
        for _ in range(25):
            if not any(x.name == name for x in s.mobs.get(4500, [])):
                break
            m.type("px troll" if s.fighting is None else "px")
            time.sleep(0.4)
        m.wait(lambda: s.fighting is None and not any(x.name == name for x in s.mobs.get(4500, [])), name + " dead")
        # the corpse is noted, or a px pressed as it died already took it (get corpse)
        m.wait(lambda: m.lua("local c = EK.tactics.corpses[4500] return tostring(c and c.n or 0)") != "0"
               or any(x.get("mob") == name for x in s.inv), "corpse noted")

    def px_until(cond, what):
        for _ in range(8):
            if cond():
                return
            m.type("px")
            time.sleep(0.5)
        m.wait(cond, what)

    kill("a frost troll")
    start = len(s.received)
    # hp 66%: the kit learns what you carry, eats the owl you carry, then the troll here
    px_until(lambda: s.received[start:].count("eat corpse") >= 2, "two meals")
    sent = s.received[start:]
    assert sent.index("inventory search corpse") < sent.index("eat corpse")
    assert s.inv == [] and s.corpses.get(4500, 0) == 0, "the carried owl, then the troll"
    assert not any(c == "get corpse" for c in sent), "nothing picked up while you carried one"
    # full health, at the pet limit, nothing carried: the next corpse is kept (and preserved); a second is not
    s.hp = s.maxhp
    kill("a cave troll")
    px_until(lambda: any(c.startswith("cast 'preserve'") for c in s.received), "spare kept and preserved")
    assert len(s.inv) == 1 and s.inv[0]["mob"] == "a cave troll"
    kill("a hill troll")
    start = len(s.received)
    for _ in range(3):
        m.type("px")
        time.sleep(0.4)
    assert "get corpse" not in s.received[start:], "never a second corpse beside the one you carry"
    assert len(s.inv) == 1
    # too full to eat: no more tries for a while
    s.too_full = True
    s.hp = 1000
    start = len(s.received)
    px_until(lambda: "eat corpse" in s.received[start:], "tries to eat")
    time.sleep(0.5)
    for _ in range(3):
        m.type("px")
        time.sleep(0.4)
    assert s.received[start:].count("eat corpse") == 1, s.received[start:]
    no_errors(m)


def test_ethereal_bind_heals_you_and_your_pets_between_and_during_fights(mud):
    s = FakeErion(level=22, pets=((1, 50), (2, 100)))
    s.hp = 900
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    start = len(s.received)
    for _ in range(25):
        m.type("px")
        time.sleep(0.5)
        if "cast 'ethereal bind' 1.pet" in s.received[start:]:
            break
    sent = s.received[start:]
    assert sent[:2] == ["cast 'ethereal bind'", "cast 'ethereal bind'"], sent
    assert s.hp >= 0.85 * s.maxhp
    assert "cast 'ethereal bind' 1.pet" in sent, "then the pet under 80%"
    # in a fight, under 45% hp with no energy drain yet
    owl = s.add_mob(4500, "a snow owl", "owl", 5000, level=22)
    s.fighting = owl
    s.hp = 600
    s.push(*s.round("claw", 10))
    start = len(s.received)
    presses(m, s, lambda: "cast 'ethereal bind'" in s.received[start:], n=4, what="heals you in the fight")
    # out of the fight with a corpse here: the corpse heals you, not ethereal bind
    s.fighting = None
    s.mobs[4500].remove(owl)
    s.corpses[4500] = 1
    s.hp = 900
    s.respond()
    m.wait(lambda: m.lua("return tostring(EK.state.fighting())") == "false", "fight over")
    m.lua("EK.necro.pct['undead mastery'] = 20 return true")   # at your pet limit (2): nothing to raise
    m.lua("EK.tactics.corpses[4500] = { n = 1, mob = 'a snow owl', ts = EK.util.now() } return true")
    start = len(s.received)
    for _ in range(4):
        m.type("px")
        time.sleep(0.5)
        if "eat corpse" in s.received[start:]:
            break
    sent = s.received[start:]
    assert "eat corpse" in sent, sent
    assert "cast 'ethereal bind'" not in sent[:sent.index("eat corpse")], sent
    no_errors(m)


def test_sun_dome_is_recast_when_the_dome_ends(mud):
    s = FakeErion(level=22)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    start = len(s.received)
    s.push("The sun is no longer blocked by a dome.")
    m.wait(lambda: "Your sun dome ended: px casts sun dome." in m.shown(), "announced")
    time.sleep(0.3)
    assert "cast 'sun dome'" not in s.received[start:], "nothing is cast for you"
    m.type("px")
    m.wait(lambda: "cast 'sun dome'" in s.received[start:], "px recasts it")
    # once per 20 s: the burn right after it does not cast again
    s.push("The light sears your skin!")
    time.sleep(1)
    assert s.received[start:].count("cast 'sun dome'") == 1
    no_errors(m)


def _px_kill(m, s, name, kw):
    for _ in range(25):
        if not any(x.name == name for x in s.mobs.get(s.vnum, [])):
            break
        m.type(("px " + kw) if s.fighting is None else "px")
        time.sleep(0.4)
    m.wait(lambda: s.fighting is None and not any(x.name == name for x in s.mobs.get(s.vnum, [])), name + " dead")
    # the corpse is noted, or a px pressed as it died already raised it (its chores: get corpse, animate)
    m.wait(lambda: m.lua("local c = EK.tactics.corpses[%d] return tostring(c and c.n or 0)" % s.vnum) != "0"
           or m.sql("SELECT count(*) FROM kills WHERE mob = '%s'" % name.replace("'", "''")) > 0, "corpse noted")


def test_live_answers_city_limits_answer_queue_eating_and_blind_fights(mud):
    s = FakeErion(level=22, pets=((1, 100),))
    s.no_animate_areas.add("Snow Spire")
    s.add_mob(4500, "a frost troll", "troll", 200, level=22)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    _px_kill(m, s, "a frost troll", "troll")
    start = len(s.received)
    for _ in range(25):
        if "cast 'animate' corpse" in s.received[start:]:
            break
        m.type("px")
        time.sleep(0.5)
    # "The mayor does not allow animating the dead in the city limits.": this room, not this corpse or the whole area
    # (live: one room of Kyeldor Zoo refused, the rest of the zoo allowed it)
    m.wait(lambda: m.lua("return tostring(EK.pets.noraise[4500])") == "true", "no raising here")
    assert m.sql("SELECT count(*) FROM meta WHERE k = 'noraiseroom:4500'") == 1
    assert m.sql("SELECT count(*) FROM meta WHERE k LIKE 'raisefail:%'") == 0
    s.add_mob(4500, "a cave troll", "troll", 200, level=22)
    _px_kill(m, s, "a cave troll", "troll")
    start = len(s.received)
    for _ in range(3):
        m.type("px")
        time.sleep(0.4)
    assert not any("animate" in c for c in s.received[start:]), s.received[start:]
    # a command sent while a spell's answer is still due gets its own answer
    m.type("cast 'ethereal bind'")
    m.type("pets")
    m.wait(lambda: m.sql("SELECT count(*) FROM captures WHERE kind = 'roster' AND raw LIKE '[1:%'") == 1, "pets answer paired")
    assert m.lua("return tostring(EK.pets.levels[1])") == "22"
    # nothing to eat: not a reason to stop eating
    s.corpses[4500] = 0
    s.inv = []
    m.type("eat corpse")
    m.wait(lambda: m.sql("SELECT count(*) FROM captures WHERE kind = 'eat' AND raw LIKE '%do not have%'") == 1, "answer")
    assert m.lua("return tostring(EK.tactics.no_eat)") == "0"
    # blinded in a fight: still one fight
    s.add_mob(4500, "a snow owl", "owl", 600, level=22)
    m.type("px owl")
    presses(m, s, lambda: s.fighting is not None, n=4, what="fighting")
    s.blind = True
    s.push("You are blinded!", "Someone's claw hits you. [36] [slash]", "A billy goat's bite injures Someone. [45]")
    time.sleep(0.5)
    s.blind = False
    for _ in range(30):
        if s.fighting is None:
            break
        m.type("px")
        time.sleep(0.4)
    assert s.fighting is None, "owl killed"
    m.wait(lambda: m.sql("SELECT count(*) FROM fights WHERE mob = 'a snow owl'") >= 1, "fight stored")
    time.sleep(1)
    assert m.sql("SELECT count(*) FROM fights WHERE mob IS NULL") == 0
    assert m.sql("SELECT count(*) FROM fights WHERE mob = 'a snow owl'") == 1
    no_errors(m)


def test_ethereal_bind_stops_when_it_does_not_heal(mud):
    s = FakeErion(level=22, pets=((1, 100),))
    s.bind_heal = 0
    s.hp = 900
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    for _ in range(6):
        m.type("px")
        time.sleep(0.5)
    assert s.received.count("cast 'ethereal bind'") == 2, s.received
    assert "healed only 0% twice" in m.shown()
    no_errors(m)


def test_every_mob_that_hit_you_in_a_fight_you_died_in_is_left_out(mud):
    s = FakeErion(level=80, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # every mob that hit you in a fight you died in is left out, not only the one you fought (live)
    r = m.lua("local t = EK.util.now() - 60 "
              "EK.db.exec(string.format(\"INSERT INTO fights (id, char, start, stop, mob, outcome, level) VALUES (777001, '%s', %d, %d, 'the canyon traveller', 'death', 22)\", EK.state.char, t, t + 10)) "
              "EK.db.exec(\"INSERT INTO fight_damage (fight, actor, ability, target, hits) VALUES (777001, 'The Will-o-the-Wisp', 'magic', 'you', 3)\") "
              "EK.hunt.load_danger() local c = EK.state.cur local lv = c.level c.level = 22 "
              "local a = tostring(EK.hunt.dangerous('the will-o-the-wisp')) c.level = lv return a")
    assert r == "true", r
    no_errors(m)

def test_refused_moves_are_logged_and_a_dead_exit_is_locked(mud):
    s = FakeErion(level=22, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    del s.rooms[4500]["exits"]["d"]          # the map has 'down' from the entrance; the game refuses it
    for _ in range(3):
        m.type("d")
        time.sleep(0.6)
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'move_refused' AND detail = '4500:d'") == 3, "logged")
    m.wait(lambda: m.lua("return tostring(hasExitLock(4500, 'd'))") == "true", "locked on the map")
    m.type("ek map refused")
    m.wait(lambda: "4500:d" in m.shown(), "listed")
    no_errors(m)


def test_a_recast_buffs_own_wearoff_line_is_not_a_wearoff(mud):
    # live: 'cast fast study' while it was on you printed "You are no longer learning quite as rapidly." and the kit
    # cast it again on every answer (245 casts in 50 s)
    s = FakeErion(level=22, pets=((1, 100),))
    s.active_buffs = {"fast study", "beginners luck", "death guard"}
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    s.push("You are no longer learning quite as rapidly.")
    s.active_buffs.discard("fast study")
    time.sleep(0.5)
    m.type("px")
    m.wait(lambda: s.buff_casts.get("fast study", 0) == 1, "recast once")
    # Erion's 'buff self' refreshes the lot: each prints its wear-off line
    m.type("buff self")
    s.push(*[BUFF_WEAROFF[b] for b in ("fast study", "beginners luck", "death guard")])
    for _ in range(8):
        m.type("px")
        time.sleep(0.4)
    assert s.buff_casts == {"fast study": 1}, s.buff_casts
    no_errors(m)


def test_summon_warrior_by_practice_and_level_and_hands_for_runners(mud):
    s = FakeErion(level=25, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # 1% practiced: no warrior yet (help: one at 50%)
    m.lua("EK.necro.pct['summon warrior'] = 1 return true")
    assert m.lua("return tostring(EK.tactics.kind_cap({ spell = 'summon warrior', kind = 'warrior', max = 4 }))") == "0"
    m.lua("EK.necro.pct['summon warrior'] = 65 return true")
    assert m.lua("return tostring(EK.tactics.kind_cap({ spell = 'summon warrior', kind = 'warrior', max = 4 }))") == "2"

    def raise_after_kill(name, level):
        s.add_mob(4500, name, "beast", 200, level=level)
        m.lua("EK.db.upsert('mob_lines', { body = 'x" + name + "', name = '" + name + "', level = " + str(level) +
              " }, { 'body' }, 'level = excluded.level') return true")
        start = len(s.received)
        _px_kill(m, s, name, "beast")
        for _ in range(25):
            m.type("px")
            time.sleep(0.5)
            if any(c.startswith("cast 'summon warrior'") or c.startswith("cast 'animate'") for c in s.received[start:]):
                break
        return [c for c in s.received[start:] if c.startswith("cast '")]

    # a level-25 corpse: a warrior at 25 or an animated pet at 25: the warrior (bash, resists)
    sent = raise_after_kill("a bone beast", 25)
    assert "cast 'summon warrior' corpse" in sent, sent
    # a level-27 corpse: animate keeps 27, a warrior would be 25
    sent = raise_after_kill("a tall beast", 27)
    assert not any("summon warrior" in c for c in sent), sent
    # a level-22 corpse: under the warrior's level 25, animate only
    sent = raise_after_kill("a small beast", 22)
    assert not any("summon warrior" in c for c in sent), sent
    # a mob that ran away gets hands of the dead once it is under 60%
    s.push("A slippery eel flees east.")
    m.wait(lambda: m.lua("return tostring(EK.tactics.escapes['a slippery eel'])") == "1", "runner learned")
    eel = s.add_mob(4500, "a slippery eel", "eel", 5000, level=25)
    m.type("px eel")
    presses(m, s, lambda: s.fighting is not None, n=4, what="fighting")
    eel.hp = 2000
    start = len(s.received)
    for _ in range(4):
        m.type("px")
        time.sleep(0.6)
        if "cast 'hands of the dead'" in s.received[start:]:
            break
    assert "cast 'hands of the dead'" in s.received[start:]
    assert s.received.count("cast 'hands of the dead'") == 1
    no_errors(m)


def test_lifesaver_flees_recalls_when_the_flee_fails_and_px_warns_about_the_mob(mud):
    s = FakeErion(level=25, pets=((1, 100),))
    s.add_mob(4500, "a crystal dragon", "dragon", 50000, level=29, dmg=int(s.maxhp * 0.3))
    s.flee_fails = 1
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek set px.bind_fight 0")
    m.type("ek set px.panic 0")
    # 30% a round: 70, 40, 10 -> under 20% the kit says FLEE and your next px flees; the flee fails ("PANIC! You
    # couldn't escape!"): the next px recalls; there, the next one calls the pets
    for _ in range(25):
        if "flee" in s.received:
            break
        m.type("px dragon" if s.fighting is None else "px")
        time.sleep(0.5)
    m.wait(lambda: "flee" in s.received, "lifesaver flees", 10)
    assert "press px to flee" in m.shown()
    presses(m, s, lambda: "recall" in s.received, n=4, what="recall after the failed flee")
    assert s.received.index("recall") > s.received.index("flee")
    m.wait(lambda: s.vnum == 4499, "recalled")
    presses(m, s, lambda: "petcall" in s.received[s.received.index("recall"):], n=4, what="pets called")
    assert s.hp > 0
    # px on that mob again: a warning first, the fight on a second press
    m.wait(lambda: m.sql("SELECT count(*) FROM fights WHERE mob = 'a crystal dragon'") == 1, "fight stored")
    start = len(s.received)
    m.type("px dragon")
    m.wait(lambda: "took you down to" in m.shown(), "warned")
    time.sleep(0.5)
    assert not any(c.startswith("cast") or c.startswith("order") for c in s.received[start:]), s.received[start:]
    m.type("px dragon")
    m.wait(lambda: any(c.startswith("cast") or c.startswith("order") for c in s.received[start:]), "second press fights")
    no_errors(m)


def test_dismiss_by_name_gap_from_the_pets_list_room_marks_wake_on_move_and_clean_refusals(mud):
    s = FakeErion(level=25, pets=((1, 100), (2, 100), (3, 100), (4, 100)))
    s.pet_names = {1: "a watchful lioness", 2: "a lazy lion", 3: "a crystal dragon", 4: "an emerald dragon"}
    s.pet_levels = {1: 30, 2: 29, 3: 29, 4: 29}
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("pets")
    m.wait(lambda: m.lua("return tostring(EK.pets.names[4])") == "an emerald dragon", "names read")
    # a word only that pet has; "lion" would also name the lioness
    assert m.lua("return EK.pets.dismiss_cmd(1)") == "dismiss lioness confirm"
    assert m.lua("return EK.pets.dismiss_cmd(2)") == "dismiss lazy confirm"
    assert m.lua("return EK.pets.dismiss_cmd(3)") == "dismiss crystal confirm"
    assert m.lua("return EK.pets.dismiss_cmd(4)") == "dismiss emerald confirm"
    # a level-30 pet at level 25: animate reaches 5 levels up
    assert m.lua("return tostring(EK.pets.gap.ok)") == "5"
    m.type("dismiss lazy confirm")
    m.wait(lambda: m.lua("return tostring(EK.pets.names[2])") == "nil", "the dismissed pet forgotten")
    assert m.lua("return tostring(EK.pets.names[1])") == "a watchful lioness"
    # area-wide no-raise marks from older versions are dropped
    m.lua("EK.db.upsert('meta', { k = 'noraise:Snow Spire', v = '1' }, { 'k' }, 'v = excluded.v') EK.pets.load() return 1")
    assert m.sql("SELECT count(*) FROM meta WHERE k LIKE 'noraise:%'") == 0
    assert m.lua("return tostring(EK.pets.raise_allowed())") == "true"
    # a move while asleep: the kit says to wake first; it sends nothing itself
    d = sorted(s.rooms[4500]["exits"])[0]
    m.type("sleep")
    time.sleep(0.5)
    m.type(d)
    m.wait(lambda: "You are asleep: 'wake' first." in m.shown(), "told to wake", 10)
    time.sleep(0.5)
    i = s.received.index("sleep")
    assert s.received[i:].count(d) == 1 and "wake" not in s.received[i:], s.received[i:]
    m.type("wake")
    # only "Alas, you cannot go ..." counts toward locking an exit; older wrong locks are undone
    for _ in range(3):
        m.lua("EK.mapper.refused(4500, 'n', { text = { 'You consume the corpse of a rat.' } }) return 1")
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'move_refused' AND detail = '4500:n'") == 0
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'move_unclear' AND detail = '4500:n'") == 3
    # (after the map's start-up repairs, 2 s in, which undo locks with no refusals on record: a race in a 3 s test)
    m.wait(lambda: m.sql("SELECT count(*) FROM meta WHERE k = 'migr:refused070'") == 1, "start-up repairs done", 15)
    m.lua("for i = 1, 3 do EK.events.record('move_refused', '4500:%s', 'A snow owl turns blue and shivers.') end "
          "EK.db.flush() lockExit(4500, '%s', true) return 1" % (d, d))
    assert m.lua("return tostring(hasExitLock(4500, '%s'))" % d) == "true"
    m.lua("EK.db.exec(\"DELETE FROM meta WHERE k = 'migr:refused070'\") EK.mapper.fix_refused_locks() return 1")
    assert m.lua("return tostring(hasExitLock(4500, '%s'))" % d) == "false"
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'move_refused'") == 0
    no_errors(m)


def test_px_feeds_once_hurt_and_not_on_bloodless_mobs(mud):
    s = FakeErion(level=25, pets=((1, 100),))
    cougar = s.add_mob(4500, "a black cougar", "cougar", 3000, level=25, dmg=int(s.maxhp * 0.08))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek set px.autofeed off")      # px's own choices here; auto-feed has its own test
    # a race skill: px uses it only once the 'prac' list has shown it (live: "Feed : 49%   15")
    m.type("ek px cougar")
    time.sleep(0.5)
    assert m.lua("return tostring(EK.necro.has('feed'))") == "false"
    m.lua("EK.necro.on_spells({ 'Feed                     : 49%   15' }) return 1")
    assert m.lua("return tostring(EK.necro.has('feed'))") == "true"
    assert m.lua("return tostring(EK.necro.pct.feed)") == "49"
    # full health: the nuke opens as before
    m.type("px cougar")
    presses(m, s, lambda: any(c.startswith("cast 'chill touch' cougar") for c in s.received), n=4, what="opener")
    assert not s.feeds
    # hurt: feed (help feed: wounds, may daze, heals)
    for _ in range(25):
        if s.feeds:
            break
        time.sleep(0.4)
        m.type("px")
    m.wait(lambda: "feed cougar" in s.feeds, "feeds once hurt")
    assert "feed cougar" in s.received
    s.fighting = None
    s.mobs[4500].remove(cougar)
    s.push("A black cougar leaves north.")
    time.sleep(1)
    # a mob without blood: Erion refuses, the kit remembers it and casts the nuke instead
    skel = s.add_mob(4500, "a rattling skeleton", "skeleton", 3000, level=25, dmg=int(s.maxhp * 0.08))
    skel.nofeed = True
    s.hp = int(s.maxhp * 0.8)
    m.type("px skeleton")
    presses(m, s, lambda: any(c.startswith("cast 'chill touch' skeleton") for c in s.received), n=4, what="opener 2")
    for _ in range(25):
        if "feed skeleton" in s.feeds:
            break
        time.sleep(0.4)
        m.type("px")
    m.wait(lambda: m.sql("SELECT count(*) FROM meta WHERE k = 'nofeed:a rattling skeleton'") == 1, "remembered")
    n = len(s.feeds)
    start = len(s.received)
    for _ in range(3):
        time.sleep(0.5)
        m.type("px")
    m.wait(lambda: any(c.startswith("cast 'chill touch'") for c in s.received[start:]), "nuke instead")
    assert len(s.feeds) == n
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'feed_answer'") >= 2
    no_errors(m)


def test_targets_named_like_your_pets_auto_feed_and_no_xp_mobs(mud):
    s = FakeErion(level=25, pets=((1, 100),))
    s.pet_names = {1: "the Queen Wasp"}
    wasp = s.add_mob(4500, "the Queen Wasp", "wasp", 3000, level=25, dmg=int(s.maxhp * 0.08))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("pets")
    m.wait(lambda: m.lua("return tostring(EK.pets.names[1])") == "the queen wasp", "names read")
    m.lua("EK.necro.on_spells({ 'Feed                     : 49%   15' }) return 1")
    # your pet comes first in the room: the wild wasp is 2.wasp
    m.type("px wasp")
    presses(m, s, lambda: "cast 'chill touch' 2.wasp" in s.received, n=4, what="past the pet")
    assert s.fighting is wasp
    # nothing feeds by itself: once you are hurt, px feeds (2.wasp, past your pet)
    for _ in range(25):
        if s.feeds:
            break
        s.push("The Queen Wasp buzzes angrily.")
        m.type("px")
        time.sleep(0.6)
    m.wait(lambda: len(s.feeds) >= 1, "px feeds", 5)
    assert s.feeds[0] == "feed 2.wasp"
    s.fighting = None
    s.mobs[4500].remove(wasp)
    s.push("The Queen Wasp flies off.")
    time.sleep(1)
    # a second wasp pet the kit has not seen in 'pets' yet: '2.wasp' hits it, Erion says it is safe, px tries 3.wasp
    s.pets.append([2, 100])
    s.pet_names[2] = "the Queen Wasp"
    s.add_mob(4500, "the Queen Wasp", "wasp", 3000, level=25, dmg=1)
    s.push("A wasp buzzes in.")
    time.sleep(0.5)
    start = len(s.received)
    m.type("px wasp")
    presses(m, s, lambda: "cast 'chill touch' 3.wasp" in s.received[start:], n=5, what="next number after 'safe'")
    s.fighting = None
    s.mobs[4500] = []
    s.push("Quiet.")
    time.sleep(1)
    # "+0 experience!": remembered, and px warns before the next one
    sq = s.add_mob(4500, "the squirrel", "squirrel", 100, xp=0, level=5, dmg=1)
    s.push("A squirrel scampers in.")
    time.sleep(0.5)
    m.type("px squirrel")
    presses(m, s, lambda: m.sql("SELECT count(*) FROM meta WHERE k = 'noxp:the squirrel'") == 1, n=10,
            what="no-xp mob remembered")
    s.fighting = None
    s.add_mob(4500, "the squirrel", "squirrel", 100, xp=0, level=5, dmg=1)
    s.push("Another squirrel scampers in.")
    time.sleep(0.5)
    start = len(s.received)
    m.type("px squirrel")
    m.wait(lambda: "gave no experience" in m.shown(), "warned")
    time.sleep(0.5)
    assert not any(c.startswith("cast") for c in s.received[start:])
    m.type("px squirrel")
    presses(m, s, lambda: any(c.startswith("cast") for c in s.received[start:]), n=3, what="second press fights")
    no_errors(m)


def test_lifesaver_recalls_after_a_flee_rub_eyes_night_dome_and_every_line_logged(mud):
    s = FakeErion(level=25, pets=((1, 100),))
    s.add_mob(4500, "a crystal dragon", "dragon", 50000, level=29, dmg=int(s.maxhp * 0.3))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek set px.bind_fight 0")
    m.type("ek set px.panic 0")
    for _ in range(25):
        if "flee" in s.received:
            break
        m.type("px dragon" if s.fighting is None else "px")
        time.sleep(0.5)
    m.wait(lambda: "flee" in s.received, "flees", 10)
    # the flee works ("You flee north!"): recall is your next px, then the pets
    presses(m, s, lambda: "recall" in s.received[s.received.index("flee"):], n=4, what="recalls after the flee")
    presses(m, s, lambda: "petcall" in s.received[s.received.index("recall"):], n=4, what="pets called")
    # blinded: rub eyes (once the prac list has shown it) on your next px
    m.lua("EK.necro.on_spells({ 'Rub eyes                 : 50%   1' }) return 1")
    s.blind = True
    s.push("You are blinded!")
    m.wait(lambda: "rub eyes: you are blind - press px" in m.shown(), "announced")
    presses(m, s, lambda: "rub" in s.received, n=3, what="rubs eyes")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'rubeyes_answer'") >= 1, "answer logged")
    # night: a dome that ends is not recast; a burn still is
    start = len(s.received)
    s.push("The stars twinkle into existence.")
    s.push("The sun is no longer blocked by a dome.")
    time.sleep(1)
    assert "cast 'sun dome'" not in s.received[start:]
    s.push("The light sears your skin!")
    presses(m, s, lambda: "cast 'sun dome'" in s.received[start:], n=3, what="burn: dome")
    # lines outside fights are kept too
    s.push("A sparrow chirps somewhere nearby.")
    m.wait(lambda: m.sql("SELECT count(*) FROM lines WHERE text = 'A sparrow chirps somewhere nearby.'") == 1, "logged")
    no_errors(m)


def test_refusals_count_only_in_the_direction_sent_and_wrong_locks_are_undone(mud):
    s = FakeErion(level=22, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    d = sorted(s.rooms[4500]["exits"])[0]
    other = {"n": "south", "s": "north", "e": "west", "w": "east", "u": "down", "d": "up"}[d]
    for _ in range(3):
        m.lua("EK.mapper.refused(4500, '%s', { text = { 'Alas, you cannot go %s.' } }) return 1" % (d, other))
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'move_refused'") == 0
    assert m.lua("return tostring(hasExitLock(4500, '%s'))" % d) == "false"
    long = {"n": "north", "s": "south", "e": "east", "w": "west", "u": "up", "d": "down"}[d]
    for _ in range(3):
        m.lua("EK.mapper.refused(4500, '%s', { text = { 'Alas, you cannot go %s.' } }) return 1" % (d, long))
    assert m.lua("return tostring(hasExitLock(4500, '%s'))" % d) == "true"
    # an older lock built on answers that named another direction is undone
    m.lua("lockExit(4500, '%s', false) EK.db.exec(\"DELETE FROM events WHERE kind = 'move_refused'\") "
          "for i = 1, 3 do EK.events.record('move_refused', '4500:%s', 'Alas, you cannot go %s.') end "
          "lockExit(4500, '%s', true) EK.db.exec(\"DELETE FROM meta WHERE k = 'migr:refused080'\") "
          "EK.mapper.fix_refused_dirs() return 1" % (d, d, other, d))
    assert m.lua("return tostring(hasExitLock(4500, '%s'))" % d) == "false"
    no_errors(m)


def test_loreall_reads_erions_eq_and_inventory_and_stores_every_field(mud):
    s = FakeErion(level=31, pets=((1, 100),))
    s.worn_items = [("Hands", "(G) a pair of spiked gauntlets (20)"), ("Around Neck", "a plain silver necklace [etched] (1)"),
                    ("Around Neck", "a plain silver necklace (1)")]
    s.carried_items = ["(G)(H) Fwenchy's Seashell Smasher (15)", "( 3) a mossy snail shell (30)"]
    s.lore_db = ["a pair of spiked gauntlets", "a plain silver necklace", "a plain silver necklace",
                 "Fwenchy's Seashell Smasher", "a mossy snail shell"]
    s.no_lore = True
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek loreall")
    # 'lore' is not Erion's command in this fake: identify, by keyword, the second necklace as 2.necklace
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'loreall_done'") == 1, "done", 60)
    sent = [c for c in s.received if c.startswith("identify ")]
    assert sent == ["identify gauntlets", "identify necklace", "identify necklace", "identify smasher", "identify shell"], sent
    assert m.sql("SELECT count(*) FROM items") >= 4
    assert m.sql("SELECT count(*) FROM items WHERE location LIKE 'worn%' AND weight = 3 AND value = 120") >= 1
    assert m.sql("SELECT count(*) FROM item_fields WHERE field = 'material' AND value = 'steel'") >= 1
    assert m.sql("SELECT count(*) FROM eq_snapshots") == 1
    no_errors(m)


def test_loreall_with_erions_lore_layout_a_prompt_less_eq_and_a_keyword_another_item_answers(mud):
    s = FakeErion(level=31, pets=((1, 100),))
    s.worn_items = [("Around Neck", "a plain silver necklace [etched] (1)"), ("Around Neck", "a plain silver necklace (1)")]
    s.carried_items = ["a potion of sigil surge (1)", "(K) Wind Dancer Sigil (1)"]
    s.lore_db = ["a plain silver necklace", "a plain silver necklace", "a potion of sigil surge", "Wind Dancer Sigil"]
    s.lore_etched = {"a plain silver necklace"}
    # live: a channel line with its own prompt came between 'lore spore' and its answer
    said = []
    def channel_first(cmd, srv):
        if cmd.strip() == "lore surge" and not said:
            said.append(1)
            srv.respond("", "[Global Junkyard] Starting in 1 minute for levels 31 to 40. (Gj Join)")
        return False
    s.handlers.append(channel_first)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # live: "Wimpy set to 250 hitpoints." ran straight into "You are wearing:" with no prompt between
    s.skip_prompts = 1
    m.type("wimpy 250")
    m.type("ek loreall")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'loreall_done'") == 1, "done", 60)
    sent = [c for c in s.received if c.startswith("lore ")]
    # the etched necklace is 'necklace'; the plain one is found as 2.necklace; 'sigil' answers the potion first
    assert "lore 2.necklace" in sent and "lore 2.sigil" in sent, sent
    assert m.sql("SELECT count(*) FROM eq_snapshots") == 1
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'lore_timeout'") == 0
    row = m.sql("SELECT vnum || '|' || value || '|' || currency || '|' || weight || '|' || slot || '|' || ac || '|' || "
                "rune_slots || '|' || etched || '|' || location FROM items WHERE name = 'a plain silver necklace' "
                "AND etched = 1")
    assert row == "9000|120|gold|3.0|neck|4|5|1|worn: Around Neck", row
    assert m.sql("SELECT count(*) FROM items WHERE name = 'a plain silver necklace' AND etched = 0 AND ac = 5") == 1
    st = json.loads(m.sql("SELECT stats FROM items WHERE name = 'Wind Dancer Sigil'"))
    assert st.get("constitution") == 2 and st.get("hitpoints") == 15 and st.get("luck") == 1, st
    assert m.sql("SELECT spells FROM items WHERE name = 'Wind Dancer Sigil'").startswith("invisibility (Level 10")
    flags = m.sql("SELECT f.value FROM item_fields f JOIN items i ON i.id = f.item WHERE i.name = 'Wind Dancer Sigil' "
                  "AND f.field = 'flags'")
    assert "destroy command" in flags, flags
    assert m.sql("SELECT keywords FROM items WHERE name = 'Wind Dancer Sigil'") == "wind dancer sigil sigil"
    assert said and m.sql("SELECT count(*) FROM items WHERE name LIKE '[%'") == 0
    assert m.sql("SELECT kw FROM items WHERE name = 'a potion of sigil surge'") == "surge"
    no_errors(m)


def test_two_moves_on_one_prompt_leave_the_map_alone_and_wrong_exits_are_repaired(mud):
    s = FakeErion(start=1683)
    m = mud(s)
    m.wait(lambda: rooms(m) >= 12435, "community map imported", 30)
    m.wait(lambda: here(m) == "1683", "located")
    m.wait(lambda: m.sql("SELECT v FROM meta WHERE k = 'migr:links092'") == "1", "link repair ran once", 20)
    # live: Erion answered two moves with one prompt
    s.skip_prompts = 1
    m.type("s")
    m.type("s")
    m.wait(lambda: here(m) == "1684", "at the village path")
    assert m.lua("return getRoomExits(1683).south") == "1685"
    assert m.lua("return getRoomExits(1685).south") == "1684"
    # the live damage: 1684 east rewritten to the Elder's Dwelling; the repair puts it back
    m.lua("setExit(1684, 1695, 'e') return 1")
    assert m.lua("return getRoomExits(1684).east") == "1695"
    out = m.lua("return table.concat({EK.mapper.repair_links()}, '|')")
    assert out.startswith("1|0"), out
    assert m.lua("return getRoomExits(1684).east") == "1691"
    m.type("mgo 1695")
    m.wait(lambda: here(m) == "1695", "walked to the Elder's Dwelling", 20)
    assert s.received[-2:] == ["s", "w"], s.received[-4:]
    no_errors(m)


def test_stored_lore_is_reparsed_into_erions_fields(mud):
    s = FakeErion(level=31, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    raw = "\n".join(s.erion_lore("a bright pink ribbon", 0))
    m.lua("EK.db.insert('captures', { ts = 1, char = 'Morbius', kind = 'lore', command = 'lore 2.ribbon', raw = %s }) "
          "EK.db.insert('items', { id = 77, name = '%s', raw = %s, kw = '2.ribbon', location = 'carried', count = 1 }) "
          "EK.db.flush() return 1" % (json.dumps(raw), "=" * 79, json.dumps(raw)))
    out = m.lua("return table.concat({EK.items.reparse()}, '|')")
    assert out == "1|1", out
    assert m.sql("SELECT count(*) FROM items WHERE name LIKE '===%'") == 0
    assert m.sql("SELECT kw || '|' || location || '|' || vnum || '|' || type FROM items WHERE name = 'a bright pink ribbon'") \
        == "2.ribbon|carried|9000|armor"
    assert m.sql("SELECT count(*) FROM item_stats s JOIN items i ON i.id = s.item WHERE i.name = 'a bright pink ribbon'") >= 3
    no_errors(m)


class ItemWorld:
    """Inventory and equipment for the automatic item pass: lore counts carried items before worn ones (live),
    wear / drop count carried items, remove counts worn ones. Answers to wear / remove / drop are test-only wording."""
    SLOTS = [("Around Neck", "neck"), ("Around Neck", "neck"), ("Head", "head"), ("Back", "back"), ("Tattoo", "tattoo"),
             ("Primary Weapon", "wield")]

    def __init__(self, items):
        self.items = items          # dicts: name, slot, type, value, stats, level, weapon, worn (slot index or None)

    def carried(self):
        return [i for i in self.items if i.get("worn") is None]

    def worn(self):
        return [i for i in self.items if i.get("worn") is not None]

    def pick(self, arg, pool):
        arg = arg.strip().lower()
        n = 1
        if "." in arg and arg.split(".", 1)[0].isdigit():
            n, arg = int(arg.split(".", 1)[0]), arg.split(".", 1)[1]
        hits = [i for i in pool if arg in i["name"].lower().replace("'s", "").split()]
        return hits[n - 1] if len(hits) >= n else None

    def lore(self, it):
        words = [w for w in it["name"].lower().replace("'s", "").split() if w not in ("a", "an", "the", "of")]
        out = ["=" * 79, "", "Names   : " + " ".join(words), "Short   : " + it["name"], "Vnum    : %d" % it.get("vnum", 7000),
               "Level   : %d" % it.get("level", 10), "Worth   : %d gold" % it["value"], "Weight  : 1"]
        if it.get("flags"):
            out += ["Flags   : " + it["flags"]]
        out += [
               "Worn    : take" + (", " + it["slot"] if it.get("slot") else ""), "Type    : " + it["type"], ""]
        if it.get("weapon"):
            out += ["Weapon type  : " + it["weapon"], "Max damage   : 1 + bonus of 2", ""]
        out += ["(Object): %-24s+%d" % (k, v) for k, v in it.get("stats", {}).items()]
        out += it.get("lore_extra", [])
        return out + ["", "This item has 5 rune slots available.", "", "=" * 79]

    def handle(self, cmd, srv):
        low = cmd.strip().lower()
        if low in ("eq", "equipment"):
            out = ["", "You are wearing:"]
            for idx, (label, _) in enumerate(self.SLOTS):
                w = [i for i in self.items if i.get("worn") == idx]
                out.append("{ %-16s} %s" % (label, ("%s (%d)" % (w[0]["name"], w[0].get("level", 10))) if w else "<nothing> "))
            srv.respond(*out)
            return True
        if low in ("i", "inventory"):
            srv.respond("", "You are carrying:", *["     %s (%d)" % (i["name"], i.get("level", 10)) for i in self.carried()],
                        "", "Carrying : 9/137 items, 9/156 pounds")
            return True
        if low.startswith("lore "):
            it = self.pick(low[5:], self.carried() + self.worn())
            srv.respond(*(self.lore(it) if it else ["You do not have that item."]))
            return True
        if low.startswith("wear "):
            it = self.pick(low[5:], self.carried())
            if not it:
                srv.respond("You do not have that item.")
                return True
            idxs = [k for k, (_, s) in enumerate(self.SLOTS) if s == it["slot"]]
            free = [k for k in idxs if not any(i.get("worn") == k for i in self.items)]
            k = free[0] if free else idxs[0]
            for i in self.items:
                if i.get("worn") == k:
                    i["worn"] = None
                    self.items.remove(i)
                    self.items.append(i)
                    break
            it["worn"] = k
            srv.respond("You wear %s on your %s." % (it["name"], it["slot"]))
            return True
        if low.startswith("remove "):
            it = self.pick(low[7:], self.worn())
            if not it:
                srv.respond("You are not wearing that item.")
                return True
            it["worn"] = None
            self.items.remove(it)
            self.items.append(it)
            srv.respond("You stop using %s." % it["name"])
            return True
        if low.startswith("give ") and low.endswith(".pet"):
            parts = low.split()
            it = self.pick(parts[1], self.carried())
            if not it:
                srv.respond("You do not have that item.")
                return True
            self.items.remove(it)
            self.pet_items = getattr(self, "pet_items", []) + [it["name"]]
            srv.respond("You give %s to a billy goat." % it["name"])      # test-only wording
            return True
        if low.startswith("order ") and " wear " in low:
            srv.respond("A billy goat wears it.")                          # test-only wording
            return True
        if low.startswith("order ") and " wield " in low:
            self.pet_wields = getattr(self, "pet_wields", []) + [low.split(".pet")[0].split()[-1]]
            srv.respond("A billy goat wields it.")                         # test-only wording
            return True
        if low.startswith("order ") and " remove " in low:
            self.pet_removed = getattr(self, "pet_removed", []) + [low]
            srv.respond("A billy goat stops using it.")                    # test-only wording
            return True
        if low == "sigil replace all":
            sig = [i for i in self.carried() if i["type"] == "sigil"]
            for i in sig:
                self.items.remove(i)
            self.sigils = getattr(self, "sigils", []) + [i["name"] for i in sig]
            srv.respond(*(["You trace %s on yourself and are imbued with its power." % i["name"] for i in sig]
                          or ["You have no sigils to add."]))
            return True
        if low.startswith("drop ") and "corpse" not in low:
            it = self.pick(low[5:], self.carried())
            if not it:
                srv.respond("You do not have that item.")
                return True
            self.items.remove(it)
            srv.respond("You drop %s." % it["name"])
            return True
        return False


def test_a_walk_goes_on_through_a_room_that_sends_a_notice_with_its_own_prompt(mud):
    # live 0.9.9: "You sense increased health recovery rates in Wild Walk." came with a prompt of its own; the walk
    # took it for a refused step, walked again and went one room too far
    s = FakeErion(level=31, pets=((1, 100),))
    s.notice_rooms = {4501, 4502}
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("mgo 4505")
    m.wait(lambda: here(m) == "4505", "arrived", 30)
    moves = [c for c in s.received if c in ("n", "s", "e", "w", "u", "d", "up", "down", "north")]
    assert len(moves) == 2, moves
    assert m.sql("SELECT count(*) FROM events WHERE kind IN ('move_refused', 'move_unclear')") == 0
    no_errors(m)


def test_a_mob_keyword_that_is_the_start_of_your_own_name_is_never_used(mud):
    # live (Oolrith Mountains): "A strong man is slowly ice picking his way down the slope." gave "man", and Erion
    # took "man" for the character: curse and chill touch on herself every 14 seconds for seven minutes
    s = FakeErion(level=45, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    assert m.lua("return EK.state.char") == "Morbius"
    assert m.lua("return tostring(EK.hunt.keyword('A strong mor is slowly ice picking his way down the slope.'))") == "strong"
    assert m.lua("return tostring(EK.hunt.keyword('A mor is here.'))") == "nil"
    assert m.lua("return tostring(EK.hunt.keyword('A snow owl watches from a ledge.'))") == "owl"
    # no hyphenated word is a keyword in Erion (live: 'will-o-the-wisp' refused 4 times, 'feed wisp' worked)
    assert m.lua("return tostring(EK.hunt.keyword('A Will-o-the-Wisp floats here!'))") == "wisp"
    assert m.lua("return EK.hunt.kw_candidates('A Will-o-the-Wisp floats here!')[1]") == "wisp"
    assert m.lua("return tostring(EK.tactics.keyword('the Will-o-the-Wisp'))") == "wisp"
    m.lua("EK.quest.quest = { mob = 'the Will-o-the-Wisp', area = 'Snow Spire', verb = 'slay' } return 1")
    assert m.lua("return tostring(EK.quest.kw_for({ body = 'A Will-o-the-Wisp floats here!', target = 'QUEST TARGET' }))") == "wisp"
    m.lua("EK.quest.quest = nil return 1")
    assert m.lua("return tostring(EK.tactics.keyword('a strong mor'))") == "strong"
    assert m.lua("return tostring(EK.hunt.parse_mob('(Level 48)(G) A mor is here.'))") == "nil"
    # an open target's name is only tried on a line Erion marks as a target (live: 'trader' for a
    # reptilian man whose own words had failed)
    r = m.lua("local H, Q = EK.hunt, EK.quest local tw = Q.target_words Q.target_words = function() return { 'trader' } end "
              "local b = 'A reptilian man stands in the shadows off to the side.' H.kw_bad[b] = {} for _, w in ipairs(H.kw_candidates(b)) do H.kw_bad[b][w] = true end "
              "local plain = tostring(H.kw_for(b)) H.target_body[b] = true local marked = tostring(H.kw_for(b)) "
              "H.kw_bad[b], H.target_body[b], Q.target_words = nil, nil, tw return plain .. ' ' .. marked")
    assert r == "nil trader", r
    # a mob whose blindings cost more than it gives is left alone (live: a lizard slave driver blinded her in
    # both fights, 3 minutes each, for 2.4k xp a kill); one blinding in ten fights is not enough
    r = m.lua("local H, Z = EK.hunt, EK.zones local r0 = Z.ref10 Z.ref10 = function() return 200000 end local t = EK.util.now() "
              "for i = 1, 2 do EK.db.insert('fights', { mob = 'a lizard slave driver', outcome = 'kill', xp = 2400, level = 60, start = t - 1000 * i, stop = t - 1000 * i + 20 }) "
              "EK.db.insert('events', { ts = t - 1000 * i + 5, kind = 'blind', detail = 'A lizard slave driver jabs you in the eye and blinds you!' }) end "
              "for i = 1, 10 do EK.db.insert('fights', { mob = 'a snow owl', outcome = 'kill', xp = 2400, level = 60, start = t - 5000 - 100 * i, stop = t - 5000 - 100 * i + 20 }) end "
              "EK.db.insert('events', { ts = t - 5095, kind = 'blind', detail = 'A snow owl jabs you in the eye and blinds you!' }) EK.db.flush() "
              "H.blinder_cache = nil local a = H.blinder('a lizard slave driver') local b = H.blinder('a snow owl') "
              "Z.ref10 = r0 H.blinder_cache = nil return tostring(a ~= nil) .. ' ' .. tostring(b)")
    assert r == "true nil", r
    no_errors(m)



def test_erions_areas_list_is_read_and_the_chain_is_shown(mud):
    s = FakeErion(level=50, pets=((1, 100),))
    def areas(cmd, srv):
        if cmd.strip().lower() != "areas":
            return False
        srv.respond("Level Range  Area Name                        Builder(s)        Player Deaths",
                    "[45  to 55 ] RiverRine                        Murmandus         53",
                    "[50  to 60 ] Darnok's Citadel                 Kextra Murmandus  508",
                    "[PLAYERSHOP] Merchants' Marketplace           Kextra            0", "", "167 areas listed.")
        return True
    s.handlers.append(areas)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    assert m.lua("return tostring(EK.zones.by['riverrine'].hi)") == "55"
    m.type("areas")
    m.wait(lambda: m.sql("SELECT count(*) FROM zones") == 2, "areas stored")
    assert m.sql("SELECT deaths FROM zones WHERE name = 'Darnok''s Citadel'") == 508
    m.type("ek zones 50")
    m.wait(lambda: "the chain" in m.shown(), "chain shown")
    assert "RiverRine" in m.shown()
    no_errors(m)



def test_at_the_pet_limit_an_animated_pet_makes_room_for_a_golem_and_corpse_explosion_needs_a_spare_corpse(mud):
    s = FakeErion(level=50, pets=((1, 100), (2, 100)))
    s.pet_names = {1: "a very normal sheep", 2: "a very normal sheep"}
    s.cap = 2
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.necro.on_spells({ 'Summon golem             : 60%   50', 'Animate                  : 80%   2', "
          "'Corpse explosion         : 50%   45' }, nil, true) EK.tactics.pets.cap = 2 return 1")
    m.type("pets")
    m.wait(lambda: m.lua("return tostring(EK.pets.names[1])") == "a very normal sheep", "pet names read")
    for _ in range(25):
        m.type("px")
        time.sleep(0.8)
        if "cast 'summon golem'" in s.received:
            break
    assert "dismiss sheep confirm" in s.received, [c for c in s.received if "dismiss" in c or "cast" in c]
    assert "cast 'summon golem'" in s.received
    assert s.received.index("dismiss sheep confirm") < s.received.index("cast 'summon golem'")
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'pet_make_room'") == 1
    # corpse explosion: a spare corpse, the pets full, a hard fight, and a room the kit has read with no other mob
    m.lua("EK.tactics.corpses[EK.state.room()] = { n = 2, ts = EK.util.now(), mob = 'a goat' } return 1")
    m.lua("EK.hunt.mobs[EK.state.room()] = { list = {}, ts = EK.util.now() } return 1")
    assert m.lua("return tostring(EK.tactics.explode_ok({ done = {} }, 80, 90, true))") == "true"
    assert m.lua("return tostring(EK.tactics.explode_ok({ done = {} }, 30, 90, true))") == "false"      # nearly dead mob
    assert m.lua("return tostring(EK.tactics.explode_ok({ done = {} }, 80, 90, false))") == "false"     # an easy fight
    m.lua("EK.tactics.corpses[EK.state.room()].n = 1 return 1")
    assert m.lua("return tostring(EK.tactics.explode_ok({ done = {} }, 80, 50, true))") == "false"      # the meal
    no_errors(m)


def test_shops_and_questmasters_from_erions_room_map_and_mob_flags_are_kept_and_marked_on_the_map(mud):
    s = FakeErion(start=13148, level=55, pets=((1, 100),))
    ex = s.rooms[13148]["exits"]
    d = "e"
    nb = ex[d]
    # Erion's map beside the room (help 629): X you, '$' a shop one room away, '-' / '|' the links
    cells = {"e": (4, 6, "-", (4, 5)), "w": (4, 2, "-", (4, 3)), "n": (2, 4, "|", (3, 4)), "s": (6, 4, "|", (5, 4)),
             "u": None, "d": None}
    grid = [[" "] * 9 for _ in range(9)]
    grid[4][4] = "X"
    r, c, link, (lr, lc) = cells[d]
    grid[r][c] = "$"
    grid[lr][lc] = link
    def look(cmd, srv):
        if cmd.strip().lower() != "look" or srv.vnum != 13148:
            return False
        rows = ["|" + "".join(g) + "|  A snowy room." for g in grid]
        srv.respond("Snow Spire Entrance", "+---------+  The wind howls.", *rows, "+---------+  ", "",
                    "[Exits: %s]" % " ".join({"n": "north", "e": "east", "s": "south", "w": "west", "u": "up", "d": "down"}[k] for k in ex),
                    "(G)(S)(Q) The Giver hands out quests and expeditions to explorers.",
                    "(N)(S)(T) Nyleau the inking artist is ready to create your tattoo.")
        return True
    s.handlers.append(look)
    m = mud(s)
    m.wait(lambda: here(m) == "13148", "located")
    # places read from the logs (tools' backfill): imported once
    assert m.sql("SELECT count(*) FROM places WHERE source LIKE 'log:%'") == 0
    seed = m.lua("return (getMudletHomeDir():gsub('\\\\', '/')) .. '/erionkit/places_seed.tsv'")
    open(seed, "w").write("892\tbank\tflag\n13149\tshop\tmap\n")
    m.lua("EK.places.init() return 1")
    assert m.sql("SELECT count(*) FROM places WHERE source LIKE 'log:%'") == 2
    assert m.lua("return getRoomChar(892)") == "B"
    assert m.lua("return getRoomChar(13149)") == "$"
    m.type("look")
    m.wait(lambda: m.sql("SELECT count(*) FROM places WHERE vnum = %d AND kind = 'shop'" % nb) == 1, "shop next door", 20)
    assert m.sql("SELECT count(*) FROM places WHERE vnum = 13148 AND kind = 'questmaster'") == 1
    assert m.sql("SELECT count(*) FROM places WHERE vnum = 13148 AND kind = 'tattoo'") == 1
    assert m.lua("return getRoomChar(%d)" % nb) == "$"
    assert m.lua("return getRoomChar(13148)") == "Q"
    assert m.lua("return getRoomUserData(13148, 'ek.places')") == "questmaster,tattoo"
    # a bank by its answer
    def bank(cmd, srv):
        if cmd.strip().lower().startswith("deposit"):
            srv.respond("You have deposited 100 gold into your account.", "Banked gold: 100", "Beltpouch gold: 900")
            return True
        return False
    s.handlers.append(bank)
    m.type("deposit 100")
    m.wait(lambda: m.sql("SELECT count(*) FROM places WHERE vnum = 13148 AND kind = 'bank'") == 1, "bank", 20)
    m.type("ek places shop")
    m.wait(lambda: "shop: 2 known" in m.shown(), "listed")
    m.type("ek goto shop")
    m.wait(lambda: here(m) == str(nb), "walked to the shop", 20)
    no_errors(m)


def test_blinded_at_low_hp_in_a_fight_the_lifesaver_still_flees(mud):
    s = FakeErion(level=25, pets=((1, 100),))
    s.add_mob(4500, "a chained slave", "slave", 50000, level=26, dmg=5)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek set px.bind_fight 0")
    for _ in range(25):
        if s.fighting is not None:
            break
        m.type("px slave")
        time.sleep(0.5)
    m.wait(lambda: m.lua("return tostring(EK.state.fighting())") == "true", "fighting")
    # live 12:51: "A slave jabs you in the eye and blinds you!" at 2 of 841 hp; the prompt then names no target
    s.hp = 20
    s.blind = True
    s.push("A slave's beating maims you. [90] [bash]", "A slave jabs you in the eye and blinds you!")
    m.wait(lambda: "press px to flee" in m.shown(), "flee announced though blind", 10)
    presses(m, s, lambda: "flee" in s.received, n=3, what="px flees though blind")
    no_errors(m)


def test_area_spells_wait_for_a_look_that_shows_every_mob_here_in_the_fight(mud):
    s = FakeErion(level=56, pets=((1, 100), (2, 100)))
    s.pet_names = {1: "a very normal sheep", 2: "a very normal sheep"}
    s.add_mob(4500, "an invading thuggish orc", "orc", 50000, level=52, dmg=5)
    guard = s.add_mob(4500, "a goblin guard", "guard", 50000, level=55, dmg=5)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # Erion's look in a fight (live, Darnok's Citadel)
    m.lua("EK.t1 = EK.hunt.parse_mob('(Wounded by Morbius)(Level 52)(N) An invading thuggish orc is here, fighting YOU!') "
          "EK.t2 = EK.hunt.parse_mob('(E)(S)(C)(Z)(6) A golem is here, fighting an invading thuggish orc.') return 1")
    assert m.lua("return EK.t1.fighting .. '|' .. EK.t1.short .. '|' .. tostring(EK.t1.wounded)") == \
        "YOU|An invading thuggish orc|true"
    assert m.lua("return tostring(EK.t2.pet) .. tostring(EK.t2.safe) .. EK.t2.fighting") == "truetruean invading thuggish orc"
    m.lua("EK.necro.on_spells({ 'Corpse explosion         : 81%   45', 'Wail of the banshee      : 80%   8', "
          "'Energy drain             : 83%   55', 'Infectious cloud         : 80%   20' }, nil, true) "
          "EK.tactics.pets.cap = 2 return 1")
    m.type("pets")
    m.wait(lambda: m.lua("return tostring(EK.pets.names[1])") == "a very normal sheep", "pet names read")
    for _ in range(25):
        if s.fighting is not None:
            break
        m.type("px orc")
        time.sleep(0.6)
    m.wait(lambda: m.lua("return tostring(EK.state.fighting())") == "true", "fighting")
    m.lua("EK.tactics.corpses[EK.state.room()] = { n = 3, ts = EK.util.now() + 600, mob = 'an orc' } return 1")
    # the room as read before the fight holds two mobs: px looks first and blows up nothing
    n0 = s.received.count("look")
    m.lua("EK.tactics.aoe.look = 0 return 1")
    m.type("px")
    m.wait(lambda: s.received.count("look") > n0, "looked in the fight")
    m.wait(lambda: m.lua("return tostring(EK.tactics.room_fight().fresh)") == "true", "the look read")
    assert m.lua("local r = EK.tactics.room_fight() return r.fighting .. '/' .. r.idle") == "1/1"
    time.sleep(1.5)
    m.type("px")
    time.sleep(1.5)
    assert "cast 'corpse explosion' corpse" not in s.received      # the guard stands idle: it would join in
    assert "cast 'wail of the banshee'" not in s.received
    # the guard joins the fight and arrives in the kit's eyes: look again, then the explosion goes off
    guard.engaged = True
    s.push("A goblin guard has arrived.")
    m.wait(lambda: m.lua("return tostring(EK.tactics.room_fight().fresh)") == "false", "the arrival noticed")
    n1 = s.received.count("look")
    m.lua("EK.tactics.aoe.look = 0 return 1")
    m.type("px")
    m.wait(lambda: s.received.count("look") > n1, "looked again")
    m.wait(lambda: m.lua("local r = EK.tactics.room_fight() return r.fighting .. '/' .. r.idle .. tostring(r.fresh)") == "2/0true",
           "both in the fight")
    for _ in range(25):
        if "cast 'corpse explosion' corpse" in s.received:
            break
        time.sleep(1.2)
        m.type("px")
    assert "cast 'corpse explosion' corpse" in s.received
    # no corpse left: wail of the banshee hits both (it beats energy drain on one), with an infectious cloud once
    m.lua("EK.tactics.corpses[EK.state.room()] = nil EK.tactics.ft.done = {} return 1")
    assert m.lua("local a, n = EK.tactics.area_pick(nil, 80) return tostring(a) .. ' ' .. tostring(n)") == "wail of the banshee 2"
    for _ in range(25):
        if "cast 'wail of the banshee'" in s.received:
            break
        time.sleep(1.2)
        m.type("px")
    assert "cast 'wail of the banshee'" in s.received
    assert s.received.count("cast 'infectious cloud'") == 1
    no_errors(m)


def test_area_spell_rules_read_from_the_room(mud):
    s = FakeErion(level=56, pets=((1, 100), (2, 100)))
    s.pet_names = {1: "a very normal sheep", 2: "a very normal sheep"}
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.necro.on_spells({ 'Corpse explosion         : 81%   45', 'Wail of the banshee      : 80%   8' }, nil, true) "
          "EK.tactics.pets.cap = 2 EK.pets.names = { [1] = 'a very normal sheep', [2] = 'a very normal sheep' } "
          "EK.tactics.corpses[EK.state.room()] = { n = 2, ts = EK.util.now() + 600, mob = 'a goat' } return 1")
    set_room = ("local f = EK.combat.ensure('test') f.start = EK.util.now() - 10 local here = EK.state.room() "
                "EK.hunt.arrived[here] = nil EK.hunt.mobs[here] = { list = { %s }, ts = EK.util.now() + (%s) } return 1")
    pm = "EK.hunt.parse_mob('%s')"
    orc_f = pm % "(Wounded by Morbius)(Level 52)(N) An invading thuggish orc is here, fighting YOU!"
    guard_f = pm % "(Level 55)(N) A goblin guard is here, fighting a very normal sheep."
    guard_i = pm % "(Level 55)(N) A goblin guard stands guard here."
    shop = pm % "(Level 60)(S)(G) A cheerful innkeeper is greeting guests."
    pet = pm % "(E)(S)(C)(Z)(6) A golem is here, fighting an invading thuggish orc."
    ex = "local ok, why = EK.tactics.explode_ok({ done = {} }, %d, 90, %s) return tostring(ok) .. ' ' .. tostring(why)"
    # every mob here fights you or a pet (a safe innkeeper and your golem do not count): it always pays
    m.lua(set_room % (", ".join([orc_f, guard_f, shop, pet]), "0"))
    assert m.lua("local r = EK.tactics.room_fight() return r.mobs .. r.fighting .. r.idle .. tostring(r.fresh)") == "220true"
    assert m.lua(ex % (30, "false")) == "true nil"
    # one stands idle: never, and no new look (this one is fresh)
    m.lua(set_room % (", ".join([orc_f, guard_i, pet]), "0"))
    assert m.lua(ex % (80, "true")) == "false nil"
    assert m.lua("return tostring(EK.tactics.area_pick(nil, 80))") == "nil"
    # read before the fight began: only a look can tell
    m.lua(set_room % (", ".join([orc_f, guard_f]), "-20"))
    assert m.lua(ex % (80, "true")) == "false look"
    # one mob in the room (the one you fight), read before the fight: as before 0.9.41
    m.lua(set_room % (pm % "(Level 52)(N) An invading thuggish orc stands here.", "-20"))
    assert m.lua(ex % (80, "true")) == "true nil"
    assert m.lua(ex % (30, "true")) == "false nil"
    # something arrived since: look first
    m.lua("EK.hunt.arrived[EK.state.room()] = EK.util.now() + 5 return 1")
    assert m.lua(ex % (80, "true")) == "false look"
    # Erion's capital damage verbs are verbs, not names
    m.lua("EK.combat.parse_damage('Your corpse explosion BUTCHERS a slave. [1069]') "
          "EK.combat.parse_damage('Your corpse explosion BUTCHERS Goblin Guard. [1069]') return 1")
    assert m.lua("local n = 0 for _, d in pairs(EK.combat.fight.dmg) do if d.ability == 'corpse explosion' and "
                 "(d.target == 'a slave' or d.target == 'Goblin Guard') then n = n + 1 end end return n") == "2"
    no_errors(m)


def test_burial_rite_profiles_each_new_mob_once_from_a_spare_corpse(mud):
    s = FakeErion(level=60, pets=((1, 100),))
    s.pet_names = {1: "a very normal sheep"}

    def bury(cmd, srv):
        if cmd.strip().lower() == "bury corpse":
            # test-only wording (no live burial yet)
            srv.respond("You perform a burial rite over the corpse of a praying mantis.",
                        "Resistances: slash, pierce", "Vulnerabilities: fire", "Immunities: magic, mental",
                        "You receive 61 gold coins.")
            return True
        return False

    s.handlers.append(bury)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek set px.summon off")
    m.type("pets")
    m.wait(lambda: m.lua("return tostring(EK.pets.names[1])") == "a very normal sheep", "pet names read")
    m.lua("EK.tactics.pets.cap = 1 EK.tactics.corpses[EK.state.room()] = { n = 2, ts = EK.util.now() + 600, mob = 'a praying mantis' } return 1")
    for _ in range(25):
        if "bury corpse" in s.received:
            break
        m.type("px")
        time.sleep(0.8)
    assert "bury corpse" in s.received
    m.wait(lambda: m.sql("SELECT count(*) FROM mobs WHERE name LIKE '%praying mantis%'") == 1, "profile kept", 10)
    assert m.sql("SELECT immunes FROM mobs WHERE name LIKE '%praying mantis%'") == "magic,mental"
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'bury_answer'") == 1, "whole answer read (6 s)", 12)
    # profiled: the next corpse of it is not buried
    m.lua("EK.tactics.corpses[EK.state.room()] = { n = 2, ts = EK.util.now() + 600, mob = 'a praying mantis' } return 1")
    m.lua("EK.mobs.cache = {} return 1")
    assert m.lua("return tostring(EK.tactics.bury_wanted('a praying mantis'))") == "false"
    no_errors(m)


def test_blind_the_kit_sends_nothing_that_cannot_work(mud):
    s = FakeErion()
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    s.blind = True
    s.push("A sparrow jabs you in the eye and blinds you!", "You are blinded!")
    m.wait(lambda: m.lua("return tostring(EK.state.blind())") == "true", "blind")
    name = m.lua("return getRoomName(4500)")
    assert name != "darkness"
    sent = len(s.received)
    # each as the answer to a key of yours (assist.lua), so only blindness decides
    m.lua("for _, c in ipairs({ 'look', 'eat corpse', 'i', \"cast 'curse' rat\", 'n' }) do EK.assist.key() azmud.send(c) end "
          "return 1")
    m.wait(lambda: "n" in s.received[sent:], "a move still goes", 10)
    assert not [c for c in s.received[sent:] if c in ("look", "eat corpse", "i", "cast 'curse' rat")], s.received[sent:]
    # what you type yourself always goes
    m.type("look")
    m.wait(lambda: "look" in s.received[sent:], "typed look sent", 10)
    m.wait(lambda: here(m) != "", "prompt")
    assert m.lua("return getRoomName(EK.state.room())") != "darkness", "the map keeps the room's name while blind"
    s.blind = False
    s.push("Your physical blindness clears.")
    m.wait(lambda: m.lua("return tostring(EK.state.blind())") == "false", "sees again")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'blind_end'") == 1, "logged", 10)
    assert "look x1" in m.sql("SELECT line FROM events WHERE kind = 'blind_end'")
    no_errors(m)


def test_rooms_renamed_darkness_while_blind_get_their_names_back(mud):
    s = FakeErion()
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    v = m.lua("for line in io.lines(getMudletHomeDir() .. '/erionkit/erion_map.tsv') do "
              "local v = line:match('^R\\t(%d+)\\t') if v and tonumber(v) ~= 4500 then return v end end return ''")
    want = m.lua("return getRoomName(%s)" % v)
    m.lua("setRoomName(%s, 'darkness') EK.db.exec(\"INSERT OR REPLACE INTO rooms_seen (vnum, name) VALUES (%s, 'darkness')\") "
          "EK.db.exec(\"DELETE FROM meta WHERE k = 'migr:darkness0944'\") EK.mapper.fix_darkness_names() return 1" % (v, v))
    assert m.lua("return getRoomName(%s)" % v) == want
    no_errors(m)


def test_gearcheck_lores_what_is_missing_in_containers_too_and_finds_a_better_piece_in_a_bag(mud):
    s = FakeErion(level=60, pets=((1, 100),))
    circlet = dict(name="a golden circlet", slot="head", type="armor", value=300, stats={"hitpoints": 80, "constitution": 8},
                   vnum=7101)
    world = ItemWorld([
        dict(name="a plain silver necklace", slot="neck", type="armor", value=27, stats={"hitpoints": 30}, worn=0),
        dict(name="a gold amulet", slot="neck", type="armor", value=40, stats={"hitpoints": 30}, worn=1),
        dict(name="a jeweled tiara", slot="head", type="armor", value=90, stats={"constitution": 5, "hitpoints": 40}, worn=2),
        dict(name="a fur cape", slot="back", type="armor", value=60, stats={"hitpoints": 30}, worn=3),
        dict(name="a green mountain climbing bag", type="container", value=50, worn=None, vnum=7102),
    ])

    inside = [circlet]

    def bag(cmd, srv):
        low = cmd.strip().lower()
        if low == "look in 1.bag":
            srv.respond("a green mountain climbing bag (carried) holds:", *["     %s (12)" % i["name"] for i in inside])
            return True
        if low.startswith("lore ") and low.endswith(" 1.bag") and "circlet" in low:
            srv.respond(*world.lore(circlet))
            return True
        if low == "get circlet 1.bag":
            inside.remove(circlet)
            world.items.append(dict(circlet, worn=None))
            srv.respond("You get a golden circlet from a green mountain climbing bag.")
            return True
        if low.startswith("put ") and low.endswith(" 1.bag"):
            it = world.pick(low.split()[1], world.carried())
            if not it:
                srv.respond("You do not have that item.")
                return True
            world.items.remove(it)
            inside.append(it)
            srv.respond("You put %s in a green mountain climbing bag." % it["name"])
            return True
        return False

    s.handlers.append(bag)
    s.handlers.append(world.handle)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("ek gearcheck")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'gearcheck'") == 1, "report", 90)
    assert "look in 1.bag" in s.received and any(c.startswith("lore circlet 1.bag") for c in s.received), s.received[-30:]
    rep = m.sql("SELECT line FROM events WHERE kind = 'gearcheck'")
    assert "6 of 6 item lines lored" in rep, rep
    assert "gearcheck 1, you: 1 upgrade" in rep and "a golden circlet" in rep and "instead of a jeweled tiara" in rep, rep
    assert "gearcheck 3, no use:" in rep and "gearcheck 4, data:" in rep, rep
    assert m.sql("SELECT count(*) FROM container_items WHERE name = 'a golden circlet'") == 1
    # a report only: nothing is taken out, worn, put away or dropped for you
    time.sleep(2)
    assert not [c for c in s.received if c.split()[0] in ("get", "wear", "put", "drop", "give")], s.received[-20:]
    # an empty container (" Nothing.") holds no item called nothing (live: 'lore nothing 3.belongings')
    r = m.lua("local I = EK.items local L0 = I.loring "
              "I.loring = { stage = 'look', curc = { name = 'a test bag', kw = '9.bag', key = 'a test bag' }, all = {} } "
              "I.on_look_in({ 'A test bag holds:', '     Nothing.' }) local n = #(I.contents['a test bag'] or {}) "
              "I.loring = L0 return tostring(n)")
    assert r == "0", r
    no_errors(m)


def test_missions_are_learned_at_a_giver(mud):
    s = FakeErion(level=62, pets=((1, 100),))
    st = {"cmds": []}
    def missions(cmd, srv):
        low = cmd.strip().lower()
        if low.startswith("mission") or low == "help missions":
            st["cmds"].append(low)
            srv.respond({"help missions": "Keywords: missions\nCategory: Quests & Missions",
                         "mission": "You have not started any missions.",
                         "mission nearby": "Missions nearby: none you can start.",
                         "mission list": "Alrich offers: The Missing Cleaver."}.get(low, "Huh?"))
            return True
        return False
    s.handlers.append(missions)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # a giver (M) in the room: 'mission list' offered as a link; nothing sent for you
    s.objects = {4500: ["(N)(S)(M)(Shop) Alrich, the Cradlenook butcher, stands behind a bloody table."]}
    m.type("look")
    m.wait(lambda: "missions: a giver here" in m.shown(), "offered")
    time.sleep(1)
    assert st["cmds"] == []
    # 'ek missions learn': one reading command a press
    for _ in range(3):
        m.type("ek missions learn")
        time.sleep(0.8)
    m.wait(lambda: st["cmds"] == ["help missions", "mission", "mission nearby"], "learned", 10)
    m.type("mission list")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'mission_answer'") >= 3, "kept", 10)
    m.type("ek missions")
    m.wait(lambda: "kinds of answer read" in m.shown(), "shown")
    # the same giver again: not offered again within mission.list_hours
    n = m.shown().count("missions: a giver here")
    m.type("look")
    time.sleep(2)
    assert m.shown().count("missions: a giver here") == n
    no_errors(m)


def test_a_walk_is_not_stopped_by_the_shops_it_passes_and_parcels_are_collected_at_the_post_office(mud):
    s = FakeErion(level=62, pets=((1, 100),))
    s.add_room(990001, "A Busy Shop", "Snow Spire", {"w": 4500}, back={"e": 4500})
    s.add_room(990002, "World Wide Wyvern Deliveries (Post) (Glyph)", "Snow Spire", {"w": 990001}, back={"e": 990001})
    s.objects = {990001: ["(N)(S)(Shop) A shopkeeper offers items for sale."]}
    got = []

    def post(cmd, srv):
        c = cmd.strip().lower()
        got.append(c)
        if c == "list":
            srv.respond("[Num Lvl  Price Qty] Item", "[  1   1    10 -- ] an empty vial")
            return True
        if c == "post list received":
            srv.respond("Num Item Name                              Sender       Date Received",
                        "--- -------------------------------------- ------------ --------------------",
                        "[ 1] a potion of sigil surge               Somebody     14 Dec 2026 06:28 EST")
            return True
        if c == "post lore 1":
            srv.respond("You lore the parcel containing a potion of sigil surge.", "=" * 40,
                        "Names   : potion sigil surge", "Short   : a potion of sigil surge", "Level   : 1",
                        "Worth   : 1000 questpoints", "Flags   : burnproof, redeemable", "Type    : potion", "",
                        "Spell 'sigil surge' (Level 151, Duration 2 hours and 0 minutes)", "=" * 40)
            return True
        if c == "post accept all":
            srv.respond("The courier opens your chest and gives you a potion of sigil surge.")
            return True
        return False

    s.handlers.append(post)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # the kit's map learns the two rooms; a shop you walk into is not browsed for you
    for d, v in (("e", "990001"), ("e", "990002"), ("w", "990001"), ("w", "4500")):
        m.type(d)
        m.wait(lambda: here(m) == v, "at " + v, 15)
        time.sleep(1.5 if v == "990001" else 0.3)
    assert "list" not in got, got
    del got[:]
    # live: 'mgo 14027' stopped at each shop on the way, silently
    m.type("mgo 990002")
    m.wait(lambda: here(m) == "990002", "walked through the shop", 20)
    assert "list" not in got, got
    m.wait(lambda: m.sql("SELECT count(*) FROM places WHERE vnum = 990002 AND kind = 'post'") == 1, "post office kept", 10)
    s.push("You have 1 parcel waiting in your post office chest.")
    m.wait(lambda: "ek parcels' walks to the post office" in m.shown(), "told")
    # away from the post office: the walk only; there, 'parcels' again reads and lores them; taking them is your click
    m.type("mgo 4500")
    m.wait(lambda: here(m) == "4500", "back", 20)
    del got[:]
    m.type("parcels")
    m.wait(lambda: here(m) == "990002", "walked to the post office", 20)
    m.wait(lambda: "parcels: at the post office" in m.shown(), "arrived")
    time.sleep(1)
    assert not [c for c in got if c.startswith("post")], got
    m.type("parcels")
    m.wait(lambda: "post lore 1" in got, "lored", 20)
    m.wait(lambda: "parcels: take them" in m.shown(), "offered")
    time.sleep(0.5)
    assert "post accept all" not in got
    assert got.index("post list received") < got.index("post lore 1")
    m.type("post accept all")
    m.wait(lambda: "collected: a potion of sigil surge" in m.shown(), "said what came")
    assert "casts 'sigil surge'" in m.shown()
    no_errors(m)


def test_a_burial_rite_is_kept_as_fields_without_what_came_after_it_and_sounds_only_for_what_needs_you(mud):
    s = FakeErion(level=62, pets=((1, 100),))
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    rite = ["They aren't here.",
            "You lay the corpse of an escaped sheep to rest and recover 10 gold from the remains.",
            "As you perform the rite, the spirit's memories open to you.",
            "It is of medium size.", "It attacks with headbutt and horn.",
            "It resists cold (20%) and sleep (20%) and is vulnerable to pierce (10%) and stun (10%).",
            "As a pet, it would resist cold (20%) and sleep (20%) and be vulnerable to pierce (10%) and stun (10%).",
            "It knows headbutt, dirt kicking, and trip, and can cast wild magic.",
            "It has no adverse effects to inflict.", "It is not permanently affected by anything.",
            "It has no particular combat habits.", "Nearing the Knoll Landing ", "+---------+  Beside the path",
            "You glide north."]
    lua = "local t0 = EK.util.now() - 10 "
    for i, l in enumerate(rite):
        lua += "EK.db.insert('lines', { ts = t0 + %s, text = [==[%s]==] }) " % (0.1 * (i + 1), l)
    lua += "EK.db.flush() EK.mobs.bury_collect(t0, 'an escaped sheep') EK.db.flush() return 1"
    m.lua(lua)
    f = json.loads(m.sql("SELECT fields FROM burials ORDER BY id DESC LIMIT 1"))
    assert f["size"] == "medium" and f["gold"] == "10" and f["casts"] == "wild magic", f
    assert f["resists"] == "cold (20%) and sleep (20%)" and f["pet vulnerable"] == "pierce (10%) and stun (10%)", f
    assert "Nearing the Knoll" not in m.sql("SELECT raw FROM burials ORDER BY id DESC LIMIT 1")
    # sounds: none for world news; low hp once per drop below the line
    assert m.lua("return EK.settings.get('alert.xp') .. EK.settings.get('alert.event') .. EK.settings.get('alert.mention')") \
        == "offechoecho"
    n = m.lua("local n = 0 local b = azmud.beep azmud.beep = function() n = n + 1 end "
              "EK.alerts.on_prompt({ hp = 10, maxhp = 100, pets = {} }, {}) "
              "EK.alerts.on_prompt({ hp = 12, maxhp = 100, pets = {} }, {}) "
              "EK.alerts.on_prompt({ hp = 100, maxhp = 100, pets = {} }, {}) "
              "EK.alerts.on_prompt({ hp = 10, maxhp = 100, pets = {} }, {}) "
              "azmud.beep = b return n")
    assert n == "2", n
    # alert.sound on: what needs you is sounded
    m.lua("EK.settings.set('alert.sound', 'on') return 1")
    n = m.lua("local n = 0 local p = playSoundFile playSoundFile = function() n = n + 1 return true end "
              "EK.alerts.pending = nil EK.alerts.attention('test') EK.alerts.ack() "
              "playSoundFile = p return n")
    assert n == "1", n
    # alert.sound off: no sound file is ever played
    m.type("ek set alert.sound off")
    m.wait(lambda: m.lua("return tostring(EK.settings.on('alert.sound'))") == "false", "off")
    n = m.lua("local n = 0 local p = playSoundFile playSoundFile = function() n = n + 1 return true end "
              "azmud.beep() azmud.sound('beep.wav') EK.alerts.pending = nil EK.alerts.attention('test') EK.alerts.ack() "
              "playSoundFile = p return n")
    assert n == "0", n
    no_errors(m)


def test_all_mudlet_audio_is_muted_once_and_kept_muted(mud):
    s = FakeErion(level=60)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'audio_off'") == 1, "muted", 30)
    assert m.lua("return tostring(EK.settings.on('alert.sound'))") == "false"
    got = m.lua("local ok, c = pcall(getConfig, { 'muteMediaAPI', 'muteMediaGame' }) "
                "if not ok or type(c) ~= 'table' then return 'n/a' end return tostring(c.muteMediaAPI) .. tostring(c.muteMediaGame)")
    assert got in ("truetrue", "n/a"), got
    # nothing sounds: the kit's beep, a sound file, an alert that waits for you
    n = m.lua("local n = 0 local p = playSoundFile playSoundFile = function() n = n + 1 return true end "
              "azmud.beep() azmud.sound('beep.wav') EK.alerts.pending = nil EK.alerts.attention('test') EK.alerts.ack() "
              "playSoundFile = p return n")
    assert n == "0", n
    # once: turned on again by hand, a reload of the kit leaves it on
    m.type("ek set alert.sound on")
    m.type("ek reload")
    m.wait(lambda: m.lua("return tostring(EK ~= nil and EK.settings ~= nil and EK.settings.on('alert.sound'))") == "true", "kept")
    time.sleep(3)
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'audio_off'") == 1
    no_errors(m)


def test_the_map_is_painted_by_terrain_and_its_legend_names_what_the_zone_holds(mud):
    s = FakeErion(level=60, pets=((1, 100),))
    s.add_room(990030, "A Quiet Bank", "Snow Spire", {"w": 4500})
    s.rooms[4500]["exits"]["e"] = 990030
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("e")
    m.wait(lambda: here(m) == "990030", "moved")
    # the fake's rooms are fields: the field colour; a room the kit has not seen is the unseen grey
    m.wait(lambda: m.lua("return tostring(getRoomEnv(990030))") == "303", "painted", 15)
    m.lua("EK.places.add(990030, 'bank', 'test', nil, true) return 1")
    m.lua("addRoom(990099) setRoomArea(990099, getRoomArea(4500)) setRoomEnv(990099, 1) return 1")
    n = m.lua("return tostring(EK.mapper.paint_all(true))")
    assert int(n) >= 1, n
    assert m.lua("return tostring(getRoomEnv(990099))") == "399"
    assert m.lua("return tostring(getRoomEnv(990030))") == "303"
    m.lua("EK.mapper.legend_cache = {} return 1")
    text = m.lua("return EK.mapper.legend_text(getRoomArea(4500))")
    assert "Snow Spire" in text and "explored" in text, text
    assert "B bank" in text, text
    assert "field" in text, text
    # Mudlet's map info: the legend is registered and on
    assert m.lua("local t, b = EK.mapper.legend_info(4500, 1, getRoomArea(4500), getRoomArea(4500)) return t") == text
    m.type("ek map legend")
    m.wait(lambda: "not visited yet" in m.shown(), "legend printed", 10)
    no_errors(m)


class BagWorld(ItemWorld):
    """ItemWorld with bags: look in / get / get all / put by 'N.word', donate (not trash), drop and sacrifice from the
    floor. Words count carried items before worn ones, as Erion does."""

    def __init__(self, items, bags):
        super().__init__(items)
        self.bags = bags            # bag name -> list of item dicts inside
        self.floor, self.donated, self.sacrificed = [], [], []

    def bag(self, ref):
        it = self.pick(ref, self.carried() + self.worn())
        return it if it and it["name"] in self.bags else None

    def handle(self, cmd, srv):
        low = cmd.strip().lower()
        parts = low.split()
        if low.startswith("look in "):
            b = self.bag(low[8:])
            other = self.pick(low[8:], self.carried())
            if not b and other:
                srv.respond("%s%s is not a container." % (other["name"][0].upper(), other["name"][1:]))
                return True
            if not b:
                srv.respond("You do not see that here.")
                return True
            inside = self.bags[b["name"]]
            srv.respond("%s (carried) holds:" % b["name"],
                        *(["     %s (%d)" % (i["name"], i.get("level", 10)) for i in inside] or ["     Nothing."]))
            return True
        if parts and parts[0] == "lore" and len(parts) == 3 and self.bag(parts[2]):
            it = self.pick(parts[1], self.bags[self.bag(parts[2])["name"]])
            srv.respond(*(self.lore(it) if it else ["You do not see that in it."]))
            return True
        if parts and parts[0] == "get" and len(parts) == 3:
            b = self.bag(parts[2])
            if not b:
                srv.respond("You do not see that here.")
                return True
            inside = self.bags[b["name"]]
            took = list(inside) if parts[1] == "all" else [x for x in [self.pick(parts[1], inside)] if x]
            if not took:
                srv.respond("You see nothing like that in the %s." % parts[2])
                return True
            for it in took:
                inside.remove(it)
                self.items.insert(0, dict(it, worn=None))
            srv.respond(*["You get %s from %s." % (it["name"], b["name"]) for it in took])
            return True
        if parts and parts[0] == "put" and len(parts) == 3:
            b = self.bag(parts[2])
            it = self.pick(parts[1], self.carried())
            if not b or not it:
                srv.respond("You do not have that item.")
                return True
            if it.get("noput"):
                srv.respond("You can't let go of it.")
                return True
            self.items.remove(it)
            self.bags[b["name"]].append(it)
            srv.respond("You put %s in %s." % (it["name"], b["name"]))
            return True
        if parts and parts[0] == "unkeep":
            it = self.pick(parts[1], self.carried())
            if it:
                it["keep"] = False
            srv.respond("You no longer keep %s." % it["name"] if it else "You do not have that item.")   # test-only wording
            return True
        if parts and parts[0] == "donate":
            it = self.pick(parts[1], self.carried())
            if not it:
                srv.respond("You do not have that item.")
            elif it["type"] == "container":
                srv.respond("You can't donate containers.")
            elif it["type"] == "trash":
                srv.respond("You can't donate that.")
            else:
                self.items.remove(it)
                self.donated.append(it["name"])
                srv.respond("You donate %s." % it["name"])
            return True
        if parts and parts[0] == "drop" and "corpse" not in low:
            it = self.pick(parts[1], self.carried())
            if not it:
                srv.respond("You do not have that item.")
                return True
            if it.get("keep"):
                srv.respond("%s is kept. Use the 'unkeep' command to remove the keep flag." % it["name"])
                return True
            self.items.remove(it)
            self.floor.insert(0, it)
            srv.respond("You drop %s." % it["name"])
            return True
        if parts and parts[0] == "sacrifice":
            it = self.pick(parts[1], self.floor)
            if not it:
                srv.respond("You do not see that here.")
                return True
            self.floor.remove(it)
            self.sacrificed.append(it["name"])
            srv.respond("The gods give you 1 gold for your sacrifice of %s." % it["name"])
            return True
        return super().handle(cmd, srv)


def test_organize_plans_upgrades_pets_gear_junk_and_bags_and_moves_nothing(mud):
    s = FakeErion(level=60, pets=((1, 100),))
    flat = ["Max Weight Inside: 0/5", "Max Items Inside: 1/5", "", "Items inside weigh 100% of their usual weight."]
    light = ["Max Weight Inside: 1/600", "Max Items Inside: 1/300", "", "Items inside weigh 70% of their usual weight."]
    kitten = dict(name="a kitten backpack", type="container", value=100, worn=None, vnum=7201, lore_extra=flat, keep=True)
    climbing = dict(name="a green mountain climbing bag", type="container", value=59, worn=None, vnum=7202, lore_extra=light)
    world = BagWorld([
        dict(name="a plain silver necklace", slot="neck", type="armor", value=27, stats={"hitpoints": 30}, worn=0, vnum=7210),
        dict(name="a gold amulet", slot="neck", type="armor", value=40, stats={"hitpoints": 30}, worn=1, vnum=7211),
        dict(name="a jeweled tiara", slot="head", type="armor", value=90, stats={"constitution": 5, "hitpoints": 40}, worn=2,
             vnum=7212),
        dict(name="a fur cape", slot="back", type="armor", value=60, stats={"hitpoints": 30}, worn=3, vnum=7213),
        kitten, climbing,
        dict(name="a cat collar", slot="neck", type="armor", value=5, stats={"wisdom": 1}, worn=None, vnum=7214),
        dict(name="a mossy snail shell", slot="back", type="armor", value=15, stats={"hitpoints": 5}, worn=None, vnum=7215),
        dict(name="a pair of gloves", slot="hands", type="armor", value=50, stats={"wisdom": 1}, worn=None, vnum=7216),
        dict(name="a Pill of Remedy", type="pill", value=100, worn=None, vnum=7217),
        dict(name="a cotton cloak", slot="back", type="armor", value=20, stats={"hitpoints": 3}, worn=None, vnum=7220),
        dict(name="a bag of salt", type="trash", value=101, worn=None, vnum=7221),
        dict(name="a potion of healing", type="potion", value=300, worn=None, vnum=7222),
        dict(name="a small key", type="key", value=1, worn=None, vnum=7223),
        dict(name="a three person toboggan", type="furniture", value=32, worn=None, vnum=7224),
        dict(name="an emerald dragon eye", type="treasure", value=0, worn=None, vnum=7225, flags="nolocate"),
        dict(name="a lucky charm", type="treasure", value=40, worn=None, vnum=7226, noput=True),
        dict(name="a sealed letter", type="treasure", value=0, worn=None, vnum=7227, flags="quest"),
    ], {
        "a kitten backpack": [dict(name="a bee stinger", type="trash", value=3, vnum=7218)],
        "a green mountain climbing bag": [dict(name="a golden circlet", slot="head", type="armor", value=300,
                                                stats={"hitpoints": 80, "constitution": 8}, vnum=7219)],
    })
    s.handlers.append(world.handle)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    # the plan first: nothing changes
    m.type("ek organize")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'organize_plan'") == 1, "plan", 120)
    plan = m.sql("SELECT line FROM events WHERE kind = 'organize_plan'")
    assert "bags kept: a green mountain climbing bag [1.bag] (items inside weigh 70%" in plan, plan
    assert "a kitten backpack [1.backpack] (items inside keep their full weight" in plan, plan
    assert "bag of salt [" not in plan and "bags left as they are" not in plan, plan
    assert "look in 1.salt" in s.received and m.sql("SELECT count(*) FROM events WHERE kind = 'container_not'") == 1
    assert "wear a golden circlet on Head" in plan and "out of a green mountain climbing bag #1" in plan, plan
    assert "give a jeweled tiara to pet 1 (head" in plan and "give a mossy snail shell to pet 1 (back" in plan, plan
    assert "not worth carrying (donate): a cat collar" in plan and "a bee stinger" in plan, plan
    assert "into a green mountain climbing bag [1.bag]" in plan and "a pair of gloves" in plan, plan
    assert "kept as spares for new pets: a cotton cloak (back, pet score 3)" in plan, plan
    assert "stays at hand (quaffed in a fight): a potion of healing" in plan, plan
    assert "stays at hand (doors want keys at hand): a small key" in plan, plan
    assert "stays at hand (eaten from your inventory (every Pill of Remedy)): a Pill of Remedy" in plan, plan
    assert "stays at hand (a quest item, turned in from your inventory): a sealed letter" in plan, plan
    # every piece kept, and why
    assert "kept, and why (8 pieces):" in plan, plan
    assert "kept by its type: potion: a potion of healing" in plan and "flagged quest: a sealed letter" in plan, plan
    assert "kept by its type: treasure: a lucky charm" in plan and "flagged nolocate: an emerald dragon eye" in plan, plan
    assert not [c for c in s.received if c.split()[0] in ("get", "put", "donate", "drop", "sacrifice", "give", "wear")]
    # 'go': the plan is yours to do; nothing is moved
    m.type("ek organize go")
    m.wait(lambda: "the plan above is yours to do" in m.shown(), "said", 120)
    assert not [c for c in s.received if c.split()[0] in ("get", "put", "donate", "drop", "sacrifice", "give", "wear")]
    no_errors(m)


def test_scout_judges_the_mobs_you_walk_into_and_the_zone_with_the_evidence(mud):
    s = FakeErion(level=60, pets=((1, 100),))
    s.add_room(990010, "A Burned Shrine", "Ashen Gate", {"w": 4500})
    s.rooms[4500]["exits"]["e"] = 990010
    s.add_mob(990010, "the burned samurai", "samurai", 900, level=70, desc="(Level 70)(E) The burned samurai is here.")
    s.add_mob(990010, "a cinder rat", "rat", 50, level=57, desc="(Level 57)(E) A cinder rat is here.")
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    ch = m.lua("return EK.state.char")
    t = m.lua("return string.format('%.0f', EK.util.now())")
    t = int(t)
    # it killed you twice at your level, and attacked you on sight; the rat died easily three times
    m.lua("local ch, t = %r, %d " % (ch, t) +
          "for i = 1, 2 do EK.db.insert('fights', { char = ch, start = t - 9000 - i * 100, stop = t - 8990 - i * 100, "
          "mob = 'the burned samurai', area = 'Ashen Gate', level = 60, outcome = 'death', hp_max = 1000, hp_start = 1000, hp_min = 0 }) "
          "EK.db.insert('deaths', { ts = t - 8980 - i * 100, char = ch, area = 'Ashen Gate', killer = 'the burned samurai', line = 'x' }) "
          "EK.db.insert('events', { ts = t - 9000 - i * 100, kind = 'aggro', detail = 'the burned samurai', line = 'Ashen Gate' }) end "
          "for i = 1, 3 do EK.db.insert('fights', { char = ch, start = t - 5000 - i * 100, stop = t - 4990 - i * 100, "
          "mob = 'a cinder rat', area = 'Ashen Gate', level = 60, outcome = 'kill', xp = 50, hp_max = 1000, hp_start = 1000, hp_min = 980 }) end "
          "EK.db.insert('events', { ts = t - 600, kind = 'hunted', detail = 'the burned samurai', line = 'Ashen Gate' }) "
          "EK.db.insert('events', { ts = t - 300, kind = 'hunted', detail = 'a translucent wraith', line = 'Necroton' }) "
          "EK.hunt.hunted_by, EK.hunt.hunted_ts = 'a translucent wraith', EK.util.now() - 300 "
          "return 1")
    m.type("e")
    m.wait(lambda: here(m) == "990010", "in")
    m.wait(lambda: "CERTAIN DEATH" in m.shown(), "judged", 30)
    shown = m.shown()
    line = [l for l in shown.splitlines() if "scout the burned samurai" in l][0]
    assert "10 levels above you (more than three)" in line and "killed you 2 times" in line, line
    assert "at level 60" in line or "since you turned level 60" in line, line
    assert "attacks on sight (2 of 2 fights)" in line and "tracked you 1 time" in line, line
    rat = [l for l in shown.splitlines() if "scout a cinder rat" in l][0]
    assert "EASY WIN" in rat and "you won 3 of 3" in rat, rat
    m.wait(lambda: "scout zone Ashen Gate" in m.shown(), "zone told once you stay", 30)
    zone = [l for l in m.shown().splitlines() if "scout zone Ashen Gate" in l][0]
    assert "DEADLY" in zone and "you died here 2 times" in zone and "the burned samurai 2x at 60" in zone, zone
    assert "attack on sight: the burned samurai" in zone and "tracked you: the burned samurai (1x" in zone, zone
    assert "certain death)" in zone and "wraith" not in zone, zone
    # a scan's rooms around, judged the same way
    def scan(cmd, srv):
        if cmd.strip().lower() == "scan":
            srv.respond("Right here you see:", "     - (Level 70)(E) the burned samurai", "     - (E) Morbius",
                        "1 west you see:", "     - (Level 61)(N) a sooty goblin (2)")
            return True
        return False
    s.handlers.insert(0, scan)
    m.type("scan")
    m.wait(lambda: "scout 1 west: 2x a sooty goblin L61: EVEN FIGHT" in m.shown(), "scan judged", 30)
    # your quest's mob is marked in a scan (Erion tags it only in the room itself)
    m.lua("EK.quest.quest = { verb = 'slay', mob = 'a sooty goblin', deadline = EK.util.now() + 600 } return 1")
    m.type("scan")
    m.wait(lambda: "scout 1 west: QUEST TARGET 2x a sooty goblin L61" in m.shown(), "quest target marked", 30)
    m.lua("EK.quest.quest = nil return 1")
    m.type("ek scout samurai")
    m.wait(lambda: m.shown().count("scout the burned samurai L70: CERTAIN DEATH") >= 2, "asked", 30)
    no_errors(m)


def test_the_map_strip_border_stays_42_pixels_however_often_mudlet_restarts(mud):
    """Mudlet saves the top border with the profile: the strip read it as its base and added 42 on every start
    (live: 294 px after some restarts, the main feed squeezed into the lower half)."""
    s = FakeErion(level=60)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.wait(lambda: m.lua("return tostring(EK.gauges.strip and EK.gauges.strip.active)") == "true", "strip shown", 30)
    assert m.lua("return tostring(getBorderSizes().top)") == "42"
    # a restart with the border saved at 126, and the strip made anew
    m.lua("for _, c in ipairs(EK.gauges.strip.cells) do c:hide() end EK.gauges.strip = nil setBorderTop(126) return 1")
    m.wait(lambda: m.lua("return tostring(getBorderSizes().top)") == "42", "back to 42", 30)
    # a reload that kept an old strip built on a bigger border
    m.lua("EK.gauges.strip.top = 252 EK.gauges.strip.active = false setBorderTop(294) return 1")
    m.wait(lambda: m.lua("return tostring(getBorderSizes().top)") == "42", "reset from 294", 30)
    assert m.lua("return tostring(EK.gauges.strip.top)") == "0"
    m.lua("EK.settings.set('map.strip_base', '20') return 1")
    m.wait(lambda: m.lua("return tostring(getBorderSizes().top)") == "62", "a base of your own", 30)
    no_errors(m)


def test_buffup_casts_the_next_buff_that_is_off_and_says_when_one_wears_off(mud):
    s = FakeErion(level=40, pets=((1, 100),))
    on = {"darkvision": "(1:00:00)", "true sight": "(permanent)"}

    def buffs(cmd, srv):
        low = cmd.strip().lower()
        if low == "aff":
            srv.respond("", "You are affected by:", *["%-20s L.40  : something %s" % (k, v) for k, v in on.items()])
            return True
        for sp in ("unholy symbol", "disguise", "darkvision", "true sight", "banshee aura"):
            if low.startswith("cast '%s'" % sp):
                on[sp] = "(1:00:00)"
                srv.respond("You feel %s settle on you." % sp)
                return True
        return False
    s.handlers.insert(0, buffs)
    m = mud(s, buffs=True)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.necro.on_spells({ 'Unholy symbol            : 52%   34', 'True sight               : 50%   23', "
          "'Disguise                 : 50%   32', 'Darkvision               : 60%   15', 'Fear                     : 50%   30' }, nil, true) return 1")
    # one cast a press: the first buff that is off, and the rest named
    m.type("buffup")
    m.wait(lambda: "cast 'unholy symbol' Morbius" in s.received, "the first that is off", 30)
    m.wait(lambda: "still off: disguise" in m.shown(), "the rest named")
    time.sleep(1)
    assert len([c for c in s.received if c.startswith("cast ")]) == 1, s.received[-20:]
    m.type("buffup")
    m.wait(lambda: "cast 'disguise'" in s.received, "the next press: the next one", 30)
    casts = [c for c in s.received if c.startswith("cast ")]
    assert "cast 'darkvision'" not in casts and "cast 'true sight'" not in casts and "cast 'fear'" not in casts, casts
    m.type("buffup")
    m.wait(lambda: "buffup: all your buffs are on" in m.shown(), "all on", 30)
    # a buff that wears off is said, with 'buffup' as a link; nothing is cast for you
    n = s.received.count("cast 'unholy symbol' Morbius")
    time.sleep(5)                         # (a wear-off line within 5 s of the cast is the refresh of a recast)
    del on["unholy symbol"]
    s.push("The ancient, unholy symbol fades from your body.")
    m.wait(lambda: "buffup: unholy symbol is off" in m.shown(), "said", 15)
    time.sleep(1)
    assert s.received.count("cast 'unholy symbol' Morbius") == n
    m.type("buffup ?")
    m.wait(lambda: "buffup: a buff that wears off is said (on; 'buffup off' stops it)" in m.shown(), "status", 10)
    # a death takes every buff, even one whose "binds with your body" came a moment before (live)
    m.type("buffup off")
    m.type("buffup")
    m.wait(lambda: s.received.count("cast 'unholy symbol' Morbius") == n + 1, "cast again", 30)
    s.push("An unholy symbol binds its magic with your body.")
    time.sleep(0.5)
    on.clear()
    on["true sight"] = "(permanent)"
    m.lua("EK.emit('died', 'an imp') return 1")
    m.type("buffup")
    m.wait(lambda: s.received.count("cast 'unholy symbol' Morbius") == n + 2, "recast after the death", 30)
    assert "cast 'true sight'" not in s.received
    # an 'aff' whose answer is something else is not taken for your affects
    m.lua("EK.hunt.active = { ['disguise'] = true } return 1")
    assert m.lua("return tostring(EK.hunt.on_aff({ 'You feel the ethereal bind take hold.' }))") == "again"
    assert m.lua("return tostring(EK.hunt.active['disguise'])") == "true"
    no_errors(m)


def test_moves_stay_paired_with_their_answers_after_an_answer_that_begins_with_an_empty_line(mud):
    """live, UnderDark South's prison: 'look eye' was answered "\nA blood shot eye that looks half mad.", read as
    something Erion said by itself, and stayed waiting; every move after it was paired one off ("Alas, you cannot go
    south." logged for a north)."""
    s = FakeErion(level=22, pets=((1, 100),))
    looks = {"look eye": ["", "A blood shot eye that looks half mad."],
             "look mob": ["", "You feel a chill as you look at it."]}      # (an answer that looks like one Erion says by itself)

    def look(cmd, srv):
        if cmd.strip().lower() in looks:
            srv.respond(*looks[cmd.strip().lower()])
            return True
        return False
    s.handlers.insert(0, look)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    def refused(n):
        return m.sql("SELECT count(*) FROM events WHERE kind = 'move_refused' AND detail = '4500:w'") == n
    # an answer that begins with an empty line: paired with its own command
    m.type("look eye")
    m.type("w")
    m.wait(lambda: refused(1), "the refusal is the w's", 20)
    m.type("e")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'move_refused' AND detail = '4500:e'") == 1, "and the e's", 20)
    # one that is read as unasked: the next move's answer puts the queue back in step
    m.type("look mob")
    m.type("w")
    m.wait(lambda: refused(2), "still the w's", 20)
    m.type("n")
    m.wait(lambda: here(m) == "4501", "moved", 20)
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'move_unclear'") == 0
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'move_resync'") >= 1
    assert m.lua("return tostring(#EK.mapper.sent)") == "0"
    no_errors(m)


def _scan_handler(s):
    """Erion's scan: the mobs here and one room in each direction (Level tags, like the live game)."""
    long = {"n": "north", "s": "south", "e": "east", "w": "west", "u": "up", "d": "down"}

    def line(mob):
        return "     - (Level %d)(E) %s" % (mob.level or 50, mob.name)

    def scan(cmd, srv):
        if cmd.strip().lower() != "scan":
            return False
        out = ["Right here you see:"] + [line(x) for x in s.mobs.get(s.vnum, [])]
        for d, to in s.rooms[s.vnum]["exits"].items():
            there = s.mobs.get(to, [])
            if there:
                out += ["1 %s you see:" % long.get(d, d)] + [line(x) for x in there]
        srv.respond(*out)
        return True
    return scan


def test_a_command_that_opens_a_way_is_learned_marked_noted_and_walked_through(mud):
    import threading
    s = FakeErion(level=60)
    s.add_room(990200, "A Rock Wall", "Accursed Ruins", {"d": 4500}, back={"u": 4500})
    s.add_room(990201, "A Clotted Passage of Thornbushes", "Accursed Ruins", {"s": 990200})
    s.add_room(990202, "Near the Thornbushes", "Accursed Ruins", {"s": 990201}, back={"n": 990201})

    def part(cmd, srv):
        if cmd.strip().lower() != "part bushes" or srv.vnum != 990200:
            return False
        srv.rooms[990200]["exits"]["n"] = 990201
        srv.respond("You carefully part the bushes and open up the passageway in the rock wall.")
        threading.Timer(1.5, lambda: srv.rooms[990200]["exits"].pop("n", None)).start()
        return True
    s.handlers.insert(0, part)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.type("u")
    m.wait(lambda: here(m) == "990200", "at the rock wall")
    m.type("n")
    m.wait(lambda: "Alas, you cannot go north." in m.shown(), "closed")
    m.type("part bushes")
    m.wait(lambda: "Map: 'part bushes' opens the way north here (room 990200)" in m.shown(), "learned")
    m.type("n")
    m.wait(lambda: here(m) == "990201", "through")
    m.type("n")
    m.wait(lambda: here(m) == "990202", "beyond")
    time.sleep(1.6)                       # the bushes close behind you
    m.type("s")
    m.wait(lambda: here(m) == "990201", "back 1")
    m.type("s")
    m.wait(lambda: here(m) == "990200", "back at the wall")
    m.wait(lambda: "Here: 'part bushes' opens the way north (A Clotted Passage of Thornbushes)." in m.shown(), "the note")
    assert m.lua("return getRoomChar(990200)") == "O"
    assert m.lua("return getRoomUserData(990200, 'ek.open.n')") == "part bushes"
    m.type("d")
    m.wait(lambda: here(m) == "4500", "home")
    # a walk stops before the hidden way and offers its command; you open it, and the walk goes through
    mark = len(s.received)
    m.type("mgo 990202")
    m.wait(lambda: here(m) == "990200", "stopped before the way", 30)
    m.wait(lambda: "the way n opens with 'part bushes'" in m.shown(), "offered")
    time.sleep(0.5)
    assert s.received[mark:] == ["up"], s.received[mark:]
    m.type("part bushes")
    m.type("mgo 990202")
    m.wait(lambda: here(m) == "990202", "walked through", 30)
    assert s.received[mark:] == ["up", "part bushes", "n", "n"], s.received[mark:]
    m.type("ek map openers")
    m.wait(lambda: "'part bushes' opens north to 990201, used 1 time" in m.shown(), "listed")
    # eb: ethereal bind on you, a target, or a pet by number
    mark = len(s.received)
    m.type("eb")
    m.wait(lambda: s.received[mark:mark + 1] == ["cast 'ethereal bind'"], "eb", 10)
    m.type("eb 3")
    m.wait(lambda: s.received[mark:mark + 2] == ["cast 'ethereal bind'", "cast 'ethereal bind' 3.pet"], "eb 3", 10)
    no_errors(m)


def test_walks_stop_at_quest_targets_and_the_quest_item_is_offered(mud):
    s = FakeErion(level=60)
    s.add_room(990400, "A Dusty Shed", "Snow Spire", {"w": 4500}, back={"e": 4500})
    s.add_room(990401, "Temple Hall", "Snow Spire", {"w": 990400}, back={"e": 990400})
    s.add_room(990402, "Priests Chamber", "Snow Spire", {"w": 990401}, back={"e": 990401})
    s.objects = {990400: ["     A rusty crowbar lies in the dust."]}
    s.add_mob(990401, "a retired priest", "priest", 500, level=55,
              desc="[QUEST TARGET](Level 55)(N) A retired priest still lives in the temple.")

    def get(cmd, srv):
        c = cmd.strip().lower()
        if c.startswith("get ") and srv.objects.get(srv.vnum):
            srv.objects[srv.vnum] = []
            srv.respond("You get %s." % c.split(None, 1)[1])
            return True
        return False
    s.handlers.insert(0, get)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    time.sleep(3)
    m.lua("local a = getRoomArea(4500) for _, v in ipairs({990400, 990401, 990402}) do addRoom(v) setRoomArea(v, a) end "
          "setRoomName(990400, 'A Dusty Shed') setRoomName(990401, 'Temple Hall') setRoomName(990402, 'Priests Chamber') "
          "setExit(4500, 990400, 'e') setExit(990400, 990401, 'e') setExit(990401, 990402, 'e') "
          "setExit(990400, 4500, 'w') setExit(990401, 990400, 'w') setExit(990402, 990401, 'w') return 1")
    m.type("mgo 990402")
    m.wait(lambda: here(m) == "990401", "stopped at the target", 20)
    m.wait(lambda: "[QUEST TARGET] here (room 990401, Temple Hall); walk stopped" in m.shown(), "said")
    time.sleep(1.5)
    assert here(m) == "990401"
    # the shed's crowbar was noted on the way: ek find knows where
    assert m.sql("SELECT count(*) FROM room_objects WHERE vnum = 990400") == 1
    m.type("ek find crowbar")
    m.wait(lambda: "A rusty crowbar lies in the dust. - room 990400 (A Dusty Shed" in m.shown(), "found in find")
    s.mobs[990401][0].desc = "A retired priest still lives in the temple."
    # a recover quest's object stops a walk and its 'get' is offered as a link
    s.objects = {990402: ["     The broken hilt of a soldier's ruby lies useless in the dirt. (1)",
                          "     (QUEST)(G) The fabled ruby of Erion lies here. (100)"]}
    m.lua("EK.quest.quest = { verb = 'recover', mob = 'the fabled ruby', deadline = os.time() + 600 } return 1")
    s.mobs[990401] = []
    m.type("mgo 990402")
    m.wait(lambda: here(m) == "990402", "walked", 20)
    m.wait(lambda: "your quest's the fabled ruby is here (room 990402)" in m.shown(), "said")
    # the broken hilt "of a soldier's ruby" is listed first: the second ruby is the quest's
    m.wait(lambda: "'get 2.ruby'" in m.shown(), "the command")
    time.sleep(1)
    assert not [c for c in s.received if c.startswith("get ")], "nothing picked up for you"
    got = m.lua("local it = { words = { 'fabled', 'ring' } } local f = EK.stops.names_item "
                "return tostring(f('(n)(s)(shop) aloryl the shopkeeper is caring for her pets.', it)) .. ' ' .. "
                "tostring(f('     (quest)(g) the fabled ring of erion lies here. (104)', it))")
    assert got == "nil ring", got
    got = m.lua("local it = { words = { 'fabled', 'sword' } } local f = EK.stops.names_item "
                "return tostring(f(\"     the broken hilt of a soldier's sword lies useless in the dirt. (1)\", it))")
    assert got == "nil", got
    s.objects = {990401: ["(N)(S)(Shop) Aloryl the shopkeeper is caring for a fabled ring.", "     A pile of coins glitters here."]}
    m.lua("EK.quest.quest = { verb = 'recover', mob = 'the fabled ring', deadline = os.time() + 600 } return 1")
    m.type("mgo 990401")
    m.wait(lambda: here(m) == "990401", "walked")
    time.sleep(1.5)
    assert "get ring" not in s.received and "your quest's the fabled ring" not in m.shown(), ([c for c in s.received if "ring" in c], [l for l in m.shown().split("\n") if "ring" in l.lower()][-8:])
    no_errors(m)


def test_after_a_flee_that_does_not_recall_disguise_and_invisibility_cover_you(mud):
    s = FakeErion(level=60)
    bear = s.add_mob(4500, "a cave bear", "bear", 50000, level=58, dmg=5)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.necro.known['disguise'] = true EK.necro.known['invisibility'] = true return 1")
    s.fighting = bear
    s.push(*s.round("claw", 10))
    time.sleep(0.4)
    s.push(*s.round("claw", 10))
    m.wait(lambda: m.lua("return tostring(EK.state.fighting())") == "true", "fighting")
    m.type("flee")
    m.wait(lambda: "fled: disguise (a cave bear cannot track you)" in m.shown(), "offered as a link", 10)
    time.sleep(0.5)
    assert not [c for c in s.received if "disguise" in c], "nothing cast for you"
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'flee_advice'") == 1
    # what you then do is what the record keeps
    m.type("cast 'disguise'")
    m.wait(lambda: m.sql("SELECT actions FROM flees") == "disguise", "kept", 10)
    s.fighting = bear
    s.push(*s.round("claw", 10))
    m.wait(lambda: m.sql("SELECT outcome FROM flees") == "tracked", "it came back: tracked", 15)
    m.type("ek flees")
    m.wait(lambda: "-> tracked (a cave bear)" in m.shown(), "report", 10)
    # with enough flees on record, the record decides: disguise went wrong every time, nothing did not
    m.lua("for i = 1, 6 do "
          "EK.db.insert('flees', { id = 9000 + i, ts = 1797000000 + i, char = EK.state.char, mob = 'a rat', hp = 80, actions = 'disguise', outcome = 'tracked' }) "
          "EK.db.insert('flees', { id = 9100 + i, ts = 1797000000 + i, char = EK.state.char, mob = 'a rat', hp = 80, actions = '', outcome = 'safe' }) "
          "end EK.db.flush() EK.tactics.flee_stats_cache = nil return 1")
    got = m.lua("local p = EK.tactics.flee_decide({ mob = 'a rat', hp = 80, others = 0, tracked = 0, knows_disguise = true, "
                "knows_invis = true }) local o = {} for _, x in ipairs(p) do o[#o + 1] = x.action end return table.concat(o, ',')")
    assert got == "", got
    assert m.lua("return tostring(EK.tactics.flee_verdict('disguise'))") == "skip"
    # hurt: recall by the rule (nothing on record against it)
    got = m.lua("local p = EK.tactics.flee_decide({ mob = 'a rat', hp = 30, others = 0, tracked = 0, knows_disguise = false, "
                "knows_invis = false }) local o = {} for _, x in ipairs(p) do o[#o + 1] = x.action end return table.concat(o, ',')")
    assert got == "recall", got
    no_errors(m)


def test_shop_upgrades_are_said_in_the_shop_listed_by_ek_shops_and_at_a_level_up(mud):
    s = FakeErion(level=60)
    s.add_room(990500, "Ring Shop", "Snow Spire", {"w": 4500}, back={"e": 4500})

    def shop(cmd, srv):
        c = cmd.strip().lower()
        if c == "list" and srv.vnum == 990500:
            srv.respond("[Num Lvl  Price Qty] Item                           Item Type",
                        "[  1  55   1200 -- ] a ruby ring                    jewelry",
                        "[  2  65   9000 -- ] a diamond ring                 jewelry")
            return True
        if c.startswith("appraise ") and srv.vnum == 990500:
            n = int(c.split()[1])
            name, lv, hp = {1: ("a ruby ring", 55, 40), 2: ("a diamond ring", 65, 90)}[n]
            srv.respond("=" * 40, "Names   : ring " + name.split()[1], "Short   : " + name, "Vnum    : %d" % (77000 + n),
                        "Level   : %d" % lv, "Worth   : 100 gold", "Weight  : 1", "Worn    : take, finger",
                        "Type    : jewelry", "(Object): hitpoints               +%d" % hp, "=" * 40)
            return True
        return False
    s.handlers.insert(0, shop)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    time.sleep(3)
    m.lua("local a = getRoomArea(4500) addRoom(990500) setRoomArea(990500, a) setRoomName(990500, 'Ring Shop') "
          "setExit(4500, 990500, 'e') setExit(990500, 4500, 'w') return 1")
    m.lua("EK.items.worn = { { slot = 'Worn on Finger', item = nil } } EK.pets.levels = { [1] = 50, [2] = 50 } return 1")
    m.lua("EK.places.add(990500, 'shop', 'test', nil, true) return 1")
    m.type("e")
    m.wait(lambda: here(m) == "990500", "in the shop")
    time.sleep(1)
    assert "list" not in s.received, "nothing read for you"
    for c in ("list", "appraise 1", "appraise 2"):
        m.type(c)
        time.sleep(0.6)
    m.wait(lambda: "BETTER for YOU: a ruby ring (#1, 1,200 gold, level 55) in finger" in m.shown(), "in-store verdict", 40)
    assert "+40 hitpoints" in m.shown()
    m.type("w")
    m.wait(lambda: here(m) == "4500", "out")
    m.type("ek shops")
    m.wait(lambda: "at Ring Shop, Snow Spire (mgo 990500, 1 steps) - 'buy 1' there" in m.shown(), "ek shops")
    m.type("ek shops later")
    m.wait(lambda: "LATER for YOU: a diamond ring (#2, 9,000 gold, level 65)" in m.shown(), "later")
    # a level gained: the report by itself
    s.level = 65
    s.push("You raise a level!")
    m.wait(lambda: "level 65 - shop items that would make you or your pets stronger now" in m.shown(), "at the level", 20)
    no_errors(m)


def test_every_command_the_profile_makes_has_its_help(mud):
    s = FakeErion()
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    missing = m.lua(
        "local out = {} "
        "for name in pairs(azmud.host.aliases or {}) do "
        "  if not (EK.help.by[name] or EK.help.by['ek ' .. name]) then out[#out + 1] = name end end "
        "return table.concat(out, ',')")
    assert missing == "", missing
    src = open(os.path.join(KIT, "commands.lua")).read()
    cmds = set(re.findall(r'cmd == "([a-z]+)"', src))
    gaps = [c for c in sorted(cmds) if m.lua("return tostring(EK.help.by['ek %s'] ~= nil or EK.help.by['%s'] ~= nil)" % (c, c)) != "true"]
    assert not gaps, gaps
    m.type("ek help find")
    m.wait(lambda: "ek find - what the kit knows of something" in m.shown(), "entry")
    m.type("ek help buffup")
    m.wait(lambda: "settings: buffup.keep = off" in m.shown(), "settings shown")
    m.type("ek help events")
    m.wait(lambda: "ek hangman - hangman: the next letter to guess, as a link" in m.shown(), "topic")
    m.type("ek help assist")
    m.wait(lambda: "one game action" in m.shown() or "sends at most one game" in m.shown(), "the rules")
    m.type("ek help")
    m.wait(lambda: "combat - fighting: px and the spell keys:" in m.shown(), "index")
    no_errors(m)


def test_mgo_lists_rooms_of_the_same_name_grouped_by_the_exits_between_them_and_walks_to_the_nearest(mud):
    s = FakeErion(level=60)
    s.add_room(990700, "A Dim Copse", "Snow Spire", {"w": 4500}, back={"e": 4500})
    s.add_room(990701, "A Dim Copse", "Snow Spire", {"w": 990700}, back={"e": 990700})
    s.add_room(990702, "A Clearing", "Snow Spire", {"w": 990701}, back={"e": 990701})
    s.add_room(990703, "A Dim Copse", "Snow Spire", {"w": 990702}, back={"e": 990702})
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    time.sleep(3)
    m.lua("local a = getRoomArea(4500) for _, v in ipairs({990700, 990701, 990702, 990703}) do addRoom(v) setRoomArea(v, a) end "
          "setRoomName(990700, 'A Dim Copse') setRoomName(990701, 'A Dim Copse') setRoomName(990702, 'A Clearing') "
          "setRoomName(990703, 'A Dim Copse') "
          "setExit(4500, 990700, 'e') setExit(990700, 990701, 'e') setExit(990701, 990702, 'e') setExit(990702, 990703, 'e') "
          "setExit(990700, 4500, 'w') setExit(990701, 990700, 'w') setExit(990702, 990701, 'w') setExit(990703, 990702, 'w') return 1")
    m.type("mgo a dim copse")
    m.wait(lambda: "mgo: 3 rooms called 'A Dim Copse', in 2 groups of rooms next to each other:" in m.shown(), "listed")
    sh = m.shown()
    assert "group 1: 2 rooms in Snow Spire, nearest 990700 (1 steps)" in sh, sh[-1500:]
    assert "990700 next to: e 990701" in sh and "990701 next to: w 990700" in sh
    assert "990703 next to none of them" in sh
    m.wait(lambda: here(m) == "990700", "walked to the nearest")
    no_errors(m)


def test_word_game_fits_come_as_whole_commands_and_game_lines_become_metric_tables(mud):
    s = FakeErion(level=100)
    helps = []

    def h(cmd, srv):
        low = cmd.strip().lower()
        if low == "help guess the phrase":
            helps.append(low)
            srv.respond("Keywords: guess the phrase guessphrase", "Id      : 1391", "Category: Leisure",
                        "Syntax: guessphrase <phrase>", "", "The basic premise of Guess the Phrase is ...")
            return True
        if low == "help scrambled":
            helps.append(low)
            srv.respond("Keywords: scrambled", "Syntax: unscramble <phrase>", "", "Unscramble the phrase.")
            return True
        return False
    s.handlers.insert(0, h)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("addRoom(990800) setRoomArea(990800, getRoomArea(4500)) setRoomName(990800, 'Inside the Bandit Tent') return 1")
    s.push("", "[GUESS] Guess the Phrase has started!", "The phrase is: ------ --- ------ ----")
    # the answer commands are known (help 1391 'guessphrase', help scrambled 'unscramble'): no help is read
    s.push("", "[GUESS] A letter has been revealed: Inside the -andit Tent")
    m.wait(lambda: "guessphrase Inside the Bandit Tent   (room)" in m.shown(), "the fit as a command", 20)
    assert helps == [], helps
    s.push("", "[GUESS] The phrase was: Inside the Bandit Tent")
    m.wait(lambda: m.sql("SELECT hit FROM phrase_games WHERE answer = 'Inside the Bandit Tent'") == 1, "kept, first fit right")
    s.push("", "[SCRAMBLE] Can you unscramble the phrase?", "The scrambled phrase is: laereeht dnib")
    m.wait(lambda: "unscramble ethereal bind   (skill)" in m.shown(), "scramble fit", 20)
    # no name has it: word by word, from the words the game has shown (live: "strips of kexwood bark")
    s.push("A bundle of strips of kexwood bark lies in the dirt.")
    time.sleep(1)
    m.lua("local b = EK.facts.wordbuf EK.facts.wordbuf = {} EK.facts.flush_words(b) EK.db.flush() return 1")
    s.push("", "[SCRAMBLE] Can you unscramble the phrase?", "The scrambled phrase is: rtsspi of ekwdoxo bakr")
    m.wait(lambda: "unscramble strips of kexwood bark   (words)" in m.shown(), "word by word", 20)
    assert "a wrong unscramble locks you out for a minute" in m.shown()
    # (a letter shown is shown everywhere: 391 live reveals, ..19)
    s.push("", "[GUESS] Guess the Phrase has started!", "The phrase is: s-ri-s of k-xwood b-rk")
    m.wait(lambda: "guessphrase strips of kexwood bark   (words)" in m.shown(), "guess word by word", 20)
    # ek phrase learn: both read again from Erion's help
    m.type("ek phrase learn")
    m.wait(lambda: helps == ["help guess the phrase", "help scrambled"], "commands read", 20)
    m.wait(lambda: "scramble: the answer goes as 'unscramble <answer>'" in m.shown(), "learned")
    # game lines into tables
    s.push("You buy a sweet red apple for 10 gold.",
           "[Player Deaths] Bob (L. 101) has been killed by a reindeer (L. 131).",
           "<<< Xyz has killed the 2000th monster! 2x EXP +30 Minutes! >>>",
           "You lost your concentration while trying to cast 'sun dome'.",
           "You receive 10 quest points and 433 gold!",
           "The Giver says to you, 'Congratulations on completing your quest! As a reward, I am giving you 23600 experience and 631 gold.'")
    m.wait(lambda: m.sql("SELECT count(*) FROM rewards") == 4, "rewards", 15)
    assert m.sql("SELECT amount FROM rewards WHERE source = 'quest' AND kind = 'xp'") == 23600
    assert m.sql("SELECT price FROM purchases WHERE item = 'a sweet red apple'") == 10
    assert m.sql("SELECT killer FROM player_deaths WHERE player = 'Bob'") == "a reindeer"
    assert m.sql("SELECT mult FROM xp_windows") == 2
    assert m.sql("SELECT spell FROM spell_fails") == "sun dome"
    # the lines stored before: read once in the background
    m.lua("EK.db.exec(\"INSERT INTO lines (ts, room, text) VALUES (1797000000, 4500, '[Player Deaths] Ann (L. 99) has been killed by "
          "the burned samurai (L. 106).')\") EK.db.flush() "
          "local r = EK.db.one('SELECT max(id) AS m FROM lines') "
          "EK.db.upsert('meta', { k = 'facts:until', v = tostring(r.m) }, { 'k' }, 'v = excluded.v') "
          "EK.db.upsert('meta', { k = 'facts:at', v = tostring(r.m - 1) }, { 'k' }, 'v = excluded.v') EK.db.flush() return 1")
    m.wait(lambda: m.sql("SELECT count(*) FROM player_deaths WHERE player = 'Ann'") == 1, "read from the stored lines", 15)
    m.type("ek data")
    m.wait(lambda: "a reindeer                     L131  killed 1 player" in m.shown(), "report", 15)
    no_errors(m)


def test_the_british_word_list_is_read_once_and_the_word_games_use_it(mud):
    s = FakeErion(level=100)
    m = mud(s, dictw=True)
    m.wait(lambda: here(m) == "4500", "located")
    m.wait(lambda: m.sql("SELECT count(*) FROM events WHERE kind = 'dict_loaded'") == 1, "read", 150)
    assert m.sql("SELECT count(*) FROM dict_words") == 128139
    assert m.sql("SELECT size FROM dict_words WHERE word = 'colour'") == 35
    assert m.sql("SELECT count(*) FROM dict_words WHERE word = 'color'") == 0
    assert m.sql("SELECT v FROM meta WHERE k = 'dict:version'") == "esdb-92f7c7b-gb70"
    m.type("ek dict")
    m.wait(lambda: "The word games use size 60 and under: 79,315 words" in m.shown(), "status")
    # hangman: words the game never showed are candidates now
    got = m.lua("local c = EK.hangman.candidates('-us-', 'aeio') local t = {} for _, x in ipairs(c) do t[x.word] = true end "
                "return tostring(#c) .. ' ' .. tostring(t.cusp) .. ' ' .. tostring(t.dusk)")
    n, cusp, dusk = got.split()
    assert int(n) >= 20 and cusp == "true" and dusk == "true", got
    # Guess the Phrase and Scrambled too, the words seen first
    got = m.lua("local o = EK.phrases.word_options('guess', 'cl-ister', 6, { c = true, l = true, i = true, s = true, t = true, e = true, r = true }) "
                "return o[1] and o[1].word or 'none'")
    assert got == "cloister", got
    got = m.lua("local o = EK.phrases.word_options('scramble', 'retsiolc', 6) return o[1] and o[1].word or 'none'")
    assert got == "cloister", got
    # read once: a reload of the kit does not read it again
    m.type("ek reload")
    time.sleep(25)
    assert m.sql("SELECT count(*) FROM events WHERE kind = 'dict_loaded'") == 1
    no_errors(m)


def test_guess_the_phrase_with_a_hidden_one_letter_word_gets_its_guessphrase_link(mud):
    s = FakeErion(level=100)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.db.exec(\"INSERT OR REPLACE INTO words (word, sig, n) VALUES ('pirate', 'x', 1287), ('pinene', 'x', 2), "
          "('measure', 'x', 10), ('of', 'x', 232417), ('on', 'x', 9000), ('rice', 'x', 7), ('ruce', 'x', 1)\") EK.db.flush() return 1")
    s.push("", "[GUESS] Guess the Phrase has started!", "The phrase is: - p----e")
    s.push("", "[GUESS] A letter has been revealed: - pir-te")
    m.wait(lambda: "guessphrase a pirate   (words)" in m.shown(), "the link", 20)
    # a hidden place is none of the letters shown: 'pinene' has the e shown at its end in a hidden place
    got = m.lua("local f = EK.phrases.fits_pattern return tostring(f('a pinene', '- p----e')) .. ' ' .. tostring(f('a pirate', '- p----e'))")
    assert got == "false true", got
    s.push("", "[GUESS] The phrase was: a pirate")
    m.wait(lambda: m.sql("SELECT hit FROM phrase_games WHERE answer = 'a pirate'") == 1, "the first fit was it")
    s.push("", "[GUESS] Guess the Phrase has started!", "The phrase is: - me-su-e o- --ce")
    m.wait(lambda: "guessphrase a measure of rice   (words)" in m.shown(), "a hidden 'of'", 20)
    sh = m.shown().split("me-su-e o- --ce")[-1]
    assert "a measure on rice" not in sh.split("guessphrase a measure of rice")[0], sh[:400]
    no_errors(m)


def test_ek_comms_colours_by_kind_and_marks_what_is_for_you(mud):
    s = FakeErion(level=105)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    s.push("Alex tells you, 'are you there?'",
           "[Login] Bob has entered the game.",
           "(Group) Carl: pull the next one",
           "[chat] Dana: anyone selling mittens?",
           "[chat] Eve: Morbius you around?",
           "[Global Junkyard] Starting in 1 minute for levels 101 to 110. (Gj Join)",
           "[Global Junkyard] Starting in 1 minute for levels 51 to 60. (Gj Join)")
    m.wait(lambda: m.sql("SELECT count(*) FROM comms") >= 7, "kept", 15)
    m.type("ek comms all")
    m.wait(lambda: "noise - 'ek comms important' shows only the first two." in m.shown(), "legend", 15)
    sh = m.shown()
    assert "!!" in sh.rsplit("Alex tells you", 1)[0].splitlines()[-1], sh[-1500:]
    assert "!!" in sh.rsplit("Eve: Morbius you around?", 1)[0].splitlines()[-1]
    assert "! " in sh.rsplit("Carl: pull the next one", 1)[0].splitlines()[-1]
    assert "\u00b7" in sh.rsplit("Bob has entered the game", 1)[0].splitlines()[-1]
    assert "\u00b7" in sh.rsplit("for levels 51 to 60", 1)[0].splitlines()[-1]
    assert "! " in sh.rsplit("for levels 101 to 110", 1)[0].splitlines()[-1]
    assert m.lua("return EK.comms.KIND_COLOR.tell") == "magenta"
    mark = len(m.shown())
    m.type("ek comms important")
    m.wait(lambda: "2 for you (!!), 2 that matter (!), 0 talk, 0 noise" in m.shown()[mark:], "only what matters", 15)
    assert "anyone selling mittens" not in m.shown()[mark:]
    no_errors(m)


def test_quest_go_fetch_missions_daily_challenge_prayer_and_errand_words(mud):
    s = FakeErion(level=100)
    s.add_room(990950, "Adventures Unlimited", "Snow Spire", {"w": 4500}, back={"e": 4500})
    s.add_room(990960, "A Tool Shop", "Snow Spire", {"w": 990950}, back={"e": 990950})
    s.add_room(990962, "Path of Darkness", "Snow Spire", {"s": 4500}, back={"n": 4500})
    s.add_room(990970, "Holy Temple (Prayer) (Glyph)", "Snow Spire", {"n": 4500}, back={"s": 4500})
    got = []

    def h(cmd, srv):
        low = cmd.strip().lower()
        if low in ("quest request", "buy 1", "mission complete 1", "daily start", "pray gods"):
            got.append(low)
            if low == "buy 1":
                srv.respond("You buy a crowbar for 50 gold.")
            elif low == "daily start":
                srv.respond("", "Starting your daily challenge!", "You have 22 hours remaining to complete 5 of the following challenges:",
                            "  Complete a house errand (1 more time)", "  Defeat a monster in your level range (20 more times)",
                            "  Craft an item (4 more times)", "  Complete an expedition (1 more time)", "  Eat a bunny (1 more time)",
                            "  Smelt a bar of metal (1 more time)", "  Complete mission (1 more time)")
            else:
                srv.respond("Ok.")
            return True
        if low == "mission list" and srv.vnum == 990962:
            srv.respond("The following missions are available here:", "",
                        "1   (        ) L100 - Help a weary farmer dislodge his wagon from the mud.")
            return True
        return False
    s.handlers.insert(0, h)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    time.sleep(3)
    m.lua("local a = getRoomArea(4500) for _, v in ipairs({990950, 990960, 990962, 990970}) do addRoom(v) setRoomArea(v, a) end "
          "setRoomName(990950, 'Adventures Unlimited') setRoomName(990960, 'A Tool Shop') setRoomName(990962, 'Path of Darkness') "
          "setRoomName(990970, 'Holy Temple') "
          "setExit(4500, 990950, 'e') setExit(990950, 4500, 'w') setExit(990950, 990960, 'e') setExit(990960, 990950, 'w') "
          "setExit(4500, 990962, 'n') setExit(990962, 4500, 's') setExit(4500, 990970, 's') setExit(990970, 4500, 'n') "
          "EK.places.add(990950, 'questmaster', 'test', nil, true) "
          "EK.db.exec(\"INSERT INTO shop_items (vnum, key, n, line, name, first_seen, last_seen) VALUES (990960, 'c1', 1, "
          "'[  1   1     50 -- ] a crowbar                       tool', 'a crowbar', %d, %d)\") "
          "EK.db.exec(\"INSERT INTO shop_lists (vnum, ts, area, room, raw) VALUES (990960, %d, 'Snow Spire', 'A Tool Shop', '')\") "
          "EK.db.flush() return 1" % (time.time(), time.time(), time.time()))
    # a quest: none in hand - walks to the questmaster; asking is yours ('quest request' as a link)
    m.type("ek quest go")
    m.wait(lambda: here(m) == "990950", "at the questmaster", 20)
    m.wait(lambda: "quest: you are there" in m.shown(), "offered", 10)
    time.sleep(0.5)
    assert "quest request" not in got
    m.type("quest request")
    m.wait(lambda: "quest request" in got, "asked", 10)
    s.push("", "QUEST: You may now quest again.")
    m.wait(lambda: "QUEST READY" in m.shown(), "ready banner", 10)
    m.type("w")
    m.wait(lambda: here(m) == "4500", "back")
    # a giver that needs an item: where to get it, then get it and finish the mission
    m.type("n")
    m.wait(lambda: here(m) == "990962", "at the farmer")
    s.push("A weary farmer says to you, 'Hello stranger, can you please help me? I was heading home when my wagon got stuck "
           "in the mud. I think I need a crowbar to dislodge it, but I'm afraid to leave here.'")
    m.wait(lambda: "mission: A weary farmer needs crowbar" in m.shown(), "the need read", 10)
    m.type("ek fetch")
    m.wait(lambda: "sold at A Tool Shop, Snow Spire (mgo 990960) for 50 gold: buy 1" in m.shown(), "plan", 10)
    # you buy it and walk back; the giver's list then offers the mission's number
    m.type("mgo 990960")
    m.wait(lambda: here(m) == "990960", "at the shop", 20)
    m.type("buy 1")
    m.wait(lambda: "buy 1" in got, "bought", 10)
    m.type("mgo 990962")
    m.wait(lambda: here(m) == "990962", "at the giver", 20)
    m.type("mission list")
    m.wait(lambda: "is number 1 here" in m.shown(), "offered", 10)
    assert "mission complete 1" not in got
    m.type("mission complete 1")
    m.wait(lambda: "mission complete 1" in got, "turned in", 10)
    # the daily challenge: offered as a link, read, the easiest first
    s.push("", "Kick off your daily challenge with 'daily start'!")
    m.wait(lambda: "daily challenge ready" in m.shown(), "offered", 10)
    time.sleep(0.5)
    assert "daily start" not in got
    m.type("daily start")
    m.wait(lambda: "daily start" in got, "started", 10)
    time.sleep(1)
    m.type("ek daily")
    m.wait(lambda: "> Defeat a monster in your level range (20 more times)" in m.shown(), "plan", 10)
    sh = m.shown()
    assert sh.index("Defeat a monster in your level range") < sh.index("Craft an item (4 more times)")
    # prayer: due, and a prayer room walked into
    m.type("s")
    m.wait(lambda: here(m) == "4500", "back")
    m.type("s")
    m.wait(lambda: "prayer: due and you stand in a prayer room" in m.shown(), "offered", 15)
    time.sleep(0.5)
    assert "pray gods" not in got
    m.type("pray gods")
    m.wait(lambda: "pray gods" in got, "prayed", 15)
    m.wait(lambda: m.sql("SELECT count(*) FROM meta WHERE k = 'pray:last'") == 1, "kept", 10)
    # the Luminati errand's word
    s.push("Strips of bark lie here.")
    time.sleep(0.5)
    m.lua("local b = EK.facts.wordbuf EK.facts.wordbuf = {} EK.facts.flush_words(b) EK.db.flush() return 1")
    m.type("ek errand tsrpis")
    m.wait(lambda: "errand solve strips" in m.shown(), "the word", 10)
    m.type("ek tasks")
    m.wait(lambda: "not solved by the kit:" in m.shown(), "overview", 10)
    no_errors(m)


def test_scrabble_tiles_read_ranked_tallied_turned_in_and_picked_up(mud):
    s = FakeErion(level=100)
    tiles = {"a": 1, "c": 2, "h": 3, "i": 1, "j": 9, "k": 1, "l": 3, "m": 1, "n": 1, "o": 2, "r": 1, "s": 1, "t": 2, "u": 1}
    legit = {"chill-touch": 204}
    got = []

    def h(cmd, srv):
        low = cmd.strip().lower()
        if low == "scrabble inventory":
            srv.respond(*["%s     %d       " % (k.upper(), v) for k, v in sorted(tiles.items()) if v > 0])
            return True
        if low.startswith("tally "):
            w = low[6:]
            if w in legit:
                srv.respond("%s: grand total %d" % (w, legit[w]))
            else:
                srv.respond("That word was not found under any of the scrabble categories.", "Help scrabble categories.")
            return True
        if low.startswith("turnin ") and not low.startswith("turnin exchange"):
            w = low[7:]
            if w in legit:
                for ch in w.replace("-", ""):
                    tiles[ch] -= 1
                srv.respond("You turn in %s and receive %d questpoints and 2 crystal fragments!" % (w, legit[w]))
            else:
                srv.respond("That word was not found under any of the scrabble categories.", "Help scrabble categories.")
            return True
        if low.startswith("get letter"):
            got.append(low)
            srv.respond("You get Scrabble Tile [%s]." % low[-1].upper())
            return True
        if low == "socials":
            srv.respond("The following socials are available:", "accuse      bounce      cackle      dance", "")
            return True
        if low == "commands":
            srv.respond("north       south       east        west")
            return True
        if low == "race list":
            srv.respond("Human       Elf         Dwarf")
            return True
        return False
    s.handlers.insert(0, h)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("local t = %d "
          "EK.db.exec(\"INSERT INTO zones (name, lo, hi, deaths, ts) VALUES ('Mahn-Tor', 95, 105, 0, \" .. t .. \")\") "
          "EK.db.exec(\"INSERT INTO zones (name, lo, hi, deaths, ts) VALUES ('Hillock Hills', 1, 3, 0, \" .. t .. \")\") "
          "EK.db.exec(\"INSERT INTO spells_known (char, spell, pct, ok, ts) VALUES ('Morbius', 'chill touch', 90, 1, \" .. t .. \")\") "
          "EK.db.exec(\"INSERT INTO kills (ts, mob, room, area) VALUES (\" .. t .. \", 'a frost troll', 4500, 'Snow Spire')\") "
          "EK.db.flush() EK.scrabble.cache = nil return 1" % time.time())
    s.push("Scrabble : 29 tiles")
    m.type("ek scrabble")
    m.wait(lambda: "scrabble: 29 tiles (read just now)" in m.shown(), "tiles read", 15)
    m.wait(lambda: "~131 qp" in m.shown(), "list", 10)
    sh = m.shown()
    assert "turnin chill-touch" in sh and "~204 qp" in sh, sh[-2500:]
    assert sh.index("turnin chill-touch") < sh.index("turnin mahn-tor"), "best first"
    assert "together, without sharing a tile: chill-touch, mahn-tor - ~335 qp, 3 fragments" in sh, sh[-2500:]
    assert "hillock-hills (~223 qp, untried) is 2 letters short (il): scrabble trade j i; scrabble trade j l" in sh, sh[-2500:]
    assert "turnin exchange jjjjjjj" in sh
    assert "[EK]   turnin frost-troll" not in sh, "not spellable (2 short: a trade line instead)"
    assert "frost-troll (~214 qp, untried) is 2 letters short (fr)" in sh
    # Erion's verdicts: tally the two best
    m.type("ek scrabble check 2")
    m.wait(lambda: "tally mahn-tor" in s.received, "both tallied", 20)
    m.wait(lambda: m.sql("SELECT ok FROM scrabble_words WHERE word = 'mahn-tor'") == 0, "refused", 10)
    assert m.sql("SELECT qp FROM scrabble_words WHERE word = 'chill-touch'") == 204
    assert m.sql("SELECT ok FROM scrabble_words WHERE word = 'chill-touch'") == 1
    start = len(m.shown())
    m.type("ek scrabble")
    m.wait(lambda: "204 qp (tally)" in m.shown()[start:], "Erion's figure", 10)
    assert "turnin mahn-tor" not in m.shown()[start:], "refused: left out"
    # turned in: the tiles it took are gone
    m.type("turnin chill-touch")
    m.wait(lambda: m.lua("return tostring(EK.scrabble.tiles and EK.scrabble.tiles.c)") == "0", "tiles taken", 10)
    # a tile that falls out of a corpse, one lying in the room: a link to pick it up; nothing is taken for you
    s.push("Scrabble Tile [Q] falls out of the corpse.")
    m.wait(lambda: "a Scrabble tile [Q] here" in m.shown(), "offered", 10)
    s.push("     (K)(C) Scrabble Tile [X] lies here. (1)")
    m.wait(lambda: "a Scrabble tile [X] here" in m.shown(), "offered from the floor", 10)
    time.sleep(0.5)
    assert "get letterq" not in got and "get letterx" not in got
    # mission titles and the category lists join the word list
    s.push("1   (        ) L30  - Collect components for a spell.")
    m.wait(lambda: m.sql("SELECT src FROM scrabble_words WHERE word = 'collect-components-for-a-spell'") == "mission", "title", 10)
    m.type("ek scrabble learn")
    m.wait(lambda: m.sql("SELECT count(*) FROM scrabble_words WHERE src = 'race'") == 3, "lists read", 30)
    assert m.sql("SELECT count(*) FROM scrabble_words WHERE src = 'social'") == 4
    assert m.sql("SELECT count(*) FROM scrabble_words WHERE word = 'the-following-socials-are-available'") == 0
    # typed tiles
    m.type("ek scrabble cackle??")
    m.wait(lambda: "(typed)" in m.shown(), "typed", 10)
    m.wait(lambda: "turnin cackle" in m.shown(), "cackle from typed tiles", 10)
    no_errors(m)


def test_hangman_live_board_pool_and_win_are_read_and_few_words_are_played_out(mud):
    s = FakeErion(level=100, pets=((1, 100),))
    word = "dusk"
    st = {"guessed": [], "misses": 0}
    GALLOWS = ["  _______", " |/      |", " |       O", " |", "_|___"]

    def board():
        shown = "".join(c if c in st["guessed"] else "-" for c in word)
        pool = " ".join(c if c not in st["guessed"] else "" for c in "abcdefghijklmnopqrstuvwxyz")
        return ["Hangman - The Gallows        Guess #%d" % (len(st["guessed"]) + 1), ""] + GALLOWS + \
            ["", "      " + shown, "", "Pool: " + pool + " "]

    def h(cmd, srv):
        low = cmd.strip().lower()
        if low == "hangman play":
            st["guessed"] = []
            srv.respond(*board())
            return True
        if low.startswith("hangman guess "):
            c = low[-1]
            st["guessed"].append(c)
            first = ("Letter %s fits!" % c) if c in word else "The letter does not fit!"
            if all(x in st["guessed"] for x in word):
                srv.respond(first, *board(), "", "Congrats! You win 20 questpoints!")
                return True
            srv.respond(first, *board())
            return True
        return False
    s.handlers.insert(0, h)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    words = ["dusk", "husk", "musk", "tusk", "rush", "bush", "push", "lush", "busy", "hush", "mush", "gush", "bust",
             "dust", "must", "lust", "rust", "gust"]
    m.lua("EK.db.exec(\"DELETE FROM words WHERE length(word) = 4\") EK.db.exec(\"INSERT OR REPLACE INTO words (word, sig, n) VALUES "
          + ", ".join("('%s', 'x', 1)" % w for w in words if w != "dusk") + "\") EK.db.flush() return 1")
    m.type("hangman play")
    m.wait(lambda: "hangman: ---- - 17 known words fit" in m.shown(), "the board, not the gallows", 10)
    for c in "eaoi":
        m.type("hangman guess " + c)
        time.sleep(0.5)
    m.type("hangman guess u")
    m.wait(lambda: "hangman: -u--  (misses: aeio) - 17 known words fit" in m.shown(), "misses from the pool", 10)
    # with 17 words, every guess is played out: the first link says so
    tail = m.shown().split("(misses: aeio) - 17 known words fit")[-1]
    m.wait(lambda: "plays out best:" in m.shown().split("(misses: aeio) - 17 known words fit")[-1], "played out", 10)
    for c in "skd":
        m.type("hangman guess " + c)
        time.sleep(0.5)
    m.wait(lambda: m.sql("SELECT detail FROM events WHERE kind = 'hangman_end'") == "dusk", "the word kept", 10)
    line = m.sql("SELECT line FROM events WHERE kind = 'hangman_end'")
    assert line.startswith("won 20 qp, misses: aeio"), line
    m.wait(lambda: m.sql("SELECT n FROM words WHERE word = 'dusk'") == 1, "learned", 10)
    # by hand, and the planner on its own: '-us-' with misses aeio, 3 misses to the loss
    got = m.lua("local l, q, w = EK.hangman.plan({ 'dusk', 'husk', 'musk', 'tusk', 'rush', 'bush' }, 3, false, 1) "
                "return l .. ' ' .. string.format('%.2f', w)")
    assert got.split()[0] in "hkdmtrb" and float(got.split()[1]) > 0.5, got
    no_errors(m)


def test_hangman_combos_phoenix_scarce_alignment_xp_range_and_quest_target(mud):
    s = FakeErion(level=100, pets=((1, 100),))
    word = "necromancer"
    st = {"shown": set()}

    def board():
        return "Word: " + " ".join(c if c in st["shown"] else "_" for c in word)

    def h(cmd, srv):
        low = cmd.strip().lower()
        if low == "hangman play":
            st["shown"] = set()
            srv.respond("You start a game of hangman.", board())
            return True
        if low.startswith("hangman guess "):
            c = low[-1]
            if c in word:
                st["shown"].add(c)
                if all(x in st["shown"] for x in word):
                    srv.respond("You win! The word was %s." % word)
                    return True
                srv.respond(board())
            else:
                srv.respond("There is no %s in the word." % c, board())
            return True
        return False
    s.handlers.insert(0, h)
    m = mud(s, combo=True)
    m.wait(lambda: here(m) == "4500", "located")
    m.lua("EK.db.exec(\"INSERT OR REPLACE INTO words (word, sig, n) VALUES ('necromancer', 'x', 40), ('necromantic', 'y', 5)\") "
          "EK.db.flush() return 1")
    # hangman: each answer read, the best letter as a link
    m.type("ek hangman")
    m.wait(lambda: "hangman play" in m.shown(), "a link to start", 10)
    m.type("hangman play")
    m.wait(lambda: "hangman: ----------- - 2 known words fit" in m.shown(), "pattern read", 10)
    m.type("hangman guess n")
    m.wait(lambda: "hangman: n------n---" in m.shown(), "n shown", 10)
    m.type("hangman guess e")
    m.wait(lambda: "hangman: ne-----n-e-" in m.shown(), "e shown", 10)
    m.type("hangman guess z")
    m.wait(lambda: "hangman: ne-----n-e-  (misses: z) - 1 known word fits: necromancer" in m.shown(), "a miss counted", 10)
    m.wait(lambda: "hangman guess a" in m.shown().split("(misses: z)")[-1], "best letter", 10)
    assert "100% of the words that fit have it" in m.shown()
    for c in "acrom":
        m.type("hangman guess " + c)
        time.sleep(0.4)
    m.wait(lambda: m.sql("SELECT detail FROM events WHERE kind = 'hangman_end'") == "necromancer", "won, kept", 10)
    m.type("ek hangman ne-----n-e- z")
    m.wait(lambda: "hangman (by hand): ne-----n-e-" in m.shown(), "by hand", 10)
    # px by measured damage: drain 150 a
    # cast against this troll, feed 100 on average - drain first, then feed for the combo (100 >= 60% of 150)
    m.lua("local t = EK.util.now() "
          "EK.db.insert('fights', { id = 77001, char = EK.state.char, start = t - 60, stop = t - 30, mob = 'a frost troll', outcome = 'kill' }) "
          "EK.db.insert('fight_damage', { fight = 77001, actor = 'you', ability = 'energy drain', target = 'a frost troll', hits = 10, total = 1500 }) "
          "EK.db.insert('fight_damage', { fight = 77001, actor = 'you', ability = 'feed', target = 'a rat', hits = 10, total = 1000 }) "
          "EK.db.flush() EK.tactics.dstats_cache = nil return 1")
    got = m.lua("local T = EK.tactics local e = T.expected('energy drain', 'a frost troll') local g = T.expected('feed', 'a frost troll') "
                "return string.format('%d %s|%d %s', e.dmg, e.src, g.dmg, g.src)")
    assert got == "150 against it|100 your average", got
    got = m.lua("local T = EK.tactics local u = T.usable T.usable = function(sp) return sp == 'energy drain' or sp == 'feed' end "
                "local a, aw = T.choose_hit('a frost troll', nil, 100, false, true, {}, true) "
                "local b, bw = T.choose_hit('a frost troll', nil, 100, false, true, { last_hit = 'energy drain' }, true) "
                "local c = T.choose_hit('a frost troll', nil, 100, false, false, {}, true) "
                "T.usable = u return a .. '|' .. tostring(aw) .. '|' .. b .. '|' .. c")
    assert got.startswith("energy drain|150 a cast, against it|feed|feed"), got
    # phoenix down: none carried is said once; a death's cost is put against it
    m.type("inventory")
    m.wait(lambda: "you carry no phoenix down" in m.shown(), "said", 10)
    s.push("You lose -21340 experience points.")
    m.wait(lambda: "a phoenix down in your inventory would have kept it" in m.shown(), "death cost", 10)
    # scarce kills: live and from the stored lines
    s.push("A frost troll is dead! R.I.P.", "+100 experience!", "+750 scarce kill experience!")
    m.wait(lambda: m.sql("SELECT xp FROM scarce WHERE mob = 'a frost troll'") == 750, "kept", 10)
    m.lua("EK.db.exec(\"INSERT INTO lines (ts, room, text) VALUES (1797000000, 4500, 'A cave bear is dead! R.I.P.')\") "
          "EK.db.exec(\"INSERT INTO lines (ts, room, text) VALUES (1797000001, 4500, '+750 scarce kill experience!')\") "
          "EK.db.exec(\"DELETE FROM meta WHERE k LIKE 'scarce:%'\") EK.db.flush() "
          "for _ = 1, 200 do if EK.gamefacts.backfill_step() then break end end EK.db.flush() return 1")
    m.wait(lambda: m.sql("SELECT count(*) FROM scarce WHERE mob = 'a cave bear'") == 1, "from the log", 15)
    m.type("ek scarce")
    m.wait(lambda: "scarce kills (help 1091" in m.shown() and "a frost troll" in m.shown().split("scarce kills (help 1091")[-1], "report", 10)
    # alignment from score; px's tie-breaker
    s.push("| Dex: 109  14   225   | Melee   : 48            | Align    : Evil          |")
    m.wait(lambda: m.lua("return tostring(EK.gamefacts.alignment())") == "evil", "read", 10)
    assert m.lua("return tostring(EK.gamefacts.align_factor({ 'G' }))") == "1.1"
    assert m.lua("return tostring(EK.gamefacts.align_factor({ 'E' }))") == "1"
    # more than 10 levels below you: no experience, px leaves it out
    assert m.lua("return EK.pxtools.assess('a lowly rat', { level = 89 }).verdict") == "skip"
    assert m.lua("return EK.pxtools.assess('a lowly rat', { level = 91 }).verdict") != "skip"
    # your quest target: '@qt' for your spells, its keyword for your pets
    s.add_mob(4500, "a retired priest", "priest", 60, level=100,
              desc="[QUEST TARGET](Level 100)(N) A retired priest still lives in the temple.")
    m.type("look")
    m.wait(lambda: m.lua("local p = EK.pxtools.pick(4500) return p and (p.kw .. '|' .. tostring(p.alt)) or 'none'") == "@qt|priest", "picked", 10)
    cmds = m.lua("EK.settings.set('px.upkeep', 'off') local acts = EK.tactics.plan(nil, true) local o = {} "
                 "for _, a in ipairs(acts) do o[#o + 1] = a.cmd end return table.concat(o, ';')")
    assert "order all kill priest" in cmds and "@qt" in cmds, cmds
    m.type("ek tips xp")
    m.wait(lambda: "none from mobs more than 10 levels below you" in m.shown() or "tips from Erion's help files" in m.shown(), "tips", 10)
    no_errors(m)


def test_goto_lists_the_other_places_and_finds_donation_pits(mud):
    s = FakeErion(level=100)
    s.add_room(990980, "Adventures Unlimited", "Snow Spire", {"w": 4500}, back={"e": 4500})
    s.add_room(990981, "Far Questmaster", "Snow Spire", {"w": 990980}, back={"e": 990980})
    s.add_room(990982, "Charity Hall", "Snow Spire", {"s": 4500}, back={"n": 4500})
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    time.sleep(3)
    m.lua("local a = getRoomArea(4500) for _, v in ipairs({990980, 990981, 990982}) do addRoom(v) setRoomArea(v, a) end "
          "setRoomName(990980, 'Adventures Unlimited') setRoomName(990981, 'Far Questmaster') setRoomName(990982, 'Charity Hall') "
          "setExit(4500, 990980, 'e') setExit(990980, 4500, 'w') setExit(990980, 990981, 'e') setExit(990981, 990980, 'w') "
          "setExit(4500, 990982, 'n') setExit(990982, 4500, 's') "
          "EK.places.add(990980, 'questmaster', 'test', nil, true) EK.places.add(990981, 'questmaster', 'test', nil, true) return 1")
    m.type("ek goto questmaster")
    m.wait(lambda: "walking to the nearest questmaster: Adventures Unlimited (990980" in m.shown(), "nearest", 10)
    m.wait(lambda: "other questmasters, nearest first:" in m.shown(), "others", 10)
    assert "mgo 990981" in m.shown() and "Far Questmaster" in m.shown()
    m.wait(lambda: here(m) == "990980", "walked")
    # a donation chest seen in a room becomes a place; 'ek goto donation' walks there
    m.type("w")
    m.wait(lambda: here(m) == "4500", "back")
    m.type("ek goto donation")
    m.wait(lambda: "no donation pit known yet" in m.shown(), "none yet", 10)
    s.objects = {990982: ["     (G) Here is the charity chest of contribution. Thank you for your donations."]}
    m.type("n")
    m.wait(lambda: m.sql("SELECT count(*) FROM places WHERE kind = 'donation' AND vnum = 990982") == 1, "marked", 10)
    m.type("s")
    m.wait(lambda: here(m) == "4500", "back again")
    m.type("ek goto donation")
    m.wait(lambda: "walking to the nearest donation: Charity Hall" in m.shown(), "goes", 10)
    m.wait(lambda: here(m) == "990982", "there")
    no_errors(m)


def test_rooms_where_you_recover_faster_or_slower_or_that_hide_things_are_mapped(mud):
    s = FakeErion(level=60)
    m = mud(s)
    m.wait(lambda: here(m) == "4500", "located")
    time.sleep(3)
    name = m.lua("return getRoomName(4500)")
    d = sorted(s.rooms[4500]["exits"])[0]
    nb = int(s.rooms[4500]["exits"][d])
    nbname = m.lua("return getRoomName(%d)" % nb)
    s.push("You sense increased health recovery rates in %s." % name)
    m.wait(lambda: m.sql("SELECT note FROM places WHERE vnum = 4500 AND kind = 'regen'") == "health faster recovery", "regen", 10)
    s.push("You sense increased mana recovery rates in %s." % name)
    m.wait(lambda: m.sql("SELECT note FROM places WHERE vnum = 4500 AND kind = 'regen'") == "health faster recovery; mana faster recovery", "both", 10)
    # the next room, by its name
    s.push("You sense the lowered health recovery rates in %s." % nbname)
    m.wait(lambda: m.sql("SELECT count(*) FROM places WHERE vnum = %d AND kind = 'slowregen'" % nb) == 1, "slower next door", 10)
    s.push("You sense 1 hidden exit and 2 hidden keywords.")
    m.wait(lambda: m.sql("SELECT note FROM places WHERE vnum = 4500 AND kind = 'hidden'") == "1 hidden exit and 2 hidden keywords", "hidden", 10)
    assert m.lua("return getRoomChar(%d)" % nb) == "-"
    # the log before: read once
    m.lua("EK.db.exec(\"INSERT INTO lines (ts, room, text) VALUES (1797000000, %d, 'You sense increased health recovery rates in %s.')\") "
          "EK.db.exec(\"DELETE FROM meta WHERE k LIKE 'sense:%%'\") EK.db.exec(\"DELETE FROM places WHERE vnum = %d\") "
          "EK.places.cache = {} EK.db.flush() for _ = 1, 200 do if EK.places.sense_step() then break end end EK.db.flush() return 1"
          % (nb, nbname.replace("'", "''"), nb))
    m.wait(lambda: m.sql("SELECT count(*) FROM places WHERE vnum = %d AND kind = 'regen'" % nb) == 1, "from the log", 10)
    m.type("ek goto regen")
    m.wait(lambda: "You are there." in m.shown(), "the nearest is here", 10)
    no_errors(m)
