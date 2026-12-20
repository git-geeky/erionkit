-- gamefacts: what Erion's help files (all 1,375) say that the kit acts on.
--   Phoenix down (help 299): carried, it saves your experience when you die (it is used up). The kit knows whether you
--     carry one (your inventory), says so once a session when you do not, and after a death says what it would have
--     saved. The Newbies donation pit stocks them (help donate).
--   Scarce kills (help 1091): a mob nobody killed for over an hour pays a bonus ("+750 scarce kill experience!", 385
--     times in the log). Each is kept (scarce: mob, area, room, xp) - the old log is read once in the
--     background - and 'ek scarce' lists the mobs and zones that paid it, and how long since you last killed each.
--   Alignment (help 5): an evil character gains more from good mobs, then neutral ones. Your alignment is read from
--     'score' ("Align    : Evil"); px's pick prefers mobs of the other alignment when it knows nothing better.
--   ek tips: the rest, in short (and where the help file is: 'ek helpall <id>').
local G = EK.keep("gamefacts")
local U = EK.util

local function now() return U.now() end
local function q(v) return EK.db.q(v) end
local function meta_get(k) local r = EK.db.one("SELECT v FROM meta WHERE k = " .. q(k)) return r and r.v or nil end
local function meta_set(k, v) EK.db.upsert("meta", { k = k, v = tostring(v) }, { "k" }, "v = excluded.v") end

-- ------------------------------------------------------------------ phoenix down

G.phoenix = G.phoenix or nil      -- how many you carry (nil: inventory not read yet)

function G.on_inventory(items)
  local n = 0
  for _, it in ipairs(items or {}) do
    if U.lower(tostring(it.name or "")):find("phoenix down", 1, true) then n = n + (it.count or 1) end
  end
  G.phoenix = n
  if n == 0 and EK.settings.on("tips.phoenix") and not G.phoenix_said then
    G.phoenix_said = true
    EK.echo("you carry no phoenix down: one in your inventory saves your experience when you die (help 299; the Newbies "
      .. "donation pit stocks them). ek set tips.phoenix off to stop this.", "dim_grey")
  end
end

-- "You lose -21340 experience points." (facts.lua keeps it with the death)
function G.on_xp_lost(n)
  n = math.abs(tonumber((tostring(n):gsub(",", ""))) or 0)
  if n == 0 then return end
  if (G.phoenix or 0) == 0 then
    EK.echo(string.format("that death cost %s experience; a phoenix down in your inventory would have kept it (help 299).",
      U.short and U.short(n) or tostring(n)), "yellow")
  end
end

-- ------------------------------------------------------------------ scarce kills

function G.on_scarce(xp, ts, room, mob, area)
  xp = tonumber((tostring(xp):gsub(",", ""))) or 0
  if not mob then
    local d = EK.tactics and EK.tactics.last_dead
    mob = d and now() - d.ts < 6 and d.name or nil
  end
  EK.db.insert("scarce", { ts = ts or now(), mob = mob and U.lower(U.trim(mob)) or nil, room = room or EK.state.room(),
    area = area or (EK.state.area and EK.state.area()) or nil, xp = xp })
end

-- the stored lines, once: 60,000 a step by id (the primary key), the dead mob from the lines just before
function G.backfill_step()
  local done = meta_get("scarce:done")
  if done then return true end
  local top = tonumber(meta_get("scarce:until"))
  if not top then
    local r = EK.db.one("SELECT max(id) AS m FROM lines")
    top = tonumber(r and r.m) or 0
    meta_set("scarce:until", top)
  end
  local at = tonumber(meta_get("scarce:at")) or 0
  if at >= top then meta_set("scarce:done", string.format("%.0f", now())); return true end
  local b = math.min(top, at + 60000)
  local rows = EK.db.query(string.format("SELECT id, ts, room, text FROM lines WHERE id > %d AND id <= %d AND text LIKE '+%% scarce kill experience!'", at, b)) or {}
  for _, r in ipairs(rows) do
    local xp = tostring(r.text):match("^%+([%d,]+) scarce")
    local d = EK.db.one(string.format("SELECT text FROM lines WHERE id BETWEEN %d AND %d AND text LIKE '%% is dead! R.I.P.' ORDER BY id DESC LIMIT 1",
      r.id - 8, r.id))
    local mob = d and tostring(d.text):match("^(.+) is dead! R%.I%.P%.$")
    local z = r.room and EK.db.one("SELECT area FROM rooms_seen WHERE vnum = " .. tonumber(r.room))
    G.on_scarce(xp, tonumber(r.ts), tonumber(r.room), mob, z and z.area or nil)
  end
  meta_set("scarce:at", b)
  return false
