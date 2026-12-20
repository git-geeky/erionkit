-- phrases: Erion's word games on the channels - Guess the Phrase and Scramble (help 199: both pay questpoints).
--
-- Live formats:
--   "[GUESS] Guess the Phrase has started!" then "The phrase is: --g- --------- ------"
--   "[GUESS] A letter has been revealed: Inside the -andit Tent"      "[GUESS] The phrase was: Inside the Bandit Tent"
--   "[SCRAMBLE] Can you unscramble the phrase?" then "The scrambled phrase is: rtsspi of ekwdoxo bakr"
--   "[SCRAMBLE] The scrambled phrase was: magic resistance"
-- The answers are names the kit knows: rooms ("Inside the Bandit Tent"), zones, skills ("magic resistance"), items,
-- mobs, and earlier answers. For each puzzle (and each letter revealed) the phrases that fit are shown, best first,
-- each as the whole command to type - and as a link: a click sends it. Nothing is answered for you.
-- The commands are Erion's own: 'guessphrase <phrase>' (help 1391: case does not matter, spaces and punctuation do)
-- and 'unscramble <phrase>' (help scrambled: a wrong guess locks you out for a minute). 'checkphrase' shows the
-- puzzle in hand. 'ek phrase learn' reads them again from 'help guess the phrase' and 'help scrambled'.
-- (0.9.194 read 'help scrabble game' for Scramble - that is the letter-tile game, scrabble.lua; it has no Syntax.)
--   ek phrase        the puzzle in hand and its fits (ek phrase <puzzle> works one out by hand)
--   ek phrase stats  games seen, answers the kit had among its fits
-- Every game is kept (phrase_games): the puzzle, its fits, the answer and whether the kit's first fit was it.
local Ph = EK.keep("phrases")
local U = EK.util

local function now() return U.now() end
local function on(k) return EK.settings.on(k) end

Ph.cur = Ph.cur or nil          -- { kind = "guess"|"scramble", puzzle, ts, id, fits }
Ph.TOPIC = { guess = "guess the phrase", scramble = "scrambled" }
-- the answer commands, from help 1391 and help scrambled (you pasted both)
Ph.KNOWN = { guess = "guessphrase", scramble = "unscramble" }

-- ------------------------------------------------------------------ what the answers can be

local function norm(s) return U.lower(U.trim(tostring(s or ""))) end
local function letters(w) return (U.lower(w):gsub("[^%a]", "")) end

local function sorted_letters(w)
  local t = {}
  for c in letters(w):gmatch(".") do t[#t + 1] = c end
  table.sort(t)
  return table.concat(t)
end

local function words_of(s)
  local out = {}
  for w in tostring(s):gmatch("%S+") do out[#out + 1] = w end
  return out
end

-- the scramble key: each word's letters sorted (Erion scrambles word by word: "magic resistance" -> two words)
local function skey(s)
  local ws = words_of(s)
  for i, w in ipairs(ws) do ws[i] = sorted_letters(w) end
  return table.concat(ws, " ")
end
-- the whole phrase's letters sorted (when the words were run together)
local function wkey(s) return sorted_letters(s) end
-- the guess key: each word's length
local function lkey(s)
  local ws = words_of(s)
  for i, w in ipairs(ws) do ws[i] = tostring(#w) end
  return table.concat(ws, ",")
end

-- source weights: an earlier answer first, then the kinds of names answers have been
Ph.RANK = { answer = 1, room = 2, zone = 3, skill = 4, item = 5, mob = 6, words = 7 }

function Ph.corpus(force)
  local C = Ph.cache
  if C and not force and now() - C.ts < 600 then return C end
  C = { ts = now(), s = {}, w = {}, l = {}, n = 0, seen = {} }
  local function add(text, src)
    text = U.trim(tostring(text or ""))
    if text == "" or #text > 60 or text:find("[%[%]{}<>|]") then return end
    local variants = { text }
    local bare = text:gsub("^[Aa]n? ", ""):gsub("^[Tt]he ", "")
    if bare ~= text then variants[#variants + 1] = bare end
    for _, v in ipairs(variants) do
      local k = norm(v)
      local old = C.seen[k]
      if not old or Ph.RANK[src] < Ph.RANK[old.src] then
        local e = old or { text = v }
        e.src = src
        if not old then
          C.seen[k] = e
          C.n = C.n + 1
          local a, b, c = skey(v), wkey(v), lkey(v)
          C.s[a] = C.s[a] or {}; table.insert(C.s[a], e)
          C.w[b] = C.w[b] or {}; table.insert(C.w[b], e)
          C.l[c] = C.l[c] or {}; table.insert(C.l[c], e)
        end
      end
    end
  end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT answer FROM phrase_games WHERE answer IS NOT NULL") or {}) do add(r.answer, "answer") end
  local ok, rooms = pcall(getRooms)
  for _, name in pairs(ok and rooms or {}) do add(name, "room") end
  for name in pairs(getAreaTable and getAreaTable() or {}) do add(name, "zone") end
  local N = EK.necro
  for name in pairs((N and N.SPELLS) or {}) do add(name, "skill") end
  for name in pairs((N and N.listed) or {}) do add(name, "skill") end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT spell FROM spells_known") or {}) do add(r.spell, "skill") end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT name FROM items WHERE name IS NOT NULL") or {}) do add(r.name, "item") end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT name FROM shop_items WHERE name IS NOT NULL") or {}) do add(r.name, "item") end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT item FROM loot WHERE item IS NOT NULL") or {}) do add(r.item, "item") end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT name FROM mobs WHERE name IS NOT NULL") or {}) do add(r.name, "mob") end
  for _, r in ipairs(EK.db.query("SELECT DISTINCT mob FROM mob_rooms") or {}) do add(r.mob, "mob") end
  Ph.cache = C
  return C
