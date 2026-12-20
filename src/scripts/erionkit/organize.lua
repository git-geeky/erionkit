-- organize: what to do with everything you own, worked out (the kit moves nothing for you).
--
--   ek organize        reads your equipment, inventory and every bag (lores what the database lacks) and shows the
--                      plan, in this order:
--     1. upgrades to wear (out of a bag first); what they replace is judged like the rest
--     2. pieces for your pets (their empty slots, their level; items.lua I.pet_assign)
--     3. what is not worth carrying (items.lua I.useless, with organize.below gold as the bar: no use to you or a pet,
--        kept flags and types spared; the best organize.pet_spares (1) piece a slot for a new pet stays): donate
--        (help 1253: Erion's donation pits), else drop
--     4. bags that do not lower the weight inside by more than they weigh themselves, and the bags your dead pets leave
--     5. what you carry that would be lighter in a bag, and which bag
-- The plan ends with every piece kept and why (items.lua I.useless's reasons: a free slot, a better score, its worth,
-- a keep flag or type, not lored ...).
local O = EK.keep("organize")
local U = EK.util

local function S(k) return EK.settings.get(k) end
local function I() return EK.items end

-- Everything you carry that is not worn, given or let go goes into the best bag. The reasons, by type: what is used
-- straight from your inventory, often in a hurry or by the kit itself.
O.STAY_TYPES = {
  pill = "eaten from your inventory (every Pill of Remedy)", potion = "quaffed in a fight", scroll = "read in a fight",
  wand = "used in a fight", staff = "used in a fight", food = "eaten from your inventory",
  drink = "drunk from your inventory", drinkcon = "drunk from your inventory", fountain = "drunk from",
  key = "doors want keys at hand", npc = "corpses are raised and eaten from your inventory",
  pc = "corpses are raised and eaten from your inventory", corpse = "corpses are raised and eaten from your inventory",
  portal = "entered from your inventory", boat = "water wants a boat carried", sigil = "traced from your inventory",
  rune = "applied from your inventory", feather = "used from your inventory", fishing = "fishing wants the pole at hand",
  map = "read from your inventory", warp = "used from your inventory", phoenix = "works only carried",
  money = "gold", container = "a bag",
}
-- and by flag: what cannot be moved, and quest items (turned in from your inventory)
O.STAY_FLAGS = { inventory_locked = "Erion will not let it move", quest = "a quest item, turned in from your inventory" }
O.PACK_TYPES = O.STAY_TYPES        -- (the name 0.9.180-186 used)

-- a bag's lore: how much of their weight its contents keep (100: no help), what it holds, what it weighs
function O.bag_stats(name, etched)
  local r = I().info(name, etched)
  if not r then return nil end
  local raw = tostring(r.raw or "")
  local used, cap = raw:match("Max Weight Inside:%s*(%d+)%s*/%s*(%d+)")
  local iu, ic = raw:match("Max Items Inside:%s*(%d+)%s*/%s*(%d+)")
  return { pct = tonumber(raw:match("[Ii]tems inside weigh (%d+)%%")), cap = tonumber(cap), used = tonumber(used),
           items_cap = tonumber(ic), items_used = tonumber(iu), weight = tonumber(r.weight) or 0,
           flags = U.lower(r.flags or ""), value = tonumber(r.value) or 0 }
end

local function is_pet_bag(name) return U.lower(name or ""):find("^a bag of .*belongings$") ~= nil end

local function weight_of(name, etched)
  local r = I().info(name, etched)
  return tonumber(r and r.weight) or 1
end

local function contents_weight(key)
  local w, n = 0, 0
  for _, it in ipairs((I().contents or {})[key] or {}) do
    w = w + weight_of(it.name, it.etched) * (it.count or 1)
    n = n + (it.count or 1)
  end
  return w, n
end

-- the item can go into a bag: of a type worth packing, not flagged to stay, never a remedy pill
-- packable, or the reason it stays at hand (nil, why)
function O.packable(c)
  local items = I()
  local r = items.info(c.name, c.etched)
  if not r then return false, "not lored" end
  if U.lower(c.name):find("remedy", 1, true) then return false, O.STAY_TYPES.pill end
  local t = U.lower(r.type or ""):match("^(%a+)") or ""
  if O.STAY_TYPES[t] then return false, O.STAY_TYPES[t] end
  if items.is_container(c.name, c.etched) then return false, O.STAY_TYPES.container end
  for f in U.lower(r.flags or ""):gmatch("[^,;]+") do
    local why = O.STAY_FLAGS[U.trim(f)]
    if why then return false, why end
  end
  return true
end

-- ------------------------------------------------------------------ the plan (pure, from what the survey read)
function O.plan()
  local items = I()
  local plan = { keep_bags = {}, empty_bags = {}, odd_bags = {}, wear = {}, pet = {}, junk = {}, pack = {}, notes = {},
                 spare = {} }
  -- 1. bags
  for _, c in ipairs(items.containers or {}) do
    local row = items.info(c.name, c.etched)
    local not_bag = row and not U.lower(row.type or ""):find("^container")
    -- (a bag of salt is trash: "A bag of salt is not a container.", live)
    if not not_bag then
    local b = O.bag_stats(c.name, c.etched) or {}
    local used_w, n = contents_weight(c.key)
    local e = { name = c.name, kw = c.kw, key = c.key, etched = c.etched, worn = c.worn, pct = b.pct, cap = b.cap,
                items_cap = b.items_cap, weight = b.weight or 0, n = n, used = used_w, flags = b.flags or "" }
    local saves = (b.pct and b.cap) and (b.cap * (100 - b.pct) / 100) or nil
    e.saves = saves
    local stuck = e.flags:find("nodrop", 1, true) or e.flags:find("inventory_locked", 1, true)
    if is_pet_bag(c.name) then
      e.why = "a dead pet's bag"
      plan.empty_bags[#plan.empty_bags + 1] = e
    elseif not b.pct then
      e.why = "not lored: whether it helps is unknown"
      plan.odd_bags[#plan.odd_bags + 1] = e
    elseif b.pct >= 100 then
      e.why = "items inside keep their full weight"
      plan.empty_bags[#plan.empty_bags + 1] = e
    elseif saves and saves <= e.weight then
      e.why = string.format("saves at most %.0f lb (%d%% of %d) and weighs %d", saves, 100 - b.pct, b.cap, e.weight)
      plan.empty_bags[#plan.empty_bags + 1] = e
    else
      e.why = string.format("items inside weigh %d%%, holds %s lb", b.pct, tostring(b.cap or "?"))
      e.good = true
      plan.keep_bags[#plan.keep_bags + 1] = e
    end
    if stuck and not e.good then e.stays = "Erion will not let it go (" .. (e.flags:find("nodrop", 1, true) and "nodrop" or "inventory_locked") .. ")" end
    if e.worn and not e.good then e.stays = "you wear it (" .. tostring(e.worn) .. ")" end
    if not e.good and not e.stays and e.flags:find("%f[%a]keep%f[%A]") then e.why = e.why .. "; flagged keep: unkept first" end
    end
  end
  table.sort(plan.keep_bags, function(a, b) return (a.pct or 100) < (b.pct or 100) end)
  -- 2-3. items: everything you own; what is in a bag being emptied counts as in that bag until it comes out
  local owned = {}
  for _, c in ipairs(items.carried or {}) do
    if not items.is_container(c.name, c.etched) then
      owned[#owned + 1] = { name = c.name, etched = c.etched, flags = c.flags, count = c.count or 1, level = c.level }
    end
  end
  for _, e in ipairs(items.containers or {}) do
    for _, it in ipairs((items.contents or {})[e.key] or {}) do
      owned[#owned + 1] = { name = it.name, etched = it.etched, flags = it.flags, count = it.count or 1, level = it.level,
                            container = e.key }
    end
  end
  local below = tonumber(S("organize.below")) or 2000
  local ok, acts, _, kept = pcall(items.plan, items.worn, owned, nil, below)
  if not ok then plan.notes[#plan.notes + 1] = "the item plan failed: " .. tostring(acts); acts = {} end
  plan.kept = (ok and kept) or {}
  -- where each item is: loose first (no 'get' needed), then the bags
  local loose, inbag = {}, {}
  for _, c in ipairs(owned) do
    if c.container then
      inbag[c.name] = inbag[c.name] or {}
      table.insert(inbag[c.name], { key = c.container, left = c.count or 1 })
    else
      loose[c.name] = (loose[c.name] or 0) + (c.count or 1)
    end
  end
  local function source(name)
    if (loose[name] or 0) > 0 then loose[name] = loose[name] - 1; return nil end
    for _, b in ipairs(inbag[name] or {}) do
      if b.left > 0 then b.left = b.left - 1; return b.key end
    end
    return nil
  end
  local wear, useless = {}, {}
  for _, a in ipairs(acts) do
    if a.op == "wear" then
      a.from = source(a.name)
      plan.wear[#plan.wear + 1] = a
      wear[a.name] = true
    elseif a.op == "drop" or a.op == "pet" or a.op == "trial" then
      useless[#useless + 1] = a
    end
  end
  -- pets: their empty slots from what you will not wear (not only what is useless to you), the pieces your upgrades
  -- replace included
  local ids = {}
  for _, p in ipairs((EK.pets and EK.pets.live and EK.pets.live()) or {}) do ids[#ids + 1] = p.id end
  local given = {}
  local for_pets = {}
  for _, c in ipairs(owned) do for_pets[#for_pets + 1] = c end
  for _, a in ipairs(plan.wear) do
    if a.was then for_pets[#for_pets + 1] = { name = a.was, etched = a.was_etched, count = 1 } end
  end
  if #ids > 0 and EK.settings.get("items.pets") ~= "off" then
    local pok, pacts = pcall(items.pet_assign, ids, for_pets, wear)
    if pok then
      for _, a in ipairs(pacts or {}) do
        a.from = source(a.name)
        a.nodrop = true
        plan.pet[#plan.pet + 1] = a
        given[a.name] = (given[a.name] or 0) + 1
      end
    else
      plan.notes[#plan.notes + 1] = "the pets' plan failed: " .. tostring(pacts)
    end
  end
  local rest = {}
  for _, a in ipairs(useless) do
    if (given[a.name] or 0) > 0 then given[a.name] = given[a.name] - 1 else rest[#rest + 1] = a end
  end
  -- what a pet gets beyond the pieces of no use to you came from the kept ones: those are not kept any more
  local still = {}
  for _, k in ipairs(plan.kept) do
    if (given[k.name] or 0) > 0 then given[k.name] = given[k.name] - 1 else still[#still + 1] = k end
  end
  plan.kept = still
  -- spares for new pets (they die and are raised again often, and their gear is given again from what you carry):
  -- of what is useless to you and no pet takes now, the best organize.pet_spares (1) pieces for a pet in each slot stay
  local spares = tonumber(S("organize.pet_spares")) or 1
  local pw = EK.db.one("SELECT v FROM meta WHERE k = 'petweapons'")
  pw = pw and U.lower(tostring(pw.v)) == "yes"
  local by_slot = {}
  if spares > 0 then
    for _, a in ipairs(rest) do
      local r = items.info(a.name, a.etched)
      local slot = a.slot or (r and items.first_slot(r))
      local sc = r and items.pet_score(r) or 0
      if slot and slot ~= "" and sc >= 1 and (slot ~= "wield" or pw) then
        by_slot[slot] = by_slot[slot] or {}
        table.insert(by_slot[slot], { a = a, sc = sc })
      end
    end
    for slot, list in pairs(by_slot) do
      table.sort(list, function(x, y) return x.sc > y.sc end)
      for i = 1, math.min(spares, #list) do
        list[i].a.spare = true
        plan.spare[#plan.spare + 1] = string.format("%s (%s, pet score %.0f)", list[i].a.name, slot, list[i].sc)
      end
    end
  end
  for _, a in ipairs(rest) do
    if not a.spare then
      a.from = source(a.name)
      plan.junk[#plan.junk + 1] = a
    end
  end
  -- 5. packing (the plan's view; the run reads the inventory again and packs what is then loose)
  local best = plan.keep_bags[1]
  plan.stay = {}
  if best and best.good then
    plan.best = best
    local seen, stay_seen = {}, {}
    for _, c in ipairs(owned) do
      if not c.container and not seen[c.name] then
        seen[c.name] = true
        local n = (loose[c.name] or 0)
        local ok, why = O.packable(c)
        if ok and n > 0 then plan.pack[#plan.pack + 1] = { name = c.name, n = n }
        elseif not ok and n > 0 and why then
          if not stay_seen[why] then stay_seen[why] = {}; plan.stay[#plan.stay + 1] = { why = why, names = stay_seen[why] } end
          table.insert(stay_seen[why], n > 1 and (c.name .. " x" .. n) or c.name)
        end
      end
    end
    -- and what comes out of the bags being emptied
    for _, e in ipairs(plan.empty_bags) do
      for _, it in ipairs((items.contents or {})[e.key] or {}) do
        if O.packable(it) then plan.pack[#plan.pack + 1] = { name = it.name, n = it.count or 1, from = e.name } end
      end
    end
  else
    plan.notes[#plan.notes + 1] = "no bag you carry lowers the weight inside by more than it weighs: nothing is packed "
      .. "(a green mountain climbing bag, 70%, does)"
  end
  return plan
end

function O.text(plan, go)
  local out = { go and "organize: doing it -" or "organize: the plan ('ek organize go' does it) -" }
  local function add(l) out[#out + 1] = "  " .. l end
  local function bags(list, what)
    if #list == 0 then return end
    local t = {}
    for _, e in ipairs(list) do
      t[#t + 1] = string.format("%s [%s] (%s%s%s)", e.name, e.kw, e.why, e.n > 0 and string.format(", %d inside", e.n) or "",
        e.stays and ("; it stays: " .. e.stays) or "")
    end
    add(what .. ": " .. table.concat(t, "; "))
  end
  bags(plan.keep_bags, "bags kept")
  bags(plan.empty_bags, "bags emptied and let go (" .. U.lower(S("items.junk") or "donate") .. ")")
  bags(plan.odd_bags, "bags left as they are")
  for _, a in ipairs(plan.wear) do
    add(string.format("wear %s on %s (score %s) instead of %s (score %s)%s", a.name, tostring(a.slot), tostring(a.score),
      tostring(a.was or "nothing"), tostring(a.was_score or "-"), a.from and (" - out of " .. a.from) or ""))
  end
  for _, a in ipairs(plan.pet) do
    local P = EK.pets
    local pn = P and P.names and P.names[a.pet]
    add(string.format("give %s to pet %s%s (%s, %s)%s", a.name, tostring(a.pet), pn and (" " .. pn) or "",
      tostring(a.slot), tostring(a.why), a.from and (" - out of " .. a.from) or ""))
  end
  if #plan.spare > 0 then add("kept as spares for new pets: " .. table.concat(plan.spare, "; ")) end
  local jl = {}
  for _, a in ipairs(plan.junk) do jl[#jl + 1] = a.name .. " (" .. tostring(a.why) .. ")" end
  if #jl > 0 then add(string.format("not worth carrying (%s): %s", U.lower(S("items.junk") or "donate"), table.concat(jl, "; "))) end
  local pk, n = {}, 0
  for _, p in ipairs(plan.pack) do pk[#pk + 1] = p.n > 1 and (p.name .. " x" .. p.n) or p.name; n = n + p.n end
  if #pk > 0 and plan.best then
    add(string.format("into %s [%s], what is left of %d: %s", plan.best.name, plan.best.kw, n, table.concat(pk, "; ")))
  end
  for _, st in ipairs(plan.stay or {}) do add("stays at hand (" .. st.why .. "): " .. table.concat(st.names, "; ")) end
  -- every piece kept, and why
  if #(plan.kept or {}) > 0 then
    local by, order, n = {}, {}, 0
    for _, k in ipairs(plan.kept) do
      local why = tostring(k.why or "kept")
      -- one line per kind of reason: the figures in a reason belong to its item
      local kind = why:gsub("%d[%d,%.]*", "#")
      if not by[kind] then by[kind] = { list = {}, counts = {}, whys = {} }; order[#order + 1] = kind end
      local g = by[kind]
      if not g.counts[k.name] then g.list[#g.list + 1] = k.name; g.whys[k.name] = why end
      g.counts[k.name] = (g.counts[k.name] or 0) + 1
      n = n + 1
    end
    add(string.format("kept, and why (%d piece%s):", n, n == 1 and "" or "s"))
    for _, kind in ipairs(order) do
      local g = by[kind]
      local single = #g.list == 1 or not kind:find("#", 1, true)
      if single then
        local names = {}
        for _, nm in ipairs(g.list) do names[#names + 1] = g.counts[nm] > 1 and (nm .. " x" .. g.counts[nm]) or nm end
        add("  " .. (kind:find("#", 1, true) and g.whys[g.list[1]] or kind) .. ": " .. table.concat(names, "; "))
      else
        for _, nm in ipairs(g.list) do
          add(string.format("  %s%s: %s", nm, g.counts[nm] > 1 and (" x" .. g.counts[nm]) or "", g.whys[nm]))
        end
      end
    end
  end
  for _, l in ipairs(plan.notes) do add(l) end
  if #out == 1 then add("everything is in order") end
  return out
end

local NO = { "can't", "cannot", "you do not", "you don't", "huh?", "not here", "nothing like", "isn't", "no one",
  "you aren't", "not carrying", "not a ", "won't", "refuse" }


function O.go(arg)
  local items = I()
  if items.pass or items.loring then EK.warn("organize: busy (a lore run or an item pass is going)."); return end
  if EK.state.fighting and EK.state.fighting() then EK.warn("organize: not in a fight."); return end
  local doit = U.lower(U.trim(arg or "")) == "go"
  items.lore_all({ only_unknown = true, label = "organize", done = function()
    azmud.after(0.5, function()
      local ok, plan = pcall(O.plan)
      if not ok then EK.warn("organize: " .. tostring(plan)); return end
      local text = O.text(plan, doit)
      U.show(text, "cyan")
      EK.events.record("organize_plan", doit and "go" or "plan", table.concat(text, "\n"):sub(1, 4000))
      if doit then EK.echo("organize: the kit does not move your items - the plan above is yours to do.", "yellow") end
    end)
  end })
end

function O.init() end

return O
