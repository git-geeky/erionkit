-- facts: game lines turned into tables for numbers and decisions.
--
-- From every line as it comes, and once from everything already in the 'lines' table (a background pass, a few
-- seconds a minute's worth, so play is not slowed):
--   rewards        "You are rewarded with 22 questpoints." (reindeer), "You receive 10 quest points and 433 gold!",
--                  the questmaster's "As a reward, I am giving you 26621 experience and 631 gold." - source, kind, amount
--   purchases      "You buy a sweet red apple for 10 gold." - item, price, room
--   player_deaths  "[Player Deaths] X (L. 131) has been killed by a reindeer (L. 131)." - who killed players of what level
--   xp_windows     "<<< X has killed the 2000th monster! 2x EXP +30 Minutes! >>>", "For the next 30 minutes,
--                  experience is quadrupled in honor of X." - when experience pays double or four times
--   spell_fails    "You lost your concentration while trying to cast 'sun dome'." (against the casts sent: rates)
--   deaths.xp_lost "You lose -21340 experience points." on the death it follows
--   phrase_games   the answers of the word games ("[GUESS] The phrase was: ...")
--   words          every word of the game's lines, with its letters sorted and how often it came (phrases.lua solves
--                  Guess the Phrase and Scramble word by word with it: 81% of the answers live were no name the kit had)
--   ek data [spells|rewards|buys|xp|players|deaths]   what the numbers say (all of them with nothing after it)
local F = EK.keep("facts")
local U = EK.util

local function now() return U.now() end
local function q(v) return EK.db.q(v) end
local function here() local mp = EK.mapper; return mp and mp.here and mp.here.vnum end
local function area() return EK.state.area and EK.state.area() or nil end

-- the amounts in a reward sentence: "26621 experience and 631 gold", "10 quest points and 433 gold", "1 mudpie"
local UNIT = { experience = "xp", exp = "xp", questpoints = "qp", ["quest points"] = "qp", ["quest point"] = "qp",
               gold = "gold", practices = "practice", practice = "practice", trains = "train", train = "train" }
