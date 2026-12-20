-- Reports over the permanent database.
local R = {}
local U = EK.util
local D = function() return EK.db end

local function since(period)
  local now = U.now()
  if period == "today" then
    local t = os.date("*t")
    return os.time({ year = t.year, month = t.month, day = t.day, hour = 0 }), "today"
  elseif period == "week" then return now - 7 * 86400, "last 7 days"
  elseif period == "month" then return now - 30 * 86400, "last 30 days"
  elseif period == "all" then return 0, "all time"
  elseif period == "hour" then return now - 3600, "last hour" end
  return EK.combat.sess.start or now, "this session"
end

local function charf()
  return EK.state.char and (" AND char = " .. EK.db.q(EK.state.char)) or ""
end

function R.stats(period)
  local t0, label = since(period)
  local q = EK.db.q
  local k = EK.db.one("SELECT count(*) AS n, coalesce(sum(xp),0) AS xp, coalesce(sum(gold),0) AS gold FROM kills WHERE ts >= " .. q(t0) .. charf()) or {}
  local f = EK.db.one("SELECT count(*) AS n, coalesce(sum(stop-start),0) AS secs, coalesce(avg(stop-start),0) AS avg, " ..
    "coalesce(sum(dmg_out),0) AS dout, coalesce(sum(dmg_in),0) AS din, coalesce(sum(dmg_pets),0) AS dpets, " ..
    "sum(outcome='fled') AS fled FROM fights WHERE start >= " .. q(t0) .. charf()) or {}
  local d = EK.db.scalar("SELECT count(*) FROM deaths WHERE ts >= " .. q(t0) .. charf()) or 0
  local span = math.max(U.now() - (t0 > 0 and t0 or (EK.db.scalar("SELECT min(ts) FROM kills") or U.now())), 60)
  if period == nil or period == "session" or period == "" then span = math.max(U.now() - (EK.combat.sess.start or U.now()), 60) end
  EK.echo(string.format("Stats, %s (%s):", label, EK.state.char or "?"), "bold cyan")
  azmud.echo(string.format("  kills %s   xp %s   gold %s   deaths %s   fights %s (fled %s)", U.commas(k.n or 0),
    U.commas(k.xp or 0), U.commas(k.gold or 0), d, U.commas(f.n or 0), f.fled or 0))
  azmud.echo(string.format("  xp/hour %s   gold/hour %s   avg fight %s   time fighting %s", U.short((k.xp or 0) * 3600 / span),
    U.short((k.gold or 0) * 3600 / span), U.duration(f.avg or 0), U.duration(f.secs or 0)))
  azmud.echo(string.format("  damage dealt %s   taken %s   by others/pets %s", U.commas(f.dout or 0), U.commas(f.din or 0), U.commas(f.dpets or 0)))
  local top = EK.db.query("SELECT mob, count(*) AS n, sum(xp) AS xp, sum(gold) AS gold FROM kills WHERE ts >= " .. q(t0) ..
    charf() .. " GROUP BY mob ORDER BY xp DESC LIMIT 8") or {}
  if #top > 0 then
    local rows = {}
    for _, r in ipairs(top) do rows[#rows + 1] = { r.mob, U.commas(r.n), U.commas(r.xp), U.commas(math.floor((r.xp or 0) / math.max(r.n, 1))), U.commas(r.gold) } end
    U.show(U.table({ "mob", "kills", "xp", "xp/kill", "gold" }, rows, { false, true, true, true, true }))
  end
end

function R.mob(name)
  if name == "" then EK.warn("ek mob <name>"); return end
  local q = EK.db.q
  local like = q("%" .. U.lower(name) .. "%")
  local k = EK.db.one("SELECT count(*) AS n, avg(xp) AS axp, avg(gold) AS agold, max(ts) AS last, min(mob) AS mob FROM kills WHERE lower(mob) LIKE " .. like) or {}
  local f = EK.db.one("SELECT count(*) AS n, avg(stop-start) AS dur, avg(hp_start-hp_min) AS hplost, avg(mana_start-mana_end) AS mana, " ..
    "sum(outcome='death') AS deaths, sum(outcome='fled') AS fled FROM fights WHERE lower(mob) LIKE " .. like) or {}
  EK.echo(string.format("%s: %s kills, avg xp %s, avg gold %s, avg fight %s, avg hp lost %s, avg mana %s, deaths %s, fled %s",
    k.mob or name, k.n or 0, U.commas(k.axp), U.commas(k.agold), U.duration(f.dur or 0), U.commas(f.hplost), U.commas(f.mana),
    f.deaths or 0, f.fled or 0), "bold cyan")
  local p = EK.db.one("SELECT name, resists, vulns, immunes, undead, skills, spells FROM mobs WHERE name LIKE " .. like .. " LIMIT 1")
  if p then
    azmud.echo(string.format("  burial rite: resists [%s] vulnerable [%s] immune [%s]%s", p.resists or "", p.vulns or "", p.immunes or "",
      (p.undead == 1) and " undead" or ""))
    if (p.skills or "") ~= "" then azmud.echo("  skills: " .. p.skills) end
    if (p.spells or "") ~= "" then azmud.echo("  spells: " .. p.spells) end
  else
    azmud.echo("  no burial rite yet: 'bury corpse' after a kill records its resistances.")
  end
  local rooms = EK.db.query("SELECT room, area, seen FROM mob_rooms WHERE lower(mob) LIKE " .. like .. " ORDER BY seen DESC LIMIT 6") or {}
  for _, r in ipairs(rooms) do azmud.echo(string.format("  killed %dx in room %s (%s)  -> mgo %s", r.seen, r.room, r.area or "?", r.room)) end
  local dmg = EK.db.query("SELECT d.ability, sum(d.total) AS total, sum(d.hits) AS hits, max(d.maxhit) AS mx FROM fight_damage d " ..
    "JOIN fights f ON f.id = d.fight WHERE lower(f.mob) LIKE " .. like .. " AND d.actor = 'you' GROUP BY d.ability ORDER BY total DESC LIMIT 6") or {}
  for _, r in ipairs(dmg) do
    azmud.echo(string.format("  your %s: %s dmg in %s hits (avg %s, max %s)", r.ability, U.commas(r.total), r.hits,
      U.commas((r.total or 0) / math.max(r.hits or 1, 1)), U.commas(r.mx)))
  end
end

function R.fights(n)
  n = U.int(n) or 10
  local rows = EK.db.query("SELECT id, start, stop, mob, outcome, kills, xp, gold, hp_start, hp_min, dmg_out, dmg_in FROM fights" ..
    (EK.state.char and (" WHERE char = " .. EK.db.q(EK.state.char)) or "") .. " ORDER BY start DESC LIMIT " .. n) or {}
  local out = {}
  for _, r in ipairs(rows) do
    out[#out + 1] = { os.date("%m-%d %H:%M", math.floor(r.start or 0)), r.mob or "?", r.outcome or "?", tostring(r.kills or 0),
      U.commas(r.xp), U.commas(r.gold), U.duration((r.stop or 0) - (r.start or 0)), U.commas((r.hp_start or 0) - (r.hp_min or 0)),
      U.commas(r.dmg_out), U.commas(r.dmg_in) }
  end
  U.show(U.table({ "when", "mob", "result", "k", "xp", "gold", "time", "hp lost", "dmg out", "dmg in" }, out,
    { false, false, false, true, true, true, true, true, true, true }))
end

function R.damage(which)
  local where
  if which == "" or which == "last" then
    local id = EK.combat.last and EK.combat.last.id or EK.db.scalar("SELECT max(id) FROM fights")
    if not id then EK.warn("No fights yet."); return end
    where = "fight = " .. EK.db.q(id)
  elseif which == "session" then where = "fight >= " .. EK.db.q(math.floor((EK.combat.sess.start or 0) * 1000))
  else where = "fight >= " .. EK.db.q(math.floor(select(1, since(which)) * 1000)) end
  local rows = EK.db.query("SELECT actor, ability, sum(hits) AS hits, sum(total) AS total, max(maxhit) AS mx, sum(heal_hp) AS hh, " ..
    "sum(heal_mana) AS hm FROM fight_damage WHERE " .. where .. " GROUP BY actor, ability ORDER BY total DESC LIMIT 20") or {}
  local out = {}
  for _, r in ipairs(rows) do
    out[#out + 1] = { r.actor, r.ability, U.commas(r.total), tostring(r.hits), U.commas((r.total or 0) / math.max(r.hits or 1, 1)),
      U.commas(r.mx), (r.hh or 0) > 0 and U.commas(r.hh) or "", (r.hm or 0) > 0 and U.commas(r.hm) or "" }
  end
  if #out == 0 then EK.warn("No damage lines recorded (needs 'battlespam condensed')."); return end
  U.show(U.table({ "actor", "ability", "total", "hits", "avg", "max", "+hp", "+mana" }, out, { false, false, true, true, true, true, true, true }))
end

local COMM_HELP = {
  "ek comms [channel|all] [1-200] [filters] [find words]  |  ek tells [filters]",
  "  Default: last 20 messages without server notices. Use all to include notices.",
  "  who:name  dir:in|out|room|chan|info  channel:global_quest  room:1695  session",
  "  on:YYYY-MM-DD  last:30m|6h|7d  page:2   (page 1 is newest, local dates)",
  "  ek comms tell who:alex last:7d 50   |   ek comms all on:2026-12-15 find level",
  "  ek comms channels   lists available channels and counts. Searches are literal.",
  "  ek comms important  only what is for you or matters (marked !! and !)",
  "  Colours by kind (tells magenta, group green, house orange, chat cyan, newbie blue, global quests gold, events",
  "  orange, deaths red, achievements orchid); !! for you, ! matters, grey dot: noise.",
}

function R.comms(arg)
  local q, where, words = EK.db.q, {}, U.words(U.trim(arg))
  local channel, n, page, info, important = nil, 20, 1, false, false
  local function add(s) where[#where+1] = s end
  local function usage() U.show(COMM_HELP, "cyan") end
  if words[1]=="help" or words[1]=="?" then return usage() end
  if words[1]=="channels" then
    local rows = EK.db.query("SELECT channel,count(*) AS n FROM comms GROUP BY channel ORDER BY n DESC") or {}
    for _, r in ipairs(rows) do azmud.echo(r.channel .. "  " .. r.n) end
    return
  end
  for i,w in ipairs(words) do
    local lower = U.lower(w)
    local key, val = lower:match("^(%a+):(.+)$")
    if lower=="find" then
      if not words[i+1] then return usage() end
      local term=q(U.lower(table.concat(words," ",i+1)))
      add("(instr(lower(line),"..term..")>0 OR instr(lower(msg),"..term..")>0)")
      break
    elseif lower=="all" then info=true
    elseif lower=="important" or lower=="imp" or lower=="!" then important=true; info=true
    elseif lower=="session" then
      if not EK.state.session then return EK.warn("No current session.") end
      add("session="..q(EK.state.session))
    elseif lower:match("^%d+$") then n=tonumber(w)
    elseif key=="page" and val:match("^%d+$") then page=tonumber(val)
    elseif key=="room" and val:match("^%d+$") then add("room="..q(tonumber(val)))
    elseif key=="who" then add("instr(lower(who),"..q((val:gsub("_"," ")))..")>0")
    elseif key=="dir" and ({["in"]=1,out=1,room=1,chan=1,info=1})[val] then
      add("dir="..q(val))
      if val=="info" then info=true end
    elseif key=="on" and val:match("^%d%d%d%d%-%d%d%-%d%d$") then
      add("date(ts,'unixepoch','localtime')="..q(val))
    elseif key=="last" and val:match("^%d+[mhd]$") then
      local seconds=tonumber(val:sub(1,-2))*({m=60,h=3600,d=86400})[val:sub(-1)]
      if seconds<=0 or seconds>315360000 then return usage() end
      add("ts>="..q(U.now()-seconds))
    elseif not channel and (key=="channel" or not lower:find(":",1,true)) then
      channel=(val or lower):gsub("_"," ")
    else return usage() end
  end
  if n<1 or n>200 or page<1 or page>100000 then return usage() end
  if channel then add("lower(channel)="..q(channel))
  elseif not info then add("dir <> 'info'") end
  local filter = #where>0 and (" WHERE "..table.concat(where," AND ")) or ""
  -- 'important': read further back and keep what matters (C.importance is worked out per line)
  local want = important and math.min(2000, n * 20) or n
  local rows=EK.db.query("SELECT ts,channel,line,msg,who,dir FROM comms"..filter..
    string.format(" ORDER BY id DESC LIMIT %d OFFSET %d",want,(page-1)*want)) or {}
  local C = EK.comms
  local shown = {}
  for _, r in ipairs(rows) do
    if not important or (C and C.importance(r) >= 2) then shown[#shown + 1] = r end
    if #shown >= n then break end
  end
  local counts = { 0, 0, 0, 0 }
  for i=#shown,1,-1 do
    local r=shown[i]
    local text = os.date("%m-%d %H:%M ",math.floor(r.ts or 0)) ..
      (r.line or ("["..r.channel.."] "..(r.who or "").." "..(r.msg or "")))
    if C and C.look and azmud.echo_color then
      local color, bold, mark, imp = C.look(r)
      counts[imp + 1] = counts[imp + 1] + 1
      azmud.echo_color(mark .. " " .. text, color, bold)
    else
      azmud.echo(text)
    end
  end
  if #shown==0 then EK.echo("No matching messages. See ek comms help.")
  elseif counts[4] + counts[3] > 0 then
    EK.echo(string.format("%d for you (!!), %d that matter (!), %d talk, %d noise - 'ek comms important' shows only the first two.",
      counts[4], counts[3], counts[2], counts[1]), "dim_grey")
  end
end

function R.search(text)
  if text == "" then EK.warn("ek search <text>"); return end
  local like = EK.db.q("%" .. text .. "%")
  local rows = EK.db.query("SELECT ts, line FROM comms WHERE line LIKE " .. like .. " OR msg LIKE " .. like .. " ORDER BY id DESC LIMIT 30") or {}
  for i = #rows, 1, -1 do azmud.echo(os.date("%Y-%m-%d %H:%M ", math.floor(rows[i].ts or 0)) .. (rows[i].line or "")) end
  if #rows == 0 then EK.echo("No match.") end
end

function R.items(text)
  local where = text ~= "" and (" WHERE lower(name) LIKE " .. EK.db.q("%" .. U.lower(text) .. "%")) or ""
  local rows = EK.db.query("SELECT name, level, type, slot, location, score, stats, times_seen FROM items" .. where ..
    " ORDER BY score DESC LIMIT 30") or {}
  local out = {}
  for _, r in ipairs(rows) do
    local st = U.unjson(r.stats) or {}
    local parts = {}
    for _, k in ipairs(U.keys(st)) do parts[#parts + 1] = k .. " " .. st[k] end
    out[#out + 1] = { (r.name or "?"):sub(1, 28), tostring(r.level or "?"), (r.slot or r.type or ""):sub(1, 12),
                      (r.location or ""):sub(1, 18), tostring(r.score or 0), table.concat(parts, ", "):sub(1, 50) }
  end
  if #out == 0 then EK.echo("No items yet: 'lore <item>' or 'ek loreall' records them."); return end
  U.show(U.table({ "item", "lvl", "worn on", "where", "score", "stats" }, out, { false, true, false, false, true, false }))
end

function R.xp()
  local now = U.now()
  local function window(sec)
    local r = EK.db.one("SELECT coalesce(sum(xp),0) AS xp, count(*) AS n FROM kills WHERE ts >= " .. EK.db.q(now - sec) .. charf()) or {}
    return r.xp or 0, r.n or 0
  end
  local x15, n15 = window(900)
  local x60, n60 = window(3600)
  EK.echo(string.format("xp/hour: last 15 min %s (%d kills), last hour %s (%d kills), session %s", U.short(x15 * 4), n15,
    U.short(x60), n60, EK.combat.status_text()))
  local c = EK.state.cur
  if c.tnl and x60 > 0 then EK.echo(string.format("Next level in about %s at last hour's rate.", U.duration(c.tnl / x60 * 3600))) end
end

function R.rooms()
  local n = EK.db.scalar("SELECT count(*) FROM rooms_seen") or 0
  local areas = EK.db.query("SELECT area, count(*) AS n, sum(visits) AS v FROM rooms_seen GROUP BY area ORDER BY n DESC LIMIT 12") or {}
  EK.echo(string.format("%d distinct rooms visited.", n))
  for _, a in ipairs(areas) do azmud.echo(string.format("  %-40s %5d rooms  %6d visits", a.area or "?", a.n, a.v or 0)) end
end

function R.loot(arg)
  local n = U.int(arg) or 20
  local where = EK.state.char and (" WHERE char = " .. EK.db.q(EK.state.char)) or ""
  local rows = EK.db.query("SELECT ts, item, source FROM loot" .. where .. " ORDER BY ts DESC LIMIT " .. n) or {}
  local top = EK.db.query("SELECT item, count(*) AS n FROM loot" .. where .. " GROUP BY item ORDER BY n DESC LIMIT 10") or {}
  EK.echo(string.format("Loot: %d items recorded.", EK.db.scalar("SELECT count(*) FROM loot" .. where) or 0))
  local out = {}
  for _, r in ipairs(rows) do out[#out + 1] = { os.date("%m-%d %H:%M", math.floor(r.ts or 0)), r.item or "?", r.source or "?" } end
  U.show(U.table({ "when", "item", "from" }, out, { false, false, false }))
  for _, r in ipairs(top) do azmud.echo(string.format("  %4d x %s", r.n, r.item)) end
end

function R.sql(text)
  if text == "" then EK.warn("ek sql <SELECT ...>"); return end
  if not U.lower(U.trim(text)):find("^select") and not U.lower(U.trim(text)):find("^with") then
    EK.warn("ek sql runs SELECT queries only."); return
  end
  local rows, cols = EK.db.query(text)
  if not rows then EK.warn("Query failed (see the error above)."); return end
  local out = {}
  for i = 1, math.min(#rows, 60) do
    local r, line = rows[i], {}
    for j, c in ipairs(cols) do line[j] = tostring(r[c] == nil and "" or r[c]) end
    out[#out + 1] = line
  end
  U.show(U.table(cols, out))
  if #rows > 60 then EK.echo(string.format("(%d rows; first 60 shown)", #rows)) end
end

function R.status()
  local s = EK.db.stats
  EK.echo(string.format("ErionKit %s  char %s  session %s  prompts parsed %d  map %s", EK.VERSION, EK.state.char or "?",
    tostring(EK.state.session), EK.prompt.count, EK.mapper.available() and "loaded" or "none"))
  EK.echo(string.format("database: %d rows written, %d batches, %d failed, %d pending", s.writes, s.batches, s.failed, EK.db.pending()))
  if s.last_error_sql then EK.echo("last failed statement: " .. s.last_error_sql:sub(1, 200)) end
  EK.echo(string.format("MSDP: reports %s, %d messages received", EK.msdp.sent and "sent" or "not sent", EK.msdp.received))
  local counts = {}
  for k, v in pairs(EK.alerts.counts) do counts[#counts + 1] = k .. " " .. v end
  EK.echo("alerts this session: " .. (#counts > 0 and table.concat(counts, ", ") or "none"))
  if EK.prompt.count == 0 then EK.warn("No ErionKit prompt seen yet: log in and type 'ek setup' once.") end
end

return R
