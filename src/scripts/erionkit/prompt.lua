-- The kit's machine-readable Erion prompt, parsed on every prompt and shown to you as a short readable prompt plus a
-- status-bar summary. The kit sets it for each character once, by itself ('ek setup' does it by hand).
--
-- Template v2 ("<EK2 ..."): Erion's %P separates pets with '|' ("1:98%|2:100%|3:100%"), so %P comes last and
-- everything after the 16th field is the pet list.
local P = EK.keep("prompt")
local U = EK.util

P.VERSION = 2
P.TEMPLATE = "<EK2 %h/%H %m/%M|%p|%x|%X|%g|%C|%L|%I|%R|%e|%n|%f|%F|%S|%T|%B|%r|%P>"
P.count = P.count or 0
P.last_raw = P.last_raw or nil
P.last_kind = P.last_kind or nil       -- "ek" or "plain": the kind of the last prompt seen
P.setup_sent = P.setup_sent or {}      -- character -> true once the template was sent this connection

local EXIT_WORD = { n = "north", e = "east", s = "south", w = "west", u = "up", d = "down" }

function P.parse_pets(s)
  local pets = {}
  for id, pct in tostring(s or ""):gmatch("(%d+)%D-(%d+)%%") do
    pets[#pets + 1] = { id = tonumber(id), pct = tonumber(pct) }
  end
  return pets
end

-- Erion's exits field: one letter per exit ("nSW"; the case marks something else), or the word "none" in a room with
-- no exits. Read letter by letter, "none" was north + east (live, House of Horrors room 437: the map got a way out
-- east and a north stub that did not exist, and cull tried them for 15 minutes).
function P.parse_exits(s)
  local dirs = {}
  local raw = U.lower(U.trim(tostring(s or "")))
  if raw == "" or (raw:match("^%a+$") and raw:find("[^neswud]")) then return dirs end   -- a word ("none"), not letters
  for c in raw:gmatch("[neswud]") do dirs[#dirs + 1] = EXIT_WORD[c] end
  return dirs
end

-- body = everything between "<EK2 " and the final ">"
function P.parse(body)
  local hp, maxhp, mana, maxmana, rest = body:match("^(%-?[%d,]+)/(%-?[%d,]+) (%-?[%d,]+)/(%-?[%d,]+)|(.*)$")
  if not hp then return nil end
  local f = U.split(rest, "|", true)
  if #f < 17 then return nil end
  local tp = f[1] or ""
  local flags = {}
  for fl in tp:gmatch("%((%u)%)") do flags[#flags + 1] = fl end
  local st = {
    hp = U.int(hp), maxhp = U.int(maxhp), mana = U.int(mana), maxmana = U.int(maxmana),
    tpct = tonumber(tp:match("(%d+)%%")),
    tflags = table.concat(flags),
    xp = U.int(f[2]), tnl = U.int(f[3]), gold = U.int(f[4]), qp = U.int(f[5]),
    level = U.int(f[6]), faux = U.int(f[7]), vnum = U.int(f[8]),
    exits_raw = U.trim(f[9]), limit = U.int((f[10] or ""):match("%d+")),
    quest_timer = U.trim(f[11]), exped_timer = U.trim(f[12]), sector = U.trim(f[13]),
    target = U.trim(f[14]), area = U.trim(f[15]), room = U.trim(f[16]),
    pets_raw = U.trim(table.concat(f, "|", 17)),
  }
  st.exits = P.parse_exits(st.exits_raw)
  st.pets = P.parse_pets(st.pets_raw)
  return st
end

local function hp_style(pct)
  if not pct then return "default" end
  if pct < 30 then return "bold red" end
  if pct < 60 then return "yellow" end
  return "green"
end

function P.compact(st)
  local parts = {}
  parts[#parts + 1] = string.format("%s/%shp %s/%smn", U.commas(st.hp), U.commas(st.maxhp), U.commas(st.mana), U.commas(st.maxmana))
  if st.target ~= "" or st.tpct then
    parts[#parts + 1] = string.format("%s %s%%%s", st.target ~= "" and st.target or "?", st.tpct or "?", st.tflags ~= "" and ("(" .. st.tflags .. ")") or "")
  end
  if #st.pets > 0 then
    local pp = {}
    for _, p in ipairs(st.pets) do pp[#pp + 1] = p.id .. ":" .. p.pct .. "%" end
    parts[#parts + 1] = "pets " .. table.concat(pp, " ")
  end
  parts[#parts + 1] = U.short(st.tnl) .. " tnl"
  return "[" .. table.concat(parts, " | ") .. "] "
end

function P.status(st)
  if not EK.settings.on("status") then return end
  local s = string.format("HP %s%%  MP %s%%  L%s  %s tnl  #%s %s",
    U.pct(st.hp, st.maxhp) or "?", U.pct(st.mana, st.maxmana) or "?", st.level or "?", U.short(st.tnl),
    st.vnum or "?", st.area or "")
  local extra = EK.combat and EK.combat.status_text and EK.combat.status_text() or ""
  if extra ~= "" then s = s .. "  |  " .. extra end
  azmud.status(s)
end

-- True for the text of a prompt line (raw or as the kit displayed it), so line handlers can skip it.
function P.is_prompt_text(text)
  return text:find("<EK", 1, true) ~= nil or (P.last_display ~= nil and text == P.last_display)
end

-- A prompt you only see in the game: Erion's default one starts "<hp/maxhp" and every custom one has numbers.
local function looks_in_game(text)
  return text:find("%d+/%d+") ~= nil or text:find("%d+hp") ~= nil
end

function P.on_prompt(body)
  -- a prompt that is later completed by a newline can reach the trigger a second time as a line
  local is_prompt = azmud.line and azmud.line.prompt
  if not is_prompt and body == P.last_raw then return end
  local st = P.parse(body)
  if not st then return end
  P.count = P.count + 1
  P.last_raw = body
  P.last_time = U.now()
  P.last_kind = "ek"
  if not EK.state.logged_in then EK.state.in_game() end
  local prev = EK.state.cur or {}
  EK.state.prev = prev
  EK.state.cur = st
  if EK.settings.get("prompt.display") == "compact" and azmud.line then
    local text = P.compact(st)
    P.last_display = text
    azmud.line:replace(text)
    azmud.line:colorall(hp_style(U.pct(st.hp, st.maxhp)))
  end
  -- the raw prompt in the line log (log.prompts): with it a recorded session can be played back to the kit
  if EK.settings.on("log.prompts") and EK.settings.get("log.lines") == "all" then
    EK.db.insert("lines", { ts = P.last_time, session = EK.state.session, room = EK.state.room(), text = "<EK2 " .. body .. ">" })
  end
  EK.emit("prompt", st, prev)
  P.status(st)
end

-- Every other prompt: Erion's default prompt, a prompt of yours, or the kit's previous template.
function P.on_plain_prompt(text)
  -- the kit's own prompt (as sent, or already replaced by its short display) is handled by P.on_prompt
  if P.last_display ~= nil and text == P.last_display then return end
  local body = text:match("<EK2 (.*)>%s*$")
  if body and P.parse(body) then return end
  P.last_kind = "plain"
  P.last_plain_time = U.now()
  P.plain_text = text
  if not EK.state.logged_in and looks_in_game(text) then EK.state.in_game() end
  EK.emit("plain_prompt", text)
  if EK.state.logged_in and EK.settings.on("prompt.auto") then P.auto_setup() end
end

-- Sets the template once per character and connection, so a refused or edited prompt is never fought over.
function P.auto_setup()
  local who = EK.state.char or "?"
  if P.setup_sent[who] then return end
  -- only as the answer to a line you just typed (assist.lua): else offered as a link
  if EK.assist and EK.assist.responding and not EK.assist.responding() then
    if not P.setup_offered then
      P.setup_offered = true
      local text = "the kit's prompt is not set for " .. who
      if EK.phrases and EK.phrases.link then EK.phrases.link(text, "ek setup") else EK.echo(text .. ": 'ek setup'.", "yellow") end
    end
    return
  end
  P.setup_sent[who] = true
  EK.echo("Setting " .. who .. "'s prompt to the kit's format (the map, fights and stats read it from every prompt).")
  EK.echo("The kit shows it as a short prompt. 'ek set prompt.auto off' and 'prompt all' undo this.")
  P.send_template()
end

function P.send_template()
  azmud.send("prompt " .. P.TEMPLATE)
  azmud.send("prompt battle " .. P.TEMPLATE)
end

function P.setup()
  P.setup_sent[EK.state.char or "?"] = true
  P.send_template()
  EK.echo("Prompt and battle prompt set to the ErionKit template.")
  EK.echo("Also turn on condensed combat lines once: type 'battlespam list', and if Condensed is off, 'battlespam condensed'.")
  EK.echo("Optional: 'toggle petattack' so your undead assist without orders.")
end

function P.on_line(text)
  if P.is_prompt_text(text) then return end
  -- a prompt the MUD ended (IAC GA) is also processed as a line right after the prompt triggers: it is not output
  if P.plain_text ~= nil and text == P.plain_text then P.plain_text = nil; return end
  EK.emit("line", text)
end

function P.init()
  EK.listen("connect", function() P.setup_sent = {}; P.last_kind = nil end)
  EK.trigger("prompt", [[<EK2 (.*)>\s*$]], function(body) P.on_prompt(body) end, { prompt = true })
  EK.trigger("plainprompt", [[^(.*)$]], function(text) P.on_plain_prompt(text) end, { prompt = true, online = false })
  -- the one catch-all: every complete MUD line goes to the modules through the "line" event
  EK.trigger("line", [[^(.*)$]], function(text) P.on_line(text) end, { priority = 10 })
end

return P
