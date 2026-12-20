-- A British word list for the word games.
--
-- words_gb.tsv: every lower-case word of British spelling (-ise and -ize) in the English Speller Database (ESDB, the
-- new SCOWL, github.com/en-wl/wordlist, commit 92f7c7b of 2026-12-03), inflections included, with the smallest ESDB
-- size it is in (35 common .. 70 large); 128,139 words. Built from data/scowl-pre.txt by the kit's own reader (no
-- code of the download was run): American-only spellings, uncommon/archaic/infrequent forms, abbreviations, proper
-- nouns and words with a space, hyphen or apostrophe are left out. Licence: words_gb.COPYRIGHT.txt.
--
-- Hangman picks from "over 55000 words" of "a british dictionary" (help 1086); the kit had only the words the game
-- had shown it (17,666, 1,529 of four letters). The list goes into dict_words once (in steps, a few seconds), and the
-- word games look there as well as in the words they have seen: hangman, Guess the Phrase and Scrambled.
-- words.dict_size (60: 79,315 words) is the largest size they use.
local EK = EK
local U = EK.util
local D = EK.keep("dictionary")

D.FILE = "erionkit/words_gb.tsv"
D.VERSION = "esdb-92f7c7b-gb70"
D.STEP_ROWS = 4000            -- rows a step
D.ROWS_PER_SQL = 400          -- rows an INSERT

local function home() return (getMudletHomeDir():gsub("\\", "/")) end
function D.path() return home() .. "/" .. D.FILE end

local function meta(k)
  local r = EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q(k))
  return r and r.v or nil
end
local function meta_set(k, v) EK.db.upsert("meta", { k = k, v = tostring(v) }, { "k" }, "v = excluded.v") end

function D.size() return tonumber(EK.settings.get("words.dict_size")) or 60 end
function D.ready() return D.loading == nil and meta("dict:version") == D.VERSION end

-- the SQL for words of the list a game may use: (word, n = 0) rows, 'where' over dict_words columns
function D.select(where)
  if not D.ready() then return nil end
  return string.format("SELECT word, 0 AS n, size FROM dict_words WHERE size <= %d AND %s", D.size(), where)
end

function D.load()
  if D.loading then return false, "already reading" end
  local f = io.open(D.path(), "r")
  if not f then
    EK.events.record("dict_missing", D.path())
    return false, "no word list at " .. D.path()
  end
  local rows = {}
  for line in f:lines() do
    local w, s = line:match("^(%l+)\t(%d+)")
    if w then rows[#rows + 1] = { w, tonumber(s) } end
  end
  f:close()
  if #rows == 0 then return false, "the word list is empty" end
  D.loading = { rows = rows, i = 1, t0 = U.now() }
  EK.db.exec("DELETE FROM dict_words")
  EK.db.flush()
  EK.every("dict_load", 0.5, function()
    local ok, done = pcall(D.step)
    if not ok or done then
      if EK.timers and EK.timers.dict_load then pcall(function() EK.timers.dict_load:cancel() end); EK.timers.dict_load = nil end
      if not ok then D.loading = nil; EK.events.record("dict_error", tostring(done)) end
    end
  end)
  return true, #rows
end

function D.step()
  local L = D.loading
  if not L then return true end
  local sig = EK.facts and EK.facts.sig or function(w) return w end
  local last = math.min(#L.rows, L.i + D.STEP_ROWS - 1)
  local vals = {}
  for i = L.i, last do
    local w, s = L.rows[i][1], L.rows[i][2]
    vals[#vals + 1] = string.format("(%s,%d,%s,%d)", EK.db.q(w), #w, EK.db.q(sig(w)), s)
    if #vals >= D.ROWS_PER_SQL or i == last then
      EK.db.exec("INSERT OR REPLACE INTO dict_words (word, len, sig, size) VALUES " .. table.concat(vals, ","))
      vals = {}
    end
  end
  EK.db.flush()
  L.i = last + 1
  if L.i <= #L.rows then return false end
  local n = #L.rows
  D.loading = nil
  meta_set("dict:version", D.VERSION)
  meta_set("dict:loaded", string.format("%.0f", U.now()))
  EK.db.flush()
  EK.events.record("dict_loaded", tostring(n), string.format("%s in %.0f s", D.VERSION, U.now() - L.t0))
  return true
end

function D.status()
  local out = {}
  local n = EK.db.scalar("SELECT count(*) FROM dict_words") or 0
  local used = EK.db.scalar(string.format("SELECT count(*) FROM dict_words WHERE size <= %d", D.size())) or 0
  if D.loading then
    out[#out + 1] = string.format("British word list: reading, %d of %d words in.", D.loading.i - 1, #D.loading.rows)
  elseif D.ready() then
    out[#out + 1] = string.format("British word list (ESDB/SCOWL, en-wl/wordlist 2026-12-03): %s words, sizes 35-70.",
      U.commas and U.commas(n) or tostring(n))
    out[#out + 1] = string.format("The word games use size %d and under: %s words (words.dict_size; 35 common .. 70 large).",
      D.size(), U.commas and U.commas(used) or tostring(used))
  else
    out[#out + 1] = "British word list: not read yet ('ek dict reload')."
  end
  local seen = EK.db.scalar("SELECT count(*) FROM words") or 0
  out[#out + 1] = string.format("Words the game has shown: %s.", U.commas and U.commas(seen) or tostring(seen))
  return out
end

function D.command(args)
  local a = U.lower(U.trim(args or ""))
  if a == "reload" or a == "load" then
    local ok, why = D.load()
    EK.echo(ok and string.format("dict: reading %d words.", why) or ("dict: " .. tostring(why)), ok and "green" or "yellow")
    return
  end
  for _, l in ipairs(D.status()) do EK.echo(l) end
end

function D.init()
  D.loading = nil
  -- read once, a little after the kit loads (not while it is starting), and again for a new list
  azmud.after(20, function()
    if EK.settings.on("words.dict") and meta("dict:version") ~= D.VERSION and not D.loading then pcall(D.load) end
  end)
end

return D
