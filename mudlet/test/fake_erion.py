"""A scripted Erion for the Mudlet tests.
The world is the community map (erion_map.tsv, not included: EK_TEST_MAP names the file, else the kit folder's copy)
plus a few rooms only this server knows."""
import os, threading, time
from mharness import Server

KIT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../src/scripts/erionkit"))
MAP_FILE = os.environ.get("EK_TEST_MAP") or os.path.join(KIT, "erion_map.tsv")
LONG = {"n": "north", "e": "east", "s": "south", "w": "west", "u": "up", "d": "down",
        "ne": "northeast", "nw": "northwest", "se": "southeast", "sw": "southwest"}
DIRS = {"n": "n", "north": "n", "e": "e", "east": "e", "s": "s", "south": "s", "w": "w", "west": "w",
        "u": "u", "up": "u", "d": "d", "down": "d"}


def load_world():
    areas, rooms = {}, {}
    for ln in open(MAP_FILE, encoding="utf-8"):
        p = ln.rstrip("\n").split("\t")
        if p[0] == "A":
            areas[int(p[1])] = p[2]
        elif p[0] == "R":
            rooms[int(p[1])] = {"vnum": int(p[1]), "name": p[6], "area": areas[int(p[2])], "exits": {}, "sector": "inside"}
        elif p[0] == "X" and p[3] in LONG:
            rooms[int(p[1])]["exits"][p[3]] = int(p[2])
    # the community map misses some way-backs the game has (e.g. down from the top of Snow Spire): add them
    rev = {"n": "s", "s": "n", "e": "w", "w": "e", "u": "d", "d": "u", "ne": "sw", "sw": "ne", "nw": "se", "se": "nw"}
    for v, r in list(rooms.items()):
        for d, to in list(r["exits"].items()):
            if to in rooms and rev[d] not in rooms[to]["exits"]:
                rooms[to]["exits"][rev[d]] = v
    return rooms


WORLD = None


BUFF_WEAROFF = {
    "beginners luck": "You are no longer feeling lucky.",
    "fast study": "You are no longer learning quite as rapidly.",
    "death guard": "You are no longer protected against death.",
}

