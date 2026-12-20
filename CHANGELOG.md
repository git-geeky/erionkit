# Changelog

## 1.0.0

First public release.

- One game action per key press, enforced where every command the kit sends passes (`assist.lua`); a walk only
  walks; reading commands only in answer to what you just did; nothing is sent while you are away. No setting turns
  automation on. See README: "The rules it keeps".
- `px`: the best single action for the round, the next chore between fights, or the best mob in the room; the
  lifesaver's flee, recall, wake, rub eyes, sun dome and petcall announced and sent by your next `px`.
- Spell keys (`ax`, `db`, `pt`, `ph`, `eb`, `pb`, `rz`, `bf`, `cx`, `eatc`, `sd`) and `buffup`, one cast a press.
- Map on Mudlet's mapper: rooms, hidden ways, places, dangers; `mgo`, `ek goto`, `ek find`; walks stop at your
  quest's target.
- `ek scout`, `ek quest`, `ek tasks`, `ek gearcheck`, `ek organize`, `ek shops`, `ek parcels`: reports and plans,
  with the commands as links.
- Word games: hangman, Guess the Phrase, Scramble, Scrabble tiles; a British English word list (SCOWL/ESDB).
- Reports from the local SQLite database: `ek stats`, `ek fights`, `ek dmg`, `ek comms`, `ek data`, `ek sql`.
