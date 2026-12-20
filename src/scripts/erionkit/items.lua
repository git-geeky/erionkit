-- Equipment knowledge: every 'lore' / 'compare' / 'eq' response is stored raw and parsed into stats.
-- Items are scored with necromancer weights (constitution is the main stat) that you can override:
--   ek set eq.weights {"constitution":5,"magicroll":3}
local I = {}
-- Only the death recovery state must survive a between-fights reload.
local U = EK.util

I.WEIGHTS = {
  constitution = 4, magicroll = 3, spellroll = 3, hitpoints = 0.25, mana = 0.2, intelligence = 0.6,
  wisdom = 0.5, luck = 0.4, dexterity = 0.2, strength = 0.2, damroll = 0.6, experience = 3,
  hp_regen = 0.6, mana_regen = 0.8, spellduration = 0.5, resundead = 0.5, resmagic = 0.6, resweapon = 0.6,
  resnegative = 0.4, respoison = 0.1, saves = 0.3, armor = 0.02,
}

-- spelling variants seen across Diku families -> one stat name
I.ALIAS = {
  con = "constitution", str = "strength", dex = "dexterity", int = "intelligence", wis = "wisdom", lck = "luck",
  hp = "hitpoints", hit = "hitpoints", ["hit points"] = "hitpoints", ["max hp"] = "hitpoints", ["hit point"] = "hitpoints",
  ["mana points"] = "mana", ["max mana"] = "mana", ["magic roll"] = "magicroll", ["spell roll"] = "spellroll",
  ["damage roll"] = "damroll", dam = "damroll", ["hp regen"] = "hp_regen", ["mana regen"] = "mana_regen",
  ["hp_regen"] = "hp_regen", ["mana_regen"] = "mana_regen", exp = "experience", xp = "experience",
  ac = "armor", ["armor class"] = "armor", ["spell duration"] = "spellduration",
}

local function stat_name(raw)
  local s = U.lower(U.trim(raw)):gsub("%s+", " ")
  return I.ALIAS[s] or s:gsub(" ", "_")
end

local function add(stats, k, v)
  if not k or k == "" or not v then return end
  stats[k] = (stats[k] or 0) + v
end