function F.amounts(text)
  local out = {}
  for n, rest in tostring(text):gmatch("(%d[%d,]*)%s+([%a ]+)") do
    local unit = U.lower(U.trim((rest:gsub("%s+and%s.*$", ""):gsub("%s+and$", ""))))
    local k = UNIT[unit] or UNIT[unit:match("^(%a+ %a+)") or ""] or UNIT[unit:match("^(%a+)") or ""] or unit:match("^(%a+)")
    if k then out[#out + 1] = { kind = k, n = tonumber((n:gsub(",", ""))) } end
  end
  return out
end

-- one line (live, or a stored one: ts, room given); prev: the lines just before it (for a reward's source)
function F.parse(text, ts, room, ar, prev, live)
  if type(text) ~= "string" or text == "" then return nil end
  ts = ts or now()
  local t = text
  -- rewards
  local rk, rn = t:match("^You are rewarded with (%d[%d,]*) (%a+)%.")
  if rk then
    local kind = UNIT[U.lower(rn)] or U.lower(rn)
    local src = "event"
    for _, p in ipairs(prev or {}) do if tostring(p):lower():find("reindeer", 1, true) then src = "reindeer" end end
    EK.db.insert("rewards", { ts = ts, source = src, kind = kind, amount = tonumber((rk:gsub(",", ""))), room = room, area = ar, line = t:sub(1, 200) })
    return "rewards"
  end
  if t:find("^You receive %d") then
    for _, a in ipairs(F.amounts(t)) do
      EK.db.insert("rewards", { ts = ts, source = "item", kind = a.kind, amount = a.n, room = room, area = ar, line = t:sub(1, 200) })
    end
    return "rewards"
  end
  local giving = t:match("As a reward, I am giving you (.+)$")
  if giving then
    local who = t:match("^(.-) says to you") or "questmaster"
    for _, a in ipairs(F.amounts(giving)) do
      EK.db.insert("rewards", { ts = ts, source = "quest", kind = a.kind, amount = a.n, room = room, area = ar, line = t:sub(1, 200),
                                who = who })
    end
    return "rewards"
  end
  -- purchases
  local item, price = t:match("^You buy (.+) for (%d[%d,]*) gold%.")
  if item then
    EK.db.insert("purchases", { ts = ts, item = item, price = tonumber((price:gsub(",", ""))), room = room, area = ar })
    return "purchases"
  end
  -- other players' deaths
  local who, pl, killer, kl = t:match("^%[Player Deaths%] (%S+) %(L%. (%d+)%) has been killed by (.-) %(L%. (%d+)%)")
  if who then
    EK.db.insert("player_deaths", { ts = ts, player = who, plevel = tonumber(pl), killer = killer, klevel = tonumber(kl) })
    return "player_deaths"
  end
  -- experience windows
  local by, mult, mins = t:match("^<<< (.-) has killed the %d+%a* monster! (%d+)x EXP %+(%d+) Minutes! >>>")
  if by then
    EK.db.insert("xp_windows", { ts = ts, who = by, mult = tonumber(mult), minutes = tonumber(mins), line = t:sub(1, 200) })
    return "xp_windows"
  end
  local m2, word, hon = t:match("^For the next (%d+) minutes, experience is (%a+) in honor of (.-)%.")
  if m2 then
    local mm = ({ doubled = 2, tripled = 3, quadrupled = 4 })[U.lower(word)] or 2
    EK.db.insert("xp_windows", { ts = ts, who = hon, mult = mm, minutes = tonumber(m2), line = t:sub(1, 200) })
    return "xp_windows"
  end
  -- spells that failed
  local sp = t:match("^You lost your concentration while trying to cast '(.-)'")
  if sp then
    EK.db.insert("spell_fails", { ts = ts, spell = U.lower(sp), room = room })
    return "spell_fails"
  end
  -- the experience a death cost
  local lost = t:match("^You lose %-?(%d[%d,]*) experience points%.")
  if lost then
    EK.db.exec(string.format("UPDATE deaths SET xp_lost = %d WHERE id = (SELECT id FROM deaths WHERE ts BETWEEN %.3f AND %.3f " ..
      "ORDER BY ts DESC LIMIT 1)", tonumber((lost:gsub(",", ""))), ts - 15, ts + 3))
    return "deaths"
  end
  -- word games (phrases.lua keeps the live ones itself)
  local ga = t:match("^%[GUESS%] The phrase was: (.+)$")
  local sa = t:match("^%[SCRAMBLE%] The scrambled phrase was: (.+)$")
  if (ga or sa) and not live then
    local kind = ga and "guess" or "scramble"
    EK.db.insert("phrase_games", { gid = string.format("%s:%.3f", kind, ts), kind = kind, ended = ts, answer = U.trim(ga or sa) })
    return "phrase_games"
  end
  return nil
end

-- ------------------------------------------------------------------ words

local function sig(w)
  local t = {}
  for ch in w:gsub("[^%a]", ""):gmatch(".") do t[#t + 1] = ch end
  table.sort(t)
  return table.concat(t)
end
F.sig = sig

-- the words of a line into a count table
function F.count_words(text, into)
  for w in U.lower(text):gmatch("[%a][%a']*[%a]") do
    if #w <= 24 then into[w] = (into[w] or 0) + 1 end
  end
end

function F.flush_words(counts)
  for w, n in pairs(counts) do
    EK.db.exec(string.format("INSERT INTO words (word, sig, n) VALUES (%s, %s, %d) ON CONFLICT(word) DO UPDATE SET n = n + excluded.n",
      q(w), q(sig(w)), n))
  end
end

F.wordbuf = F.wordbuf or {}

-- ------------------------------------------------------------------ live

F.recent = F.recent or {}
function F.on_line(text)
  if type(text) ~= "string" or text == "" or text:find("^<EK2") then return end
  F.count_words(text, F.wordbuf)
  local prev = F.recent
  pcall(F.parse, text, now(), here(), area(), prev, true)
  prev[#prev + 1] = text
  if #prev > 3 then table.remove(prev, 1) end
end

-- ------------------------------------------------------------------ the pass over what is stored

F.LIKE = { "You are rewarded with %", "You receive %", "%As a reward, I am giving you%", "You buy % for %",
           "[Player Deaths]%", "<<< %EXP%", "For the next % minutes, experience is%", "You lost your concentration while trying to cast%",
           "You lose % experience points.%", "[GUESS] The phrase was:%", "[SCRAMBLE] The scrambled phrase was:%" }

local function meta_get(k) local r = EK.db.one("SELECT v FROM meta WHERE k = " .. q(k)) return r and r.v or nil end
local function meta_set(k, v) EK.db.upsert("meta", { k = k, v = tostring(v) }, { "k" }, "v = excluded.v") end

-- the words of every stored line, once (after the tables' pass)
function F.words_step()
  local stop = tonumber(meta_get("words:until"))
  local at = tonumber(meta_get("words:at"))
  if not stop or not at or at >= stop then return false end
  local to = math.min(stop, at + (tonumber(EK.settings.get("facts.chunk")) or 20000))
  local counts = {}
  for _, r in ipairs(EK.db.query(string.format("SELECT text FROM lines WHERE id > %d AND id <= %d", at, to)) or {}) do
    local t = r.text
    if type(t) == "string" and not t:find("^<EK2") then F.count_words(t, counts) end
  end
  F.flush_words(counts)
  meta_set("words:at", to)
  EK.db.flush()
  if to >= stop then EK.events.record("words_backfill", "done", tostring(stop)) end
  return true
end

function F.backfill_step()
  local stop = tonumber(meta_get("facts:until"))
  local at = tonumber(meta_get("facts:at"))
  if not stop or not at or at >= stop then return F.words_step() end
  local to = math.min(stop, at + (tonumber(EK.settings.get("facts.chunk")) or 20000))
  local likes = {}
  for _, p in ipairs(F.LIKE) do likes[#likes + 1] = "text LIKE " .. q(p) end
  local rows = EK.db.query(string.format("SELECT id, ts, room, text FROM lines WHERE id > %d AND id <= %d AND (%s) ORDER BY id",
    at, to, table.concat(likes, " OR "))) or {}
  for _, r in ipairs(rows) do
    local prev = nil
    if tostring(r.text):find("^You are rewarded") then
      prev = {}
      for _, p in ipairs(EK.db.query(string.format("SELECT text FROM lines WHERE id BETWEEN %d AND %d", r.id - 4, r.id - 1)) or {}) do
        prev[#prev + 1] = p.text
      end
    end
    pcall(F.parse, r.text, tonumber(r.ts), tonumber(r.room), nil, prev)
  end
  meta_set("facts:at", to)
  EK.db.flush()
  if to >= stop then
    EK.events.record("facts_backfill", "done", tostring(stop))
    EK.echo("data: the stored game lines are read into the metric tables (ek data).", "dim_grey")
    return false
  end
  return true
end

-- ------------------------------------------------------------------ ek data

local function days(n) return now() - n * 86400 end

local function spell_of(cmd)
  local s = cmd:match("^cast%s+'([^']+)'") or cmd:match("^cast%s+(%S+)") or cmd:match("^c%s+'([^']+)'") or cmd:match("^c%s+(%S+)")
  return s and U.lower(s) or nil
end

function F.spells(lines)
  local tries = {}
  for _, r in ipairs(EK.db.query("SELECT cmd FROM commands WHERE ts > " .. string.format("%.0f", days(7)) .. " AND (cmd LIKE 'cast %' OR cmd LIKE 'c %')") or {}) do
    local s = spell_of(r.cmd)
    if s then
      -- "invis" is invisibility, "decay" decay ...: a short name counts for the spell it starts
      for name in pairs((EK.necro and EK.necro.SPELLS) or {}) do if name:sub(1, #s) == s then s = name; break end end
      tries[s] = (tries[s] or 0) + 1
    end
  end
  local fails = {}
  for _, r in ipairs(EK.db.query("SELECT spell, count(*) AS n FROM spell_fails WHERE ts > " .. string.format("%.0f", days(7)) .. " GROUP BY spell") or {}) do
    fails[r.spell] = tonumber(r.n)
  end
  local list = {}
  for s, n in pairs(fails) do list[#list + 1] = { s = s, f = n, t = math.max(tries[s] or 0, n) } end
  table.sort(list, function(a, b) return a.f > b.f end)
  lines[#lines + 1] = "spells that failed (lost concentration), last 7 days - practise these first:"
  for i, x in ipairs(list) do
    if i > 10 then break end
    local pct = EK.necro and EK.necro.pct and EK.necro.pct[x.s]
    lines[#lines + 1] = string.format("  %-20s %3d of %4d casts failed (%2.0f%%)%s", x.s, x.f, x.t, 100 * x.f / math.max(1, x.t),
      pct and string.format(", known at %d%%", pct) or "")
  end
  if #list == 0 then lines[#lines + 1] = "  none recorded" end
end

function F.rewards(lines)
  lines[#lines + 1] = "rewards, last 7 days (by source):"
  for _, r in ipairs(EK.db.query("SELECT source, kind, sum(amount) AS n, count(*) AS c FROM rewards WHERE ts > " ..
      string.format("%.0f", days(7)) .. " GROUP BY source, kind ORDER BY source, n DESC") or {}) do
    lines[#lines + 1] = string.format("  %-10s %-9s %10s in %d", r.source, r.kind, U.commas(tonumber(r.n) or 0), tonumber(r.c) or 0)
  end
  local per = EK.db.one("SELECT count(*) AS n, sum(amount) AS qp FROM rewards WHERE kind = 'qp' AND source = 'quest' AND ts > " .. string.format("%.0f", days(1)))
  if per and tonumber(per.n) and tonumber(per.n) > 0 then
    lines[#lines + 1] = string.format("  quests, last 24 h: %d paid qp, %s qp", per.n, tostring(per.qp))
  end
end

function F.buys(lines)
  lines[#lines + 1] = "gold spent in shops, last 7 days:"
  for _, r in ipairs(EK.db.query("SELECT item, count(*) AS n, sum(price) AS g FROM purchases WHERE ts > " .. string.format("%.0f", days(7)) ..
      " GROUP BY item ORDER BY g DESC LIMIT 10") or {}) do
    lines[#lines + 1] = string.format("  %-34s x%-4d %10s gold", r.item, tonumber(r.n), U.commas(tonumber(r.g) or 0))
  end
end

function F.xp(lines)
  local rows = EK.db.query("SELECT ts, mult, minutes, who FROM xp_windows WHERE ts > " .. string.format("%.0f", days(7)) .. " ORDER BY ts") or {}
  local mins, used, kills = 0, 0, 0
  for _, r in ipairs(rows) do
    local a, b = tonumber(r.ts), tonumber(r.ts) + 60 * (tonumber(r.minutes) or 30)
    mins = mins + (tonumber(r.minutes) or 30)
    local k = EK.db.one(string.format("SELECT count(*) AS n FROM kills WHERE ts BETWEEN %.0f AND %.0f", a, b))
    local n = tonumber(k and k.n) or 0
    kills = kills + n
    if n > 0 then used = used + 1 end
  end
  lines[#lines + 1] = string.format("experience windows, last 7 days: %d (%d minutes of 2x/4x experience); you killed in %d of them (%d kills)",
    #rows, mins, used, kills)
  -- by hour of the day (your time zone): when they come
  local hours = {}
  for _, r in ipairs(rows) do local h = tonumber(os.date("%H", math.floor(tonumber(r.ts)))); hours[h] = (hours[h] or 0) + 1 end
  local hs = {}
  for h = 0, 23 do if hours[h] then hs[#hs + 1] = string.format("%02d:00 x%d", h, hours[h]) end end
  if #hs > 0 then lines[#lines + 1] = "  by hour: " .. table.concat(hs, ", ") end
end

function F.players(lines)
  local lv = tonumber(EK.state.cur and EK.state.cur.level) or 100
  lines[#lines + 1] = string.format("what kills players of levels %d-%d (Erion's [Player Deaths], all days):", lv - 10, lv + 30)
  for _, r in ipairs(EK.db.query(string.format("SELECT killer, max(klevel) AS kl, count(*) AS n FROM player_deaths WHERE plevel BETWEEN %d AND %d " ..
      "GROUP BY lower(killer) ORDER BY n DESC LIMIT 12", lv - 10, lv + 30)) or {}) do
    local mine = EK.db.one("SELECT count(*) AS n FROM deaths WHERE lower(killer) = " .. q(U.lower(r.killer)))
    lines[#lines + 1] = string.format("  %-30s L%-4s killed %d player%s%s", r.killer, tostring(r.kl), tonumber(r.n), tonumber(r.n) == 1 and "" or "s",
      mine and tonumber(mine.n) > 0 and string.format(" - and you %d time%s", mine.n, tonumber(mine.n) == 1 and "" or "s") or "")
  end
end

function F.deaths(lines)
  local r = EK.db.one("SELECT count(*) AS n, sum(xp_lost) AS x FROM deaths WHERE ts > " .. string.format("%.0f", days(7)))
  lines[#lines + 1] = string.format("your deaths, last 7 days: %d, experience lost %s", tonumber(r and r.n) or 0, U.commas(tonumber(r and r.x) or 0))
  for _, k in ipairs(EK.db.query("SELECT killer, area, count(*) AS n, sum(xp_lost) AS x FROM deaths WHERE ts > " ..
      string.format("%.0f", days(7)) .. " GROUP BY killer ORDER BY n DESC LIMIT 6") or {}) do
    lines[#lines + 1] = string.format("  %-30s %-26s x%d  %s xp", tostring(k.killer), tostring(k.area), tonumber(k.n), U.commas(tonumber(k.x) or 0))
  end
end

function F.cmd(arg)
  local a = U.lower(U.trim(arg or ""))
  local lines = {}
  local all = a == ""
  if all or a == "spells" then F.spells(lines) end
  if all or a == "rewards" then F.rewards(lines) end
  if all or a == "buys" or a == "purchases" then F.buys(lines) end
  if all or a == "xp" then F.xp(lines) end
  if all or a == "players" then F.players(lines) end
  if all or a == "deaths" then F.deaths(lines) end
  if #lines == 0 then lines[1] = "ek data [spells|rewards|buys|xp|players|deaths]" end
  local st, un = tonumber(meta_get("facts:at")), tonumber(meta_get("facts:until"))
  if st and un and st < un then lines[#lines + 1] = string.format("(still reading the stored lines: %d%%)", math.floor(100 * st / un)) end
  U.show(lines, "cyan")
end

function F.init()
  F.recent = {}
  -- columns added to older tables
  pcall(function() EK.db.exec_now("ALTER TABLE deaths ADD COLUMN xp_lost INTEGER") end)
  -- the pass over what is stored: everything up to now, once
  if not meta_get("facts:until") then
    local r = EK.db.one("SELECT max(id) AS m FROM lines")
    meta_set("facts:until", tonumber(r and r.m) or 0)
    meta_set("facts:at", 0)
  end
  if not meta_get("words:until") then
    meta_set("words:until", meta_get("facts:until") or 0)
    meta_set("words:at", 0)
  end
  F.wordbuf = {}
  EK.every("facts_words", 60, function()
    local b = F.wordbuf
    if next(b) == nil then return end
    F.wordbuf = {}
    pcall(F.flush_words, b)
  end)
  EK.listen("line", function(text) F.on_line(text) end)
  EK.every("facts", tonumber(EK.settings.get("facts.every")) or 2, function()
    if EK.state.fighting and EK.state.fighting() then return end
    pcall(F.backfill_step)
  end)
end

return F