end

function G.scarce_report()
  local rows = EK.db.query("SELECT mob, area, count(*) AS n, sum(xp) AS xp, max(ts) AS last FROM scarce WHERE mob IS NOT NULL "
    .. "GROUP BY mob ORDER BY n DESC LIMIT 15") or {}
  local tot = EK.db.one("SELECT count(*) AS n, sum(xp) AS xp FROM scarce") or {}
  local lines = { string.format("scarce kills (help 1091: a mob unkilled for an hour pays a bonus): %s, %s experience%s",
    tostring(tot.n or 0), U.short and U.short(tonumber(tot.xp) or 0) or tostring(tot.xp or 0),
    meta_get("scarce:done") and "" or " (the old log is still being read)") }
  if #rows > 0 then lines[#lines + 1] = "  the mobs that paid it most often (and your last kill of each):" end
  local ch = q(EK.state.char or "?")
  for _, r in ipairs(rows) do
    local k = EK.db.one("SELECT max(ts) AS t FROM kills WHERE char = " .. ch .. " AND lower(mob) = " .. q(r.mob)) or {}
    local ago = tonumber(k.t) and (now() - tonumber(k.t)) or nil
    lines[#lines + 1] = string.format("  %-32s %-24s %3d  last kill %s%s", tostring(r.mob):sub(1, 32), tostring(r.area or "?"):sub(1, 24),
      tonumber(r.n) or 0, ago and (ago >= 3600 and string.format("%.1f h ago", ago / 3600) or string.format("%d min ago", math.floor(ago / 60))) or "?",
      ago and ago >= 3600 and "  (scarce again unless someone else killed it)" or "")
  end
  local zones = EK.db.query("SELECT area, count(*) AS n FROM scarce WHERE area IS NOT NULL GROUP BY area ORDER BY n DESC LIMIT 6") or {}
  if #zones > 0 then
    local z = {}
    for _, r in ipairs(zones) do z[#z + 1] = string.format("%s %d", tostring(r.area), tonumber(r.n) or 0) end
    lines[#lines + 1] = "  zones: " .. table.concat(z, ", ")
  end
  U.show(lines, "cyan")
end

-- ------------------------------------------------------------------ alignment

-- "| Dex: 109  14   225   | Melee   : 48            | Align    : Evil          |"
function G.on_align(a)
  a = U.lower(U.trim(a or ""))
  if a == "" then return end
  if a ~= G.align then
    G.align = a
    meta_set("align:" .. tostring(EK.state.char or "?"), a)
  end
end

function G.alignment()
  if G.align then return G.align end
  G.align = meta_get("align:" .. tostring(EK.state.char or "?"))
  return G.align
end

-- px's pick: the share more a mob of this tag pays you (help 5: evil gains from neutral, more from good; good from
-- neutral, more from evil; neutral from good and evil). A tie-breaker where the kit has no xp record of the mob.
function G.align_factor(tags)
  local a = G.alignment()
  if not a then return 1 end
  local t
  for _, x in ipairs(tags or {}) do if x == "G" or x == "N" or x == "E" then t = x end end
  if not t then return 1 end
  if a:find("evil") then return t == "G" and 1.1 or t == "N" and 1.05 or 1 end
  if a:find("good") then return t == "E" and 1.1 or t == "N" and 1.05 or 1 end
  return (t == "G" or t == "E") and 1.05 or 1
end

-- ------------------------------------------------------------------ ek tips

G.TIPS = {
  { "phoenix down", "299", "in your inventory it saves your experience on death (used up); the Newbies donation pit stocks them" },
  { "experience", "5", "none from mobs more than 10 levels below you; the bonus for higher mobs stops at +10; evil gains more from good mobs; 'mults' shows your multipliers (capped at 500%)" },
  { "scarce kills", "1091", "help: a mob unkilled for an hour pays a bonus; live, 348 of 362 kills paid +750 anyway - 'ek scarce'" },
  { "combos", "1348", "a different attack after another is boosted (2nd, 3rd, 4th); the same twice starts over - px alternates feed and drain (px.combo)" },
  { "fleeing", "13", "after a flee the kit picks recall, disguise, invisibility by rule, then by what followed past flees - 'ek flees'" },
  { "hangman", "1086", "'hangman play': 5 qp a letter, +50 with no wrong guess - 'ek hangman' suggests letters" },
  { "quest target", "1192", "'@qt' names your quest target ('kill @qt'); also @captive, @boss, @good/@evil/@neutral, @kill" },
  { "loot", "1247", "'toggle loot #scrabble' loots only scrabble tiles from corpses (up to 20 #keywords)" },
  { "explored", "480", "'explored list unexplored': the zones you have not finished; 'mudpie explore' names missing rooms (85%+ explored)" },
  { "nearby", "1527", "'nearby': the zones next to this one, their direction and distance" },
  { "respawn", "1098", "zones reset in about 20 min with nobody there, 7-10 min with players; a tick is 60 s" },
  { "crystals", "350", "4 crystal fragments make a mystic crystal ('crystal convert'); Crystania (Merchants' Marketplace) trades them" },
  { "mudpies", "181", "'mudpie' lists what they buy" },
  { "practices", "44", "'train exchange' turns 10 practices into 1 train ('train study' back); trains go to con, int, wis" },
  { "challenges", "1428", "daily and weekly: 5 of 12; monthly: 3; account-wide - 'ek daily', 'ek weekly', 'ek monthly'" },
  { "junkbin", "420", "Erion's rules forbid any trigger for the junkbin event: the kit never touches it" },
  { "botting", "rule 3.3", "if your character would keep acting or gaining rewards after you walked away, it is not allowed" },
}

function G.tips(arg)
  arg = U.lower(U.trim(arg or ""))
  local lines = { "tips from Erion's help files (ek helpall <id> shows one; ek helpall find <word> searches them all):" }
  for _, t in ipairs(G.TIPS) do
    if arg == "" or t[1]:find(arg, 1, true) or t[3]:lower():find(arg, 1, true) then
      lines[#lines + 1] = string.format("  %-13s %-9s %s", t[1], "help " .. t[2], t[3])
    end
  end
  U.show(lines, "cyan")
end

function G.init()
  G.phoenix_said = nil
  G.align = nil
  EK.listen("inventory", G.on_inventory)
  EK.trigger("gf_xp_lost", [[^You lose -?([\d,]+) experience points?\.]], function(n) G.on_xp_lost(n) end)
  EK.listen("scarce", function(mob, n) pcall(G.on_scarce, n, nil, nil, mob) end)
  EK.trigger("gf_align", [[\|\s*Align\s*:\s*(\w+)\s*\|]], function(a) G.on_align(a) end)
  EK.every("scarce_backfill", 3, function()
    if EK.state.fighting and EK.state.fighting() then return end
    local ok, done = pcall(G.backfill_step)
    if ok and done and EK.timers and EK.timers.scarce_backfill then
      pcall(function() EK.timers.scarce_backfill:cancel() end)
      EK.timers.scarce_backfill = nil
    end
  end)
end

return G
