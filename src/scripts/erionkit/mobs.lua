-- Mob knowledge. A necromancer's burial rite ('bury <corpse>') reveals a mob's resistances, vulnerabilities,
-- immunities, skills, spells and offense; the response is captured, parsed and kept per mob forever.
-- The smart attack aliases read these profiles to avoid resisted damage types.
local M = {}
local U = EK.util

M.TYPES = { "negative", "cold", "fire", "light", "holy", "sound", "slash", "pierce", "bash", "magic", "mental",
            "disease", "poison", "harm", "acid", "lightning", "electricity", "energy", "weapon", "drowning", "wind",
            "earth", "water", "charm", "summon" }

M.cache = {}

local function canon(name)
  local n = U.lower(U.trim(name or ""))
  n = n:gsub("^the corpse of ", ""):gsub("^corpse of ", "")
  return n
end

-- damage types in the order the text lists them
local function types_in(text)
  local hits = {}
  local low = U.lower(text)
  for _, t in ipairs(M.TYPES) do
    local at = low:find("%f[%a]" .. t .. "%f[%A]")
    if at then hits[#hits + 1] = { at = at, t = t } end
  end
  table.sort(hits, function(a, b) return a.at < b.at end)
  local found = {}
  for i, h in ipairs(hits) do found[i] = h.t end
  return found
end

local function list_after_label(lines, words)
  for i, l in ipairs(lines) do
    local low = U.lower(l)
    for _, w in ipairs(words) do
      local s = low:find(w, 1, true)
      if s then
        local after = l:match(":%s*(.*)$") or l:sub(s + #w)
        -- the list may continue on following indented lines
        local j = i + 1
        while lines[j] and lines[j]:match("^%s%s+%S") and not lines[j]:find(":") do
          after = after .. " " .. U.trim(lines[j]); j = j + 1
        end
        return U.trim(after)
      end
    end
  end
  return nil
end

-- Parses a burial-rite response. Returns a profile table or nil.
function M.parse_bury(lines, fallback_name)
  local text = table.concat(lines, "\n")
  local name = text:match("[Cc]orpse of (.-)[%.,!\n]") or text:match("bury (.-)[%.,!\n]")
  if name and fallback_name and U.lower(name):find(U.lower(fallback_name), 1, true) == 1 then name = fallback_name end
  if name then name = name:gsub(" with .*$", ""):gsub(" as .*$", ""):gsub(" and .*$", "") end
  name = name or fallback_name
  local p = { name = name, resists = {}, vulns = {}, immunes = {}, skills = "", spells = "", offense = "" }
  local res = list_after_label(lines, { "resistan", "resists" })
  local vul = list_after_label(lines, { "vulnerab" })
  local imm = list_after_label(lines, { "immun" })
  p.resists = res and types_in(res) or {}
  p.vulns = vul and types_in(vul) or {}
  p.immunes = imm and types_in(imm) or {}
  p.skills = list_after_label(lines, { "skills" }) or ""
  p.spells = list_after_label(lines, { "spells" }) or ""
  p.offense = list_after_label(lines, { "offense", "offence" }) or ""
  p.undead = U.lower(text):find("undead", 1, true) and 1 or 0
  if not res and not vul and not imm and p.skills == "" and p.spells == "" then return nil end
  return p
end

function M.save(p, raw)
  if not p or not p.name then return end
  local key = canon(p.name)
  local now = U.now()
  EK.db.upsert("mobs", {
    name = key, area = EK.state.area(), level = EK.state.cur.level,
    resists = table.concat(p.resists, ","), vulns = table.concat(p.vulns, ","), immunes = table.concat(p.immunes, ","),
    skills = p.skills, spells = p.spells, offense = p.offense, undead = p.undead, raw = raw,
    first_seen = now, last_seen = now,
  }, { "name" }, "resists = excluded.resists, vulns = excluded.vulns, immunes = excluded.immunes, skills = excluded.skills, " ..
     "spells = excluded.spells, offense = excluded.offense, undead = excluded.undead, raw = excluded.raw, last_seen = excluded.last_seen")
  M.cache[key] = nil
  EK.echo(string.format("Burial rite: %s  resists [%s]  vulnerable [%s]  immune [%s]%s", key,
    table.concat(p.resists, ","), table.concat(p.vulns, ","), table.concat(p.immunes, ","), p.undead == 1 and "  (undead)" or ""), "green")
end

local function set_of(csv)
  local s = {}
  for w in tostring(csv or ""):gmatch("[^,]+") do s[U.trim(w)] = true end
  return s
end

-- Profile for a mob name (case-insensitive), from memory or the database; nil when never buried.
function M.profile(name)
  local key = canon(name)
  if key == "" then return nil end
  local c = M.cache[key]
  if c ~= nil then return c or nil end
  local row = EK.db.one("SELECT resists, vulns, immunes, undead FROM mobs WHERE name = " .. EK.db.q(key))
  if not row then
    -- articles differ between the prompt and messages ("a rat" / "rat")
    local bare = key:gsub("^an? ", ""):gsub("^the ", "")
    row = EK.db.one("SELECT resists, vulns, immunes, undead FROM mobs WHERE name = " .. EK.db.q(bare) ..
      " OR name LIKE " .. EK.db.q("% " .. bare) .. " LIMIT 1")
  end
  if not row then M.cache[key] = false; return nil end
  local p = { res = set_of(row.resists), vuln = set_of(row.vulns), imm = set_of(row.immunes), undead = (row.undead or 0) == 1 }
  M.cache[key] = p
  return p
end

-- the mob a burial is for: the corpse px chose (tactics.lua), else the last fight's mob
function M.bury_name()
  local b = EK.tactics and EK.tactics.burying
  if b and U.now() - b.ts < 15 then return b.mob end
  return EK.combat.last and (EK.combat.last.cur_target or EK.combat.last.first_target) or nil
end

-- Every bit of a burial rite: all Erion sent in the 6 s after 'bury', whatever prompts came between (a lagged skill's
-- answer can come after one), is kept whole in 'burials', each "Label: value" line also as a field (continuation
-- lines joined), and the profile is parsed from the whole of it.
function M.bury_collect(t0, mob)
  local rows = EK.db.query(string.format("SELECT text FROM lines WHERE ts >= %.3f AND ts <= %.3f ORDER BY id", t0 - 0.3, t0 + 6))
  local lines = {}
  for _, r in ipairs(rows or {}) do
    local tx = tostring(r.text or "")
    if not tx:find("^<EK2") and tx ~= "" then lines[#lines + 1] = tx end
  end
  if #lines == 0 then return end
  -- the rite itself: from "You lay the corpse" while its sentences go on ("It ...", "As a pet, ..."); what came after
  -- (the next rooms of a cull walking on: live, 120 lines kept for one burial) is left out
  local rite, on = {}, false
  for _, l in ipairs(lines) do
    local tl = U.trim(l)
    if tl:find("^You lay the corpse") or tl:find("^You lay .- to rest") then on = true end
    if on then
      if tl:find("^You lay") or tl:find("^As you perform the rite") or tl:find("^It ") or tl:find("^Its ")
         or tl:find("^As a pet") then
        rite[#rite + 1] = l
      else
        break
      end
    end
  end
  if #rite > 0 then lines = rite end
  local fields, order, last = {}, {}, nil
  -- the rite's sentences, each kept under its own name (live: the rite has no "Label: value" lines, and every
  -- burial was kept with no fields)
  local function put(k, v)
    v = U.trim(v or ""):gsub("%.$", "")
    if v == "" then return end
    if fields[k] then fields[k] = fields[k] .. "; " .. v else fields[k] = v; order[#order + 1] = k end
  end
  for _, l in ipairs(lines) do
    local tl = U.trim(l)
    local g = tl:match("recover (%d+) gold")
    if g then put("gold", g) end
    local size = tl:match("^It is of (.-) size")
    if size then put("size", size) end
    local att = tl:match("^It attacks with (.+)")
    if att then put("attacks", att) end
    local pet = tl:match("^As a pet, it would (.+)")
    if pet then
      local r, v = pet:match("^resist (.-) and be vulnerable to (.+)$")
      if r then put("pet resists", r); put("pet vulnerable", v) else put("as a pet", pet) end
    end
    local res = tl:match("^It resists (.+)")
    if res then
      local r, v = res:match("^(.-) and is vulnerable to (.+)$")
      if r then put("resists", r); put("vulnerable", v) else put("resists", res) end
    end
    local vul = tl:match("^It is vulnerable to (.+)")
    if vul then put("vulnerable", vul) end
    local imm = tl:match("^It is immune to (.+)")
    if imm then put("immune", imm) end
    local knows = tl:match("^It knows (.+)")
    if knows then
      local k, c = knows:match("^(.-),? and can cast (.+)$")
      if k then put("knows", k); put("casts", c) else put("knows", knows) end
    end
    local casts = tl:match("^It can cast (.+)")
    if casts then put("casts", casts) end
    if tl:find("adverse effect") or tl:find("^It can inflict") or tl:find("^It inflicts") then put("inflicts", tl) end
    if tl:find("permanently affected") then put("affected by", tl) end
    if tl:find("combat habit") or tl:find("^It tends") or tl:find("^It will") then put("habits", tl) end
  end
  for _, l in ipairs(lines) do
    local label, value = l:match("^%s*([%a][%a%s%-'/]-)%s*:%s*(.-)%s*$")
    if label and #label <= 40 and not l:find("^%s*%[") then
      label = U.lower(U.trim(label))
      if fields[label] then fields[label] = fields[label] .. "; " .. value
      else fields[label] = value; order[#order + 1] = label end
      last = label
    elseif last and l:match("^%s%s+%S") then
      fields[last] = U.trim(fields[last] .. " " .. U.trim(l))
    else
      last = nil
    end
  end
  local raw = table.concat(lines, "\n")
  EK.db.insert("burials", { ts = t0, char = EK.state.char, mob = mob, room = EK.state.room(), area = EK.state.area(),
    raw = raw, fields = U.json(fields) })
  local p = M.parse_bury(lines, mob)
  if p then M.save(p, raw) end
  local kind = p and "bury_answer" or (raw:find("You don't see", 1, true) or raw:find("aren't here", 1, true)) and "bury_missed"
    or "bury_unparsed"
  EK.events.record(kind, tostring(p and p.name or mob),
    string.format("%d lines, fields: %s", #lines, table.concat(order, ", ")):sub(1, 400))
end

function M.init()
  M.cache = {}
  -- (the answer up to the first prompt; the whole of it is read 6 s later, M.bury_collect)
  EK.capture.register("bury", function(lines, cap)
    local p = M.parse_bury(lines, M.bury_name())
    if p then M.save(p, table.concat(lines, "\n")) end
  end, { "^bury%s", "^bury$" })
  EK.listen("input", function(cmd)
    if type(cmd) == "string" and U.lower(cmd):match("^bury") then
      local t0, mob = U.now(), M.bury_name()
      azmud.after(6, function()
        local ok, err = pcall(M.bury_collect, t0, mob)
        if not ok then EK.events.record("bury_error", tostring(err), nil) end
      end)
    end
  end)
  EK.capture.register("consider", function() end, { "^con%a*%s" })
end

return M
