-- helpfiles: the help files you read in the game, kept in the database so they can be searched offline.
--   help <topic> | help <id>   (typed in the game) the answer is stored when it is a help file ("Keywords:" ...)
--   ek helpall find <word>     the stored help files that have the word (keywords first)
--   ek helpall <id>            one file as stored
--   ek helpall status          how many are stored
-- The kit reads nothing by itself. Stored: helpfiles (id, keywords, category, syntax, body), and raw in captures
-- (kind help).
local Hf = EK.keep("helpfiles")
local U = EK.util

local function now() return U.now() end
local function q(v) return EK.db.q(v) end


-- ------------------------------------------------------------------ one answer

-- "Keywords: scrabble game letters tiles" / "Id      : 219" / "Category: Leisure" / "Syntax: turnin <word(s)>" and
-- its indented continuation lines / the text / "See also: ..."
function Hf.parse(lines)
  local f = { body = {} }
  local in_syntax = false
  for _, l in ipairs(lines or {}) do
    local t = tostring(l):gsub("\r", "")
    local kw = t:match("^Keywords:%s*(.-)%s*$")
    local id = t:match("^Id%s*:%s*(%d+)")
    local cat = t:match("^Category:%s*(.-)%s*$")
    local syn = t:match("^Syntax:%s*(.-)%s*$")
    if kw and not f.keywords then f.keywords = kw; in_syntax = false
    elseif id and not f.id then f.id = tonumber(id); in_syntax = false
    elseif cat and not f.category then f.category = cat; in_syntax = false
    elseif syn and not f.syntax then f.syntax = syn; in_syntax = true
    elseif in_syntax and t:find("^%s%s%s%s+%S") then f.syntax = f.syntax .. "\n" .. U.trim(t)
    else
      in_syntax = false
      f.body[#f.body + 1] = t
    end
  end
  while f.body[1] and U.trim(f.body[1]) == "" do table.remove(f.body, 1) end
  while f.body[#f.body] and U.trim(f.body[#f.body]) == "" do table.remove(f.body) end
  f.text = table.concat(f.body, "\n")
  local joined = U.lower(table.concat(lines or {}, " "))
  f.none = (f.keywords == nil) and (joined:find("no helpfiles? found") ~= nil or joined:find("no help") ~= nil)
  return f
end

function Hf.on_captured(kind, lines, cap)
  if kind ~= "help" then return end
  local f = Hf.parse(lines)
  if not (f.keywords and f.id) then return end
  EK.db.exec(string.format("INSERT INTO helpfiles (id, keywords, category, syntax, body, ts) VALUES (%d, %s, %s, %s, %s, %.3f) "
    .. "ON CONFLICT(id) DO UPDATE SET keywords = excluded.keywords, category = excluded.category, syntax = excluded.syntax, "
    .. "body = excluded.body, ts = excluded.ts", f.id, q(f.keywords), q(f.category), q(f.syntax), q(f.text), now()))
end

function Hf.status()
  local n = EK.db.one("SELECT count(*) AS n FROM helpfiles WHERE keywords IS NOT NULL") or {}
  EK.echo(string.format("helpall: %s help files stored (the ones you have read; 'ek helpall find <word>' searches them).",
    tostring(n.n or 0)), "cyan")
end

function Hf.find(word)
  word = U.trim(word or "")
  if word == "" then return EK.echo("usage: ek helpall find <word>", "cyan") end
  local like = q("%" .. U.lower(word) .. "%")
  local rows = EK.db.query("SELECT id, keywords, category, lower(keywords) LIKE " .. like .. " AS k FROM helpfiles WHERE keywords IS NOT NULL AND "
    .. "(lower(keywords) LIKE " .. like .. " OR lower(body) LIKE " .. like .. " OR lower(syntax) LIKE " .. like .. ") ORDER BY k DESC, id LIMIT 40") or {}
  if #rows == 0 then return EK.echo("helpall: no stored help file has '" .. word .. "'.", "cyan") end
  EK.echo(string.format("helpall: %d help file%s with '%s' (keywords first; 'help <id>' in the game, 'ek helpall <id>' here):",
    #rows, #rows == 1 and "" or "s", word), "bold green")
  for _, r in ipairs(rows) do
    EK.echo(string.format("  %5d  %-50s %s", tonumber(r.id) or 0, tostring(r.keywords):sub(1, 50), tostring(r.category or "")), "green")
  end
end

function Hf.show(id)
  local r = EK.db.one("SELECT * FROM helpfiles WHERE id = " .. tonumber(id))
  if not r or not r.keywords then return EK.echo("helpall: help " .. id .. " is not stored ('help " .. id .. "' in the game stores it).", "cyan") end
  EK.echo(string.format("help %d: %s  (%s)", tonumber(r.id), tostring(r.keywords), tostring(r.category or "")), "bold green")
  if r.syntax then EK.echo("  Syntax: " .. tostring(r.syntax):gsub("\n", "\n          "), "green") end
  for l in (tostring(r.body or "") .. "\n"):gmatch("(.-)\n") do EK.echo("  " .. l, "green") end
end

function Hf.cmd(arg)
  arg = U.trim(arg or "")
  local low = U.lower(arg)
  local w = arg:match("^[Ff][Ii][Nn][Dd]%s+(.+)$")
  if w then return Hf.find(w) end
  if low:match("^%d+$") then return Hf.show(tonumber(low)) end
  if low == "" or low == "status" then return Hf.status() end
  EK.echo("usage: ek helpall [status|find <word>|<id>]", "cyan")
end

function Hf.init()
  EK.listen("captured", Hf.on_captured)
end

return Hf