end

local function rank_sort(list)
  table.sort(list, function(a, b)
    local ra, rb = Ph.RANK[a.src] or 9, Ph.RANK[b.src] or 9
    if ra ~= rb then return ra < rb end
    return a.text < b.text
  end)
  return list
end

-- scramble: the phrases whose words are the scrambled words' letters (word by word, else all together)
function Ph.solve_scramble(puzzle)
  local C = Ph.corpus()
  local out, seen = {}, {}
  for _, e in ipairs(C.s[skey(puzzle)] or {}) do if not seen[e] then seen[e] = true; out[#out + 1] = e end end
  if #out == 0 then
    for _, e in ipairs(C.w[wkey(puzzle)] or {}) do if not seen[e] then seen[e] = true; out[#out + 1] = e end end
  end
  return rank_sort(out)
end

-- guess: "Inside the -andit Tent" / "--g- --------- ------": same word lengths, every shown character in place. A
-- revealed letter is revealed everywhere it stands ("god----d" -> "god--eed"; 391 reveals of 52 games, ..19, not one
-- hidden place held a letter shown elsewhere): a hidden place is none of the shown letters.
function Ph.shown_letters(pattern)
  local shown = {}
  for ch in U.lower(pattern or ""):gmatch("%a") do shown[ch] = true end
  return shown
end

function Ph.fits_pattern(text, pattern)
  if #text ~= #pattern then return false end
  local shown = Ph.shown_letters(pattern)
  for i = 1, #pattern do
    local p = pattern:sub(i, i)
    if p ~= "-" and U.lower(p) ~= U.lower(text:sub(i, i)) then return false end
    if p == "-" and (not text:sub(i, i):match("[%w]") or shown[U.lower(text:sub(i, i))]) then return false end
  end
  return true
end

function Ph.solve_guess(pattern)
  local C = Ph.corpus()
  local out = {}
  for _, e in ipairs(C.l[lkey(pattern)] or {}) do
    if Ph.fits_pattern(e.text, pattern) then out[#out + 1] = e end
  end
  return rank_sort(out)
end

-- word by word, from every word the game has shown (facts.lua's words table): for each word of the puzzle the words
-- that fit it (the same letters; the same length and the letters shown), most frequent first, then the phrases they
-- make, the likeliest first
-- A one-letter word hidden ("- pir-te", "- me-sure of rice": live, 16 of 52 answers began "a ...") is "a" or "i": the
-- words table keeps words of two letters or more, so such a phrase had no fit at all and nothing was shown.
Ph.ONE = { { word = "a", n = 100000 }, { word = "i", n = 1000 } }
function Ph.word_options(kind, w, limit, shown)
  local q = EK.db.q
  local Dict = EK.dictionary
  if kind == "scramble" then
    local sig = q(EK.facts.sig(U.lower(w)))
    local sql = "SELECT word, n, 0 AS size FROM words WHERE sig = " .. sig
    local dsql = Dict and Dict.select("sig = " .. sig)
    if dsql then sql = "SELECT word, max(n) AS n, min(size) AS size FROM (" .. sql .. " UNION ALL " .. dsql .. ") GROUP BY word" end
    return EK.db.query(sql .. " ORDER BY n DESC, size ASC LIMIT " .. limit) or {}
  end
  if not w:find("%-") then return { { word = U.lower(w), n = 1 } } end
  shown = shown or {}
  if w == "-" then
    local out = {}
    for _, o in ipairs(Ph.ONE) do if not shown[o.word] then out[#out + 1] = o end end
    return out
  end
  local lw = U.lower(w)
  local pat = lw:gsub("%-", "_")
  local out = {}
  local sql = "SELECT word, n, 0 AS size FROM words WHERE length(word) = " .. #w .. " AND word LIKE " .. q(pat)
  local dsql = Dict and Dict.select("len = " .. #w .. " AND word LIKE " .. q(pat))
  if dsql then sql = "SELECT word, max(n) AS n, min(size) AS size FROM (" .. sql .. " UNION ALL " .. dsql .. ") GROUP BY word" end
  for _, r in ipairs(EK.db.query(sql .. " ORDER BY n DESC, size ASC LIMIT " .. (limit * 10)) or {}) do
    local ok = true
    local word = tostring(r.word)
    for i = 1, #lw do
      if lw:sub(i, i) == "-" then
        local ch = word:sub(i, i)
        if not ch:match("%a") or shown[ch] then ok = false; break end
      end
    end
    if ok then out[#out + 1] = r; if #out >= limit then break end end
  end
  return out
end

function Ph.solve_words(kind, puzzle, max)
  local beam = { { text = {}, score = 0 } }
  for _, w in ipairs(words_of(puzzle)) do
    local opts = Ph.word_options(kind, w, 6, kind == "guess" and Ph.shown_letters(puzzle) or nil)
    if #opts == 0 then return {} end
    local nxt = {}
    for _, b in ipairs(beam) do
      for _, o in ipairs(opts) do
        local t = {}
        for i, x in ipairs(b.text) do t[i] = x end
        t[#t + 1] = o.word
        nxt[#nxt + 1] = { text = t, score = b.score + math.log((tonumber(o.n) or 1) + 1) }
      end
    end
    table.sort(nxt, function(a, b) return a.score > b.score end)
    beam = {}
    for i = 1, math.min(#nxt, 12) do beam[i] = nxt[i] end
  end
  local out = {}
  for i = 1, math.min(#beam, max or 5) do out[i] = { text = table.concat(beam[i].text, " "), src = "words" } end
  return out
end

-- ------------------------------------------------------------------ Erion's commands

function Ph.command(kind)
  local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("phrase_cmd:" .. kind))
  return r and r.v or Ph.KNOWN[kind]
end

-- 'help <topic>': its "Syntax:" line, the words before the first <...> (or [...]) are the command
function Ph.learn(kind, force)
  if (not force and Ph.command(kind)) or (Ph.learning and now() - Ph.learning.ts < 15) then return end
  if now() - ((Ph.asked or {})[kind] or 0) < 1800 then return end
  Ph.asked = Ph.asked or {}
  Ph.asked[kind] = now()
  Ph.learning = { kind = kind, ts = now(), force = force }
  local cmd = "help " .. Ph.TOPIC[kind]
  if EK.assist and EK.assist.allow then EK.assist.allow(cmd, 5) end
  azmud.send(cmd)
end

function Ph.on_syntax(rest)
  local L = Ph.learning
  if not L or now() - L.ts > 6 then return end
  local form = U.trim(rest)
  local cmd = U.trim((form:match("^([^<%[]-)%s*[<%[]") or ""))
  if cmd == "" then return end
  Ph.learning = nil
  EK.db.upsert("meta", { k = "phrase_cmd:" .. L.kind, v = cmd }, { "k" }, "v = excluded.v")
  EK.db.upsert("meta", { k = "phrase_syntax:" .. L.kind, v = form }, { "k" }, "v = excluded.v")
  EK.events.record("phrase_cmd", L.kind, form)
  EK.echo(string.format("%s: the answer goes as '%s <answer>' (help %s: %s)", L.kind, cmd, Ph.TOPIC[L.kind], form), "cyan")
  -- the other game's command next
  local other = L.kind == "guess" and "scramble" or "guess"
  if L.force and other ~= L.kind and not L.chain then azmud.after(1.5, function() Ph.learn(other, true); if Ph.learning then Ph.learning.chain = true end end) end
  if Ph.cur and Ph.cur.kind == L.kind then Ph.show() end
end

-- ------------------------------------------------------------------ the games

local function link(text, cmd, style)
  local ok = pcall(function()
    if not (rawget(_G, "echoLink") and rawget(_G, "fg")) then error("no links") end
    echo("\n")
    fg("green")
    -- a command of the kit's own (mgo, buffup, ek ...) goes through Mudlet's aliases; a game command straight to Erion
    local w = cmd:match("^(%S+)")
    local how = (EK.alias_names and EK.alias_names[w]) and "expandAlias" or "send"
    echoLink("[EK]   " .. text, how .. "(" .. string.format("%q", cmd) .. ")", "click to send: " .. cmd, true)
    resetFormat()
    echo("\n")
  end)
  if not ok then EK.echo("  " .. text, style or "green") end
end

Ph.link = function(text, cmd) return link(text, cmd) end

function Ph.show(quiet_none)
  local c = Ph.cur
  if not c or not on("phrases.help") then return end
  local fits = c.kind == "guess" and Ph.solve_guess(c.puzzle) or Ph.solve_scramble(c.puzzle)
  -- not a name the kit has: word by word (the word game's answers were names 19% of the time, live ..19)
  local max0 = tonumber(EK.settings.get("phrases.max")) or 5
  if #fits < max0 and EK.facts and EK.facts.sig then
    local seen = {}
    for _, e in ipairs(fits) do seen[norm(e.text)] = true end
    local ok, more = pcall(Ph.solve_words, c.kind, c.puzzle, max0)
    for _, e in ipairs(ok and more or {}) do
      if not seen[norm(e.text)] and (c.kind ~= "guess" or Ph.fits_pattern(e.text, c.puzzle)) then fits[#fits + 1] = e end
    end
  end
  c.fits = fits
  local cmd = Ph.command(c.kind)
  if #fits == 0 then
    if not quiet_none then
      EK.echo(string.format("%s '%s': nothing the kit knows fits (%d names searched).", c.kind, c.puzzle, Ph.corpus().n), "dim_grey")
    end
    return
  end
  local max = tonumber(EK.settings.get("phrases.max")) or 5
  EK.echo(string.format("%s '%s': %d fit%s%s%s", c.kind, c.puzzle, #fits, #fits == 1 and "" or "s",
    #fits > max and string.format(" (the first %d)", max) or "",
    cmd and " - copy a line or click it:" or (" - the answer command is being read from 'help " .. Ph.TOPIC[c.kind] .. "'")), "bold green")
  for i, e in ipairs(fits) do
    if i > max then break end
    local text = cmd and (cmd .. " " .. e.text) or e.text
    if cmd then link(text .. string.format("   (%s)", e.src), cmd .. " " .. e.text) else EK.echo("  " .. text .. "   (" .. e.src .. ")", "green") end
  end
  if c.kind == "scramble" then
    EK.echo("  a wrong unscramble locks you out for a minute - the first line is the best bet ('checkphrase' shows the puzzle).", "dim_grey")
  end
  if c.id then
    local list = {}
    for i, e in ipairs(fits) do if i <= max then list[#list + 1] = e.text end end
    EK.db.exec("UPDATE phrase_games SET fits = " .. EK.db.q(table.concat(list, " | ")) .. " WHERE gid = " .. EK.db.q(c.id))
  end
end

function Ph.start(kind)
  Ph.cur = { kind = kind, ts = now(), puzzle = nil }
  Ph.expect = { kind = kind, ts = now() }
  if not Ph.command(kind) then Ph.learn(kind) end
end

function Ph.set_puzzle(kind, puzzle)
  puzzle = U.trim(puzzle or "")
  if puzzle == "" then return end
  local c = Ph.cur
  if not c or c.kind ~= kind then c = { kind = kind, ts = now() }; Ph.cur = c end
  local first = c.puzzle == nil
  c.puzzle = puzzle
  if first or not c.id then
    c.id = string.format("%s:%.3f", kind, c.ts)
    EK.db.insert("phrase_games", { gid = c.id, kind = kind, started = c.ts, puzzle = puzzle })
  else
    EK.db.exec("UPDATE phrase_games SET puzzle = " .. EK.db.q(puzzle) .. " WHERE gid = " .. EK.db.q(c.id))
  end
  Ph.show(not first)
end

-- "The phrase is: ..." / "The scrambled phrase is: ..." (the line after the start)
function Ph.on_puzzle_line(kind, puzzle)
  local e = Ph.expect
  if kind == "guess" and not (e and e.kind == "guess" and now() - e.ts < 10) then
    -- a "The phrase is:" without a start seen (a reload): take it if no other game is on
    if Ph.cur and Ph.cur.kind ~= "guess" then return end
  end
  Ph.expect = nil
  Ph.set_puzzle(kind, puzzle)
end

function Ph.on_answer(kind, answer)
  answer = U.trim(answer or "")
  local c = Ph.cur
  local fits = c and c.kind == kind and c.fits or {}
  local first = fits[1] and norm(fits[1].text) == norm(answer)
  local among = false
  for _, e in ipairs(fits) do if norm(e.text) == norm(answer) then among = true end end
  if c and c.kind == kind and c.id then
    EK.db.exec(string.format("UPDATE phrase_games SET answer = %s, ended = %.3f, hit = %d, among = %d WHERE gid = %s",
      EK.db.q(answer), now(), first and 1 or 0, among and 1 or 0, EK.db.q(c.id)))
  else
    EK.db.insert("phrase_games", { gid = string.format("%s:%.3f", kind, now()), kind = kind, ended = now(), answer = answer, hit = 0, among = 0 })
  end
  -- the corpus learns the answer
  if Ph.cache and not Ph.cache.seen[norm(answer)] then Ph.cache.ts = 0 end
  if c and c.kind == kind then Ph.cur = nil end
end

function Ph.stats()
  local lines = { "word games (Guess the Phrase, Scramble):" }
  for _, k in ipairs({ "guess", "scramble" }) do
    local r = EK.db.one("SELECT count(*) AS n, sum(CASE WHEN answer IS NOT NULL THEN 1 ELSE 0 END) AS done, " ..
      "sum(hit) AS hit, sum(among) AS among FROM phrase_games WHERE kind = " .. EK.db.q(k))
    lines[#lines + 1] = string.format("  %-9s %s games, %s answered; the kit's first fit right %s, among its fits %s; command: %s", k,
      tostring(r and r.n or 0), tostring(r and r.done or 0), tostring(r and r.hit or 0), tostring(r and r.among or 0),
      tostring(Ph.command(k) or "not read yet"))
  end
  lines[#lines + 1] = string.format("  names the kit searches: %d", Ph.corpus().n)
  U.show(lines, "cyan")
end

function Ph.cmd(arg)
  arg = U.trim(arg or "")
  local low = U.lower(arg)
  if low == "stats" then return Ph.stats() end
  if low == "learn" then
    Ph.asked = {}
    EK.db.exec("DELETE FROM meta WHERE k LIKE 'phrase_cmd:%'")
    return Ph.learn("guess", true)
  end
  if arg ~= "" then
    local kind = arg:find("%-") and "guess" or "scramble"
    Ph.cur = { kind = kind, ts = now(), puzzle = arg }
    Ph.show()
    Ph.cur = nil
    return
  end
  if not Ph.cur or not Ph.cur.puzzle then return EK.echo("no word game going ('ek phrase stats'; 'ek phrase <puzzle>' to work one out).", "cyan") end
  Ph.show()
end

function Ph.init()
  Ph.cache = nil
  EK.trigger("ph_guess_start", [[^\[GUESS\] Guess the Phrase has started!]], function() Ph.start("guess") end)
  EK.trigger("ph_guess_is", [[^The phrase is: (.+)$]], function(p) Ph.on_puzzle_line("guess", p) end)
  EK.trigger("ph_guess_letter", [[^\[GUESS\] A letter has been revealed: (.+)$]], function(p) Ph.set_puzzle("guess", p) end)
  EK.trigger("ph_guess_was", [[^\[GUESS\] The phrase was: (.+)$]], function(a) Ph.on_answer("guess", a) end)
  EK.trigger("ph_scr_start", [[^\[SCRAMBLE\] Can you unscramble the phrase\?]], function() Ph.start("scramble") end)
  EK.trigger("ph_scr_is", [[^The scrambled phrase is: (.+)$]], function(p) Ph.on_puzzle_line("scramble", p) end)
  EK.trigger("ph_scr_was", [[^\[SCRAMBLE\] The scrambled phrase was: (.+)$]], function(a) Ph.on_answer("scramble", a) end)
  EK.trigger("ph_syntax", [[^\s*Syntax:\s*(.+)$]], function(rest) Ph.on_syntax(rest) end)
end

return Ph
