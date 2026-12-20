-- Health at a glance (Mudlet): gauges for your hp and mana, your target's health, your progress to the next level and
-- each pet, in a bar above the status line. Bars turn yellow below 60% and red below 30%.
-- 'ek set gauges off' leaves them out (after 'ek reload'). azMUD: nothing (its status bar stays as it is).
local G = EK.keep("gauges")
local U = EK.util

local BACK = [[background-color: #202020; border: 1px solid #0c0c0c; border-radius: 3px;]]
local function front(color)
  return string.format([[background-color: %s; border: 1px solid #0c0c0c; border-radius: 3px;]], color)
end

local function health_color(pct)
  if pct >= 60 then return "#2f8f2f" elseif pct >= 30 then return "#c09000" end
  return "#c02020"
end

local function set(g, value, max, text, color)
  if g.ek_color ~= color then g.front:setStyleSheet(front(color)); g.ek_color = color end
  max = (max and max > 0) and max or 1
  value = math.max(0, math.min(value or 0, max))
  g:setValue(value, max, "<b>" .. text .. "</b>")
end

local function gauge(name, x, w)
  local g = Geyser.Gauge:new({ name = name, x = x, y = 2, width = w, height = 20 }, G.box)
  g.back:setStyleSheet(BACK)
  g:setFgColor("white")
  g:setAlignment("center")
  g:setFontSize(9)
  return g
end

function G.make()
  if G.box then return true end
  if EK.HOST ~= "mudlet" or not rawget(_G, "Geyser") or not EK.settings.on("gauges") then return false end
  azmud.host.reserve_bottom(48)
  G.box = Geyser.Container:new({ name = "EKGauges", x = 0, y = -48, width = "100%", height = 24 })
  G.hp = gauge("EKgHP", "0.5%", "23%")
  G.mana = gauge("EKgMana", "24%", "17%")
  G.target = gauge("EKgTarget", "41.5%", "22%")
  G.xp = gauge("EKgXP", "64%", "11%")
  G.pets = {}
  for i = 1, 6 do G.pets[i] = gauge("EKgPet" .. i, string.format("%.1f%%", 75.5 + (i - 1) * 4), "3.8%") end
  return true
end

function G.update(st)
  if not G.make() then return end
  local hp = U.pct(st.hp, st.maxhp) or 0
  set(G.hp, st.hp, st.maxhp, string.format("HP %s/%s  %d%%", U.commas(st.hp or 0), U.commas(st.maxhp or 0), hp), health_color(hp))
  local mn = U.pct(st.mana, st.maxmana) or 0
  set(G.mana, st.mana, st.maxmana, string.format("MN %s/%s  %d%%", U.commas(st.mana or 0), U.commas(st.maxmana or 0), mn), "#2f5fd0")
  if st.tpct then
    local name = (st.target and st.target ~= "") and st.target or "target"
    if #name > 24 then name = name:sub(1, 23) .. "." end
    set(G.target, st.tpct, 100, string.format("%s  %d%%", name, st.tpct), st.tpct < 30 and "#e05a00" or "#a04020")
  else
    set(G.target, 0, 100, "no target", "#a04020")
  end
  local xp, tnl = st.xp or 0, st.tnl or 0
  set(G.xp, xp, xp + tnl, "TNL " .. U.short(tnl), "#7a4fb0")
  local pets = st.pets or {}
  for i, g in ipairs(G.pets) do
    local p = pets[i]
    if p then
      g:show()
      set(g, p.pct, 100, p.id .. ":" .. p.pct, health_color(p.pct))
    else
      g:hide()
    end
  end
end

-- The native map keeps the whole dock. These highlights are transient,
-- never edits to room coordinates, exits, environment colours or notes.
local colors = {
  route={53,194,211}, target={255,197,67}, danger={255,91,96}
}
G.marks = G.marks or {}

function G.map_marks(st, enabled)
  if not highlightRoom or not unHighlightRoom then return end
  local wanted, t = {}, U.now()
  if enabled and st.area and st.area ~= "" then
    local w = EK.mapper.walk
    if w and w.path then
      for i=w.i or 1,math.min(#w.path,(w.i or 1)+11) do
        if w.path[i] then wanted[w.path[i]]="route" end
      end
    end
    for id,entry in pairs(EK.hunt.mobs or {}) do
      if not entry.stale and t-(entry.ts or 0)<90 then
        for _,m in ipairs(entry.list or {}) do
          if m.target then wanted[id]="target"; break end
        end
      end
    end
    if not G.hazards or G.hazards.area~=st.area or t-G.hazards.ts>20 then
      local rows=EK.db.query("SELECT DISTINCT room FROM events WHERE kind IN ('area_death','area_danger') AND detail="..
        EK.db.q(st.area).." AND ts>"..EK.db.q(t-7200).." AND room>0 LIMIT 30")
      G.hazards={area=st.area,ts=t,rooms=rows or {}}
    end
    for _,r in ipairs(G.hazards.rooms) do if tonumber(r.room) then wanted[tonumber(r.room)]="danger" end end
  end
  local changed=false
  for id,tag in pairs(G.marks) do
    if wanted[id]~=tag then
      pcall(unHighlightRoom,id)
      G.marks[id]=nil
      changed=true
    end
  end
  for id,tag in pairs(wanted) do
    if not G.marks[id] and roomExists(id) then
      local c=colors[tag]
      local ok,result=pcall(highlightRoom,id,c[1],c[2],c[3],c[1],c[2],c[3],tag=="route" and 0.58 or 0.92,185,38)
      if ok and result~=false then G.marks[id]=tag; changed=true end
    end
  end
  if changed and updateMap then pcall(updateMap) end
end

function G.overview(st)
  local h,q,w,t=EK.hunt,EK.quest,EK.mapper.walk,U.now()
  local loc=(st.area or "?").."  #"..tostring(st.vnum or "?")
  local route=(st.exits_raw or "")~="" and "Exits  "..st.exits_raw or "No exit data"
  if w and w.dirs and w.i and w.dirs[w.i] then
    route=string.format("%s  /  %d steps to #%s",w.dirs[w.i],#w.dirs-w.i+1,tostring(w.target or "?"))
  end
  local quest=q.quest
  local objective=quest and not quest.done and quest.mob or nil
  if q.gq_active() then
    objective="Global quest  "..q.gq_open().." left"
    for _,x in ipairs(q.gq.targets or {}) do
      if not x.done and not x.skip and x.area==st.area then objective="GQ  "..x.mob; break end
    end
  end
  local risk,marked
  local entry=(h.mobs or {})[st.vnum]
  if entry and not entry.stale and t-(entry.ts or 0)<90 then
    for _,m in ipairs(entry.list or {}) do
      if m.target then marked=m.body end
      if not m.pet and m.level and m.level>(st.level or m.level)+2 and (not risk or risk.level<m.level) then risk=m end
    end
  end
  if marked then objective="Target  "..marked end
  local warning=risk and ("L"..risk.level.."  "..risk.body) or nil
  local state=EK.state.fighting() and "Fighting" or "Idle"
  local pace="Assist"
  return {{loc,st.room or "Unknown room","#63d6ce"},
    {route,warning or objective or ("Terrain  "..(st.sector or "?")),warning and "#ff8f90" or objective and "#ffd173" or "#80bfec"},
    {pace,"L"..(st.level or "?").."  ·  "..state,"#c0adff"}},objective,warning
end

function G.map_info()
  local rows,objective,warning=G.overview(EK.state.cur or {})
  for _,r in ipairs(rows) do azmud.echo(r[1].."   "..r[2]) end
  if warning and objective then azmud.echo(objective) end
  azmud.echo("Map: teal route (next 12 steps), gold target sighting (90s), red escape or death (2h).")
end

local function fit(s,n)
  s=tostring(s):gsub("[\r\n]"," ")
  if #s>n then s=s:sub(1,n-3):gsub("[\194-\244][\128-\191]*$","").."..." end
  return (s:gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"))
end

function G.refresh_strip()
  local st=EK.state.cur or {}
  G.map_marks(st,EK.settings.on("map.marks"))
  if not Geyser then return end
  local width,height=getMainWindowSize()
  if not EK.settings.on("map.strip") or not st.level or width<420 or height<280 then
    if G.strip and G.strip.active then
      for _,cell in ipairs(G.strip.cells) do cell:hide() end
      setBorderTop(tonumber(EK.settings.get("map.strip_base")) or 0)
      G.strip.active=false
    end
    return
  end
  local rows=G.overview(st)
  -- the strip sits map.strip_base pixels down (the top border you keep for yourself, 0) and adds its 42 to it. It
  -- used to read the border it found as that base: Mudlet saves the border with the profile, so each restart added
  -- another 42 (live: 42, 84 ... 294, the feed squeezed into the lower half).
  local base=tonumber(EK.settings.get("map.strip_base")) or 0
  if G.strip and G.strip.top~=base then
    for i,cell in ipairs(G.strip.cells) do pcall(function() cell:move(((i-1)*33) .. "%",base) end) end
    G.strip.top=base
    G.strip.active=false
    EK.events.record("map_strip","base",tostring(base))
  end
  if not G.strip then
    local top=base
    G.strip={cells={},top=top}
    for i,r in ipairs(rows) do
      local label=Geyser.Label:new({name="EKNav"..i,x=((i-1)*33) .. "%",y=top,
        width=i==3 and "34%" or "33%",height=42,color="#11222f",fgColor="white"})
      label:setStyleSheet("background-color:#11222f;border-right:1px solid #355065;border-bottom:2px solid "..r[3]..";")
      label:setClickCallback(function() EK.gauges.map_info() end)
      G.strip.cells[i]=label
    end
  end
  if not G.strip.active then
    setBorderTop(G.strip.top+42)
    for _,cell in ipairs(G.strip.cells) do cell:show() end
    G.strip.active=true
    EK.events.record("map_strip","shown",string.format("%d x %d",width,height))
  end
  local chars=math.max(12,math.floor((width*0.33-18)/8))
  for i,r in ipairs(rows) do
    local html=string.format('<center><span style="font-size:11px;color:%s"><b>%s</b></span><br><span style="font-size:12px;color:%s">%s</span></center>',
      r[3],fit(r[1],chars),i==2 and r[3] or "#e0edf6",fit(r[2],chars))
    local cell=G.strip.cells[i]
    if cell.ek_text~=html then cell:echo(html); cell.ek_text=html end
  end
end

function G.init()
  if EK.HOST ~= "mudlet" then return end
  G.pace=nil
  EK.every("map_strip",1,function()
    local ok,err=pcall(G.refresh_strip)
    if not ok and G.strip_error~=tostring(err) then
      G.strip_error=tostring(err)
      EK.events.record("map_strip_error",G.strip_error,nil)
      EK.warn("Map strip: "..G.strip_error)
    end
  end)
  EK.listen("prompt", function(st) G.update(st) end)
  if EK.state.cur and EK.state.cur.maxhp then pcall(G.update, EK.state.cur) end
end

return G
