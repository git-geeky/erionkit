# ErionKit

A Lua kit for the [Erion MUD](https://erionmud.com) in Mudlet 5.x, written for a necromancer. It reads the game
for you and helps you decide; you do the playing. Every key you press sends at most one game action.

What it does:

- **Reads everything**: a machine-readable prompt, fights, damage, kills, deaths, items, mobs, rooms, channels,
  quests, events — all kept in a local SQLite database (`erionkit.db` in your profile folder).
- **`px`**, the fight key: each press sends the single best action for the round (heal you or a pet, debuff, the
  attack that has done the most damage against this mob), and says where the race stands. Out of a fight it does
  the next chore between fights (eat a corpse, bind, raise, a buff, a pet) or picks the best mob in the room.
- **Lifesaver**: when a fight goes badly the kit says FLEE, and your next `px` flees; recall, rub eyes, sun dome
  and petcall work the same way: announced, then sent by your next press.
- **Map**: follows you on Mudlet's map, learns hidden ways, marks shops, banks, questmasters and dangers, and walks
  you to a room or the nearest place of a kind (`mgo`, `ek goto`). A walk moves you and does nothing else.
- **Scout**: every mob in a room you enter judged (CERTAIN DEATH .. EASY WIN) with the evidence.
- **Items, shops, pets**: lores what you own, shows what to wear, what is junk and which shop items are upgrades
  for you or your pets. It never moves, buys or wears anything for you.
- **Word games**: hangman, Guess the Phrase, Scramble and Scrabble tiles: the best answers shown as links to click.
- **Help**: `ek help` lists every command; `ek help <command>` explains one.

## The rules it keeps

Erion's botting rule (`rules 3 3` in the game) forbids, among other things: automation that moves you from room to
room followed by another action, chained move-and-attack commands, playing away from the keyboard, fully automated
combat, quest or resource bots, and scripts or triggers that give an advantage in seasonal or player events. Its
test is whether your character would keep acting or gaining rewards if you left the computer.

The kit keeps these rules by construction, at the one place every command it sends passes through
(`assist.lua`), and no setting changes that:

- **One action per key.** A game action goes out only as the answer to a key you just pressed (`px`, an `ek`
  command, a spell key, a link you click) — one action per press.
- **A walk only walks.** `mgo`, `ek goto` and a map double-click move you; nothing is done when you arrive. Where
  something could be done (pick up a quest item, open a hidden way, take parcels), the kit shows it as a link.
- **Reading is not acting, but it still waits for you.** Reading commands (`look`, `eq`, `lore`, `help`, `quest
  info`, ...) go only as the answer to something you just did, or during a reading run you started (`ek loreall`)
  while you keep playing. Nothing is read for you after a step you take.
- **Nothing while you are away.** With no key or typed line for a few minutes, the kit sends nothing at all.
- **Saves wait for you.** Flee, recall, wake, rub eyes, sun dome and petcall are announced and sent by your next
  `px`.
- **Events and seasonal games** (Santa, hangman, word puzzles, Scrabble tiles): the kit shows the answer or the
  command as a link; you click it.
- **Bot checks** are alerted loudly and never answered for you (`botcheck reply <answer>` is yours to type).
- It never types your account name or password, never logs in or reconnects, and sends nothing to other players.

`ek assist` shows what the kit held back and what waits for your next `px`.

If you are unsure whether your own use of a script is allowed, ask Erion's staff, as the rule says.

## Install

1. Mudlet 5.x (tested with 5.1.2). Create a profile for `erionmud.com`, port `1234`.
2. Copy `src/scripts/erionkit/` into the profile folder, so that
   `<Mudlet home>/profiles/<profile>/erionkit/init.lua` exists.
3. In Mudlet's script editor, add a script with:

   ```lua
   -- ErionKit loader: the kit lives in this profile's folder (erionkit/*.lua) and keeps its data there too.
   local home = getMudletHomeDir():gsub("\\", "/")
   if not package.path:find(home .. "/?/init.lua", 1, true) then
     package.path = home .. "/?.lua;" .. home .. "/?/init.lua;" .. package.path
   end
   local ok, err = pcall(function() require("erionkit").start() end)
   if not ok then cecho("\n<red>[ErionKit] failed to start: " .. tostring(err) .. "\n") end
   ```

4. Connect and log in yourself. Right after you log in the kit sets Erion's `prompt` and `prompt battle` to its
   own template once per character (it shows you a short prompt; `ek set prompt.display raw` shows the real one,
   `prompt all` gives Erion's default back, `ek set prompt.auto off` stops it).
5. Recommended in the game: `battlespam condensed` (damage lines the kit can read).

`mudlet/tools/make_profile.py` writes such a profile (with the loader) for you.

A newer `init.lua` copied over a running kit is picked up by itself; `ek reload` reloads at once.

### The map

The kit starts from an empty map and adds every room you walk through. A community map of Erion can be imported
instead: convert it to `erion_map.tsv` with `tools/map_to_tsv.py` (from an azMUD `map.dbm`), put it in the
`erionkit/` folder and type `ek mapimport`. Rooms you have already mapped are never overwritten. No map data is
included here.

## Everyday commands

| command | does |
|---|---|
| `px [target]` | the best single action now (in a fight, between fights, or the best mob here) |
| `px out` | flee (in a fight) or recall; the next press does the next step |
| `px ? [mob]` | what each mob here cost you before, and px's choice |
| `ax`, `db`, `pt`, `ph`, `eb`, `pb`, `rz`, `bf`, `cx`, `eatc`, `sd` | spell keys: area attack, debuff, pets attack, heal a pet, ethereal bind, buff a pet, raise, your next buff, corpse explosion, eat a corpse, sun dome |
| `buffup` | reads `aff`, casts the next buff that is off |
| `mgo <room>` / `mstop` | walk to a room / stop |
| `ek goto <kind>` | walk to the nearest bank, questmaster, post, shop, healer, ... |
| `ek find <what>` | everything the kit knows of a mob, item, room or place, with `mgo` rooms |
| `ek scout [mob\|zone]` | the mobs here judged, with the evidence |
| `ek quest`, `ek quest go`, `ek tasks` | quests and expeditions: where they stand, the next step |
| `ek gearcheck`, `ek organize`, `ek shops` | what to wear, what is junk, which shop items are upgrades |
| `ek hangman`, `ek phrase`, `ek scrabble` | word games: the best answers as links |
| `ek stats`, `ek fights`, `ek dmg`, `ek comms`, `ek sql <SELECT>` | reports from the database |
| `ek set [key value]` | settings |
| `ek help [command\|topic]` | everything else |

## Data

Everything the kit records stays in `erionkit.db` (SQLite) in your profile folder; nothing is sent anywhere. It does
not log what is typed before login, nor a command that starts with `pas` or contains `password`.

## Tests

The tests start a real, headless Mudlet 5.1.2 against a scripted Erion (`mudlet/test/fake_erion.py`):

    export EK_MUDLET=/path/to/squashfs-root/AppRun     # an extracted Mudlet 5.1.2 AppImage
    export EK_TEST_MAP=/path/to/erion_map.tsv          # the fake server's world (see "The map")
    cd mudlet/test
    python3 -m pytest -q test_kit_mudlet.py            # every test starts a Mudlet: allow some minutes

`xvfb-run` must be installed. Without a map file the tests are skipped.

## Files

| Path | What |
| --- | --- |
| `src/scripts/erionkit/` | the kit: one Lua module per file; `init.lua` loads them |
| `src/scripts/erionkit/words_gb.tsv` | a British English word list for the word games (licence: `words_gb.COPYRIGHT.txt`) |
| `mudlet/test/` | the end-to-end tests |
| `mudlet/tools/` | writes a Mudlet profile with the loader |
| `tools/map_to_tsv.py` | converts an azMUD map of Erion to `erion_map.tsv` |

## Word list

`words_gb.tsv` is derived from SCOWL / the English Speller Database (github.com/en-wl/wordlist); its copyright and
licence terms are in `src/scripts/erionkit/words_gb.COPYRIGHT.txt`.