class Mob:
    def __init__(self, name, kw, hp, xp, gold, level=None, desc=None, dmg=40):
        self.name, self.kw, self.hp, self.maxhp, self.xp, self.gold = name, kw, hp, hp, xp, gold
        self.level = level
        self.dmg = dmg
        self.desc = desc or (name[0].upper() + name[1:] + " is here.")
        self.safe = False

    @property
    def pct(self):
        return max(0, self.hp * 100 // self.maxhp)


class FakeErion(Server):
    def __init__(self, start=4500, level=60, pets=((1, 100), (2, 100))):
        global WORLD
        if WORLD is None:
            WORLD = load_world()
        self.rooms = {k: {**v, "exits": dict(v["exits"])} for k, v in WORLD.items()}
        self.vnum = start
        self.hp, self.maxhp, self.mana, self.maxmana = 1500, 1500, 900, 900
        self.xp, self.tnl, self.gold, self.qp, self.level = 2000000, 40000, 1000, 50, level
        self.pets = [list(p) for p in pets]
        self.mobs = {}
        self.fighting = None
        self.template = None
        self.reports = []
        self.char = "Morbius"
        self.handlers = []
        self.corpses = {}
        self.corpse_names = {}      # vnum -> mob names of the corpses there, newest first
        self.inv = []               # corpses carried, newest first: {"mob", "preserved"}
        self.pet_names = {}         # id -> name (pets without a name hit as 'a billy goat')
        self.pet_dmg = {}           # pet name -> damage per hit in verbose fights
        self.limbo = {}             # id -> name: dead pets (still count against the cap)
        self.cap = None             # pet limit; None = no limit
        self.limbo_in_prompt = False
        self.pet_levels = {}        # id -> level ('pets' shows it; animate gives the corpse's level)
        self.mob_levels = {}        # mob name -> level (corpses keep it)
        self.no_animate_areas = set()   # "The mayor does not allow animating the dead in the city limits."
        self.bind_heal = 200        # hp ethereal bind gives you
        self.recall_vnum = 4499
        self.dismissed = []
        self.prac_pct = {}
        self.worn_items = []
        self.carried_items = []
        self.lore_db = []           # short names; 'lore' answers in Erion's live layout
        self.lore_etched = set()    # short names whose lore shows "(etched by ...)"
        self.no_lore = False        # True: 'lore' is unknown (Huh?) and 'identify' answers
        self.skip_prompts = 0       # the next N answers end without a prompt (live: Erion merges answers)
        self.notice_rooms = set()   # rooms that send a notice with its own prompt after you arrive (live: regen rooms)
        self.prac_sent = 0
        self.feeds = []
        self.active_buffs = set()
        self.buff_casts = {}
        self.flee_fails = 0
        self.wimpy = None
        self.visited_areas = []
        self.sleeping = False
        super().__init__()

    def respond(self, *lines):
        if self.skip_prompts > 0:
            self.skip_prompts -= 1
            with self.lock:
                for l in lines:
                    self.text(l + "\r\n")
            return
        super().respond(*lines)

    def erion_lore(self, name, idx):
        """Erion's live lore layout."""
        words = [w for w in name.lower().replace("'s", "").split() if w not in ("a", "an", "the", "of", "pair")]
        etched = name in self.lore_etched and idx == 0
        bar = "=" * 79
        return [bar, "", "Names   : " + " ".join(words), "Short   : " + name, "Vnum    : %d" % (9000 + idx),
                "Level   : 20", "Worth   : 120 gold", "Weight  : 3", "Flags   : glow, hum, burnproof,",
                "          This item can be purged with the destroy command.", "Worn    : take, neck",
                "Type    : armor", "", "Base AC : 5 (normal)",
                "Effects : %s" % ("-1 (etched by -1)" if etched else "0 "), "Total   : %d" % (4 if etched else 5), "",
                "(Object): constitution            +2", "(Object): hitpoints               +15",
                "(Buff  ): AC                      -1 (perm)(etched by acid)" if etched else "(Object): luck                    +1",
                "", "Spell 'invisibility' (Level 10, Duration 10 minutes)", "      Cast on self when used.", "",
                "This item has not been enchanted yet.", "This item has 5 rune slots available.",
                "This item has 0/15 total rune effects.", "", "Extra keywords: %s " % words[-1], "", bar]

    # ---- world
    def add_room(self, vnum, name, area, exits, back=None):
        self.rooms[vnum] = {"vnum": vnum, "name": name, "area": area, "exits": dict(exits), "sector": "field"}
        for d, to in (back or {}).items():
            self.rooms[to]["exits"][d] = vnum

    @property
    def carrying(self):
        return len(self.inv)

    def add_mob(self, vnum, name, kw, hp, xp=100, gold=5, level=None, desc=None, dmg=40):
        m = Mob(name, kw, hp, xp, gold, level, desc, dmg)
        if level is not None:
            self.mob_levels[name] = level
        self.mobs.setdefault(vnum, []).append(m)
        return m

    def room_lines(self, vnum):
        r = self.rooms[vnum]
        out = ["%s: %s (Id %d)" % (r["area"], r["name"], vnum), "   Snow drifts against the walls."]
        out.append("[Exits: %s]" % (" ".join(LONG[d] for d in r["exits"]) or "none"))
        for _ in range(self.corpses.get(vnum, 0)):
            out.append("The corpse of a creature is lying here.")
        # your pets stand here too, first (named ones only: the kit learns names from 'pets')
        if vnum == self.vnum:
            for i, _ in self.pets:
                name = self.pet_names.get(i)
                if name:
                    lvl = self.pet_levels.get(i, self.level)
                    out.append("(Level %d) %s is here." % (lvl, name[0].upper() + name[1:]))
        out += list(getattr(self, "objects", {}).get(vnum, []))     # items lying here (after the exits, live)
        # in a fight 'look' says who fights you (live): "(Wounded by Tester)(Level 52)(N) An invading
        # thuggish orc is here, fighting YOU!"
        for m in self.mobs.get(vnum, []):
            if m is self.fighting or getattr(m, "engaged", False):
                out.append("(Wounded by %s)%s(N) %s is here, fighting YOU!" % (
                    self.char, "(Level %d)" % m.level if m.level else "", m.name[0].upper() + m.name[1:]))
            else:
                out.append(("(Level %d) " % m.level if m.level else "") + m.desc)
        out += ["(N) %s is here." % who for who in getattr(self, "players", {}).get(vnum, [])]
        return out

    # ---- prompt
    def prompt_text(self):
        r = self.rooms[self.vnum]
        shown = list(self.pets) + ([[i, 0] for i in self.limbo] if self.limbo_in_prompt else [])
        pets = "|".join("%d:%d%%" % (i, p) for i, p in sorted(shown))
        if not (self.template or "").startswith("<EK2 "):
            return "<%d/%dhp %d/%dma %dtnl > %s %s" % (self.hp, self.maxhp, self.mana, self.maxmana, self.tnl, r["area"], pets)
        exits = "".join(d[0].upper() for d in r["exits"] if len(d) == 1) or "none"     # live: "none" with no exits
        # blinded (live): no target, the room called "darkness" with "none" for exits, the vnum still shown
        blind = getattr(self, "blind", False)
        f = None if blind else self.fighting
        vnum = self.vnum
        if blind:
            exits, rname = "none", "darkness"
        else:
            rname = r["name"]
        return "<EK2 %d/%d %d/%d|%s|%d|%d|%d|%d|%d|0|%d|%s|12|||%s|%s|%s|%s|%s>" % (
            self.hp, self.maxhp, self.mana, self.maxmana, ("%d%%" % f.pct) if f else "", self.xp, self.tnl, self.gold,
            self.qp, self.level, vnum, exits, r["sector"], f.name if f else "", r["area"], rname, pets)

    # ---- connection
    def on_connect(self):
        super().on_connect()
        time.sleep(0.2)
        self.text("Welcome to the fake Erion.\r\nLogging in as %s.\r\n" % self.char)
        for l in self.room_lines(self.vnum):
            self.text(l + "\r\n")
        self.send_prompt()

    def on_subneg(self, data):
        if data[:1] != bytes([69]):
            return
        parts = data[1:].decode("latin-1").split("\x01")
        for p in parts:
            kv = p.split("\x02")
            if len(kv) >= 2 and kv[0] == "REPORT":
                self.reports.extend(kv[1:])

    # ---- commands
    def move(self, to, msg=None):
        frm = self.rooms[self.vnum]
        self.vnum = to
        self.visited_areas.append(self.rooms[to]["area"])
        lines = [msg] if msg else []
        if self.rooms[to]["area"] != frm["area"]:
            lines.append("You have passed into %s." % self.rooms[to]["area"])
        self.respond(*(lines + self.room_lines(to)))
        if to in self.notice_rooms:
            self.respond("You sense increased health recovery rates in %s." % self.rooms[to]["name"])

    def find(self, kw):
        """'kw' or 'N.kw'. Your pets stand first in the room (live: '2.wasp' reached the wild wasp past your own
        Queen Wasp) and are safe from your attacks."""
        kw = kw.strip().lower()
        n = 1
        if "." in kw and kw.split(".", 1)[0].isdigit():
            a, _, kw = kw.partition(".")
            n = int(a)
        cands = []
        for i, _ in self.pets:
            name = self.pet_names.get(i)
            if name and any(w.startswith(kw) for w in name.lower().split()):
                cands.append(Mob(name, kw, 500, 0, 0, None, None, 0))
                cands[-1].safe = True
        for m in self.mobs.get(self.vnum, []):
            if m.kw == kw or kw in m.name.lower():
                cands.append(m)
        return cands[n - 1] if len(cands) >= n else None

    def corpse_index(self, arg):
        """'corpse' or 'N.corpse' -> index into the carried corpses (newest first), or None."""
        arg = arg.strip().lower()
        n = 1
        if "." in arg:
            a, _, arg = arg.partition(".")
            n = int(a)
        if arg != "corpse" or n < 1 or n > len(self.inv):
            return None
        return n - 1

    def kill_pet(self, pid, msdp=True):
        """A pet dies: it goes to Limbo (still counted) and leaves the prompt."""
        for e in self.pets:
            if e[0] == pid:
                self.pets.remove(e)
        name = self.pet_names.get(pid, "a billy goat")
        self.limbo[pid] = name
        with self.lock:
            if self.last_was_prompt:
                self.text("\r\n")
            self.text("%s is DEAD!\r\n" % (name[0].upper() + name[1:]))
            if msdp and self.msdp_on and "PETDIED" in self.reports:
                self.send_msdp("PETDIED", "1")
            self.send_prompt()

    def round(self, ability, dmg):
        m = self.fighting
        cap = m.name[0].upper() + m.name[1:]
        if getattr(self, "verbose", False):   # Erion's full battle output (battlespam not condensed)
            out = ["Your %s grazes %s. [%d]" % (ability, m.name, dmg)]
            if self.pet_dmg:
                for i, _ in self.pets:
                    name = self.pet_names.get(i, "a billy goat")
                    d = self.pet_dmg.get(name, 25)
                    out.append("%s's bite injures %s. [%d]" % (name[0].upper() + name[1:], m.name, d))
                    m.hp -= d
            else:
                out.append("A billy goat's bite injures %s! [25]" % m.name)
                m.hp -= 25
        else:
            out = ["Your %s deals %d damage to %s." % (ability, dmg, m.name)]
        m.hp -= dmg
        if m.hp > 0:
            self.hp -= m.dmg
            if getattr(self, "verbose", False):
                out.append("%s's bite hits you. [%d] [pierce]" % (cap, m.dmg))
            else:
                out.append("%s's bite deals %d damage to you." % (cap, m.dmg))
        if m.hp <= 0:
            out.append("%s is dead! R.I.P." % (m.name[0].upper() + m.name[1:]))
            out += list(getattr(m, "death_lines", []))       # quest / expedition targets
            out.append("+%d experience!" % m.xp)
            self.xp += m.xp
            self.tnl -= m.xp
            self.gold += m.gold
            out.append("You get %d gold coins from the corpse of %s." % (m.gold, m.name))
            self.mobs[self.vnum].remove(m)
            self.corpses[self.vnum] = self.corpses.get(self.vnum, 0) + 1
            self.corpse_names.setdefault(self.vnum, []).insert(0, m.name)
            self.fighting = None
            if self.msdp_on and "MOBDEATH" in self.reports:
                self.send_msdp("MOBDEATH", "1")
        return out

    def handle(self, cmd):
        for h in self.handlers:
            if h(cmd, self):
                return
        c = cmd.strip()
        low = c.lower()
        r = self.rooms[self.vnum]
        if low in DIRS:
            d = DIRS[low]
            if getattr(self, "sleeping", False):
                return self.respond("You are dreaming.")
            if self.fighting:
                return self.respond("No way!  You are still fighting!")
            if d in r["exits"]:
                return self.move(r["exits"][d], "You walk %s." % LONG[d])
            return self.respond("Alas, you cannot go %s." % LONG[d])
        if low in ("look", "l"):
            return self.respond("", *self.room_lines(self.vnum))      # live: 80 of 87 look answers begin with an empty line
        if c == "":
            if self.sleeping:   # regeneration while asleep
                self.hp = min(self.maxhp, self.hp + 300)
                self.mana = min(self.maxmana, self.mana + 200)
                self.pets = [[i, min(100, p + 30)] for i, p in self.pets]
            return self.send_prompt()
        if low == "aff":
            # live: 111 of 114 aff answers begin with an empty line
            return self.respond("", "You are affected by:", "Racial: sun sensitivity (perm)")
        if low == "get corpse":
            if self.corpses.get(self.vnum, 0) <= 0:
                return self.respond("You do not see that here.")
            self.corpses[self.vnum] -= 1
            names = self.corpse_names.get(self.vnum) or ["a creature"]
            mob = names.pop(0)
            self.inv.insert(0, {"mob": mob, "preserved": False})
            return self.respond("You get the corpse of %s." % mob)
        if low == "drop corpse" or (low.startswith("drop ") and low.endswith(".corpse")):
            i = self.corpse_index(c[5:])
            if i is None:
                return self.respond("You do not have that item.")
            k = self.inv.pop(i)
            self.corpses[self.vnum] = self.corpses.get(self.vnum, 0) + 1
            self.corpse_names.setdefault(self.vnum, []).insert(0, k["mob"])
            return self.respond("You drop the corpse of %s." % k["mob"])
        if low in ("i", "inventory", "inventory search corpse"):
            out = ["You are carrying:"]
            for k in self.inv:
                out.append("     the corpse of %s (%d)" % (k["mob"], self.mob_levels.get(k["mob"], 20)))
            if low == "i" or low == "inventory":
                if self.carried_items:
                    out += ["     " + x for x in self.carried_items]
                else:
                    out.append("     a bone-carved staff")
                out += ["", "Carrying : 3/137 items, 9/156 pounds"]
            if len(out) == 1:
                out.append("     Nothing.")
            return self.respond(*out)
        if low == "eat corpse" and getattr(self, "too_full", False):
            return self.respond("You are too full to eat more.")
        if low == "eat corpse":
            if self.inv:
                mob = self.inv.pop(0)["mob"]
            elif self.corpses.get(self.vnum, 0) > 0:
                self.corpses[self.vnum] -= 1
                mob = (self.corpse_names.get(self.vnum) or ["a creature"]).pop(0)
            else:
                return self.respond("You do not have that item.")
            if self.hp >= self.maxhp:
                return self.respond("You consume the corpse of %s." % mob, "You are already full health.")
            self.hp = min(self.maxhp, self.hp + 52)
            return self.respond("You consume the corpse of %s." % mob,
                                "Your body feels replenished. (52hp, %d%%)" % (self.hp * 100 // self.maxhp))
        if low == "pets":
            out = []      # Erion's layout (seen live): "[3:an escape artist kan] L 26,   500/500   hp, dam  46 to 52  [Here]"
            def row(i, name, hp, where):
                lv = self.pet_levels.get(i, self.level)
                return "[%d:%-20s] L %d,   %d/500   hp, dam  %d to %d  [%s]" % (i, name[:20], lv, hp, 37 + 2 * (lv - 21),
                                                                             42 + 2 * (lv - 21), where)
            for i, p in self.pets:
                out.append(row(i, self.pet_names.get(i, "a billy goat"), p * 5, "Here"))
            for i, name in sorted(self.limbo.items()):
                out.append(row(i, name, 0, "Limbo"))
            return self.respond(*(out or ["You have no familiars."]))
        if low.startswith("pet fade "):
            i = int(low.split()[2])
            if i not in self.limbo:
                return self.respond("That familiar is not in Limbo.")
            name = self.limbo.pop(i)
            return self.respond("%s fades away. Its belongings are placed in a bag in your inventory." % (name[0].upper() + name[1:]))
        if low.startswith("dismiss "):
            # live: 'dismiss goat confirm' works; numbers ('dismiss 4', 'dismiss 3.chick confirm') do not
            words = low.split()
            word = words[1]
            target = None
            for e in self.pets:
                if any(w.startswith(word) for w in self.pet_names.get(e[0], "a billy goat").split()):
                    target = e
                    break
            if target is None:
                return self.respond("You do not have that familiar.")
            if len(words) < 3 or words[2] != "confirm":
                return self.respond("Are you sure? Type 'dismiss %s confirm' to dismiss it." % word)
            self.pets.remove(target)
            self.dismissed.append(target[0])
            name = self.pet_names.pop(target[0], "a billy goat")
            return self.respond("You dismiss %s, your loyal protector, and set it free." % name)
        if low.startswith("order ") and low.endswith(".pet eat corpse"):
            i = int(low.split()[1].split(".")[0])
            if self.corpses.get(self.vnum, 0) <= 0:
                return self.respond("There is no corpse here.")
            self.corpses[self.vnum] -= 1
            (self.corpse_names.get(self.vnum) or [None]).pop(0)
            for e in self.pets:
                if e[0] == i:
                    e[1] = min(100, e[1] + 40)
            return self.respond("%s devours the corpse." % self.pet_names.get(i, "a billy goat").capitalize())
        if low == "petcall":
            return self.respond("You call your familiars.")
        if low.startswith("prompt battle "):
            self.battle = c[14:]
            return self.respond("Battle prompt set.")
        if low.startswith("prompt "):
            self.template = c[7:]
            return self.respond("Prompt set.")
        if low == "sleep":
            self.sleeping = True
            return self.respond("You go to sleep.")
        if low == "wake":
            self.sleeping = False
            return self.respond("You wake and stand up.")
        if getattr(self, "sleeping", False) and (low.startswith("cast ") or low == "recall"):
            return self.respond("You are dreaming.")
        if low.startswith("prac ") and len(low) > 5:
            # test-only wording (ROM's): +10% a practice up to 50%
            sk = low[5:].strip()
            pct = self.prac_pct.get(sk)
            if pct is None:
                return self.respond("You can't practice that.")
            if pct >= 50:
                return self.respond("You are already learned at %s." % sk)
            self.prac_pct[sk] = min(50, pct + 10)
            self.prac_sent += 1
            if self.prac_pct[sk] >= 50:
                return self.respond("You are now learned at %s." % sk)
            return self.respond("You practice %s." % sk)
        if low in ("eq", "equipment"):
            # live layout
            out = ["", "You are wearing:"]
            for slot, item in self.worn_items:
                out.append("{ %-16s} %s" % (slot, item))
            out.append("{ Eyes            } <nothing> ")
            return self.respond(*out)
        if low.startswith("lore ") and self.no_lore:
            return self.respond("Huh?")
        if low.startswith("lore ") and self.lore_db:
            kw = low.split(None, 1)[1]
            n = 1
            if "." in kw and kw.split(".", 1)[0].isdigit():
                n, kw = int(kw.split(".", 1)[0]), kw.split(".", 1)[1]
            hits = [i for i, x in enumerate(self.lore_db) if kw in x.lower().replace("'s", "").split()]
            if len(hits) < n:
                return self.respond("You do not have that item.")   # test-only wording
            i = hits[n - 1]
            same = [j for j in hits if self.lore_db[j] == self.lore_db[i]]
            return self.respond(*self.erion_lore(self.lore_db[i], same.index(i)))
        if low.startswith("identify "):
            # test-only wording
            kw = low.split(None, 1)[1]
            n = 1
            if "." in kw and kw.split(".", 1)[0].isdigit():
                n, kw = int(kw.split(".", 1)[0]), kw.split(".", 1)[1]
            hits = [x for x in self.lore_db if kw in x.lower().split()]
            if len(hits) < n:
                return self.respond("You do not have that item.")
            name = hits[n - 1]
            return self.respond("Object '%s' is type armor, extra flags glow hum." % name,
                                "Level: 20  Weight: 3  Value: 120  Material: steel",
                                "Affects constitution by 2.", "Affects hitpoints by 15.")
        if low in ("rub eyes", "rub"):
            # test-only wording
            if getattr(self, "blind", False):
                self.blind = False
                return self.respond("You rub your eyes.", "You can see again.")
            return self.respond("You rub your eyes.")
        if low == "feed" or low.startswith("feed "):
            # test-only wording: Erion's real answers are not known yet
            self.feeds.append(low)
            arg = low[5:].strip()
            m = self.find(arg) if arg else self.fighting
            if self.fighting is None:
                return self.respond("You can only feed in the throes of battle.")
            if not m:
                return self.respond("They aren't here.")
            if getattr(m, "nofeed", False):
                return self.respond("You can't feed on %s, it has no blood." % m.name)
            self.hp = min(self.maxhp, self.hp + 40)
            return self.respond("You sink your teeth into %s and drink its blood." % m.name, *self.round("feed", 60))
        if low.startswith("cast "):
            rest = c[5:].strip()
            if rest.startswith("'"):
                close = rest.index("'", 1)
                spell, arg = rest[1:close], rest[close + 1:].strip()
            else:
                spell, _, arg = rest.partition(" ")
            if self.mana < 30:
                return self.respond("You don't have enough mana.")
            self.mana -= 30
            if spell in ("doom", "curse", "malison", "corruption", "decay", "slow"):
                m = self.find(arg) if arg else self.fighting
                if not m:
                    return self.respond("They aren't here.")
                return self.respond("%s is struck by your %s." % (m.name[0].upper() + m.name[1:], spell))
            if spell == "ethereal bind":
                if arg.endswith(".pet"):
                    i = int(arg.split(".")[0])
                    for e in self.pets:
                        if e[0] == i:
                            e[1] = min(100, e[1] + 30)
                else:
                    self.hp = min(self.maxhp, self.hp + self.bind_heal)
                return self.respond("The dead mend your wounds." if not arg else "You mend your familiar.")
            if spell in ("sun dome", "death aura", "darkvision", "unholy symbol", "banshee aura", "beginners luck", "fast study", "death guard", "hands of the dead"):
                # live: recasting a buff that is on you prints its wear-off line first (the old one is taken off)
                out = []
                if spell in self.active_buffs and spell in BUFF_WEAROFF:
                    out.append(BUFF_WEAROFF[spell])
                self.active_buffs.add(spell)
                self.buff_casts[spell] = self.buff_casts.get(spell, 0) + 1
                return self.respond(*out, "You cast %s." % spell)
            if spell == "preserve":
                i = self.corpse_index(arg or "corpse")
                if i is None:
                    return self.respond("You are not carrying that.")
                if getattr(self, "preserve_fails", 0) > 0:
                    self.preserve_fails -= 1
                    return self.respond("You lost your concentration while trying to cast 'preserve'.")
                self.inv[i]["preserved"] = True
                return self.respond("You preserve the corpse of %s." % self.inv[i]["mob"])   # live wording
            if spell.startswith("summon") or spell == "animate":
                if self.rooms[self.vnum]["area"] in self.no_animate_areas:
                    return self.respond("The mayor does not allow animating the dead in the city limits.")
                if self.cap is not None and len(self.pets) + len(self.limbo) >= self.cap:
                    return self.respond("You have reached your maximum of %d familiars." % self.cap)
            mob = None
            if spell == "animate":
                i = self.corpse_index(arg or "corpse")
                if i is None:
                    return self.respond("You are not carrying that.")
                mob = self.inv.pop(i)["mob"]
            if spell.startswith("summon") or spell == "animate":
                nid = max([i for i, _ in self.pets] + list(self.limbo) or [0]) + 1
                self.pets.append([nid, 100])
                if mob and mob != "a creature":
                    self.pet_names[nid] = mob
                    self.pet_levels[nid] = self.mob_levels.get(mob, self.level)   # an animated mob keeps its level
                return self.respond("%s floats up and starts following you." % (mob or "A servant").capitalize())
            m = self.find(arg) if arg else self.fighting
            if not m:
                return self.respond("They aren't here.")
            if m.safe:
                return self.respond("%s is safe from all acts of aggression." % (m.name[0].upper() + m.name[1:]))
            self.fighting = m
            return self.respond(*self.round(spell, 120))
        if low.startswith("order all kill"):
            return self.respond("Your followers attack.")
        if low.startswith("lore"):
            return self.respond("Object 'a bone-carved staff' is type weapon, extra flags glow magic.",
                                "Level: 58 (55)  Weight: 4  Value: 1200", "Affects constitution by 6.",
                                "Affects magicroll by 12.", "Affects hitpoints by 40.")
        if low.startswith("tell "):
            p = c.split(" ", 2)
            return self.respond("You tell %s, '%s'" % (p[1], p[2] if len(p) > 2 else ""))
        if low == "learn here":
            # live layout (Temple of Beginnings)
            out = []
            for who, skills in getattr(self, "teachers", {}).items():
                out += ["%s can teach you the following:" % who, "Skill Name              Cost         Max"]
                for sk, (have, mx) in skills.items():
                    out.append("%-24s%-6d%2d%% to %d%%   " % (sk.capitalize(), 3, have, mx))
                if not skills:
                    out.append("None.")
            return self.respond(*(out or ["No one here can teach you anything."]))
        if low.startswith("learn ") and len(low.split()) >= 3:
            who, sk = low.split()[1], " ".join(low.split()[2:])
            t = {k.lower(): v for k, v in getattr(self, "teachers", {}).items()}.get(who)
            if not t or sk not in t:
                return self.respond("They can't teach you that.")
            have, mx = t[sk]
            have = min(mx, have + 10)
            t[sk] = (have, mx)
            self.lessons = getattr(self, "lessons", 0) + 1
            if have >= mx:
                return self.respond("You are now learned at %s with %d%%." % (sk, have), "You have 4000 practice sessions left.")
            return self.respond("Your new skill in %s is %d%%." % (sk, have), "You have 4000 practice sessions left.",
                                "You gain 600 EXP learning from %s." % who.capitalize())
        if low.startswith("runto"):
            arg = low[5:].strip()
            if arg and arg in "snow spire":
                return self.move(4500, "You run to Snow Spire.")
            # any other zone of the map by its name (live: "You start running to Oolrith Mountains." ... "You stop
            # running."): straight to its lowest room
            hits = sorted(v for v, r in self.rooms.items() if arg and r["area"].lower() == arg)
            if hits and arg not in getattr(self, "runto_blocked", ()):
                self.respond("You start running to %s." % self.rooms[hits[0]]["area"])
                return self.move(hits[0], "You stop running.")
            return self.respond("You begin running.")
        if low == "flee":
            if not self.fighting:
                return self.respond("You aren't fighting anyone.")
            if self.flee_fails > 0:
                self.flee_fails -= 1
                return self.respond("PANIC! You couldn't escape!")
            self.fighting = None
            r = self.rooms[self.vnum]
            d = sorted(r["exits"])[0]
            return self.move(r["exits"][d], "You flee %s!" % LONG[d])
        if low == "recall":
            self.fighting = None
            self.sleeping = False
            return self.move(self.recall_vnum, "You pray for transportation!")
        if low.startswith("wimpy"):
            self.wimpy = int(low.split()[1]) if len(low.split()) > 1 else self.wimpy
            return self.respond("Wimpy set to %s hit points." % self.wimpy)
        if low == "buff self":
            return self.respond("You begin casting your buffs.")
        self.respond("Huh?")