-- Erion's lore (seen live, 0.9.2):
--   Names   : snail shell mossy          Short   : a mossy snail shell      Vnum    : 11710
--   Level   : 30   (or "176 (151)")      Worth   : 15 gold / 25 questpoints Weight  : 1
--   Flags   : glow, hum ... (wrapped lines indented)   Worn    : take, back   Type    : armor   Lasts   : 200 minutes
--   Base AC : 8 (normal)  Effects : -1 (etched by -1)  Total   : 7
--   (Object): constitution            +3        (Buff  ): AC   -1 (perm)(etched by acid)
--   Spell 'poison' (Level 24, Duration permanent)  /  "      Cast on foe when in combat."
--   Weapon type  : claw   Max damage   : 1 + bonus of 5   Damage noun : crush   Damage type : bash   Weapon flags : sharp
--   Max Weight Inside: 9/350   Max Items Inside: 9/150   Items inside weigh 95% of their usual weight.
--   Stat    : gold multiplier (5)   (runes)   The chance that this normal rune will bind is 100%.
--   This item has 5 rune slots available. / 0/15 total rune effects. / has not been enchanted yet.
--   Extra keywords: ribbon             "        : You can take 2 bites out of it."
function I.parse_erion(lines)
  local it = { stats = {}, fields = {}, flags = "" }
  local f, last, spells, effects = it.fields, nil, {}, {}
  local function put(k, v)
    k, v = U.lower(U.trim(k)):gsub("%s+", " "), U.trim(v)
    if v == "" then return end
    f[k] = f[k] and (f[k] .. "; " .. v) or v
    last = k
  end
  local i = 0
  while i < #lines do
    i = i + 1
    local l = (lines[i] or ""):gsub("\r", "")
    local t = U.trim(l)
    if t == "" or t:find("^=+$") then
      last = nil
    elseif t:find("^%([^%)]*%)%s*:") then
      local src, k, v, note = t:match("^%(%s*([^%)]-)%s*%)%s*:%s*(.-)%s+([+-]?%d+)%s*(.-)$")
      if k then
        effects[#effects + 1] = U.lower(src) .. " " .. k .. " " .. v .. (note ~= "" and (" " .. note) or "")
        -- an AC buff is already counted in the armor block's Total
        if not (U.lower(src) == "buff" and U.lower(k) == "ac") then add(it.stats, stat_name(k), tonumber(v)) end
      else
        put("effect", t)
      end
    elseif t:find("^Spell '") then
      local sp, rest = t:match("^Spell '([^']+)'%s*%((.-)%)")
      local how = U.trim(lines[i + 1] or ""):match("^Cast (.-)%.?$")
      if how then i = i + 1 end
      spells[#spells + 1] = (sp or t) .. (rest and (" (" .. rest .. ")") or "") .. (how and (", " .. how) or "")
    elseif t:find("^This item has %d+ rune slots") then
      it.rune_slots = tonumber(t:match("(%d+) rune slots")); put("rune slots", tostring(it.rune_slots))
    elseif t:find("total rune effects") then
      put("rune effects", t:match("(%d+/%d+)") or t)
    elseif t:find("^This item has not been enchanted") then
      put("enchanted", "no")
    elseif t:find("enchanted") then
      put("enchanted", t)
    elseif t:find("^Items inside weigh") then
      put("contents weigh", t:match("(%d+%%)") or t)
    elseif t:find("^The chance that this") then
      put("bind chance", t:match("(%d+%%)") or t)
    elseif t:find("^Can be bound") then
      put("binding", t)
    else
      local k, v = l:match("^%s*([%a][%a%d_ %-/']-)%s*:%s*(.-)%s*$")
      if k and #k <= 30 then
        put(k, v)
      else
        -- "          This item can be purged ..." / "        : You can take 2 bites out of it."
        local cont = l:match("^%s*:%s*(.-)%s*$") or (l:find("^%s%s") and t) or nil
        if cont and last then f[last] = f[last] .. "; " .. cont else put("note", t) end
      end
    end
  end
  if #spells > 0 then it.spells = table.concat(spells, "; "); f.spells = it.spells end
  if #effects > 0 then f.affects = table.concat(effects, "; ") end   -- "effects" is the armor block's line
  local extra = f["extra keywords"]
  it.keywords = U.trim((f.names or "") .. (extra and (" " .. extra) or ""))
  it.name = f.short or f.names
  it.vnum = U.int(f.vnum)
  it.owner = f.owner
  local lv, wl = (f.level or ""):match("^(%d+)%s*%((%d+)%)")
  it.level = U.int(lv) or U.int((f.level or ""):match("^(%d+)"))
  it.wear_level = U.int(wl) or it.level
  local worth, cur = (f.worth or ""):match("^([%d,]+)%s*(%a*)")
  it.value, it.currency = U.int(worth and worth:gsub(",", "")), (cur ~= "" and cur or nil)
  it.weight = U.num(f.weight and f.weight:match("[%d%.]+"))
  it.flags = (f.flags or ""):gsub(";.*$", "")
  it.type = f.type and U.trim((f.type:gsub(";.*$", ""))) or nil   -- "food; You can take 2 bites out of it."
  local worn = {}
  for w in (f.worn or ""):gmatch("[^,]+") do w = U.trim(w); if w ~= "take" and w ~= "" then worn[#worn + 1] = w end end
  it.slot = #worn > 0 and table.concat(worn, ", ") or nil
  it.lasts = f.lasts
  it.ac = U.int(f.total and f.total:match("^%-?%d+"))
  if it.ac then it.stats.armor = it.ac end
  it.etched = ((f.effects or "") .. (f.affects or "")):find("etched") and 1 or 0
  if (f["weapon type"] or f["max damage"]) then
    it.weapon = f["weapon type"]
    it.damage = U.trim((f["max damage"] or "") .. (f["damage type"] and (" " .. f["damage type"]) or ""))
  end
  local rk, rv = (f.stat or ""):match("^(.-)%s*%((%-?%d+)%)")
  if rk then add(it.stats, stat_name(rk), tonumber(rv)) end
  return it
end

-- Generic lore parser for other layouts; Erion's own layout goes to I.parse_erion. Raw text is kept for re-parsing.
function I.parse_lore(lines)
  local text = table.concat(lines, "\n")
  if text:find("\n%s*Names%s+:") or text:find("\n%s*Vnum%s+:") or text:find("^%s*Names%s+:") then
    return I.parse_erion(lines)
  end
  local it = { stats = {}, flags = "" }
  it.name = text:match("[Oo]bject '(.-)'") or text:match("\n?%s*[Nn]ame:%s*([^\n]-)%s*\n") or nil
  if not it.name then
    for _, l in ipairs(lines) do
      local t = U.trim(l)
      if t ~= "" and not t:find(":") then it.name = t; break end
    end
  end
  local lvl, wlvl = text:match("[Ll]evel:?%s*(%d+)%s*%((%d+)%)")
  it.level = U.int(lvl) or U.int(text:match("[Ll]evel:?%s*(%d+)"))
  it.wear_level = U.int(wlvl) or it.level
  it.type = text:match("is type (%a+)") or text:match("[Tt]ype:%s*(%a[%a ]-)%s%s") or text:match("[Tt]ype:%s*(%a+)")
  it.slot = text:match("[Ww]ear%a*:%s*([^\n]-)%s*\n") or text:match("[Ss]lot:%s*([^\n]-)%s*\n") or text:match("[Ww]orn on:?%s*([^\n]-)%s*\n")
  it.flags = text:match("[Ff]lags:%s*([^\n]+)") or text:match("extra flags ([^\n%.]+)") or ""
  for _, l in ipairs(lines) do
    -- "Affects constitution by 5." / "Modifies hitpoints by 20"
    for k, v in l:gmatch("[Aa]ffects ([%a_ ]-) by ([+-]?%d+)") do add(it.stats, stat_name(k), U.num(v)) end
    for k, v in l:gmatch("[Mm]odifies ([%a_ ]-) by ([+-]?%d+)") do add(it.stats, stat_name(k), U.num(v)) end
    -- "Constitution: +5   Magicroll: 10" (one or more pairs on a line)
    for seg in (l .. "  "):gmatch("(.-)%s%s+") do
      local k, v = seg:match("^%s*([%a][%a_ ]-)%s*:%s*([+-]?[%d,]+)%%?%s*$")
      if k and not U.lower(k):find("level") and not U.lower(k):find("weight") and not U.lower(k):find("value")
        and not U.lower(k):find("timer") then
        add(it.stats, stat_name(k), U.num(v))
      end
    end
    -- "+5 constitution" / "-10 armor"
    for v, k in l:gmatch("([+-]%d+)%%?%s+([%a][%a_]+)") do add(it.stats, stat_name(k), U.num(v)) end
  end
  it.weight = U.num(text:match("[Ww]eight:?%s*([%d%.]+)"))
  it.value = U.int(text:match("[Vv]alue:?%s*([%d,]+)"))
  it.material = text:match("[Mm]aterial:?%s*([%a][%a%- ]-)%s*[\n,%.]") or text:match("made of ([%a][%a%- ]-)[%.,\n]")
  it.condition = text:match("[Cc]ondition:?%s*([^\n]-)%s*\n")
  it.keywords = text:match("[Kk]eywords?:?%s*'?([^'\n]+)'?")
  -- every "Field: value" pair, whatever the field (kept in item_fields)
  it.fields = {}
  for _, l in ipairs(lines) do
    for seg in (l .. "  "):gmatch("(.-)%s%s+") do
      local k, v = seg:match("^%s*([%a][%a%d_ %-/']-)%s*:%s*(.-)%s*$")
      if k and v and v ~= "" and #k <= 30 then it.fields[U.lower(U.trim(k))] = U.trim(v) end
    end
  end
  return it
end

function I.weights()
  local w = {}
  for k, v in pairs(I.WEIGHTS) do w[k] = v end
  local custom = U.unjson(EK.settings.get("eq.weights") or "")
  if type(custom) == "table" then for k, v in pairs(custom) do w[U.lower(k)] = tonumber(v) end end
  return w
end

function I.score(stats)
  local w = I.weights()
  local s = 0
  for k, v in pairs(stats or {}) do
    local weight = w[k]
    if weight == nil and k:find("^res") then weight = 0.3 end
    s = s + (weight or 0) * v
  end
  return math.floor(s * 10 + 0.5) / 10
end

function I.save(it, raw, source)
  if not it.name or it.name == "" or it.name:find("^%[") or it.name:find("^=+$") then return nil end
  local id = U.hash(it.name .. "\0" .. raw)
  local now = U.now()
  it.score = I.score(it.stats)
  EK.db.upsert("items", { id = id, name = it.name, level = it.level, wear_level = it.wear_level, type = it.type,
    slot = it.slot, flags = it.flags, stats = U.json(it.stats), score = it.score, raw = raw, source = source,
    first_seen = now, last_seen = now, times_seen = 1, char = EK.state.char, kw = it.kw, location = it.location,
    count = it.count, weight = it.weight, value = it.value, material = it.material, condition = it.condition,
    keywords = it.keywords, lore_cmd = it.lore_cmd, vnum = it.vnum, currency = it.currency, ac = it.ac,
    spells = it.spells, lasts = it.lasts, weapon = it.weapon, damage = it.damage, rune_slots = it.rune_slots,
    owner = it.owner, etched = it.etched },
    { "id" }, "last_seen = excluded.last_seen, times_seen = times_seen + 1, stats = excluded.stats, score = excluded.score, " ..
    "kw = coalesce(excluded.kw, kw), location = coalesce(excluded.location, location), count = coalesce(excluded.count, count), " ..
    "weight = excluded.weight, value = excluded.value, material = excluded.material, condition = excluded.condition, " ..
    "keywords = excluded.keywords, lore_cmd = coalesce(excluded.lore_cmd, lore_cmd), level = excluded.level, " ..
    "wear_level = excluded.wear_level, type = excluded.type, slot = coalesce(excluded.slot, slot), flags = excluded.flags, " ..
    "vnum = excluded.vnum, currency = excluded.currency, ac = excluded.ac, spells = excluded.spells, " ..
    "lasts = excluded.lasts, weapon = excluded.weapon, damage = excluded.damage, rune_slots = excluded.rune_slots, " ..
    "owner = excluded.owner, etched = excluded.etched")
  for k, v in pairs(it.stats) do
    EK.db.upsert("item_stats", { item = id, stat = k, value = v }, { "item", "stat" }, "value = excluded.value")
  end
  for k, v in pairs(it.fields or {}) do
    EK.db.upsert("item_fields", { item = id, field = k, value = v }, { "item", "field" }, "value = excluded.value")
  end
  return id
end

function I.show(it)
  local parts = {}
  for _, k in ipairs(U.keys(it.stats)) do parts[#parts + 1] = k .. " " .. it.stats[k] end
  EK.echo(string.format("Item: %s  L%s  score %s  %s", it.name or "?", it.level or "?", it.score or I.score(it.stats),
    #parts > 0 and table.concat(parts, ", ") or "(no stats recognised; raw text saved)"), "green")
end

-- 'compare' prints the lore of two items one after the other; split on a blank line or a repeated header.
local function split_compare(lines)
  local a, b, cur = {}, {}, nil
  cur = a
  for _, l in ipairs(lines) do
    if U.trim(l) == "" and #a > 0 and cur == a then cur = b else cur[#cur + 1] = l end
  end
  return a, b
end

-- live: "There is only 1 item with the keyword 'arrow' in your inventory." for lore 2.arrow
local NOT_FOUND = { "don't have", "do not have", "not carrying", "can't find", "cannot find", "don't see",
                    "nothing like that", "not here", "there is only", "there are only", "with the keyword" }

function I.on_lore(lines, cap)
  local it = I.parse_lore(lines)
  -- not an answer to the lore at all (a channel line with its own prompt): wait for the real one
  local low = U.lower(table.concat(lines, "\n"))
  local lorelike = (it.fields and it.fields.short) or low:find("object '", 1, true) or low:find("affects ", 1, true)
    or low:find("modifies ", 1, true) or low:find("^%s*huh")
  if not lorelike then
    for _, p in ipairs(NOT_FOUND) do if low:find(p, 1, true) then lorelike = true; break end end
  end
  if not lorelike then return "again" end
  if I.loring and I.lore_answer(lines, it) then return end
  if I.save(it, table.concat(lines, "\n"), cap.kind) then I.show(it) end
end

function I.on_compare(lines, cap)
  local a, b = split_compare(lines)
  local ia, ib = I.parse_lore(a), I.parse_lore(b)
  I.save(ia, table.concat(a, "\n"), "compare")
  if #b > 0 then I.save(ib, table.concat(b, "\n"), "compare") end
  ia.score, ib.score = I.score(ia.stats), I.score(ib.stats)
  if #b > 0 then
    local d = ia.score - ib.score
    EK.echo(string.format("Compare: %s (%s)  vs  %s (%s)  ->  %s by %.1f", ia.name or "?", ia.score, ib.name or "?", ib.score,
      d >= 0 and (ia.name or "first") or (ib.name or "second"), math.abs(d)), "green")
  end
end

-- One item line of Erion's eq / inventory (seen live):
--   "{ Hands           } (G) a pair of spiked gauntlets (20)"   "( 3) (G) a box o' fish (15)"
--   "     a bright pink ribbon [etched] (17)"                  "{ Eyes            } <nothing>"
-- -> { name, level, flags, count, etched }
function I.parse_item_line(rest)
  local t = U.trim(rest or "")
  if t == "" or t:find("^<nothing>") then return nil end
  local count = tonumber(t:match("^%(%s*(%d+)%)"))
  t = t:gsub("^%(%s*%d+%)%s*", "")
  local flags = {}
  while true do
    local f = t:match("^%((%u)%)")
    if not f then break end
    flags[#flags + 1] = f
    t = t:sub(4)
  end
  t = U.trim(t)
  local lvl = tonumber(t:match("%((%d+)%)%s*$"))
  t = U.trim(t:gsub("%s*%(%d+%)%s*$", ""))
  local etched = t:find("%[etched%]") ~= nil
  t = U.trim(t:gsub("%s*%[etched%]", ""))
  t = U.trim(t:gsub("%s*%[[^%]]*%]%s*$", ""))     -- live: "a wooden arrow [100] (30)": the arrows left
  if t == "" then return nil end
  return { name = t, level = lvl, flags = table.concat(flags), count = count or 1, etched = etched }
end

function I.on_eq(lines)
  local slots = {}
  for _, l in ipairs(lines) do
    local slot, rest = l:match("^%s*{%s*(.-)%s*}%s*(.-)%s*$")
    if not slot then slot, rest = l:match("^%s*<([^>]+)>%s+(.-)%s*$") end
    if slot then
      local it = I.parse_item_line(rest)
      slots[#slots + 1] = { slot = U.trim(slot), item = it and it.name or nil, level = it and it.level, flags = it and it.flags,
                            etched = it and it.etched }
    end
  end
  if #slots == 0 then return end
  EK.db.insert("eq_snapshots", { ts = U.now(), char = EK.state.char, slots = U.json(slots), raw = table.concat(lines, "\n") })
  I.worn = slots
  I.worn_ts = U.now()
  local n = 0
  for _, s in ipairs(slots) do if s.item then n = n + 1 end end
  do EK.echo(string.format("Equipment snapshot saved (%d of %d slots used).", n, #slots)) end
  if I.loring and I.loring.stage == "eq" then I.lore_step() end
end

-- A capture that ends before Erion's answer is not an inventory (live: 'inventory' sent while "Cast energy drain on
-- whom?" was on screen took "You consume the corpse..." and its prompt as the answer; the pills read as 0 and cull
-- bought 6 more for 3300 gold while 6 were in the pack). Without "You are carrying" nothing is changed, and a pass or
-- lore waiting on it asks again once.
local function inventory_header(lines)
  for _, l in ipairs(lines or {}) do
    if l:find("^You are carrying") or l:find("^You are not carrying") or l:find("^You aren't carrying") then return true end
  end
  return false
end

function I.on_inventory(lines)
  if not inventory_header(lines) then
    EK.events.record("inventory_misread", tostring(#(lines or {})), U.trim((lines or {})[1] or ""):sub(1, 80))
    local waiting = I.loring and I.loring.stage == "inv"
    if waiting and U.now() - (I.inv_retry or 0) > 3 then
      I.inv_retry = U.now()
      azmud.after(1, function() azmud.send("inventory") end)
    end
    return
  end
  local items = {}
  local started = false
  for _, l in ipairs(lines) do
    if l:find("^You are carrying") then started = true
    elseif started and (U.trim(l) == "" or l:find("^%a[%a ]-%s*:")) then started = false
    elseif started then
      local it = I.parse_item_line(l)
      if it then items[#items + 1] = it end
    end
  end
  I.carried = items
  EK.emit("inventory", items)
  -- "Carrying : 94/183 items, 173/144 pounds" (live: over the limit after a change of gear)
  for _, l in ipairs(lines) do
    local w, mw = l:match("items,%s*(%d+)/(%d+) pounds")
    if w then I.weight, I.max_weight = tonumber(w), tonumber(mw) end
    local ni, mi = l:match("Carrying%s*:%s*(%d+)/(%d+) items")
    if mi then I.max_items, I.carry_count = tonumber(mi), tonumber(ni) end
  end

  if I.loring and I.loring.stage == "inv" then I.lore_step() end
end

-- keywords to try for an item name, most likely first: the last word, then the word before "of"/"for", then the rest
local SKIP = { a = true, an = true, the = true, of = true, ["for"] = true, pair = true, set = true, ["o'"] = true,
               two = true, some = true, ["and"] = true }
function I.keywords(name)
  local words = {}
  for w in U.lower(name):gsub("'s%f[%A]", ""):gmatch("[%a%-]+") do words[#words + 1] = w end
  local out, seen = {}, {}
  local function add(w) if w and #w >= 3 and not SKIP[w] and not seen[w] then seen[w] = true; out[#out + 1] = w end end
  add(words[#words])
  local low = " " .. U.lower(name) .. " "
  local before = low:match("([%a%-]+) of ") or low:match("([%a%-]+) for ")
  add(before)
  for i = #words, 1, -1 do add(words[i]) end
  return out
end

-- the words Erion answers to for an item: its lore's Names when the database has them, else the words of its name
-- (a "green mountain climbing bag" answers to "bag", and so do the pets' "bag of Bramber's belongings")
I.names_cache = I.names_cache or { ts = 0, t = {} }
function I.names_of(name, etched)
  local C = I.names_cache
  if U.now() - C.ts > 5 then C.ts, C.t = U.now(), {} end
  local key = tostring(name) .. "|" .. (etched and "1" or "0")
  if C.t[key] then return C.t[key] end
  local r = I.info(name, etched)
  local src = (r and r.keywords and U.trim(r.keywords) ~= "") and r.keywords or U.lower(name or ""):gsub("'s%f[%A]", "")
  local out = {}
  for w in U.lower(src):gmatch("[%a%-']+") do out[w] = true end
  C.t[key] = out
  return out
end

-- 'N.word' for copy k of list[i], Erion counting items in list order (your inventory, then your equipment): the word
-- the fewest items before it answer to (live: '1.belongings' reached another pet's bag once one was gone)
function I.ref_in(list, i, k)
  local it = list[i]
  local own = I.names_of(it.name, it.etched)
  local cands, seen = {}, {}
  for _, w in ipairs(I.keywords(it.name)) do if own[w] and not seen[w] then seen[w] = true; cands[#cands + 1] = w end end
  local rest = {}
  for w in pairs(own) do if not seen[w] and #w >= 3 and not SKIP[w] then rest[#rest + 1] = w end end
  table.sort(rest)
  for _, w in ipairs(rest) do cands[#cands + 1] = w end
  if #cands == 0 then cands = I.keywords(it.name) end
  if #cands == 0 then cands = { "item" } end
  local best, bn
  for _, w in ipairs(cands) do
    local n = 0
    for j = 1, i - 1 do
      local o = list[j]
      if I.names_of(o.name, o.etched)[w] then n = n + (o.count or 1) end
    end
    if not best or n < bn then best, bn = w, n end
  end
  return (bn + (k or 1)) .. "." .. best
end

-- your inventory then your equipment, as Erion counts them for 'N.word'
function I.reach_list()
  local list = {}
  for _, it in ipairs(I.carried or {}) do list[#list + 1] = it end
  for _, s in ipairs(I.worn or {}) do
    if s.item then list[#list + 1] = { name = s.item, etched = s.etched, count = 1, worn = s.slot } end
  end
  return list
end

-- 'ek loreall': lore every item you wear and carry (eq, then inventory, then one lore at a time). Erion's command is
-- tried as 'lore' first and 'identify' if Erion does not know it; an item the keyword does not find gets its next
-- likely keyword. Everything is stored (items, item_stats, item_fields; raw text in captures).
function I.lore_all(opts)
  opts = opts or {}
  I.worn, I.carried = nil, nil
  I.loring = { stage = "eq", list = {}, i = 0, cmd = U.lower(EK.settings.get("items.lore_cmd") or "lore"), ts = U.now(),
               only_unknown = opts.only_unknown, done = opts.done, label = opts.label or "loreall" }
  EK.echo((opts.label or "loreall") .. ": reading your equipment, inventory and containers first.", "cyan")
  if EK.assist and EK.assist.reading then EK.assist.reading(600) end
  azmud.send("eq")
end

-- 'look in <container>': what a bag you carry holds (the kit could not see it before 0.9.44: live, 81 of 93 items
-- were in a climbing bag). Item lines read like the inventory's; each is lored as "lore <kw> <container>".
I.contents = I.contents or {}
function I.is_container(name, etched)
  local r = I.info(name, etched)
  local t = U.lower((r and r.type) or "")
  if t:find("^container") then return true end
  if r then return false end
  local low = U.lower(name or "")
  return (low:find("%f[%a]bag%f[%A]") or low:find("%f[%a]sack%f[%A]") or low:find("backpack")
    or low:find("%f[%a]pouch%f[%A]")) and true or false
end

function I.on_look_in(lines, cap)
  local L = I.loring
  if not (L and L.stage == "look" and L.curc) then return end
  local c = L.curc
  L.curc = nil
  local items = {}
  -- "A bag of salt is not a container." (live: it was read as an item called that)
  if U.lower(table.concat(lines, " ")):find("is not a container", 1, true) then
    EK.events.record("container_not", c.name, nil)
    I.contents[c.key or c.name] = {}
    EK.db.exec("DELETE FROM container_items WHERE container = " .. EK.db.q(c.key or c.name) .. " AND char = " .. EK.db.q(EK.state.char or "?"))
    return azmud.after(0.5, I.lore_step)
  end
  for _, l in ipairs(lines) do
    -- an empty container answers " Nothing." (live: 'lore nothing 3.belongings' four times)
    if not l:find(":%s*$") and not U.trim(l):find("^Nothing%.?$") then
      local it = I.parse_item_line(l)
      if it then items[#items + 1] = it end
    end
  end
  local key = c.key or c.name
  I.contents[key] = items
  for _, it in ipairs(items) do it.ckw, it.container = c.kw, c.name end
  -- kept: what each container held when last looked into
  EK.db.exec("DELETE FROM container_items WHERE container = " .. EK.db.q(key) .. " AND char = " .. EK.db.q(EK.state.char or "?"))
  local n = 0
  for i, it in ipairs(items) do
    n = n + (it.count or 1)
    EK.db.insert("container_items", { ts = U.now(), char = EK.state.char, container = key, ckw = c.kw, idx = i,
      name = it.name, count = it.count or 1, level = it.level, flags = it.flags, etched = it.etched and 1 or 0 })
    L.all[#L.all + 1] = { name = it.name, level = it.level, flags = it.flags, location = "in " .. key, count = it.count,
                          etched = it.etched, ckw = c.kw, container = key }
    -- a container inside a container is not opened (taking it out would renumber your bags): reported
    if I.is_container(it.name, it.etched) then I.nested[#I.nested + 1] = it.name .. " in " .. key end
  end
  EK.events.record("container_list", key, string.format("%d items: %s", n, table.concat(lines, " | ")):sub(1, 1500))
  azmud.after(0.5, I.lore_step)
end

function I.lore_step()
  local L = I.loring
  if not L then return end
  L.ts = U.now()
  if L.stage == "eq" then
    for _, s in ipairs(I.worn or {}) do
      if s.item then
        L.list[#L.list + 1] = { name = s.item, level = s.level, flags = s.flags, location = "worn", slot = s.slot, etched = s.etched }
      end
    end
    L.stage = "inv"
    azmud.send("inventory")
    return
  end
  if L.stage == "inv" then
    for _, it in ipairs(I.carried or {}) do
      L.list[#L.list + 1] = { name = it.name, level = it.level, flags = it.flags, location = "carried", count = it.count,
                              etched = it.etched }
    end
    -- the containers you carry are looked into (those the database knows as containers, and any with a container's name)
    L.all, L.cq = {}, {}
    for _, e in ipairs(L.list) do L.all[#L.all + 1] = e end
    I.contents, I.nested = {}, {}
    I.containers = {}                    -- the containers you carry or wear, with the word that reaches each (organize)
    -- three "a box o' fish" are 1.fish, 2.fish, 3.fish (live: only the first was looked into); the index counts every
    -- item before it that answers to the word (I.ref_in); a worn bag (a climbing bag on your back) is looked into too
    local list, nth = I.reach_list(), {}
    for i, it in ipairs(list) do
      if I.is_container(it.name, it.etched) then
        for k = 1, (it.count or 1) do
          nth[it.name] = (nth[it.name] or 0) + 1
          local key = it.name .. " #" .. nth[it.name]
          local ref = I.ref_in(list, i, k)
          L.cq[#L.cq + 1] = { name = it.name, kw = ref, key = key }
          I.containers[#I.containers + 1] = { name = it.name, kw = ref, key = key, etched = it.etched, worn = it.worn }
        end
      end
    end
    L.stage = "look"
  end
  if L.stage == "look" then
    local c = table.remove(L.cq, 1)
    if c then
      L.curc, L.ts = c, U.now()
      azmud.send("look in " .. c.kw)
      return
    end
    L.list = {}
    for _, e in ipairs(L.all) do
      if not (L.only_unknown and I.info(e.name, e.etched)) then L.list[#L.list + 1] = e end
    end
    for _, e in ipairs(L.list) do
      e.cands, e.c = I.candidates(e.name), 1
      if e.ckw then for _, cd in ipairs(e.cands) do cd.text = cd.text .. " " .. e.ckw end end
    end
    L.stage, L.i = "lore", 0
    EK.echo(string.format("%s: %d items to lore (of %d you wear, carry or keep in containers).", L.label or "loreall",
      #L.list, #L.all), "cyan")
  end
  L.i = L.i + 1
  local e = L.list[L.i]
  if not e then
    I.loring = nil
    if EK.assist and EK.assist.reading then EK.assist.reading(0) end
    if L.done then return L.done() end
    EK.echo("loreall: done. 'ek items' lists what was stored.", "cyan")
    EK.events.record("loreall_done", tostring(#L.list), nil)
    return
  end
  I.lore_send(e)
end

-- what to type for one item, in order: each likely keyword, then its 2. and 3. (a keyword can hit another item
-- first: live, 'lore sigil' answered a potion of sigil surge for the Wind Dancer Sigil)
function I.candidates(name)
  local out = {}
  for _, kw in ipairs(I.keywords(name)) do
    for n = 1, 3 do out[#out + 1] = { kw = kw, text = (n > 1 and (n .. ".") or "") .. kw } end
  end
  return out
end

function I.lore_send(e)
  local L = I.loring
  local c = e.cands[e.c]
  if not c then
    EK.events.record("lore_miss", e.name, nil)
    EK.echo("loreall: could not find a keyword for " .. e.name .. ".", "yellow")
    return I.lore_step()
  end
  e.kw = c.text
  e.sent = U.now()
  L.cur = e
  L.ts = U.now()
  azmud.send(L.cmd .. " " .. e.kw)
end

local function same_name(a, b)
  local function norm(s) return U.lower(U.trim(s or "")):gsub("%s+", " ") end
  return norm(a) == norm(b)
end

-- the answer to one lore of the run: found (stored), not found (next keyword), or the command unknown (identify)
function I.lore_answer(lines, it)
  local L = I.loring
  if not L or L.stage ~= "lore" or not L.cur then return false end
  local e = L.cur
  local text = U.lower(table.concat(lines, " "))
  if text:find("^%s*huh") and L.cmd == "lore" then
    L.cmd = "identify"
    EK.echo("loreall: 'lore' is not Erion's command here: using 'identify'.", "yellow")
    I.lore_send(e)
    return true
  end
  local missing = false
  for _, p in ipairs(NOT_FOUND) do if text:find(p, 1, true) then missing = true; break end end
  if missing then
    -- not found: higher numbers of this keyword will not be found either
    local kw = e.cands[e.c] and e.cands[e.c].kw
    repeat e.c = e.c + 1 until not e.cands[e.c] or e.cands[e.c].kw ~= kw
    I.lore_send(e)
    return true
  end
  -- another item answered (Erion's lore shows the item's short name), or its etched twin did
  if it and it.fields and it.fields.short and (not same_name(it.fields.short, e.name)
      or (e.etched ~= nil and it.etched ~= nil and (it.etched == 1) ~= (e.etched == true))) then
    e.c = e.c + 1
    I.lore_send(e)
    return true
  end
  if it then
    it.kw, it.count, it.lore_cmd = e.kw, e.count, L.cmd
    it.location = e.location == "worn" and e.slot and ("worn: " .. e.slot) or e.location
    it.slot = it.slot or e.slot
    if not it.level then it.level = e.level end
    it.name = (it.name and #it.name > 2 and not it.name:find("^=+$")) and it.name or e.name
  end
  azmud.after(0.8, I.lore_step)
  return false
end

function I.lore_tick()
  local L = I.loring
  if L and U.now() - (L.ts or 0) > 12 then
    EK.events.record("lore_timeout", L.stage .. ":" .. tostring(L.cur and L.cur.kw), nil)
    if L.stage == "lore" and L.cur then
      L.cur.c = L.cur.c + 1; I.lore_send(L.cur)
    elseif L.stage == "look" then
      if L.curc then EK.events.record("container_timeout", L.curc.name, nil) end
      L.curc = nil
      I.lore_step()
    elseif (L.stage == "eq" or L.stage == "inv") and not L["retried_" .. L.stage] then
      L["retried_" .. L.stage], L.ts = true, U.now()
      azmud.send(L.stage == "eq" and "eq" or "inventory")
    else
      I.lore_step()
    end
  end
end

-- ------------------------------------------------------------------ the plan: what to wear, keep and let go
-- I.plan judges what you wear and carry from the lores in the database: an item that scores better
-- (items.equip_margin) than the worst you wear in its slot, and one worth less than items.drop_below gold that has no
-- other use (I.useless). 'ek organize' and 'ek gearcheck' show it; you do it. Wear and drop count your inventory
-- before your equipment (live: belt, 2.belt carried, 3.belt worn), as lore does.

I.KEEP_TYPES = { container = true, food = true, drink = true, drinkcon = true, potion = true, pill = true, scroll = true,
  wand = true, staff = true, key = true, treasure = true, furniture = true, gem = true, map = true, boat = true,
  money = true, portal = true, sigil = true, rune = true, fountain = true, light = true }
I.KEEP_FLAGS = { keep = true, nodrop = true, noremove = true, redeemable = true, account_claimed = true,
  inventory_locked = true, meltdrop = true, quest = true, nopurge = true, nolocate = true }
I.SKILL_OF = { dagger = "dagger", staff = "staves", club = "club", sword = "sword", axe = "axe", mace = "mace",
  flail = "flail", whip = "whip", spear = "spear", polearm = "polearm", claw = "claw", exotic = "exotic" }

local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function letters(s) return (U.lower(s or ""):gsub("[^%a]", "")) end
local function first_slot(r) return r and r.slot and U.trim((r.slot:match("^[^,]+"))) or nil end

-- eq slot "Around Neck" takes what lore calls "neck"; "Primary Weapon" wield, "Held" hold, "Used as Light" light
-- lore says "floataround" (live: a conch shell), eq says "Floating Around"
I.FLOAT = { floataround = "floatingaround", floatnearby = "floatingnearby", floatabove = "floatingabove" }
function I.slot_fits(eq_slot, lore_slot)
  local e, l = letters(eq_slot), letters(lore_slot)
  if e == "" or l == "" then return false end
  l = I.FLOAT[l] or l
  if l == "wield" then return e == "primaryweapon" end
  if l == "hold" then return e == "held" end
  return e == l or e:sub(-#l) == l or e:sub(1, #l) == l
end

-- the lored row for an item name (an etched copy and a clean one are different rows)
function I.info(name, etched)
  if not name then return nil end
  local q = EK.db.q
  return EK.db.one("SELECT * FROM items WHERE name = " .. q(name) .. " AND vnum IS NOT NULL ORDER BY " ..
    "(coalesce(etched, 0) = " .. (etched and 1 or 0) .. ") DESC, last_seen DESC LIMIT 1")
end

local function level() return tonumber(EK.state.cur and EK.state.cur.level) or 999 end

local function skill_pct(weapon)
  local sk = I.SKILL_OF[U.lower(weapon or "")]
  if not sk then return 0 end
  if not EK.necro.listed then pcall(EK.necro.reparse_prac, true) end
  return tonumber((EK.necro.listed or {})[sk]) or 0
end
I.skill_pct = skill_pct
I.first_slot = first_slot

-- why an item can go, or nil when it stays
function I.useless(b, slots, bag, below, keepseen)
  local r = b.row
  if not r or not r.vnum then return nil, "not lored yet: its worth and stats are unknown" end   -- never lored: unknown
  if (b.flags or ""):find("K") then return nil, "flagged keep (K)" end                  -- (K) in your inventory
  if (r.currency or "gold") ~= "gold" then return nil, string.format("worth %s %s", tostring(r.value or "?"), tostring(r.currency)) end
  if not r.value then return nil, "its worth is unknown" end
  if r.value >= below then return nil, string.format("worth %s gold, at or above the %s-gold bar", tostring(r.value), tostring(below)) end
  for f in (r.flags or ""):gmatch("[^,;]+") do
    local fl = U.lower(U.trim(f))
    if I.KEEP_FLAGS[fl] then return nil, "flagged " .. fl end
  end
  local t = U.lower(r.type or ""):match("^(%a+)") or ""
  if I.KEEP_TYPES[t] then
    -- furniture a mob dropped (live: a three person toboggan, 15 pounds, 32 gold) goes when you carry more than
    -- Erion lets you: every kill's loot was refused for weight. Furniture you did not loot stays.
    if t == "furniture" and I.weight and I.max_weight and I.weight > I.max_weight and (tonumber(r.weight) or 0) >= 5
       and EK.db.one("SELECT 1 AS x FROM loot WHERE item = " .. EK.db.q(b.name) .. " LIMIT 1") then
      return string.format("%s gold, looted furniture, %s pounds, and you carry %d of %d", r.value, tostring(r.weight),
        I.weight, I.max_weight)
    end
    return nil, "kept by its type: " .. t
  end
  local ls = first_slot(r)
  if ls == "wield" then
    -- one weapon that scores better than the one you wield and is still above your level stays for later
    -- (live: Bearwolf's Morningstar, level 45, +3 con +2 int, against a dagger with +1 dex)
    local wornw
    for _, s in ipairs(slots) do
      if I.slot_fits(s.slot, "wield") and s.row then wornw = s.row.score or 0 end
    end
    if keepseen and (r.wear_level or r.level or 0) > level() and (r.score or 0) > (wornw or 0)
       and not keepseen[b.name] then
      keepseen[b.name] = true
      return nil, string.format("a weapon that beats yours (score %s vs %s) once you reach level %s", tostring(r.score or 0),
        tostring(wornw or 0), tostring(r.wear_level or r.level))
    end
    if skill_pct(r.weapon) > 0 then
      -- the best weapon of each type you have the skill for stays (staffcrack wants a staff)
      local best, bscore = nil, -1e9
      for _, s in ipairs(slots) do
        if s.row and s.row.weapon == r.weapon and (s.row.score or 0) > bscore then best, bscore = s, s.row.score or 0 end
      end
      for _, o in ipairs(bag) do
        if o.row and o.row.weapon == r.weapon and not o.used and (o.row.score or 0) > bscore then best, bscore = o, o.row.score or 0 end
      end
      if best == b then return nil, string.format("your best %s (you have the skill)", tostring(r.weapon)) end
      return string.format("%s gold, a spare %s", r.value, tostring(r.weapon))
    end
    return string.format("%s gold, a %s (no skill for it)", r.value, tostring(r.weapon or "weapon"))
  end
  if ls then
    local worst
    for _, s in ipairs(slots) do
      if I.slot_fits(s.slot, ls) then
        if not s.name then return nil, "fits a slot you leave empty (" .. tostring(s.slot) .. ")" end   -- a free slot it could fill later
        if not (s.row and s.row.score) then return nil, "what you wear on " .. tostring(s.slot) .. " is not lored: no comparison" end
        if not worst or s.row.score < worst then worst = s.row.score end
      end
    end
    if not worst then return nil, "no slot of yours takes it (" .. tostring(ls) .. ")" end
    if (r.score or 0) > worst then                                  -- better than something you wear (level, say)
      local need = r.wear_level or r.level
      return nil, string.format("scores %s, more than your %s piece (%s)%s", tostring(r.score or 0), tostring(ls), tostring(worst),
        need and need > level() and string.format(": wear it at level %d", need) or "")
    end
    return string.format("%s gold, score %s, no better than what you wear (%s)", r.value, r.score or 0, worst)
  end
  if t == "trash" then return string.format("%s gold, trash", r.value) end
  return nil, "not gear and not trash (" .. (t ~= "" and t or "type unknown") .. ")"
end

-- the plan: wear actions (best first), then drops. new: names that may be worn / dropped (nil = all)
function I.plan(worn, carried, new, below_min)
  local margin = tonumber(S("items.equip_margin")) or 0.5
  local below = tonumber(S("items.drop_below")) or 30
  if below_min then below = math.max(below, below_min) end
  -- nearly full (live: 186 of 234 pounds, 109 of 183 items): useless things worth more go too; selling them would
  -- take cull out of its zone for a few hundred gold (you carry tens of thousands)
  local n = 0
  for _, c in ipairs(carried or {}) do n = n + (c.count or 1) end
  if (I.weight and I.max_weight and I.weight >= 0.85 * I.max_weight) or (I.max_items and n >= 0.9 * I.max_items) then
    below = math.max(below, tonumber(S("items.drop_heavy")) or 2000)
  end
  local slots, bag, acts = {}, {}, {}
  for _, s in ipairs(worn or {}) do
    slots[#slots + 1] = { slot = s.slot, name = s.item, etched = s.etched, row = s.item and I.info(s.item, s.etched) }
  end
  for _, c in ipairs(carried or {}) do
    local row = I.info(c.name, c.etched)
    for _ = 1, (c.count or 1) do bag[#bag + 1] = { name = c.name, etched = c.etched, flags = c.flags, row = row } end
  end
  local function allowed(b) return not new or new[b.name] or b.removed end
  if on("items.equip") then
    local cands = {}
    for _, b in ipairs(bag) do
      local r = b.row
      -- a light that burns down and is worth questpoints (Beacon of Faith: 25 qp, redeemable) is not used up
      local burns = r and r.lasts and ((r.currency or "") == "questpoints" or (r.flags or ""):find("redeemable"))
      if allowed(b) and r and first_slot(r) and r.score and not burns and (r.wear_level or r.level or 0) <= level() then
        cands[#cands + 1] = b
      end
    end
    table.sort(cands, function(a, b) return a.row.score > b.row.score end)
    for _, b in ipairs(cands) do
      local ls, fit = first_slot(b.row), {}
      for _, s in ipairs(slots) do if I.slot_fits(s.slot, ls) then fit[#fit + 1] = s end end
      local target
      for _, s in ipairs(fit) do if not s.name then target = s; break end end
      if not target then
        for _, s in ipairs(fit) do
          if s.row and s.row.score and (not target or s.row.score < target.row.score) then target = s end
        end
        if target and b.row.score <= target.row.score + margin then target = nil end
      end
      if target and ls == "wield" then
        -- a weapon only replaces one of its own type (dagger for dagger), or fills an empty hand you have the skill for
        local cur = target.row
        if target.name then
          if not (cur and cur.weapon and cur.weapon == b.row.weapon) then target = nil end
        elseif skill_pct(b.row.weapon) <= 0 then
          target = nil
        end
      end
      if target then
        acts[#acts + 1] = { op = "wear", name = b.name, etched = b.etched, slot = target.slot, was = target.name,
                            was_etched = target.etched, pair = #fit > 1, score = b.row.score,
                            was_score = target.row and target.row.score }
        if target.name then bag[#bag + 1] = { name = target.name, etched = target.etched, row = target.row, removed = true } end
        target.name, target.etched, target.row = b.name, b.etched, b.row
        b.used = true
      end
    end
  end
  local kept = {}
  if not on("items.drop") then
    for _, b in ipairs(bag) do if not b.used and allowed(b) then kept[#kept + 1] = { name = b.name, etched = b.etched, why = "items.drop is off" } end end
  end
  if on("items.drop") then
    local keepseen = {}
    local petweapons = EK.db.one("SELECT v FROM meta WHERE k = 'petweapons'")
    petweapons = petweapons and petweapons.v == "yes"
    for _, b in ipairs(bag) do
      if not b.used and allowed(b) then
        local why, keep = I.useless(b, slots, bag, below, keepseen)
        if not why then kept[#kept + 1] = { name = b.name, etched = b.etched, why = keep or "kept" } end
        if why then
          -- armor you have no use for goes to a pet first (items.pets; help give: give <object> <id>.pet). Live: a
          -- sheep in a ribbon and a shirt has 545 hp and hits for 73-82, the others 540 and 72-80. Weapons do not,
          -- until one pet has shown that a weapon does not lower its own damage (meta petweapons = yes).
          local ls = first_slot(b.row)
          local t = U.lower(b.row and b.row.type or "")
          local op = (on("items.pets") and ls and not (I.pet_refused or {})[b.name]
                      and (t == "armor" or t == "clothing" or t == "accessory" or t == "jewelry"
                           or (t == "weapon" and petweapons))) and "pet" or "drop"
          acts[#acts + 1] = { op = op, name = b.name, etched = b.etched, why = why, slot = ls }
          b.used = true
        end
      end
    end
  end
  -- kept: every piece not worn and not let go, each with why it stays
  return acts, slots, kept
end



local NOTFOUND = NOT_FOUND


function I.on_itemcmd(lines, cap)
  local cmd = U.lower(cap and cap.command or "")
  if cmd:find("corpse", 1, true) and EK.pets and EK.pets.on_drop_answer then return EK.pets.on_drop_answer(lines, cap) end
  local first = ""
  for _, l in ipairs(lines) do if U.trim(l) ~= "" then first = U.trim(l); break end end
  if first:find("^%[") then return "again" end                       -- a channel line, not the answer
  local op = cmd:match("^(%a+)") or "?"
  I.answers_seen = I.answers_seen or {}
  local key = op .. ":" .. U.lower(first):gsub("%d+", "#")
  if not I.answers_seen[key] then I.answers_seen[key] = true; EK.events.record("item_answer", op, first) end
end


-- What an item is worth on a pet. Live (level 42 roster): a shirt with +5 hp gave its sheep 587 hp against 582, a
-- ribbon with +4 damroll 77-86 damage against 75-84; items with con, str, dex or armor alone changed no number.
function I.pet_score(row)
  if not row then return 0 end
  local st = {}
  local js = row.stats and U.unjson(row.stats)
  if type(js) == "table" and next(js) then
    for k, v in pairs(js) do st[k] = tonumber(v) or 0 end
  elseif row.id then
    for _, r in ipairs(EK.db.query("SELECT stat, value FROM item_stats WHERE item = " .. string.format("%.0f", tonumber(row.id))) or {}) do
      st[r.stat] = tonumber(r.value) or 0
    end
  end
  -- pets fight in melee: hp, damage and hit rolls, strength, dexterity, constitution and armor count (0.9.45; before it
  -- counted hp, damroll and armor/100 only, and the caps, scales and wings in your bag all came to 0)
  return (st.hitpoints or 0) + 10 * (st.damroll or 0) + 5 * (st.hitroll or 0) + 3 * (st.strength or 0)
    + 2 * (st.dexterity or 0) + 3 * (st.constitution or 0) + 0.2 * (st.armor or 0)
end

-- the pet for an item: alive, not in Limbo, nothing the kit gave it in that slot yet, highest level first. When
-- every pet has something there: the pet whose piece is worth least on a pet, if this one is worth more (its
-- second value: the name of the piece to take off first)
-- the level a wearer needs (the item's own, or what Erion said when a pet could not: "A skeletal mage must be level
-- 90 to use a Gold Chain.", live)
function I.need_level(row)
  if not row then return nil end
  local n = tonumber(row.level)
  local m = row.name and EK.db.one("SELECT v FROM meta WHERE k = " .. EK.db.q("itemneed:" .. U.lower(row.name)))
  local mn = m and tonumber(m.v)
  if mn and (not n or mn > n) then n = mn end
  return n
end





-- ------------------------------------------------------------------ ek gearcheck: lored? the best worn?
-- Every item worn, carried or in a container lored, then whether what you and your pets wear is the best you own.
-- Lores only what the database lacks (containers looked into), then reports; it changes nothing (an upgrade in a
-- container: get it out first, the report says which). A pet's own gear is only known as far as you gave it (Erion
-- shows no pet eq).
function I.gearcheck()
  if I.loring then EK.warn("gearcheck: busy (a lore run is going)."); return end
  I.lore_all({ only_unknown = true, label = "gearcheck", done = function() azmud.after(0.5, I.gearcheck_report) end })
end

-- everything you own that is not worn: carried, and in each container (with the keyword that reaches it: 2.box)
function I.owned()
  local out = {}
  for _, c in ipairs(I.carried or {}) do
    out[#out + 1] = { name = c.name, etched = c.etched, flags = c.flags, count = c.count or 1, level = c.level }
  end
  for key, items in pairs(I.contents or {}) do
    for _, it in ipairs(items) do
      out[#out + 1] = { name = it.name, etched = it.etched, flags = it.flags, count = it.count or 1, level = it.level,
                        container = key, ckw = it.ckw }
    end
  end
  return out
end

local function kept_item(c, r)
  if (c.flags or ""):find("K", 1, true) then return true end
  for f in (r.flags or ""):gmatch("[^,;]+") do if I.KEEP_FLAGS[U.lower(U.trim(f))] then return true end end
  local t = U.lower(r.type or ""):match("^(%a+)") or ""
  return I.KEEP_TYPES[t] ~= nil
end
I.kept_item = kept_item

-- The pets' plan (shared by 'ek petgear' and 'ek gearcheck'): for each pet id, the best spare per slot the kit has
-- not filled on it, from what you own and will not wear (wear = names the item plan wears). Returns the acts, the
-- reasons the rest were left out, and the leftover counts by name.
function I.pet_assign(ids, owned, wear)
  local weapons = EK.db.one("SELECT v FROM meta WHERE k = 'petweapons'")
  weapons = weapons and U.lower(tostring(weapons.v)) == "yes"
  local slots = {}
  for _, w in ipairs(I.worn or {}) do slots[#slots + 1] = { slot = w.slot, name = w.item, row = w.item and I.info(w.item, w.etched) } end
  local function yours(r, ls)
    local worst
    for _, sl in ipairs(slots) do
      if I.slot_fits(sl.slot, ls) then
        if not sl.name then return true end
        if not (sl.row and sl.row.score) then return true end
        if not worst or sl.row.score < worst then worst = sl.row.score end
      end
    end
    return worst ~= nil and (r.score or 0) > worst
  end
  local cands, out = {}, {}
  for _, c in ipairs(owned) do
    local r = I.info(c.name, c.etched)
    local slot = first_slot(r)
    local t = U.lower((r and r.type) or "")
    local why
    if not (r and r.vnum) then why = "not lored"
    elseif not slot or slot == "" or slot == "take" then why = "not worn"
    elseif wear[c.name] then why = "you will wear it"
    elseif (I.pet_refused or {})[c.name] then why = "a pet refused it"
    elseif kept_item(c, r) then why = "kept"
    elseif yours(r, slot) then why = "better for you"
    elseif not weapons and (slot == "wield" or t:find("weapon") or r.weapon) then why = "a weapon (pets: not proven)"
    elseif I.pet_score(r) <= 0 then why = "nothing for a pet"
    end
    if why then out[c.name] = why
    else
      cands[#cands + 1] = { name = c.name, etched = c.etched, slot = slot, score = I.pet_score(r), left = c.count or 1,
                            ckw = c.ckw, container = c.container }
    end
  end
  table.sort(cands, function(a, b) return a.score > b.score end)
  -- the strongest pets first (they live longest, so the gear does too): level, then id
  local lv = (EK.pets and EK.pets.levels) or {}
  local order = {}
  for _, id in ipairs(ids) do order[#order + 1] = id end
  table.sort(order, function(a, b)
    local la, lb = tonumber(lv[a]) or 0, tonumber(lv[b]) or 0
    if la ~= lb then return la > lb end
    return a < b
  end)
  ids = order
  local acts = {}
  for _, id in ipairs(ids) do
    local have = {}
    for sl in pairs((EK.pets.gear and EK.pets.gear[id]) or {}) do have[sl] = true end
    for _, c in ipairs(cands) do
      if c.left > 0 and not have[c.slot] then
        have[c.slot] = true
        c.left = c.left - 1
        acts[#acts + 1] = { op = "pet", name = c.name, etched = c.etched, slot = c.slot, pet = id, nodrop = true,
                            from = c.ckw, container = c.container, score = c.score,
                            why = string.format("pet score %.0f", c.score) }
      end
    end
  end
  local left = {}
  for _, c in ipairs(cands) do if c.left > 0 then left[c.name] = (left[c.name] or 0) + c.left end end
  return acts, out, left
end

-- Four buckets: 1. what you should wear, 2. what your pets should wear, 3. what has no use (sell or drop), 4. whether
-- the database has it all. Then, with items.gearcheck_act (on), 1 and 2 are done: an upgrade in a container is taken
-- out first and the piece it replaces goes back into that container; pets get theirs the same way. Bucket 3 is only
-- reported (worth gold to a shop; nothing is dropped).
function I.gearcheck_report()
  local out = {}
  local function add(l) out[#out + 1] = l end
  local owned = I.owned()
  local n_all, unl, seen = 0, {}, 0
  for _, w in ipairs(I.worn or {}) do
    if w.item then n_all = n_all + 1; if not I.info(w.item, w.etched) then unl[#unl + 1] = w.item .. " (worn)" end end
  end
  for _, c in ipairs(owned) do
    n_all = n_all + 1
    seen = seen + (c.count or 1)
    if not I.info(c.name, c.etched) then unl[#unl + 1] = c.name .. (c.container and (" (in " .. c.container .. ")") or " (carried)") end
  end
  -- 1. you
  local ok, acts = pcall(I.plan, I.worn, owned, nil)
  local wears, wear = {}, {}
  if ok then for _, a in ipairs(acts or {}) do if a.op == "wear" then wears[#wears + 1] = a; wear[a.name] = true end end end
  local where = {}
  for _, c in ipairs(owned) do if c.ckw and not where[c.name] then where[c.name] = c end end
  add(string.format("gearcheck 1, you: %s", #wears == 0 and "nothing you own scores higher than what you wear, slot by slot"
    or (#wears .. " upgrade" .. (#wears == 1 and "" or "s"))))
  for _, a in ipairs(wears) do
    local r, wr = I.info(a.name, a.etched), a.was and I.info(a.was)
    local w = where[a.name]
    add(string.format("  %s: %s (score %s) instead of %s (score %s)%s", tostring(a.slot), a.name, tostring(r and r.score),
      tostring(a.was or "nothing"), tostring(wr and wr.score), w and (" - in " .. w.container) or ""))
  end
  -- 2. pets
  local P = EK.pets
  local ids = {}
  for _, p in ipairs((P and P.live and P.live()) or {}) do ids[#ids + 1] = p.id end
  local pacts, why_not, left = I.pet_assign(ids, owned, wear)
  add(string.format("gearcheck 2, pets: %d piece%s to give", #pacts, #pacts == 1 and "" or "s"))
  for _, id in ipairs(ids) do
    local g = (P.gear and P.gear[id]) or {}
    local have, give = {}, {}
    for sl, it in pairs(g) do have[#have + 1] = sl .. ": " .. it end
    table.sort(have)
    for _, a in ipairs(pacts) do if a.pet == id then give[#give + 1] = a.slot .. ": " .. a.name .. " (" .. a.why .. ")" end end
    add(string.format("  pet %d %s (L%s): has %s; gets %s", id, tostring(P.names and P.names[id] or "?"),
      tostring(P.levels and P.levels[id] or "?"), #have > 0 and table.concat(have, ", ") or "nothing from the kit",
      #give > 0 and table.concat(give, ", ") or "nothing"))
  end
  -- 3. no use: not yours, not a pet's, not kept: the rest, with its worth
  local junk, given, counted = {}, {}, {}
  for _, a in ipairs(pacts) do given[a.name] = (given[a.name] or 0) + 1 end
  for _, c in ipairs(owned) do
    local r = I.info(c.name, c.etched)
    if r and r.vnum and not wear[c.name] and not kept_item(c, r) and not counted[c.name] then
      counted[c.name] = true
      local total = 0
      for _, o in ipairs(owned) do if o.name == c.name then total = total + (o.count or 1) end end
      local spare = total - (given[c.name] or 0)
      local reason = why_not[c.name]
      if reason == "better for you" or reason == "you will wear it" or reason == "not lored" then spare = 0 end
      if spare > 0 and (reason or (left[c.name] or 0) > 0) then
        junk[#junk + 1] = string.format("%s x%d (%s %s each; %s)", c.name, spare, tostring(r.value or "?"),
          tostring(r.currency or "gold"), reason or "more than the pets need")
      end
    end
  end
  table.sort(junk)
  add(string.format("gearcheck 3, no use: %s", #junk > 0 and table.concat(junk, "; ") or "nothing"))
  -- 4. data
  local unseen = I.carry_count and (I.carry_count - seen) or nil
  add(string.format("gearcheck 4, data: %d of %d item lines lored%s; Erion counts %s carried, %d seen%s%s; pet gear and " ..
    "container contents are kept in the database", n_all - #unl, n_all, #unl > 0 and (" (not: " .. table.concat(unl, ", ") .. ")") or "",
    tostring(I.carry_count or "?"), seen, (unseen and unseen > 0) and string.format(", %d not seen", unseen) or "",
    #(I.nested or {}) > 0 and (" - a container inside a container is not opened: " .. table.concat(I.nested, "; ")) or ""))
  for _, l in ipairs(out) do EK.echo(l, "cyan") end
  EK.events.record("gearcheck", string.format("%d/%d lored, %d upgrades, %d pet pieces, %d no use", n_all - #unl, n_all,
    #wears, #pacts, #junk), table.concat(out, "\n"):sub(1, 4000))
end






-- Re-reads every stored lore capture with the current parser (0.9.2: the first loreall stored Erion's lore under the
-- ===== banner as the name and without stats). Rows the old parser made are replaced; kw / location / count carry over.
function I.reparse()
  local db = EK.db
  local olds = db.query("SELECT id, raw, kw, location, count, lore_cmd FROM items WHERE name IS NULL OR name LIKE '====%'") or {}
  local by_raw = {}
  for _, r in ipairs(olds) do by_raw[r.raw] = r end
  local n = 0
  for _, c in ipairs(db.query("SELECT raw, command FROM captures WHERE kind = 'lore' ORDER BY id") or {}) do
    local it = I.parse_lore(U.split(c.raw or "", "\n", true))
    if it.fields and it.fields.short then
      local o = by_raw[c.raw]
      if o then it.kw, it.location, it.count, it.lore_cmd = o.kw, o.location, o.count, o.lore_cmd end
      it.kw = it.kw or U.lower(c.command or ""):match("^%S+%s+(.-)%s*$")
      if I.save(it, c.raw, "lore") then n = n + 1 end
    end
  end
  for _, r in ipairs(olds) do
    for _, sql in ipairs({ "DELETE FROM item_stats WHERE item = ", "DELETE FROM item_fields WHERE item = ",
                           "DELETE FROM items WHERE id = " }) do
      db.exec(sql .. db.q(r.id))
    end
  end
  db.flush()
  return n, #olds
end


function I.init()
  I.loring = nil
  if not EK.db.one("SELECT v FROM meta WHERE k = 'migr:lorejunk093'") then
    -- 0.9.2 stored a channel line that arrived in place of a lore answer as an item
    local ids = EK.db.query("SELECT id FROM items WHERE name LIKE '[%' AND vnum IS NULL") or {}
    for _, r in ipairs(ids) do
      for _, sql in ipairs({ "DELETE FROM item_stats WHERE item = ", "DELETE FROM item_fields WHERE item = ",
                             "DELETE FROM items WHERE id = " }) do
        EK.db.exec(sql .. EK.db.q(r.id))
      end
    end
    EK.db.upsert("meta", { k = "migr:lorejunk093", v = "1" }, { "k" }, "v = excluded.v")
  end
  if not EK.db.one("SELECT v FROM meta WHERE k = 'migr:lore092'") then
    local ok, n, old = pcall(I.reparse)
    if ok then EK.events.record("lore_reparse", tostring(n) .. " stored, " .. tostring(old) .. " old rows replaced", nil)
    else EK.warn("re-reading stored lore failed: " .. tostring(n)) end
    EK.db.upsert("meta", { k = "migr:lore092", v = "1" }, { "k" }, "v = excluded.v")
  end
  EK.capture.register("lore", I.on_lore, { "^lore%s", "^identify%s", "^id%s" })
  EK.capture.register("lookin", I.on_look_in, { "^look in " })
  EK.capture.register("itemcmd", I.on_itemcmd, { "^get [%w%.'%-]+ [%w%.'%-]+$", "^put [%w%.'%-]+ [%w%.'%-]+$", "^wear%s", "^wield%s", "^hold%s", "^remove%s", "^drop %d+%.",
    "^donate %d+%.", "^sacrifice %d+%.", "^sacrifice [%a%-']+$", "^unkeep %d+%.",
    "^give %d+%.[%a%-']+ %d+%.pet$", "^order %d+%.pet wear ", "^order %d+%.pet wield ", "^sigil replace all$" })
  I.loaded_at = U.now()
  EK.every("lore", 2, I.lore_tick)
  EK.capture.register("compare", I.on_compare, { "^compare%s" })
  EK.capture.register("eq", I.on_eq, { "^eq$", "^equ?i?p?m?e?n?t?$", "^equipment%s*$" })
  -- after a death Erion takes off everything: what to put back on, as one link
  EK.listen("died", function()
    azmud.after(4, function()
      local text = "you died: your gear is in your inventory"
      if EK.phrases and EK.phrases.link then EK.phrases.link(text .. " - 'wear all' (or your 'eqset wear <name>')", "wear all")
      else EK.echo(text .. ": 'wear all' (or 'eqset wear <name>').", "bold yellow") end
    end)
  end)
end
return I
