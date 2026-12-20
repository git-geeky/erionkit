-- SQLite storage: azMUD through its zScript SQL bridge (#SQLDB / %sqldb().Execute / %sql().Item), Mudlet through
-- the LuaSQL SQLite driver it bundles. Both write the same schema to erionkit.db.
-- Writes are queued and committed in one transaction every couple of seconds (and on prompt bursts).
-- Nothing is ever deleted: the database is the permanent record.
local D = {}
local U = EK.util

D.NAME = "ekdb"
D.FILE = "erionkit.db"
D.SCHEMA_VERSION = 1

local queue = {}
D.stats = { writes = 0, batches = 0, failed = 0, last_error_sql = nil }

-- ------------------------------------------------------------------ literals

function D.q(v)
  local t = type(v)
  if v == nil then return "NULL" end
  if t == "boolean" then return v and "1" or "0" end
  if t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then return "NULL" end
    if math.type and math.type(v) == "integer" then return string.format("%d", v) end
    -- %.0f, not %d: Lua 5.1 on Windows formats %d through a 32-bit long
    if v == math.floor(v) and math.abs(v) < 2^53 then return string.format("%.0f", v) end
    return string.format("%.6f", v)
  end
  local s = tostring(v):gsub("%z", "")
  return "'" .. s:gsub("'", "''") .. "'"
end

-- identifier quoting
function D.id(name) return '"' .. tostring(name):gsub('"', '""') .. '"' end

-- ------------------------------------------------------------------ backends

-- azMUD: zScript functions over the session's SQL bridge; a whole batch runs as one statement string.
local AZ = {}
function AZ.open()
  zs.cmd.sqldb(D.NAME, D.FILE)
  azmud.zscript('#FUNCTION ekx($s) {#RETURN %sqldb(ekdb).Execute($s)}')
  azmud.zscript('#FUNCTION ekq($s) {#RETURN %sql(ekdb, $s).Item("j")}')
  azmud.zscript('#FUNCTION ekcols($s) {#RETURN %sql(ekdb, $s).FieldNames}')
  return true
end
function AZ.exec(sql) return zs.execfunc("ekx", sql) end
function AZ.batch(batch)
  if AZ.exec("BEGIN;\n" .. table.concat(batch, ";\n") .. ";\nCOMMIT;") ~= nil then
    D.stats.writes = D.stats.writes + #batch
    return true
  end
  -- one statement failed: undo the open transaction and keep every statement that works
  AZ.exec("ROLLBACK")
  for _, st in ipairs(batch) do
    if AZ.exec(st) == nil then
      D.stats.failed = D.stats.failed + 1
      D.stats.last_error_sql = st
    else
      D.stats.writes = D.stats.writes + 1
    end
  end
  return false
end
local function denull(v)
  if v == azmud.json.null then return nil end
  return v
end
function AZ.query(sql)
  local cols = zs.execfunc("ekcols", sql)
  if type(cols) ~= "table" then return nil, "query failed" end
  if #cols == 0 then return {}, {} end
  local parts = {}
  for _, c in ipairs(cols) do parts[#parts + 1] = D.q(c) .. "," .. D.id(c) end
  local wrapped = "SELECT json_group_array(json_object(" .. table.concat(parts, ",") .. ")) AS j FROM (" .. sql .. ")"
  local j = zs.execfunc("ekq", wrapped)
  if j == nil then return nil, "query failed" end
  local rows = U.unjson(j) or {}
  for _, row in ipairs(rows) do
    for k, v in pairs(row) do row[k] = denull(v) end
  end
  return rows, cols
end

-- Mudlet: LuaSQL (luasql.sqlite3); one statement per execute, a batch inside BEGIN/COMMIT.
local ML = {}
function ML.open()
  local ok, luasql = pcall(require, "luasql.sqlite3")
  if not ok then EK.err("LuaSQL's SQLite driver is missing: " .. tostring(luasql)); return false end
  ML.env = luasql.sqlite3()
  local path = getMudletHomeDir():gsub("\\", "/") .. "/" .. D.FILE
  local conn, err = ML.env:connect(path)
  if not conn then EK.err("cannot open " .. path .. ": " .. tostring(err)); return false end
  ML.conn = conn
  D.path = path
  return true
end
function ML.exec(sql)
  if not ML.conn then return nil end
  local r, err = ML.conn:execute(sql)
  if not r then D.stats.last_error = err; return nil end
  if type(r) ~= "number" then r:close() end
  return true
end
function ML.batch(batch)
  ML.exec("BEGIN")
  local all = true
  for _, st in ipairs(batch) do
    if ML.exec(st) == nil then
      all = false
      D.stats.failed = D.stats.failed + 1
      D.stats.last_error_sql = st
    else
      D.stats.writes = D.stats.writes + 1
    end
  end
  ML.exec("COMMIT")
  return all
end
function ML.query(sql)
  if not ML.conn then return nil, "no database" end
  local cur, err = ML.conn:execute(sql)
  if not cur then return nil, err end
  if type(cur) == "number" then return {}, {} end
  local cols = cur:getcolnames()
  local rows = {}
  local row = cur:fetch({}, "a")
  while row do
    rows[#rows + 1] = row
    row = cur:fetch({}, "a")
  end
  cur:close()
  return rows, cols
end
function ML.close()
  if ML.conn then pcall(function() ML.conn:close() end) end
  if ML.env then pcall(function() ML.env:close() end) end
  ML.conn, ML.env = nil, nil
end

local backend = (EK.HOST == "mudlet") and ML or AZ

function D.exec_now(sql)
  local r = backend.exec(sql)
  if r == nil then
    D.stats.failed = D.stats.failed + 1
    D.stats.last_error_sql = sql
  end
  return r
end

function D.exec(sql)
  queue[#queue + 1] = sql
  if #queue >= 400 then D.flush() end
end

function D.insert(tbl, row)
  local cols, vals = {}, {}
  for _, k in ipairs(U.keys(row)) do
    cols[#cols + 1] = D.id(k)
    vals[#vals + 1] = D.q(row[k])
  end
  D.exec(string.format("INSERT INTO %s (%s) VALUES (%s)", D.id(tbl), table.concat(cols, ","), table.concat(vals, ",")))
end

-- INSERT ... ON CONFLICT(keys) DO UPDATE SET <update> (update is raw SQL, may use excluded.col)
function D.upsert(tbl, row, keys, update)
  local cols, vals = {}, {}
  for _, k in ipairs(U.keys(row)) do
    cols[#cols + 1] = D.id(k)
    vals[#vals + 1] = D.q(row[k])
  end
  local kq = {}
  for i, k in ipairs(keys) do kq[i] = D.id(k) end
  D.exec(string.format("INSERT INTO %s (%s) VALUES (%s) ON CONFLICT(%s) DO UPDATE SET %s",
    D.id(tbl), table.concat(cols, ","), table.concat(vals, ","), table.concat(kq, ","), update))
end

function D.flush()
  if #queue == 0 then return true end
  local batch = queue
  queue = {}
  D.stats.batches = D.stats.batches + 1
  return backend.batch(batch)
end

function D.pending() return #queue end

-- ------------------------------------------------------------------ reads

-- Runs a SELECT and returns an array of row tables (column name -> value) plus the column list.
function D.query(sql)
  D.flush()
  sql = U.trim(sql):gsub(";%s*$", "")
  return backend.query(sql)
end

function D.one(sql)
  local rows = D.query(sql)
  return rows and rows[1] or nil
end

function D.scalar(sql)
  local rows, cols = D.query(sql)
  if not rows or not rows[1] or not cols or not cols[1] then return nil end
  return rows[1][cols[1]]
end

-- ------------------------------------------------------------------ schema

local SCHEMA = {
  [[CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT)]],
  [[CREATE TABLE IF NOT EXISTS settings (k TEXT PRIMARY KEY, v TEXT)]],
  [[CREATE TABLE IF NOT EXISTS sessions (id INTEGER PRIMARY KEY, start REAL, stop REAL, char TEXT, host TEXT, kit TEXT)]],
  [[CREATE TABLE IF NOT EXISTS comms (id INTEGER PRIMARY KEY, ts REAL, session INTEGER, char TEXT, channel TEXT,
      dir TEXT, who TEXT, msg TEXT, line TEXT, room INTEGER, source TEXT)]],
  [[CREATE INDEX IF NOT EXISTS comms_ts ON comms(ts)]],
  [[CREATE INDEX IF NOT EXISTS comms_who ON comms(who, ts)]],
  [[CREATE INDEX IF NOT EXISTS comms_channel ON comms(channel, ts)]],
  [[CREATE TABLE IF NOT EXISTS fights (id INTEGER PRIMARY KEY, session INTEGER, char TEXT, start REAL, stop REAL,
      mob TEXT, room INTEGER, area TEXT, level INTEGER, outcome TEXT, kills INTEGER, xp INTEGER, gold INTEGER, qp INTEGER,
      hp_start INTEGER, hp_min INTEGER, hp_end INTEGER, hp_max INTEGER, mana_start INTEGER, mana_end INTEGER,
      dmg_out INTEGER, dmg_in INTEGER, dmg_pets INTEGER, prompts INTEGER, opener TEXT)]],
  [[CREATE INDEX IF NOT EXISTS fights_mob ON fights(mob)]],
  [[CREATE INDEX IF NOT EXISTS fights_start ON fights(start)]],
  [[CREATE TABLE IF NOT EXISTS fight_damage (fight INTEGER, actor TEXT, ability TEXT, target TEXT, hits INTEGER,
      total INTEGER, maxhit INTEGER, heal_hp INTEGER, heal_mana INTEGER, PRIMARY KEY (fight, actor, ability, target)) WITHOUT ROWID]],
  [[CREATE TABLE IF NOT EXISTS kills (id INTEGER PRIMARY KEY, ts REAL, fight INTEGER, session INTEGER, char TEXT,
      mob TEXT, room INTEGER, area TEXT, xp INTEGER, gold INTEGER, level INTEGER, source TEXT)]],
  [[CREATE INDEX IF NOT EXISTS kills_mob ON kills(mob)]],
  [[CREATE INDEX IF NOT EXISTS kills_ts ON kills(ts)]],
  [[CREATE TABLE IF NOT EXISTS deaths (id INTEGER PRIMARY KEY, ts REAL, session INTEGER, char TEXT, room INTEGER,
      area TEXT, killer TEXT, line TEXT)]],
  [[CREATE TABLE IF NOT EXISTS progress (ts REAL, session INTEGER, char TEXT, level INTEGER, xp INTEGER, tnl INTEGER,
      gold INTEGER, qp INTEGER, hp INTEGER, maxhp INTEGER, mana INTEGER, maxmana INTEGER, room INTEGER)]],
  [[CREATE INDEX IF NOT EXISTS progress_ts ON progress(ts)]],
  [[CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY, ts REAL, session INTEGER, char TEXT, kind TEXT,
      detail TEXT, line TEXT, room INTEGER)]],
  [[CREATE INDEX IF NOT EXISTS events_kind ON events(kind, ts)]],
  [[CREATE TABLE IF NOT EXISTS loot (id INTEGER PRIMARY KEY, ts REAL, fight INTEGER, char TEXT, item TEXT, source TEXT,
      room INTEGER, line TEXT)]],
  [[CREATE TABLE IF NOT EXISTS items (id INTEGER PRIMARY KEY, name TEXT, level INTEGER, wear_level INTEGER, type TEXT,
      slot TEXT, flags TEXT, stats TEXT, score REAL, raw TEXT, source TEXT, first_seen REAL, last_seen REAL,
      times_seen INTEGER DEFAULT 1, char TEXT, UNIQUE (name, raw))]],
  [[CREATE INDEX IF NOT EXISTS items_name ON items(name)]],
  -- every "Field: value" line of an item's lore, whatever Erion calls it (nothing is lost if the parser lacks a column)
  [[CREATE TABLE IF NOT EXISTS item_fields (item INTEGER, field TEXT, value TEXT, PRIMARY KEY (item, field)) WITHOUT ROWID]],
  [[CREATE TABLE IF NOT EXISTS item_stats (item INTEGER, stat TEXT, value REAL, PRIMARY KEY (item, stat)) WITHOUT ROWID]],
  [[CREATE TABLE IF NOT EXISTS eq_snapshots (id INTEGER PRIMARY KEY, ts REAL, char TEXT, slots TEXT, raw TEXT)]],
  [[CREATE TABLE IF NOT EXISTS mobs (name TEXT PRIMARY KEY, area TEXT, level INTEGER, resists TEXT, vulns TEXT,
      immunes TEXT, skills TEXT, spells TEXT, offense TEXT, undead INTEGER, raw TEXT, first_seen REAL, last_seen REAL)]],
  -- each room cull walked into: how often, and when a mob with a level was last seen there (hunt.skip_empty)
  [[CREATE TABLE IF NOT EXISTS room_mobs (vnum INTEGER PRIMARY KEY, visits INTEGER, mob_seen REAL, last REAL)]],
  -- what each container you carry held when last looked into (items.lua, ek gearcheck / loreall)
  [[CREATE TABLE IF NOT EXISTS container_items (id INTEGER PRIMARY KEY, ts REAL, char TEXT, container TEXT, ckw TEXT,
      idx INTEGER, name TEXT, count INTEGER, level INTEGER, flags TEXT, etched INTEGER)]],
  -- shops (places.lua): each shop's last 'list' in full, and each item on it with its 'appraise' answer in full
  [[CREATE TABLE IF NOT EXISTS shop_lists (vnum INTEGER PRIMARY KEY, ts REAL, area TEXT, room TEXT, raw TEXT)]],
  [[CREATE TABLE IF NOT EXISTS shop_items (vnum INTEGER, key TEXT, n INTEGER, line TEXT, name TEXT, first_seen REAL,
      last_seen REAL, appraised REAL, item INTEGER, raw TEXT, fields TEXT, PRIMARY KEY (vnum, key))]],
  -- every burial rite in full: all Erion sent for 6 s after 'bury', and each "Label: value" line as a field
  [[CREATE TABLE IF NOT EXISTS burials (id INTEGER PRIMARY KEY, ts REAL, char TEXT, mob TEXT, room INTEGER, area TEXT,
      raw TEXT, fields TEXT)]],
  [[CREATE TABLE IF NOT EXISTS mob_rooms (mob TEXT, room INTEGER, area TEXT, seen INTEGER, last REAL,
      PRIMARY KEY (mob, room)) WITHOUT ROWID]],
  [[CREATE TABLE IF NOT EXISTS room_objects (vnum INTEGER, text TEXT, first REAL, last REAL, seen INTEGER,
      PRIMARY KEY (vnum, text))]],
  [[CREATE TABLE IF NOT EXISTS rewards (id INTEGER PRIMARY KEY, ts REAL, source TEXT, kind TEXT, amount INTEGER,
      room INTEGER, area TEXT, who TEXT, line TEXT)]],
  [[CREATE TABLE IF NOT EXISTS purchases (id INTEGER PRIMARY KEY, ts REAL, item TEXT, price INTEGER, room INTEGER, area TEXT)]],
  [[CREATE TABLE IF NOT EXISTS player_deaths (id INTEGER PRIMARY KEY, ts REAL, player TEXT, plevel INTEGER, killer TEXT,
      klevel INTEGER)]],
  [[CREATE TABLE IF NOT EXISTS xp_windows (id INTEGER PRIMARY KEY, ts REAL, who TEXT, mult INTEGER, minutes INTEGER, line TEXT)]],
  [[CREATE TABLE IF NOT EXISTS spell_fails (id INTEGER PRIMARY KEY, ts REAL, spell TEXT, room INTEGER)]],
  [[CREATE TABLE IF NOT EXISTS words (word TEXT PRIMARY KEY, sig TEXT, n INTEGER)]],
  [[CREATE INDEX IF NOT EXISTS words_sig ON words (sig)]],
  [[CREATE TABLE IF NOT EXISTS dict_words (word TEXT PRIMARY KEY, len INTEGER, sig TEXT, size INTEGER)]],
  [[CREATE INDEX IF NOT EXISTS dict_len ON dict_words (len, size)]],
  [[CREATE INDEX IF NOT EXISTS dict_sig ON dict_words (sig)]],
  [[CREATE TABLE IF NOT EXISTS phrase_games (gid TEXT PRIMARY KEY, kind TEXT, started REAL, ended REAL, puzzle TEXT,
      answer TEXT, fits TEXT, hit INTEGER, among INTEGER)]],
  [[CREATE TABLE IF NOT EXISTS flees (id INTEGER PRIMARY KEY, ts REAL, char TEXT, mob TEXT, hp INTEGER, mana INTEGER, room INTEGER,
      others INTEGER, tracked INTEGER, actions TEXT, note TEXT, outcome TEXT, detail TEXT, secs REAL)]],
  [[CREATE TABLE IF NOT EXISTS scarce (id INTEGER PRIMARY KEY, ts REAL, mob TEXT, room INTEGER, area TEXT, xp INTEGER)]],
  [[CREATE TABLE IF NOT EXISTS helpfiles (id INTEGER PRIMARY KEY, keywords TEXT, category TEXT, syntax TEXT, body TEXT, ts REAL)]],
  [[CREATE TABLE IF NOT EXISTS scrabble_words (word TEXT PRIMARY KEY, text TEXT, src TEXT, ok INTEGER, qp INTEGER, ts REAL,
      raw TEXT)]],
  [[CREATE TABLE IF NOT EXISTS openers (vnum INTEGER, dir TEXT, cmd TEXT, msg TEXT, to_vnum INTEGER, ts REAL,
      uses INTEGER, PRIMARY KEY (vnum, dir))]],
  [[CREATE TABLE IF NOT EXISTS rooms_seen (vnum INTEGER PRIMARY KEY, name TEXT, area TEXT, sector TEXT, exits TEXT,
      first REAL, last REAL, visits INTEGER)]],
  [[CREATE TABLE IF NOT EXISTS spells_known (char TEXT, spell TEXT, pct INTEGER, ok INTEGER, ts REAL,
      PRIMARY KEY (char, spell)) WITHOUT ROWID]],
  [[CREATE TABLE IF NOT EXISTS captures (id INTEGER PRIMARY KEY, ts REAL, char TEXT, kind TEXT, command TEXT, raw TEXT)]],
  [[CREATE INDEX IF NOT EXISTS captures_kind ON captures(kind, ts)]],
  [[CREATE TABLE IF NOT EXISTS lines (id INTEGER PRIMARY KEY, ts REAL, session INTEGER, fight INTEGER, room INTEGER, text TEXT)]],
  [[CREATE INDEX IF NOT EXISTS lines_fight ON lines(fight)]],
  [[CREATE TABLE IF NOT EXISTS commands (id INTEGER PRIMARY KEY, ts REAL, session INTEGER, char TEXT, room INTEGER, cmd TEXT)]],
  -- scout.lua reads what was sent in the seconds before each fight (who started it)
  [[CREATE INDEX IF NOT EXISTS commands_ts ON commands(ts)]],
  [[CREATE TABLE IF NOT EXISTS msdp_log (id INTEGER PRIMARY KEY, ts REAL, session INTEGER, var TEXT, value TEXT)]],
  [[CREATE INDEX IF NOT EXISTS msdp_var ON msdp_log(var, ts)]],
}

-- columns added after a table was first created (added only when missing)
local ADDED = {
  items = { "kw TEXT", "location TEXT", "count INTEGER", "weight REAL", "value INTEGER", "material TEXT",
            "condition TEXT", "keywords TEXT", "lore_cmd TEXT", "vnum INTEGER", "currency TEXT", "ac INTEGER",
            "spells TEXT", "lasts TEXT", "weapon TEXT", "damage TEXT", "rune_slots INTEGER", "owner TEXT",
            "etched INTEGER" },
}

function D.migrate()
  for _, sql in ipairs(SCHEMA) do D.exec(sql) end
  D.flush()
  for tbl, cols in pairs(ADDED) do
    local have = {}
    for _, r in ipairs(D.query("PRAGMA table_info(" .. tbl .. ")") or {}) do have[r.name] = true end
    for _, c in ipairs(cols) do
      local name = c:match("^(%S+)")
      if not have[name] then D.exec_now("ALTER TABLE " .. tbl .. " ADD COLUMN " .. c) end
    end
  end
  D.exec("INSERT INTO meta (k, v) VALUES ('schema_version', " .. D.q(tostring(D.SCHEMA_VERSION)) ..
    ") ON CONFLICT(k) DO UPDATE SET v = excluded.v")
  D.exec("INSERT INTO meta (k, v) VALUES ('created', " .. D.q(os.date("!%Y-%m-%dT%H:%M:%SZ")) .. ") ON CONFLICT(k) DO NOTHING")
  return D.flush()
end

function D.init()
  if backend.close then backend.close() end
  if not backend.open() then return end
  D.exec_now("PRAGMA journal_mode=WAL")
  D.exec_now("PRAGMA synchronous=NORMAL")
  if not D.migrate() then EK.err("database schema could not be created; see the SQL error above") end
  EK.every("dbflush", 2, D.flush)
  EK.on("onDisconnect", function() D.flush() end)
end

function D.close()
  D.flush()
  if backend.close then backend.close() end
end

return D
