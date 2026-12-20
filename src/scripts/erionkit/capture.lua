-- Collects the MUD's response to a command (every line until the next prompt) and hands it to a parser.
-- Every capture is also stored raw in the captures table, so it can be re-parsed later.
local C = {}
local U = EK.util

C.parsers = {}      -- kind -> function(lines, capture)
C.watch = {}        -- { pattern = lua pattern on the typed command, kind = ... }
C.active = nil
C.TIMEOUT = 6

-- parser(lines, cap) is called with the captured lines; patterns are Lua patterns matched against
-- the lower-cased command you type (e.g. "^lore%s") that start a passive capture.
function C.register(kind, parser, patterns)
  C.parsers[kind] = parser
  for _, p in ipairs(patterns or {}) do C.watch[#C.watch + 1] = { pattern = p, kind = kind } end
end

local function finish(reason)
  local cap = C.active
  if not cap then return end
  C.active = nil
  if #cap.lines == 0 then return end
  local raw = table.concat(cap.lines, "\n")
  EK.db.insert("captures", { ts = U.now(), char = EK.state.char, kind = cap.kind, command = cap.command, raw = raw })
  local parser = C.parsers[cap.kind]
  EK.emit("captured", cap.kind, cap.lines, cap)
  if parser then
    local ok, res = pcall(parser, cap.lines, cap)
    if not ok then EK.warn("parsing " .. cap.kind .. " failed: " .. tostring(res)) end
    return ok and res or nil
  end
end

-- Starts collecting; send = true also sends the command.
function C.begin(kind, command, send, extra)
  if C.active then finish("superseded") end
  C.active = { kind = kind, command = command, lines = {}, started = U.now(), extra = extra }
  if send then azmud.send(command) end
end

-- Erion answers commands in the order they were sent, each answer ending with a prompt. Commands sent while an
-- earlier one is still unanswered (a spell's lag) wait in this queue: a watched command starts collecting only
-- when every command before it has had its prompt, so its capture holds its own answer and not the spell's.
C.queue = C.queue or {}     -- { cmd, w (watch entry or nil), ts }, oldest first

local function start_head()
  local e = C.queue[1]
  if e and e.w and not C.active then
    C.active = { kind = e.w.kind, command = e.cmd, lines = {}, started = U.now(), entry = e }
  end
end

-- Answers that start with a known header begin their capture at that line, even when Erion sent no prompt between
-- them and the answer before (live: "Wimpy set to 250 hitpoints." ran straight into "You are wearing:").
C.HEADERS = { eq = "^You are wearing:", inventory = "^You are carrying:" }

local function header_start(text)
  for i, e in ipairs(C.queue) do
    local h = e.w and C.HEADERS[e.w.kind]
    if h and text:find(h) and not (C.active and C.active.entry == e) then
      if C.active then finish("superseded") end
      for _ = 1, i - 1 do table.remove(C.queue, 1) end
      C.active = { kind = e.w.kind, command = e.cmd, lines = {}, started = U.now(), entry = e }
      return
    end
  end
end

function C.on_line(text)
  if text:find("^You are ") then header_start(text) end
  local cap = C.active
  if not cap then return end
  if U.now() - cap.started > C.TIMEOUT then
    if C.queue[1] == cap.entry then table.remove(C.queue, 1) end
    finish("timeout")
    return
  end
  cap.lines[#cap.lines + 1] = text
end

function C.on_prompt()
  local cap = C.active
  if cap then
    if #cap.lines == 0 and U.now() - cap.started <= C.TIMEOUT then return end   -- its answer has not come yet
    -- off the queue before its parser runs: a parser that sends the next command (loreall) must not see this
    -- answered command at the head and capture it again
    if cap.entry and C.queue[1] == cap.entry then table.remove(C.queue, 1) end
    -- a parser returns "again" when the block was not its answer (live: "[Global Junkyard] Starting in 1 minute..."
    -- arrived with its own prompt between 'lore spore' and the lore): keep waiting for the real answer, twice at most
    if finish("prompt") == "again" and cap.entry and (cap.again or 0) < 2 then
      table.insert(C.queue, 1, cap.entry)
      C.active = { kind = cap.kind, command = cap.command, lines = {}, started = U.now(), entry = cap.entry,
                   again = (cap.again or 0) + 1 }
      return
    end
  elseif C.queue[1] then
    table.remove(C.queue, 1)      -- the prompt ending the answer to the oldest (unwatched) command
  end
  start_head()
end

function C.on_input(cmd)
  local now = U.now()
  while C.queue[1] and now - C.queue[1].ts > C.TIMEOUT do
    if C.active and C.active.entry == C.queue[1] then finish("timeout") end
    table.remove(C.queue, 1)
  end
  local low = U.lower(U.trim(cmd))
  local hit
  for _, w in ipairs(C.watch) do
    if low:find(w.pattern) then hit = w; break end
  end
  C.queue[#C.queue + 1] = { cmd = U.trim(cmd), w = hit, ts = now }
  if #C.queue > 30 then table.remove(C.queue, 1) end
  start_head()
end

function C.init()
  C.active = nil
  C.queue = {}
  EK.listen("line", C.on_line)
  EK.listen("prompt", function() C.on_prompt() end)
end

return C
