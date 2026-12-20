-- Small helpers shared by the kit.
local U = {}

function U.trim(s)
  if s == nil then return "" end
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

function U.split(s, sep, plain)
  local out, start = {}, 1
  if s == nil or s == "" then return out end
  while true do
    local i, j = string.find(s, sep, start, plain)
    if not i then out[#out + 1] = s:sub(start); break end
    out[#out + 1] = s:sub(start, i - 1)
    start = j + 1
  end
  return out
end

function U.words(s)
  local out = {}
  for w in tostring(s or ""):gmatch("%S+") do out[#out + 1] = w end
  return out
end

-- "1,234" / "1234" / " 12 " -> 1234 ; anything else -> nil
function U.num(s)
  if s == nil then return nil end
  if type(s) == "number" then return s end
  local t = tostring(s):gsub(",", ""):match("^%s*([+-]?%d+%.?%d*)%s*$")
  return t and tonumber(t) or nil
end

function U.int(s)
  local n = U.num(s)
  return n and math.floor(n) or nil
end

function U.now() return azmud.time() end

function U.commas(n)
  if n == nil then return "-" end
  local neg = n < 0
  local s = tostring(math.floor(math.abs(n) + 0.5))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (neg and "-" or "") .. out
end

function U.short(n)
  if n == nil then return "-" end
  local a = math.abs(n)
  if a >= 1e9 then return string.format("%.2fb", n / 1e9) end
  if a >= 1e6 then return string.format("%.2fm", n / 1e6) end
  if a >= 1e4 then return string.format("%.1fk", n / 1e3) end
  return tostring(math.floor(n + 0.5))
end

function U.duration(sec)
  sec = math.floor(sec or 0)
  if sec < 60 then return sec .. "s" end
  if sec < 3600 then return string.format("%dm%02ds", math.floor(sec / 60), sec % 60) end
  return string.format("%dh%02dm", math.floor(sec / 3600), math.floor((sec % 3600) / 60))
end

function U.pct(a, b)
  if not a or not b or b == 0 then return nil end
  return math.floor(a * 100 / b + 0.5)
end

function U.lower(s) return string.lower(s or "") end

-- Strips Diku article ("a ", "an ", "the ") for grouping mob names.
function U.canon(name)
  local s = U.trim(name):gsub("%s+", " ")
  return s
end

function U.pad(s, n)
  s = tostring(s or "")
  if #s >= n then return s:sub(1, n) end
  return s .. string.rep(" ", n - #s)
end

function U.lpad(s, n)
  s = tostring(s or "")
  if #s >= n then return s end
  return string.rep(" ", n - #s) .. s
end

-- Renders rows (arrays of strings) as aligned columns.
function U.table(header, rows, right)
  right = right or {}
  local widths = {}
  local all = { header }
  for _, r in ipairs(rows) do all[#all + 1] = r end
  for _, r in ipairs(all) do
    for i, v in ipairs(r) do widths[i] = math.max(widths[i] or 0, #tostring(v)) end
  end
  local lines = {}
  for n, r in ipairs(all) do
    local parts = {}
    for i, v in ipairs(r) do
      parts[i] = right[i] and U.lpad(v, widths[i]) or U.pad(v, widths[i])
    end
    lines[#lines + 1] = table.concat(parts, "  ")
    if n == 1 then
      local dash = {}
      for i = 1, #r do dash[i] = string.rep("-", widths[i]) end
      lines[#lines + 1] = table.concat(dash, "  ")
    end
  end
  return lines
end

function U.show(lines, style)
  for _, l in ipairs(lines) do azmud.echo(l, style or "default") end
end

function U.keys(t)
  local out = {}
  for k in pairs(t or {}) do out[#out + 1] = k end
  table.sort(out, function(a, b) return tostring(a) < tostring(b) end)
  return out
end

function U.contains(list, v)
  for _, x in ipairs(list or {}) do if x == v then return true end end
  return false
end

-- Escapes Lua pattern magic characters.
function U.pesc(s) return (tostring(s):gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1")) end

-- Stable 52-bit FNV-1a hash (safe as an SQLite integer key and as a JSON number). Plain arithmetic on 16-bit limbs,
-- so Lua 5.1 (Mudlet) and 5.4 (azMUD) give the same value: FNV-1a 64-bit, then the low 52 bits.
local function xor8(a, b)            -- a: 0..65535, b: 0..255 -> a with its low byte xored with b
  local lo, hi = a % 256, a - a % 256
  local r, bit = 0, 1
  for _ = 1, 8 do
    local x, y = lo % 2, b % 2
    if x ~= y then r = r + bit end
    lo, b, bit = (lo - x) / 2, (b - y) / 2, bit * 2
  end
  return hi + r
end
function U.hash(s)
  -- offset basis 0xcbf29ce484222325 as limbs, least significant first
  local h0, h1, h2, h3 = 0x2325, 0x8422, 0x9ce4, 0xcbf2
  for i = 1, #s do
    h0 = xor8(h0, s:byte(i))
    -- h * 0x100000001b3 mod 2^64 = h * 0x1b3 + (h << 40)
    local a0, a1, a2, a3 = h0 * 0x1b3, h1 * 0x1b3, h2 * 0x1b3, h3 * 0x1b3
    -- h << 40: limb k moves to limb k+2 shifted left by 8 bits
    a2 = a2 + (h0 % 256) * 256
    a3 = a3 + (h0 - h0 % 256) / 256 + (h1 % 256) * 256
    local c
    c = math.floor(a0 / 65536); h0 = a0 % 65536; a1 = a1 + c
    c = math.floor(a1 / 65536); h1 = a1 % 65536; a2 = a2 + c
    c = math.floor(a2 / 65536); h2 = a2 % 65536; a3 = a3 + c
    h3 = a3 % 65536
  end
  local v = h0 + h1 * 65536 + h2 * 4294967296 + (h3 % 16) * 281474976710656
  return math.tointeger and math.tointeger(v) or v
end

-- Millisecond clock ids for rows other rows point at (sessions, fights).
local last_id = 0
function U.newid()
  local id = math.floor(azmud.time() * 1000)
  if id <= last_id then id = last_id + 1 end
  last_id = id
  return id
end

function U.json(v) return azmud.json.encode(v) end
function U.unjson(s)
  if s == nil or s == "" then return nil end
  local ok, v = pcall(azmud.json.decode, s)
  return ok and v or nil
end

return U
