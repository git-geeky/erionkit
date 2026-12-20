-- hangman: Erion's hangman (help 1086) - 'hangman play' against the computer pays 5 questpoints a letter of the word,
-- and 50 more with no wrong guess; 7 wrong guesses lose. The kit suggests the next letter: the words it knows (the
-- words table, every word the game has shown: about 18,000) that fit the pattern and the misses, and the letter most
-- of them have; with none, English letter frequency. Each suggestion is a link ('hangman guess <letter>'); nothing is
-- guessed for you.
--   ek hangman                 the game in hand (or a 'hangman play' link)
--   ek hangman <pattern> [misses]   works one out by hand: ek hangman -a--e st
-- The game's own wording was not seen before (never played in the log): its answers are read loosely - a line of
-- letters and blanks ("_ a _ _ e", "-a--e", "Word: _a__e") is the pattern - and kept raw (captures, kind hangman).
-- Your own guesses are counted from what you send, so the misses are known whatever the wording. Live: the board is "
-- ----" under an ascii gallows whose top " _______" read as a 7-letter word, so the won game was kept as '-------',
-- not 'dusk'; "Pool: a b c ..." lists the letters not yet guessed; a win: "Congrats! You win 20 questpoints!" with
-- the whole word on the board. Now: the gallows top is no word, the pool gives the guessed letters, and the word of a
-- finished game goes into the words table. The candidates are the words seen and the British word list
-- (dictionary.lua, 0.9.206: the game's list is 55,000 words, the kit had seen 17,666).
-- With few words left (hangman.plan_max, 200) every guess is played out over the words that fit, each as likely (the
-- game picks at random): the letter with the most questpoints to expect (5 a letter on a win, +50 with no miss) comes
-- first.
local Hm = EK.keep("hangman")
local U = EK.util

local function now() return U.now() end

Hm.game = Hm.game or nil      -- { pattern = "-a--e", guessed = { a = true }, ts }
Hm.FREQ = "esiarntolcdupmghbyfvkwzxqj"   -- dictionary words, most common letter first

-- a line that is the word: letters and blanks only (after an optional "Word:"-like label), 2..30 of them
function Hm.read_pattern(line)
  local t = U.trim(tostring(line or ""))
  local rest = U.trim(t:match("^[%a%s']+:%s*(.+)$") or t)
  if rest == "" then return nil end
  local p
  local toks = {}
  for tok in rest:gmatch("%S+") do toks[#toks + 1] = tok end
  if #toks >= 2 then
    -- "_ a _ _ e": every token one letter or blank
    for _, tok in ipairs(toks) do if not tok:find("^[%a_%-%*]$") then return nil end end
    p = table.concat(toks)
  elseif rest:find("^[%a_%-%*]+$") then
    p = rest                                   -- "-a--e" / "_a__e"
  else
    return nil
  end
  if #toks < 2 and rest:find("^_+$") then return nil end      -- the top of the gallows ("  _______")
  p = p:gsub("[_%*]", "-")
  if #p < 2 or #p > 30 or not p:find("%-") then return nil end
  if not p:find("%a") and #toks < 2 and #p > 20 then return nil end    -- a ruler line of dashes
  return U.lower(p)
end

-- the known words that fit: right length, shown letters in place (and nowhere else), no missed letter
function Hm.candidates(pattern, misses)
  local n = #pattern
  local glob = pattern:gsub("%-", "?")
  local shown, miss = {}, {}
  for ch in pattern:gmatch("%a") do shown[ch] = true end
  for ch in (misses or ""):gmatch("%a") do miss[U.lower(ch)] = true end
  local out = {}
  local sql = string.format("SELECT word, n FROM words WHERE length(word) = %d AND word GLOB %s", n, EK.db.q(glob))
  local dsql = EK.dictionary and EK.dictionary.select(string.format("len = %d AND word GLOB %s", n, EK.db.q(glob)))
  if dsql then
    sql = "SELECT word, max(n) AS n FROM (" .. sql .. " UNION ALL SELECT word, n FROM (" .. dsql .. ")) GROUP BY word"
  end
  for _, r in ipairs(EK.db.query(sql .. " LIMIT 40000") or {}) do
    local w = tostring(r.word)
    local ok = w:find("^%a+$") ~= nil
    if ok then
      for i = 1, n do
        local pc, wc = pattern:sub(i, i), w:sub(i, i)
        if pc == "-" and (shown[wc] or miss[wc]) then ok = false; break end
      end
    end
    if ok then out[#out + 1] = { word = w, n = tonumber(r.n) or 1 } end
  end
  table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.word < b.word end)
  return out
end

-- Erion's answer split by where each letter of 'ch' stands ("" for none)
local function split(set, ch, L)
  local groups, order = {}, {}
  for _, w in ipairs(set) do
    local key = ""
    for i = 1, L do if w:sub(i, i) == ch then key = key .. string.char(64 + i) end end
    local g = groups[key]
    if not g then g = {}; groups[key] = g; order[#order + 1] = key end
    g[#g + 1] = w
  end
  return groups, order
end

-- The letter with the most questpoints to expect over 'set' (words, each as likely), 'left' misses to the loss (the
-- 7th loses), 'clean' with no miss yet: every guess played out (the 8 letters most words have at each turn), the same
-- words after different guesses looked up once. Returns letter, qp, chance to win; nil and a reason past 'budget' s.
function Hm.plan(set, left, clean, budget, K)
  if #set < 2 then return nil, "one word" end
  local L = #set[1]
  K = K or 8
  local memo = {}
  local nodes = 0
  local deadline = os.clock() + (budget or 0.25)
  local function V(s, lv, cl)
    if #s == 1 then return 5 * L + (cl and 50 or 0), 1 end
    local key = table.concat(s, ",") .. "|" .. lv .. (cl and "c" or "")
    local m = memo[key]
    if m then return m[1], m[2], m[3] end
    nodes = nodes + 1
    if nodes % 32 == 0 and os.clock() > deadline then error("out of time", 0) end
    local cnt = {}
    for _, w in ipairs(s) do
      local seen = {}
      for i = 1, L do local ch = w:sub(i, i); if not seen[ch] then seen[ch] = true; cnt[ch] = (cnt[ch] or 0) + 1 end end
    end
    local letters = {}
    for ch, k in pairs(cnt) do letters[#letters + 1] = { ch, k } end
    table.sort(letters, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
    local bq, bw, bl = -1, 0, nil
    local tried = 0
    for _, lk in ipairs(letters) do
      if tried >= K then break end
      local groups, order = split(s, lk[1], L)
      if #order > 1 then
        tried = tried + 1
        local q, pw = 0, 0
        for _, gk in ipairs(order) do
          local g = groups[gk]
          local p = #g / #s
          if gk == "" then
            if lv > 1 then local a, b = V(g, lv - 1, false); q = q + p * a; pw = pw + p * b end
          else
            local a, b = V(g, lv, cl); q = q + p * a; pw = pw + p * b
          end
        end
        if q > bq + 1e-9 then bq, bw, bl = q, pw, lk[1] end
      end
    end
    if not bl then bq, bw = 5 * L + (cl and 50 or 0), 1 end      -- nothing tells them apart: one spelling
    memo[key] = { bq, bw, bl }
    return bq, bw, bl
  end
  local ok, q, pw, l = pcall(V, set, left, clean)
  if not ok then return nil, tostring(q) end
  return l, q, pw
end

-- the letters to guess, best first: { letter, share of the candidates that have it }
function Hm.best(pattern, misses, max)
  local cands = Hm.candidates(pattern, misses)
  local used = {}
  for ch in pattern:gmatch("%a") do used[ch] = true end
  for ch in (misses or ""):gmatch("%a") do used[U.lower(ch)] = true end
  local out = {}
  if #cands > 0 then
    local has = {}
    for _, c in ipairs(cands) do
      local seen = {}
      for ch in c.word:gmatch("%a") do
        if not used[ch] and not seen[ch] then seen[ch] = true; has[ch] = (has[ch] or 0) + 1 end
      end
    end
    for ch, k in pairs(has) do out[#out + 1] = { letter = ch, share = k / #cands } end
    table.sort(out, function(a, b)
      if a.share ~= b.share then return a.share > b.share end
      return Hm.FREQ:find(a.letter, 1, true) < Hm.FREQ:find(b.letter, 1, true)
    end)
  end
  -- the rest by English frequency (the game's list has 55,000 British words; the kit knows a third of that at best)
  for ch in Hm.FREQ:gmatch(".") do
    if not used[ch] then
      local dup = false
      for _, o in ipairs(out) do if o.letter == ch then dup = true end end
      if not dup then out[#out + 1] = { letter = ch } end
    end
  end
  -- few words left: the letter that plays out best goes first
  local pmax = tonumber(EK.settings.get("hangman.plan_max")) or 200
  local miss_n = #((misses or ""):gsub("[^%a]", ""))
  if #cands >= 2 and #cands <= pmax then
    local set = {}
    for i, c in ipairs(cands) do set[i] = c.word end
    local l, q, pw = Hm.plan(set, 7 - miss_n, miss_n == 0, (tonumber(EK.settings.get("hangman.plan_ms")) or 250) / 1000)
    if l then
      for i, o in ipairs(out) do
        if o.letter == l then
          table.remove(out, i)
          o.plan = { qp = q, win = pw }
          table.insert(out, 1, o)
          break
        end
      end
    end
  end
  local r = {}
  for i = 1, math.min(max or 3, #out) do r[i] = out[i] end
  return r, cands
end

local function misses_of(g)
  local m = {}
  local guessed = g.guessed or {}
  -- "Pool: a b c d  f g ...": what is not in the pool was guessed (whoever typed it)
  if g.pool then
    guessed = {}
    for ch in ("abcdefghijklmnopqrstuvwxyz"):gmatch(".") do if not g.pool[ch] then guessed[ch] = true end end
  end
  for ch in pairs(guessed) do if not g.pattern:find(ch, 1, true) then m[#m + 1] = ch end end
  table.sort(m)
  return table.concat(m)
end

function Hm.show(pattern, misses, label)
  local best, cands = Hm.best(pattern, misses, 3)
  EK.echo(string.format("hangman%s: %s%s - %d known word%s%s", label or "", pattern,
    (misses and misses ~= "") and ("  (misses: " .. misses .. ")") or "", #cands, #cands == 1 and " fits" or "s fit",
    #cands > 0 and #cands <= 6 and (": " .. (function() local w = {} for i, c in ipairs(cands) do w[i] = c.word end return table.concat(w, ", ") end)()) or ""), "bold green")
  for _, b in ipairs(best) do
    local cmd = "hangman guess " .. b.letter
    local why = b.share and string.format("%d%% of the words that fit have it", math.floor(b.share * 100 + 0.5)) or "English letter frequency"
    if b.plan then
      why = string.format("plays out best: %d%% to win, %.1f qp to expect; %s", math.floor(b.plan.win * 100 + 0.5), b.plan.qp, why)
    end
    if EK.phrases and EK.phrases.link then EK.phrases.link(string.format("%-18s (%s)", cmd, why), cmd)
    else EK.echo("  " .. cmd .. "   (" .. why .. ")", "green") end
  end
end

-- Erion's answer to a hangman command
function Hm.on_answer(lines, cap)
  local cmd = U.lower(U.trim(cap and cap.command or ""))
  local g = Hm.game
  if cmd:find("^hangman%s+play") or cmd:find("^hangman%s+accept") or not g then
    g = { pattern = nil, guessed = {}, ts = now() }
    Hm.game = g
  end
  local letter = cmd:match("^hangman%s+guess%s+(%a)%s*$")
  if letter then g.guessed[letter] = true end
  local joined = U.lower(table.concat(lines or {}, " "))
  local prev = g.pattern
  local board
  for _, l in ipairs(lines or {}) do
    local pool = l:match("^%s*[Pp]ool:%s*(.-)%s*$")
    if pool then
      g.pool = {}
      for ch in U.lower(pool):gmatch("%a") do g.pool[ch] = true end
    else
      local p = Hm.read_pattern(l)
      if p then g.pattern = p end
      local w = U.trim(l)
      if prev and #w == #prev and w:find("^%a+$") then board = U.lower(w) end
    end
  end
  local word = joined:match("the word was:?%s*'?\"?(%a+)") or joined:match("word was%s+'?\"?(%a+)")
  -- a win shows the whole word on the board ("      dusk")
  if not word and board and (joined:find("you win") or joined:find("congrat")) then
    local fits = true
    for i = 1, #prev do local c = prev:sub(i, i); if c ~= "-" and c ~= board:sub(i, i) then fits = false end end
    if fits then word = board end
  end
  local over = word or joined:find("you win") or joined:find("you won") or joined:find("you lose") or joined:find("you lost")
    or joined:find("congratulations") or joined:find("game over") or joined:find("you have been hanged")
  if over then
    local won = joined:find("you win") or joined:find("you won") or joined:find("congrat")
    local qp = joined:match("you win (%d+) questpoints")
    if word then g.pattern = word end
    local miss = g.pattern and misses_of(g) or ""
    EK.events.record("hangman_end", word or g.pattern or "?", string.format("%s%s, misses: %s; %s", won and "won" or "lost",
      qp and (" " .. qp .. " qp") or "", miss ~= "" and miss or "none", joined:sub(1, 120)))
    -- the game's words are the words to know: each one played goes into the list the next game is solved from
    if word and #word >= 2 then
      EK.db.exec(string.format("INSERT INTO words (word, sig, n) VALUES (%s, %s, 1) ON CONFLICT(word) DO UPDATE SET n = n + 1",
        EK.db.q(word), EK.db.q(EK.facts and EK.facts.sig and EK.facts.sig(word) or word)))
    end
    Hm.game = nil
    return
  end
  if g.pattern then Hm.show(g.pattern, misses_of(g)) end
end

function Hm.cmd(arg)
  arg = U.trim(arg or "")
  if arg == "" then
    local g = Hm.game
    if g and g.pattern then return Hm.show(g.pattern, misses_of(g)) end
    local text = "hangman play   (help 1086: 5 qp a letter, +50 with no miss; the kit suggests each letter)"
    if EK.phrases and EK.phrases.link then return EK.phrases.link(text, "hangman play") end
    return EK.echo(text, "cyan")
  end
  local pat, misses = arg:match("^(%S+)%s*(%a*)$")
  if not pat then return EK.echo("usage: ek hangman [<pattern like -a--e> [<letters missed>]]", "cyan") end
  pat = U.lower(pat):gsub("[_%*%.]", "-")
  pat = tostring(pat)
  Hm.show(pat, U.lower(misses or ""), " (by hand)")
end

function Hm.init()
  EK.capture.register("hangman", function(lines, cap) pcall(Hm.on_answer, lines, cap) end, { "^hangman%s+%a" })
end

return Hm
