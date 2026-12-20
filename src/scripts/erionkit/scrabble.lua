-- scrabble: Erion's letter-tile game. You,, pasted its help files (help 219 scrabble, 592 categories, 388 tally, 389
-- turnin, 1238 scrabble inventory):
--   Tiles ("Scrabble Tile [R]") drop from mobs and sit in their own inventory ('scrabble inventory'; the 'inventory'
--   footer counts them: "Scrabble : 83 tiles"). A word from the scrabble categories (social, area, mob, race,
--   class, online player of 25+ hours, command, the full alphabet, god, house, craft material, cooking ingredient,
--   alchemy item, skill or spell, potion recipe, mission title) is turned in for questpoints and crystal fragments:
--   'turnin <word>'; 'tally <word>' tells its worth first ("use - as blank spaces"). The letters' values are
--   fixed (Sc.VAL); 7+ letters add 50 questpoints, 10+ 90, 14+ 125, 26+ 200; 5+ letters give a crystal fragment, 7+
--   letters scoring 100+ two; the whole alphabet 175 questpoints and 3 fragments. A blank stands for any letter (at
--   that letter's value); symbols (Mahn-Tor, Miden'nir) need no tile. 'turnin exchange <7 letters>' makes a blank,
--   'turnin exchange <letter>' trades 5 of it for a random tile, 'scrabble trade <give> <get>' 3 for 1.
-- What this does:
--   ek scrabble          reads your tiles ('scrabble inventory') and shows the entries the kit knows that you can
--                        spell now, best first, as the whole 'turnin' command (a click sends it; [tally] beside it
--                        asks Erion's own figure), the best set together, the ones a trade or exchange would finish
--   ek scrabble <tiles>  the same for letters you type ('?' a blank): ek scrabble eeilnorst??
--   ek scrabble check [n]  'tally' for the n best you can spell that Erion has not judged yet (one every 3 s)
--   ek scrabble learn    reads 'socials', 'commands' and 'race list' into the word list (they are categories)
--   ek scrabble words    the word list: how many from where, how many Erion took or refused
--   a tile that falls out of a corpse or lies in the room: 'get letter<x>' offered as a link
-- The word list: zones (the 'areas' list), mobs you met, your skills and spells, mission titles, your name, and what
-- 'ek scrabble learn' read; Erion's answers to tally and turnin mark each entry taken or refused (scrabble_words).
-- Seen live: the tile list ("A 2", one row per letter held) and the refusal ("That word was not found under any of
-- the scrabble categories."). A tally's figure and a turnin's reward are read loosely until seen; every answer is
-- kept raw (captures, kinds scrabble_inv / scrabble_tally / scrabble_turnin).
local Sc = EK.keep("scrabble")
local U = EK.util

local function now() return U.now() end
local function on(k) return EK.settings.on(k) end
local function q(v) return EK.db.q(v) end
local function fighting() return EK.state.fighting and EK.state.fighting() end
local function allow(cmd) if EK.assist and EK.assist.allow then EK.assist.allow(cmd, 5) end end
local function here() local mp = EK.mapper; return mp and mp.here and mp.here.vnum end

Sc.VAL = { a = 8, b = 9, c = 10, d = 10, e = 9, f = 10, g = 11, h = 12, i = 9, j = 11, k = 12, l = 11, m = 11,
           n = 11, o = 11, p = 13, q = 20, r = 15, s = 14, t = 13, u = 15, v = 21, w = 25, x = 28, y = 23, z = 30 }
Sc.ALPHA = "abcdefghijklmnopqrstuvwxyz"

Sc.tiles = Sc.tiles or nil        -- { a = n, ..., blank = n } from the last 'scrabble inventory'
Sc.read_ts = Sc.read_ts or 0
Sc.total = Sc.total or nil        -- "Scrabble : 83 tiles" (the inventory footer)
Sc.carried = Sc.carried or {}     -- tiles in your main inventory, from the last 'inventory'

-- ------------------------------------------------------------------ worth

function Sc.bonus(n)
  if n >= 26 then return 200 elseif n >= 14 then return 125 elseif n >= 10 then return 90 elseif n >= 7 then return 50 end
  return 0
end

function Sc.frags(n, score)
  if n >= 7 and score >= 100 then return 2 elseif n >= 5 then return 1 end
  return 0
end

-- the letters an entry takes (symbols and spaces take none)
function Sc.letters(text) return (U.lower(tostring(text or "")):gsub("[^%a]", "")) end

-- as typed to tally and turnin: lower case, a space as '-' (help tally: "Be sure to use - as blank spaces")
function Sc.typed(text)
  local t = U.lower(U.trim(tostring(text or "")))
  t = t:gsub("%s+", "-")
  return t
end

function Sc.score(letters)
  local s = 0
  for ch in letters:gmatch("%a") do s = s + (Sc.VAL[ch] or 0) end
  return s
end

-- est: the letters' score and the length bonus (the whole alphabet: 175 and 3 fragments, help 219)
function Sc.worth(letters)
  local n, score = #letters, Sc.score(letters)
  if letters == Sc.ALPHA then return score, score + 175, 3 end
  return score, score + Sc.bonus(n), Sc.frags(n, score)
end

-- ------------------------------------------------------------------ tiles

local function count(s)
  local c = {}
  for ch in s:gmatch("%a") do c[ch] = (c[ch] or 0) + 1 end
  return c
end

-- the tiles you have, scrabble inventory and main inventory together
function Sc.have()
  local h = {}
  for k, v in pairs(Sc.tiles or {}) do h[k] = (h[k] or 0) + v end
  for k, v in pairs(Sc.carried or {}) do h[k] = (h[k] or 0) + v end
  return h
end

-- can 'letters' be spelt from tiles t: the letters short (blanks fill them), nil when not
function Sc.fits(letters, t)
  local need, short = count(letters), 0
  for ch, n in pairs(need) do
    local have = t[ch] or 0
    if have < n then short = short + (n - have) end
  end
  return short <= (t.blank or 0), short
end

-- takes letters' tiles out of t (blanks for the letters short)
function Sc.take(letters, t)
  for ch, n in pairs(count(letters)) do
    local have = t[ch] or 0
    local use = math.min(have, n)
    t[ch] = have - use
    if n > use then t.blank = (t.blank or 0) - (n - use) end
  end
end

local function copy(t) local c = {} for k, v in pairs(t or {}) do c[k] = v end return c end

function Sc.sum(t) local n = 0 for _, v in pairs(t or {}) do n = n + v end return n end

function Sc.tiles_text(t)
  local parts = {}
  for ch in Sc.ALPHA:gmatch(".") do if (t[ch] or 0) > 0 then parts[#parts + 1] = ch .. t[ch] end end
  if (t.blank or 0) > 0 then parts[#parts + 1] = "blank " .. t.blank end
  return #parts > 0 and table.concat(parts, " ") or "none"
end

-- "a3 b1 ... blank 2" kept between sessions
local function save_tiles()
  EK.db.upsert("meta", { k = "scrabble:tiles", v = Sc.tiles_text(Sc.tiles or {}) }, { "k" }, "v = excluded.v")
  EK.db.upsert("meta", { k = "scrabble:read", v = string.format("%.0f", Sc.read_ts) }, { "k" }, "v = excluded.v")
end

local function load_tiles()
  local r = EK.db.one("SELECT v FROM meta WHERE k = 'scrabble:tiles'")
  local ts = EK.db.one("SELECT v FROM meta WHERE k = 'scrabble:read'")
  if not r or not r.v then return end
  local t = {}
  for ch, n in r.v:gmatch("(%a)(%d+)") do t[ch] = tonumber(n) end
  local b = r.v:match("blank (%d+)")
  if b then t.blank = tonumber(b) end
  Sc.tiles = t
  Sc.read_ts = tonumber(ts and ts.v) or 0
end

-- one line of 'scrabble inventory': the tile(s) it names, as { letter|"blank" = n }. Live (you pasted it): one row
-- per letter held, "A 2 " (letters you hold none of are not listed; 25 rows, 88 tiles, the inventory footer said
-- "Scrabble: 88 tiles"). Other shapes are read too ("(3) Scrabble Tile [E]", "E: 3").
function Sc.parse_line(l)
  local out = {}
  local t = U.trim(l or "")
  if t == "" then return out end
  local ch, n = t:match("^([A-Za-z])%s+(%d+)$")
  if ch then out[U.lower(ch)] = tonumber(n); return out end
  local b = U.lower(t):match("^blanks?%s+(%d+)$") or U.lower(t):match("^%?%s+(%d+)$") or U.lower(t):match("^_%s+(%d+)$")
  if b then out.blank = tonumber(b); return out end
  -- "( 3) Scrabble Tile [E]" / "Scrabble Tile [ ] (blank)"
  local inside = t:match("[Tt]ile%s*%[(.-)%]")
  if inside then
    local n = tonumber(t:match("^%(%s*(%d+)%)")) or tonumber(t:match("[xX]%s*(%d+)%s*$")) or 1
    local ch = U.lower(U.trim(inside))
    if #ch == 1 and ch:find("%a") then out[ch] = (out[ch] or 0) + n else out.blank = (out.blank or 0) + n end
    return out
  end
  if U.lower(t):find("blank") then
    local n = tonumber(U.lower(t):match("blanks?%s*[:=x%-]?%s*%(?(%d+)")) or tonumber(U.lower(t):match("(%d+)%s*x?%s*blank"))
    if n then out.blank = n end
  end
  -- "A: 3  B: 1  C: 0" / "a x3" / "[A] 3" / "A - 3"
  for ch, n in (" " .. t):gmatch("[%s%[%(]([A-Za-z])[%]%)]?%s*[:=xX%-]%s*(%d+)") do
    ch = U.lower(ch)
    out[ch] = (out[ch] or 0) + tonumber(n)
  end
  -- "3 x A" / "3 A's"
  if not next(out) then
    for n, ch in t:gmatch("(%d+)%s*[xX]?%s+([A-Za-z])[%s'%.,]") do out[U.lower(ch)] = (out[U.lower(ch)] or 0) + tonumber(n) end
  end
  return out
end

function Sc.on_inventory(lines)
  local t, seen = {}, 0
  for _, l in ipairs(lines or {}) do
    for k, n in pairs(Sc.parse_line(l)) do t[k] = (t[k] or 0) + n; seen = seen + 1 end
    local total = tonumber(tostring(l):match("(%d+)%s+tiles?"))
    if total and not Sc.total then Sc.total = total end
  end
  if seen == 0 then
    EK.events.record("scrabble_unread", tostring(#(lines or {})), U.trim((lines or {})[1] or ""):sub(1, 80))
    -- an empty answer ("You have no tiles") is not unreadable
    local joined = U.lower(table.concat(lines or {}, " "))
    if joined:find("no tiles") or joined:find("empty") or joined:find("nothing") then
      Sc.tiles, Sc.read_ts = {}, now()
      save_tiles()
      if Sc.after_read then local f = Sc.after_read; Sc.after_read = nil; f() end
      return
    end
    EK.echo("scrabble: could not read the tile list (its wording is new to the kit - kept raw; paste it and it will be read exactly).", "yellow")
    Sc.after_read = nil
    return
  end
  Sc.tiles, Sc.read_ts = t, now()
  save_tiles()
  local n = Sc.sum(t)
  if Sc.total and Sc.total ~= n then
    EK.echo(string.format("scrabble: read %d tiles but the inventory says %d - the list may be read wrong (kept raw).", n, Sc.total), "yellow")
    EK.events.record("scrabble_mismatch", tostring(n), tostring(Sc.total))
  end
  if Sc.after_read then local f = Sc.after_read; Sc.after_read = nil; f() end
end

function Sc.read(after)
  Sc.after_read = after
  allow("scrabble inventory")
  azmud.send("scrabble inventory")
  azmud.after(8, function() if Sc.after_read == after and after then Sc.after_read = nil; after() end end)
end

-- "You get Scrabble Tile [R] from the corpse of a cleaner." - into the count until the next read
function Sc.on_got(ch)
  ch = U.lower(ch or "")
  if #ch ~= 1 then ch = "blank" end
  if Sc.tiles then Sc.tiles[ch] = (Sc.tiles[ch] or 0) + 1; save_tiles() end
  if Sc.total then Sc.total = Sc.total + 1 end
  EK.events.record("scrabble_tile", ch, nil)
end

-- ------------------------------------------------------------------ picking tiles up

Sc.picked = Sc.picked or {}   -- room:letter -> ts

-- a tile here: said as a link ('get letter<x>'); seasonal events get no automation (Erion's rule 3.3)
function Sc.pickup(ch)
  ch = U.lower(U.trim(ch or ""))
  if not ch:find("^%a$") then return end
  local key = tostring(here()) .. ":" .. ch
  if now() - (Sc.picked[key] or 0) < 60 then return end
  Sc.picked[key] = now()
  local text = "a Scrabble tile [" .. ch:upper() .. "] here"
  if EK.phrases and EK.phrases.link then EK.phrases.link(text, "get letter" .. ch) else EK.echo(text .. ": 'get letter" .. ch .. "'.", "green") end
end

-- ------------------------------------------------------------------ the word list

local ARTICLE = { a = true, an = true, the = true }

local function strip_article(s)
  s = U.trim(s or "")
  local first, rest = s:match("^(%S+)%s+(.+)$")
  if first and ARTICLE[U.lower(first)] then return rest end
  return s
end

function Sc.learn_word(text, src)
  text = U.trim(tostring(text or ""))
  local letters = Sc.letters(text)
  if #letters < 2 or #letters > 40 then return end
  EK.db.exec(string.format("INSERT INTO scrabble_words (word, text, src, ts) VALUES (%s, %s, %s, %.3f) ON CONFLICT(word) DO NOTHING",
    q(Sc.typed(text)), q(text), q(src), now()))
  Sc.cache = nil
end

-- every entry the kit knows, { text, typed, letters, src, ok, qp }, refused ones left out
function Sc.entries()
  if Sc.cache and now() - Sc.cache.ts < 300 then return Sc.cache.list end
  local list, seen = {}, {}
  local function add(text, src, ok, qp)
    text = U.trim(tostring(text or ""))
    if text == "" then return end
    local typed = Sc.typed(text)
    local letters = Sc.letters(text)
    if #letters < 2 or #letters > 40 then return end
    local e = seen[typed]
    if e then
      if ok ~= nil then e.ok = ok end
      if qp then e.qp = qp end
      return
    end
    e = { text = text, typed = typed, letters = letters, src = src, ok = ok, qp = qp }
    seen[typed] = e
    list[#list + 1] = e
  end
  local db = EK.db
  for _, r in ipairs(db.query("SELECT name FROM zones") or {}) do add(r.name, "zone") end
  for _, r in ipairs(db.query("SELECT DISTINCT spell FROM spells_known WHERE ok = 1") or {}) do add(r.spell, "skill") end
  for _, r in ipairs(db.query("SELECT DISTINCT mob FROM kills WHERE mob IS NOT NULL") or {}) do add(strip_article(r.mob), "mob") end
  for _, r in ipairs(db.query("SELECT DISTINCT mob FROM mob_rooms WHERE mob IS NOT NULL") or {}) do add(strip_article(r.mob), "mob") end
  if EK.state.char then add(EK.state.char, "player") end
  add(Sc.ALPHA, "alphabet")
  -- learned entries, and Erion's verdicts (they win over the guesses above)
  for _, r in ipairs(db.query("SELECT word, text, src, ok, qp FROM scrabble_words") or {}) do
    add(r.text or r.word, r.src or "learned")
    local e = seen[r.word] or seen[Sc.typed(r.text or r.word)]
    if e then
      if r.ok ~= nil then e.ok = tonumber(r.ok) end
      if r.qp ~= nil then e.qp = tonumber(r.qp) end
    end
  end
  local out = {}
  for _, e in ipairs(list) do
    if e.ok ~= 0 then
      e.score, e.est, e.frags = Sc.worth(e.letters)
      out[#out + 1] = e
    end
  end
  Sc.cache = { ts = now(), list = out }
  return out
end

-- the value an entry is ranked by: Erion's tally when it has given one, else the estimate
local function value(e) return e.qp or e.est end

-- ------------------------------------------------------------------ what to spell

-- { now = entries you can spell (best first), set = the best set together, close = one or two letters short }
function Sc.plan(t)
  t = t or Sc.have()
  local can, close = {}, {}
  for _, e in ipairs(Sc.entries()) do
    if e.letters ~= Sc.ALPHA then          -- the whole alphabet has its own line
      local ok, short = Sc.fits(e.letters, t)
      if ok then can[#can + 1] = e
      elseif short - (t.blank or 0) <= 2 and #e.letters >= 5 then close[#close + 1] = e end
    end
  end
  -- best first; an entry Erion took counts 10 more (a numeric key: a consistent order for table.sort)
  local function key(e) return value(e) + (e.ok == 1 and 10 or 0) end
  local function better(a, b)
    local ka, kb = key(a), key(b)
    if ka ~= kb then return ka > kb end
    return a.typed < b.typed
  end
  table.sort(can, better)
  table.sort(close, better)
  -- the best set together: greedy by value, each taken only if its tiles are still there
  local left, set, total, frags = copy(t), {}, 0, 0
  for _, e in ipairs(can) do
    if Sc.fits(e.letters, left) then
      Sc.take(e.letters, left)
      set[#set + 1] = e
      total = total + value(e)
      frags = frags + (e.frags or 0)
      if #set >= 30 then break end
    end
  end
  return { can = can, set = set, total = total, frags = frags, left = left, close = close }
end

-- the letters an entry is short of, against tiles t (blanks used first)
local function missing(letters, t)
  local m = {}
  for ch, n in pairs(count(letters)) do
    local have = t[ch] or 0
    for _ = 1, math.max(0, n - have) do m[#m + 1] = ch end
  end
  table.sort(m)
  return m
end

local function links(parts, color)
  local ok = pcall(function()
    if not (rawget(_G, "echoLink") and rawget(_G, "fg")) then error("no links") end
    echo("\n")
    fg(color or "green")
    echo("[EK]   ")
    for _, p in ipairs(parts) do
      if p.cmd then echoLink(p.text, "send(" .. string.format("%q", p.cmd) .. ")", "click to send: " .. p.cmd, true)
      else echo(p.text) end
    end
    resetFormat()
    echo("\n")
  end)
  if not ok then
    local s = {}
    for _, p in ipairs(parts) do s[#s + 1] = p.text end
    EK.echo("  " .. table.concat(s), color or "green")
  end
end

local function mark(e) return e.ok == 1 and "taken" or "untried" end

function Sc.show(t, label)
  t = t or Sc.have()
  local n = Sc.sum(t)
  if n == 0 then return EK.echo("scrabble: no tiles " .. (label or "") .. ".", "cyan") end
  local P = Sc.plan(t)
  local max = tonumber(EK.settings.get("scrabble.max")) or 10
  EK.echo(string.format("scrabble: %d tiles%s - %s", n, label or "", Sc.tiles_text(t)), "bold green")
  if #P.can == 0 then
    EK.echo("  nothing the kit knows can be spelt from them (" .. #Sc.entries() .. " entries known; 'ek scrabble learn' adds socials, commands and races).", "dim_grey")
  else
    EK.echo(string.format("  you can spell %d of the %d entries the kit knows - best first (~ = letter score + length bonus;", #P.can, #Sc.entries())
      .. " [tally] asks Erion's own figure; a click on the line turns it in):", "green")
    for i, e in ipairs(P.can) do
      if i > max then break end
      local cmd = "turnin " .. e.typed
      local worth = e.qp and string.format("%d qp (tally)", e.qp) or string.format("~%d qp", e.est)
      links({
        { text = string.format("%-34s", cmd), cmd = cmd },
        { text = string.format(" %-16s %d frag  %-7s %-6s ", worth, e.frags or 0, mark(e), e.src) },
        { text = "[tally]", cmd = "tally " .. e.typed },
      })
    end
    if #P.set > 1 then
      local names = {}
      for _, e in ipairs(P.set) do names[#names + 1] = e.typed end
      EK.echo(string.format("  together, without sharing a tile: %s - ~%d qp, %d fragments; %d tiles left.",
        table.concat(names, ", "), P.total, P.frags, Sc.sum(P.left)), "cyan")
    end
  end
  -- the whole alphabet
  if Sc.fits(Sc.ALPHA, t) then
    local _, est = Sc.worth(Sc.ALPHA)
    links({ { text = "turnin " .. Sc.ALPHA, cmd = "turnin " .. Sc.ALPHA }, { text = string.format("   ~%d qp, 3 fragments (the whole alphabet; it takes 26 tiles)", est) } }, "cyan")
  end
  -- one or two letters short: a trade (3 of a spare letter for 1) finishes it
  local spare = P.left
  local shown = 0
  for _, e in ipairs(P.close) do
    if shown >= 3 then break end
    local m = missing(e.letters, t)
    local blanks = t.blank or 0
    local need = {}
    for i = blanks + 1, #m do need[#need + 1] = m[i] end
    if #need >= 1 and #need <= 2 then
      local needed = count(e.letters)
      local trades, pool = {}, copy(t)
      for _, ch in ipairs(need) do
        local give
        for g in Sc.ALPHA:gmatch(".") do
          if g ~= ch and (pool[g] or 0) - (needed[g] or 0) >= 3 and (not give or (Sc.VAL[g] < Sc.VAL[give])) then give = g end
        end
        if not give then trades = nil; break end
        pool[give] = pool[give] - 3
        trades[#trades + 1] = "scrabble trade " .. give .. " " .. ch
      end
      if trades then
        shown = shown + 1
        EK.echo(string.format("  %s (~%d qp, %s) is %d letter%s short (%s): %s, then 'turnin %s'.", e.typed, value(e), mark(e),
          #need, #need == 1 and "" or "s", table.concat(need, ""), table.concat(trades, "; "), e.typed), "cyan")
      end
    end
  end
  -- spare letters: 5 of one for a random tile, 7 for a blank
  local fives, low = {}, {}
  for ch in Sc.ALPHA:gmatch(".") do
    if (spare[ch] or 0) >= 5 then fives[#fives + 1] = string.format("%s x%d", ch, spare[ch]) end
    for _ = 1, (spare[ch] or 0) do low[#low + 1] = ch end
  end
  table.sort(low, function(a, b) if Sc.VAL[a] ~= Sc.VAL[b] then return Sc.VAL[a] < Sc.VAL[b] end return a < b end)
  if #fives > 0 then
    EK.echo("  spare: " .. table.concat(fives, ", ") .. " - 'turnin exchange <letter>' trades 5 of one for a random tile.", "dim_grey")
  end
  if #low >= 7 then
    local seven = table.concat(low, "", 1, 7)
    links({ { text = "  turnin exchange " .. seven, cmd = "turnin exchange " .. seven }, { text = "   (7 spare tiles, the cheapest, for a blank)" } }, "dim_grey")
  end
end

-- ------------------------------------------------------------------ Erion's answers to tally and turnin

-- Live refusal (you pasted it; tally and turnin alike): "That word was not found under any of the scrabble
-- categories." / "Help scrabble categories." The rest is read loosely; every answer is kept raw in captures.
function Sc.verdict(lines)
  local joined = U.lower(table.concat(lines or {}, " "))
  local v = { raw = joined }
  if joined:find("not found under any") or joined:find("was not found") or joined:find("not a legit") or joined:find("not legit") or joined:find("isn't a legit") or joined:find("not a valid")
    or joined:find("not valid") or joined:find("invalid") or joined:find("not in any") or joined:find("not found in")
    or joined:find("no such word") or joined:find("not a recogni") or joined:find("not recogni") or joined:find("doesn't fall")
    or joined:find("does not fall") or joined:find("not a scrabble word") or joined:find("not an acceptable") then
    v.ok = 0
  end
  local qp = joined:match("grand total[^%d]*(%d+)") or joined:match("total[^%d]*(%d+)") or joined:match("(%d+)%s*quest%s*points?")
    or joined:match("(%d+)%s*qp") or joined:match("worth[^%d]*(%d+)")
  if qp and v.ok ~= 0 then v.qp = tonumber(qp); v.ok = 1 end
  if joined:find("you don't have") or joined:find("you do not have") or joined:find("missing") or joined:find("you need") then v.short = true end
  if joined:find("you turn") or joined:find("you receive") or joined:find("you are rewarded") or joined:find("you have been rewarded")
    or joined:find("you gain") or joined:find("you earn") then
    if v.ok ~= 0 and not v.short then v.done = true; v.ok = 1 end
  end
  return v
end

local function word_of(cmd, verb)
  local w = U.trim((cmd or ""):match("^%s*%a+%s+(.+)$") or "")
  return w
end

function Sc.on_reply(kind, lines, cap)
  local w = word_of(cap and cap.command or "", kind)
  if w == "" or U.lower(w):find("^exchange") then
    if kind == "turnin" then Sc.dirty = true end
    return
  end
  local v = Sc.verdict(lines)
  local typed = Sc.typed(w)
  if v.ok ~= nil or v.qp then
    local sets = {}
    if v.ok ~= nil then sets[#sets + 1] = "ok = " .. v.ok end
    if v.qp then sets[#sets + 1] = "qp = " .. v.qp end
    EK.db.exec(string.format("INSERT INTO scrabble_words (word, text, src, ok, qp, ts, raw) VALUES (%s, %s, 'tally', %s, %s, %.3f, %s) "
      .. "ON CONFLICT(word) DO UPDATE SET %s, ts = excluded.ts, raw = excluded.raw",
      q(typed), q(w), v.ok ~= nil and tostring(v.ok) or "NULL", v.qp and tostring(v.qp) or "NULL", now(), q(v.raw:sub(1, 300)),
      table.concat(sets, ", ")))
    Sc.cache = nil
  end
  EK.events.record("scrabble_" .. kind, typed, v.ok == 1 and "taken" or v.ok == 0 and "refused" or "unread")
  if kind == "turnin" and v.done then
    if Sc.tiles then Sc.take(Sc.letters(w), Sc.tiles); save_tiles() end
    Sc.dirty = true
  end
  if Sc.checking then azmud.after(0.2, Sc.check_next) end
end

-- 'ek scrabble check [n]': tally the best entries you can spell that Erion has not judged, one every 3 s
function Sc.check(n)
  n = tonumber(n) or 5
  local P = Sc.plan()
  local todo = {}
  for _, e in ipairs(P.can) do
    if e.ok == nil and e.letters ~= Sc.ALPHA then todo[#todo + 1] = e.typed end
    if #todo >= n then break end
  end
  if #todo == 0 then return EK.echo("scrabble: nothing left to tally - every entry you can spell has Erion's verdict.", "cyan") end
  Sc.checking = { list = todo, i = 0, ts = now() }
  if EK.assist and EK.assist.reading then EK.assist.reading(#todo * 8 + 10) end
  EK.echo(string.format("scrabble: tallying %d: %s", #todo, table.concat(todo, ", ")), "cyan")
  Sc.check_next()
end

function Sc.check_next()
  local c = Sc.checking
  if not c then return end
  if fighting() then return azmud.after(3, Sc.check_next) end
  if c.sent_ts and now() - c.sent_ts < 3 then return azmud.after(3 - (now() - c.sent_ts), Sc.check_next) end
  c.i = c.i + 1
  local w = c.list[c.i]
  if not w then
    Sc.checking = nil
    EK.echo("scrabble: tally done - 'ek scrabble' shows the list with Erion's figures.", "cyan")
    return
  end
  c.sent_ts = now()
  local cmd = "tally " .. w
  allow(cmd)
  azmud.send(cmd)
  azmud.after(6, function() if Sc.checking == c and c.list[c.i] == w and now() - c.sent_ts >= 5.5 then Sc.check_next() end end)
end

-- ------------------------------------------------------------------ lists that are categories

-- 'socials', 'commands', 'race list': the entries are the cells of their columns (2+ spaces apart)
function Sc.on_list(lines, cap)
  local src = U.lower(U.trim(cap and cap.command or "list"))
  src = src:find("^race") and "race" or src:find("^social") and "social" or "command"
  local n = 0
  for _, l in ipairs(lines or {}) do
    local t = U.trim(l)
    local cells = {}
    for cell in (t .. "  "):gmatch("(.-)%s%s+") do
      cell = U.trim(cell)
      if cell ~= "" then cells[#cells + 1] = cell end
    end
    local columns = #cells >= 3 or (#cells == 1 and not t:find("%s") and #t <= 20)
    if columns and not t:find("[%.!?:]$") then
      for _, cell in ipairs(cells) do
        if cell:find("^[%a][%a'%- ]*$") and #cell <= 24 and select(2, cell:gsub("%s", "")) <= 2 then
          Sc.learn_word(cell, src); n = n + 1
        end
      end
    end
  end
  EK.echo(string.format("scrabble: %d %s entries read from '%s'.", n, src, cap and cap.command or "?"), "cyan")
  if Sc.learning then azmud.after(2, Sc.learn_next) end
end

function Sc.learn()
  Sc.learning = { list = { "socials", "commands", "race list" }, i = 0 }
  if EK.assist and EK.assist.reading then EK.assist.reading(45) end
  Sc.learn_next()
end

function Sc.learn_next()
  local L = Sc.learning
  if not L then return end
  L.i = L.i + 1
  local cmd = L.list[L.i]
  if not cmd then Sc.learning = nil; return EK.echo("scrabble: lists read - 'ek scrabble' uses them.", "cyan") end
  allow(cmd)
  azmud.send(cmd)
  azmud.after(10, function() if Sc.learning == L and L.list[L.i] == cmd then Sc.learn_next() end end)
end

-- mission titles: "1   (        ) L30  - Collect components for a spell."
function Sc.on_mission_row(title)
  title = U.trim((title or ""):gsub("%.%s*$", ""))
  if title ~= "" then Sc.learn_word(title, "mission") end
end

function Sc.backfill_missions()
  if EK.db.one("SELECT v FROM meta WHERE k = 'scrabble:missions'") then return end
  local n = 0
  for _, r in ipairs(EK.db.query("SELECT raw FROM captures WHERE kind = 'mission'") or {}) do
    for line in tostring(r.raw or ""):gmatch("[^\n]+") do
      local title = line:match("^%s*%d+%s+%b()%s+L%d+%s+%-%s+(.+)$")
      if title then Sc.on_mission_row(title); n = n + 1 end
    end
  end
  EK.db.upsert("meta", { k = "scrabble:missions", v = tostring(n) }, { "k" }, "v = excluded.v")
end

function Sc.words()
  local rows = EK.db.query("SELECT src, count(*) n, sum(ok = 1) taken, sum(ok = 0) refused FROM scrabble_words GROUP BY src ORDER BY n DESC") or {}
  local all = Sc.entries()
  local by = {}
  for _, e in ipairs(all) do by[e.src] = (by[e.src] or 0) + 1 end
  local parts = {}
  for src, n in pairs(by) do parts[#parts + 1] = string.format("%s %d", src, n) end
  table.sort(parts)
  EK.echo(string.format("scrabble: %d entries known (%s).", #all, table.concat(parts, ", ")), "bold green")
  for _, r in ipairs(rows) do
    EK.echo(string.format("  learned from %-10s %4d, Erion took %d, refused %d", tostring(r.src), tonumber(r.n) or 0,
      tonumber(r.taken) or 0, tonumber(r.refused) or 0), "green")
  end
end

-- ------------------------------------------------------------------ ek scrabble

function Sc.cmd(arg)
  arg = U.trim(arg or "")
  local low = U.lower(arg)
  if low == "words" then return Sc.words() end
  if low == "learn" then return Sc.learn() end
  if low == "read" then return Sc.read(function() Sc.show() end) end
  local n = low:match("^check%s*(%d*)$")
  if n then
    if not Sc.tiles then return Sc.read(function() Sc.check(n) end) end
    return Sc.check(n)
  end
  if low ~= "" then
    if not low:find("^[%a%?%*]+$") then
      return EK.echo("usage: ek scrabble | ek scrabble <tiles, ? for a blank> | check [n] | learn | words | read", "cyan")
    end
    local t = {}
    for ch in low:gmatch(".") do
      if ch == "?" or ch == "*" then t.blank = (t.blank or 0) + 1 else t[ch] = (t[ch] or 0) + 1 end
    end
    return Sc.show(t, " (typed)")
  end
  if not Sc.tiles or Sc.dirty or now() - Sc.read_ts > 600 then
    Sc.dirty = false
    return Sc.read(function() Sc.show(nil, string.format(" (read just now)")) end)
  end
  Sc.show(nil, string.format(" (read %d min ago; 'ek scrabble read' again)", math.floor((now() - Sc.read_ts) / 60)))
end

function Sc.on_inventory_items(items)
  local c = {}
  for _, it in ipairs(items or {}) do
    local inside = tostring(it.name or ""):match("Scrabble Tile%s*%[(.-)%]")
    if inside then
      local ch = U.lower(U.trim(inside))
      if not ch:find("^%a$") then ch = "blank" end
      c[ch] = (c[ch] or 0) + (it.count or 1)
    end
  end
  Sc.carried = c
end

function Sc.init()
  Sc.cache = nil
  Sc.checking, Sc.learning, Sc.after_read = nil, nil, nil
  load_tiles()
  EK.capture.register("scrabble_inv", function(lines) Sc.on_inventory(lines) end,
    { "^scrabble%s+inv%a*%s*$", "^scrabble%s*$" })
  EK.capture.register("scrabble_tally", function(lines, cap) Sc.on_reply("tally", lines, cap) end, { "^tally%s" })
  EK.capture.register("scrabble_turnin", function(lines, cap) Sc.on_reply("turnin", lines, cap) end, { "^turnin%s" })
  EK.capture.register("scrabble_list", Sc.on_list, { "^socials?$", "^commands$", "^race list$" })
  EK.trigger("sc_total", [[^Scrabble\s*:\s*(\d+) tiles?]], function(n)
    n = tonumber(n)
    if Sc.total and n and n ~= Sc.total and Sc.tiles then Sc.dirty = true end
    Sc.total = n
  end)
  EK.trigger("sc_got", [[^You get Scrabble Tile \[(.{1,5})\] from ]], function(ch) Sc.on_got(ch) end)
  EK.trigger("sc_falls", [[^Scrabble Tile \[(\w)\] falls out of]], function(ch) Sc.pickup(ch) end)
  EK.trigger("sc_lies", [[^\s*(?:\([^)]*\))*\s*Scrabble Tile \[(\w)\] (?:lies|is lying) here]], function(ch) Sc.pickup(ch) end)
  EK.trigger("sc_mission", [[^\s*\d+\s+\(.*?\)\s+L\d+\s+-\s+(.+)$]], function(t) Sc.on_mission_row(t) end)
  EK.listen("inventory", Sc.on_inventory_items)
  azmud.after(20, function() pcall(Sc.backfill_missions) end)
end

return Sc
