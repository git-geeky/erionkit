"""Community Erion map (azMUD map.dbm) -> erion_map.tsv for the Mudlet kit.
A<TAB>zone id<TAB>area name / R<TAB>vnum<TAB>zone<TAB>x<TAB>y<TAB>z<TAB>name / X<TAB>from vnum<TAB>to vnum<TAB>n|ne|...|special command
Coordinates: azMUD grid 240 per room, y grows southwards; Mudlet y grows northwards."""
import sqlite3, sys
src, dst = sys.argv[1], sys.argv[2]
con = sqlite3.connect("file:%s?mode=ro" % src, uri=True)
DIRS = ["n", "ne", "e", "se", "s", "sw", "w", "nw", "u", "d"]
def clean(s): return (s or "").replace("\t", " ").replace("\r", " ").replace("\n", " ").strip()
out = open(dst, "w", encoding="utf-8", newline="\n")
zones = con.execute("SELECT ZoneId, Name FROM ZoneTbl ORDER BY ZoneId").fetchall()
for zid, name in zones: out.write("A\t%d\t%s\n" % (zid, clean(name) or ("Zone %d" % zid)))
vnum_of = {}
n = 0
for obj, name, vnum, x, y, z, zid in con.execute("SELECT ObjId, Name, RefNum, X, Y, Z, ZoneID FROM ObjectTbl ORDER BY RefNum"):
    vnum_of[obj] = vnum
    out.write("R\t%d\t%d\t%d\t%d\t%d\t%s\n" % (vnum, zid, x // 240, -(y // 240), z, clean(name)))
    n += 1
e = s = 0
for frm, to, dt, nm in con.execute("SELECT FromID, ToID, DirType, Name FROM ExitTbl ORDER BY ExitId"):
    if frm not in vnum_of or to not in vnum_of: continue
    if 0 <= dt <= 9: d = DIRS[dt]
    elif clean(nm): d = clean(nm); s += 1
    else: continue
    out.write("X\t%d\t%d\t%s\n" % (vnum_of[frm], vnum_of[to], d)); e += 1
out.close()
print("zones", len(zones), "rooms", n, "exits", e, "special", s)
