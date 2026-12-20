-- shops: what the shops you have seen sell that would make you or your pets stronger.
--
-- What the kit knows of a shop: its 'list' (shop_lists, shop_items: number, level, price) and each item's 'appraise'
-- (read like a lore: slot, stats, the kit's score; places.lua browses new shops by itself, places.appraise). An item
-- for sale is judged like your own spares (items.lua): for you, against the worst piece you wear in its slot (score,
-- items.equip_margin; a weapon only with its skill); for your pets, by what it adds to a pet in melee (I.pet_score)
-- against what the kit gave a pet of a high enough level in that slot.
--
--   in a shop        after its 'list' (yours or the kit's) and after each 'appraise' of yours: every item here that is
--                    an upgrade, said plainly, with the stats it adds and takes away, and the 'buy' to type
--   ek shops         every known item for sale that is an upgrade now, best first: what, for whom, slot, the gain in
--                    stats, price, its level, the shop with its 'mgo' room, zone and steps
--   ek shops later   upgrades that need a few more levels (up to shops.ahead, 10)
--   ek shops all [word]   everything known for sale (or whose name has the word), cheapest first
--   ek shops todo    shops with items not appraised yet (walk in and the kit appraises them)
--   at every level you gain: 'ek shops' by itself, in short (shops.levelup on)
-- Nothing is bought for you.
local Sh = EK.keep("shops")
local U = EK.util

local function now() return U.now() end
local function S(k) return EK.settings.get(k) end
local function on(k) return EK.settings.on(k) end
local function I() return EK.items end
local function cur() return EK.state.cur or {} end
local function level() return tonumber(cur().level) or 1 end

-- "[  3  50   1720 -- ] a bow made of fine oak         weapon" -> n, level, price, qty
function Sh.parse_line(line)
  local n, lv, price, qty = tostring(line or ""):match("^%[%s*(%d+)%s+(%d+)%s+(%d+)%s+([%d%-]+)%s*%]")
  return tonumber(n), tonumber(lv), tonumber(price), qty
end

local function stats_of(row)
  local st = {}
  if not row then return st end
  local js = row.stats and U.unjson(row.stats)
  if type(js) == "table" and next(js) then
    for k, v in pairs(js) do st[k] = tonumber(v) or 0 end
  elseif row.id then
    for _, r in ipairs(EK.db.query("SELECT stat, value FROM item_stats WHERE item = " .. string.format("%.0f", tonumber(row.id))) or {}) do
      st[r.stat] = tonumber(r.value) or 0
    end
  end
  return st
end

-- "+2 damroll, +15 hitpoints, -1 dexterity" (new against old)
function Sh.delta(new, old)
  local a, b = stats_of(new), stats_of(old)
  local keys, seen = {}, {}
  for k in pairs(a) do if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
  for k in pairs(b) do if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
  table.sort(keys)
  local plus, minus = {}, {}
  for _, k in ipairs(keys) do
    local d = (a[k] or 0) - (b[k] or 0)
    if d > 0 then plus[#plus + 1] = string.format("+%s %s", U.commas and d or d, k)
    elseif d < 0 then minus[#minus + 1] = string.format("%s %s", d, k) end
  end
  local out = {}
  for _, x in ipairs(plus) do out[#out + 1] = x end
  for _, x in ipairs(minus) do out[#out + 1] = x end
  return #out > 0 and table.concat(out, ", ") or "the same stats"
end

local function need_of(row, line_lv)
  local n = I().need_level and I().need_level(row) or nil
  n = n or tonumber(row and (row.wear_level or row.level)) or line_lv
  if line_lv and (not n or line_lv > n) then n = line_lv end
  return n
end

-- your worn pieces for a slot: { name, row, score } (the worst first), or nil when the slot is free
local function worn_for(slot)
  local list, free = {}, false
  for _, w in ipairs(I().worn or {}) do
    if I().slot_fits(w.slot, slot) then
      if not w.item then free = true
      else
        local r = I().info(w.item, w.etched)
        list[#list + 1] = { name = w.item, row = r, score = r and r.score or nil }
      end
    end
  end
  table.sort(list, function(x, y) return (x.score or -1e9) < (y.score or -1e9) end)
  return list, free
end

-- the verdict for one item: { you = {...} | nil, pet = {...} | nil, later = level | nil }
function Sh.judge(row, line_lv)
  if not row or not row.vnum then return nil end
  local slot = I().first_slot(row)
  if not slot or slot == "" or slot == "take" then return nil end
  local need = need_of(row, line_lv)
  local lv = level()
  local margin = tonumber(S("items.equip_margin")) or 0.5
  local out = { slot = slot, need = need }
  -- you
  local score = tonumber(row.score) or 0
  local weapon_ok = true
  if slot == "wield" and row.weapon then weapon_ok = (I().skill_pct and I().skill_pct(row.weapon) or 0) > 0 end
  if weapon_ok and score > 0 then
    local list, free = worn_for(slot)
    local worst = list[1]
    if free then
      out.you = { gain = score, over = nil, free = true }
    elseif worst and worst.score and score > worst.score + margin then
      out.you = { gain = score - worst.score, over = worst }
    elseif worst and not worst.score then
      out.unknown_worn = worst.name
    end
    if out.you and need and need > lv then out.later, out.you.later = need, true end
  end
  -- your pets: the strongest pet of a high enough level whose piece in this slot is worth less (or none)
  local P = EK.pets
  local weapons = EK.db.one("SELECT v FROM meta WHERE k = 'petweapons'")
  weapons = weapons and U.lower(tostring(weapons.v)) == "yes"
  local ps = I().pet_score(row)
  if P and P.live and ps > 0 and (weapons or not (slot == "wield" or row.weapon)) then
    local best
    for _, p in ipairs(P.live()) do
      -- a pet whose level the kit has not read is taken for yours (pets are raised at or under your level)
      local plv = tonumber(P.levels and P.levels[p.id]) or 0
      local eff = plv > 0 and plv or lv
      if not need or eff >= need then
        local old = P.gear and P.gear[p.id] and P.gear[p.id][slot]
        local os = old and I().pet_score(I().info(old)) or 0
        local gain = ps - os
        if gain >= 1 and (not best or gain > best.gain) then
          best = { gain = gain, pet = p.id, name = P.names and P.names[p.id], plv = plv, old = old, oldrow = old and I().info(old) }
        end
      end
    end
    out.pet = best
  end
  if not out.you and not out.pet and not out.later then return nil end
  return out
end

-- every item sold in one shop (or all shops): { vnum, n, lv, price, name, row, line, key }
function Sh.items(vnum, word)
  local where = {}
  if vnum then where[#where + 1] = "s.vnum = " .. tonumber(vnum) end
  if word and word ~= "" then where[#where + 1] = "lower(s.name) LIKE " .. EK.db.q("%" .. U.lower(word) .. "%") end
  local sql = "SELECT s.vnum, s.key, s.n, s.line, s.name, s.item, s.appraised, s.last_seen, l.room, l.area FROM shop_items s " ..
    "LEFT JOIN shop_lists l ON l.vnum = s.vnum " .. (#where > 0 and ("WHERE " .. table.concat(where, " AND ")) or "") ..
    " ORDER BY s.vnum, s.n"
  local out = {}
  for _, r in ipairs(EK.db.query(sql) or {}) do
    local n, lv, price = Sh.parse_line(r.line)
    local row = r.item and EK.db.one("SELECT * FROM items WHERE id = " .. string.format("%.0f", tonumber(r.item)))
    out[#out + 1] = { vnum = tonumber(r.vnum), n = n or tonumber(r.n), lv = lv, price = price, name = r.name, row = row,
                      line = r.line, key = r.key, room = r.room, area = r.area, appraised = r.appraised }
  end
  return out
end

-- steps from here to each shop room (one search, nearest first)
function Sh.steps(vnums)
  local here = EK.mapper and EK.mapper.here and EK.mapper.here.vnum
  local want, out = {}, {}
  for _, v in ipairs(vnums) do want[v] = true end
  if not here or not (EK.hunt and EK.hunt.path_to) then return out end
  if want[here] then out[here] = 0; want[here] = nil end
  local left = 0
  for _ in pairs(want) do left = left + 1 end
  for _ = 1, left do
    local to, dirs = EK.hunt.path_to(here, function(id) return want[id] == true end, 800)
    if not to then break end
    out[to] = #dirs
    want[to] = nil
  end
  return out
end

local function pet_text(p)
  return string.format("pet %d%s (L%s)", p.pet, p.name and (" " .. p.name) or "", tostring(p.plv > 0 and p.plv or "?"))
end

-- one item's verdict in words
function Sh.say(e, v, short)
  local gold = tonumber(cur().gold) or 0
  local afford = e.price and gold < e.price and string.format(" - you have %s gold", U.commas and U.commas(gold) or gold) or ""
  local price = e.price and string.format("%s gold", U.commas and U.commas(e.price) or e.price) or "price ?"
  local lines = {}
  if v.you then
    local over = v.you.over
    lines[#lines + 1] = string.format("%s for YOU: %s (#%s, %s, level %s) in %s - score %.1f %s%s%s",
      v.you.later and "LATER" or "BETTER", e.name, tostring(e.n or "?"), price, tostring(v.need or "?"), v.slot,
      tonumber(e.row.score) or 0, over and string.format("vs %.1f for your %s (+%.1f)", over.score or 0, over.name, v.you.gain)
        or "(the slot is empty)",
      short and "" or (": " .. Sh.delta(e.row, over and over.row)), afford)
  end
  if v.pet then
    lines[#lines + 1] = string.format("BETTER for %s: %s (#%s, %s, level %s) in %s - pet value %.0f vs %.0f %s%s%s",
      pet_text(v.pet), e.name, tostring(e.n or "?"), price, tostring(v.need or "?"), v.slot,
      I().pet_score(e.row), I().pet_score(v.pet.oldrow), v.pet.old and ("for its " .. v.pet.old) or "(nothing there)",
      short and "" or (": " .. Sh.delta(e.row, v.pet.oldrow)), afford)
  end
  return lines
end

-- in a shop: its upgrades, plainly
function Sh.here(vnum)
  if not on("shops.instore") then return end
  local items = Sh.items(vnum)
  local hits, todo = 0, 0
  local out = {}
  for _, e in ipairs(items) do
    if not e.appraised then todo = todo + 1
    else
      local v = Sh.judge(e.row, e.lv)
      if v and (v.you and not v.you.later or v.pet) then
        for _, l in ipairs(Sh.say(e, v)) do out[#out + 1] = l end
        out[#out + 1] = string.format("   buy it: buy %s", tostring(e.n or e.name))
        hits = hits + 1
      end
    end
  end
  if hits == 0 then
    EK.echo(string.format("shop: nothing here beats what you and your pets wear%s.", todo > 0 and string.format(" (%d item%s not appraised yet)", todo,
      todo == 1 and "" or "s") or ""), "dim_grey")
  else
    EK.echo(string.format("shop: %d item%s here would make you or your pets stronger:", hits, hits == 1 and "" or "s"), "bold green")
    for _, l in ipairs(out) do EK.echo(l, "green") end
    if todo > 0 then EK.echo(string.format("   (%d more not appraised yet)", todo), "dim_grey") end
  end
  EK.events.record("shop_verdict", tostring(vnum), string.format("%d upgrades, %d not appraised", hits, todo))
end

-- one item you appraised
function Sh.one(vnum, key)
  local r = EK.db.one("SELECT line FROM shop_items WHERE vnum = " .. tonumber(vnum) .. " AND key = " .. EK.db.q(key))
  if not r then return end
  for _, e in ipairs(Sh.items(vnum)) do
    if e.key == key then
      local v = e.row and Sh.judge(e.row, e.lv)
      if v then
        for _, l in ipairs(Sh.say(e, v)) do EK.echo(l, "bold green") end
        if v.you and v.you.later then EK.echo("   (you can wear it at level " .. tostring(v.need) .. ")", "green") end
      elseif e.row then
        local slot = I().first_slot(e.row)
        EK.echo(string.format("shop: %s is no upgrade for you or your pets%s.", e.name,
          slot and slot ~= "" and slot ~= "take" and (" (" .. slot .. ")") or " (not worn)"), "dim_grey")
      end
      return
    end
  end
end

-- the report: kind "now" (upgrades now), "later", "all" (with word), "todo"
function Sh.report(arg, from_level)
  arg = U.trim(arg or "")
  local kind, word = U.lower(arg):match("^(%a+)%s*(.*)$")
  kind = kind or "now"
  if kind ~= "later" and kind ~= "all" and kind ~= "todo" and kind ~= "now" then word, kind = arg, "all" end
  local items = Sh.items(nil, kind == "all" and word or nil)
  local lines = {}
  if kind == "todo" then
    local per = {}
    for _, e in ipairs(items) do
      if not e.appraised then
        per[e.vnum] = per[e.vnum] or { n = 0, room = e.room, area = e.area }
        per[e.vnum].n = per[e.vnum].n + 1
      end
    end
    local vs = {}
    for v in pairs(per) do vs[#vs + 1] = v end
    local st = Sh.steps(vs)
    table.sort(vs, function(a, b) return (st[a] or 1e9) < (st[b] or 1e9) end)
    lines[#lines + 1] = string.format("shops with items not appraised yet: %d (walk in: the kit appraises them)", #vs)
    for _, v in ipairs(vs) do
      local p = per[v]
      lines[#lines + 1] = string.format("  %-34s %-24s mgo %-6d %3d item%s%s", tostring(p.room or "?"), tostring(p.area or "?"), v,
        p.n, p.n == 1 and " " or "s", st[v] and string.format(", %d steps", st[v]) or "")
    end
    return U.show(lines, "cyan")
  end
  local picks = {}
  local vset, vlist = {}, {}
  local lv = level()
  local ahead = tonumber(S("shops.ahead")) or 10
  for _, e in ipairs(items) do
    if kind == "all" then
      picks[#picks + 1] = { e = e, v = e.row and Sh.judge(e.row, e.lv) }
    elseif e.row then
      local v = Sh.judge(e.row, e.lv)
      if v then
        local now_ok = (v.you and not v.you.later) or v.pet
        local later_ok = v.you and v.you.later and v.need and v.need <= lv + ahead
        if (kind == "now" and now_ok) or (kind == "later" and later_ok) then
          picks[#picks + 1] = { e = e, v = v, gain = math.max(v.you and v.you.gain or 0, v.pet and v.pet.gain / 10 or 0) }
        end
      end
    end
  end
  for _, p in ipairs(picks) do if not vset[p.e.vnum] then vset[p.e.vnum] = true; vlist[#vlist + 1] = p.e.vnum end end
  local st = Sh.steps(vlist)
  if kind == "all" then
    table.sort(picks, function(a, b) return (a.e.price or 1e12) < (b.e.price or 1e12) end)
  else
    table.sort(picks, function(a, b) return (a.gain or 0) > (b.gain or 0) end)
  end
  local head = ({ now = "shop items that would make you or your pets stronger now",
                  later = string.format("shop items that will be upgrades for you by level %d", lv + ahead),
                  all = "known items for sale" .. (word and word ~= "" and (" with '" .. word .. "'") or "") })[kind]
  lines[#lines + 1] = string.format("%s%s: %d", from_level and string.format("level %d - ", lv) or "", head, #picks)
  local max = from_level and (tonumber(S("shops.levelup_max")) or 8) or 60
  for i, p in ipairs(picks) do
    if i > max then lines[#lines + 1] = string.format("  ... %d more: ek shops", #picks - max); break end
    local e, v = p.e, p.v
    local where = string.format("%s, %s (mgo %d%s)", tostring(e.room or "?"), tostring(e.area or "?"), e.vnum,
      st[e.vnum] and string.format(", %d steps", st[e.vnum]) or "")
    if kind == "all" then
      local verdict = v and ((v.you and not v.you.later and "BETTER for you") or (v.pet and "BETTER for a pet")
        or (v.you and v.you.later and ("for you at level " .. tostring(v.need)))) or (e.appraised and "" or "not appraised")
      lines[#lines + 1] = string.format("  %-34s %8s gold  L%-3s %-16s %s", tostring(e.name), tostring(e.price or "?"),
        tostring(e.lv or "?"), verdict or "", where)
    else
      for _, l in ipairs(Sh.say(e, v, from_level)) do lines[#lines + 1] = "  " .. l end
      lines[#lines + 1] = "     at " .. where .. string.format(" - 'buy %s' there", tostring(e.n or "?"))
    end
  end
  local todo = 0
  for _, e in ipairs(items) do if not e.appraised then todo = todo + 1 end end
  if todo > 0 and kind ~= "all" then lines[#lines + 1] = string.format("  (%d items in shops are not appraised yet: ek shops todo)", todo) end
  EK.events.record("shops_report", kind, string.format("%d", #picks))
  U.show(lines, from_level and "green" or "cyan")
end

-- every level you gain: the upgrades now (short)
function Sh.on_prompt(st)
  local lv = tonumber(st and st.level)
  if not lv then return end
  local was = Sh.level_seen
  Sh.level_seen = lv
  if was and lv > was and on("shops.levelup") then
    azmud.after(4, function() pcall(Sh.report, "now", true) end)
  end
end

function Sh.cmd(arg)
  Sh.report(arg, false)
end

function Sh.init()
  Sh.level_seen = nil
  EK.listen("shop_ready", function(vnum) azmud.after(0.3, function() pcall(Sh.here, vnum) end) end)
  EK.listen("shop_appraised", function(vnum, key) pcall(Sh.one, vnum, key) end)
  EK.listen("prompt", function(st) pcall(Sh.on_prompt, st) end)
end

return Sh
