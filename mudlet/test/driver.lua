-- Test-only driver (never installed for players): reads commands from $EKTEST_DIR/cmd.txt.
--   T <id> <text>   process <text> as if typed (aliases included)
--   L <id> <lua>    run Lua, write "OK <result>" or "ERR <message>" to $EKTEST_DIR/out/<id>.txt
-- Every line from the game is appended to $EKTEST_DIR/lines.txt as "<P|L> <text>" (P: a prompt).
EKT = EKT or {}
local dir = os.getenv("EKTEST_DIR")
if dir and not EKT.started then
  EKT.started = true
  EKT.pos = 0
  local function out(id, text)
    local o = io.open(dir .. "/out/" .. id .. ".tmp", "w")
    o:write(text)
    o:close()
    os.rename(dir .. "/out/" .. id .. ".tmp", dir .. "/out/" .. id .. ".txt")
  end
  EKT.timer = tempTimer(0.03, function()
    local f = io.open(dir .. "/cmd.txt", "r")
    if not f then return end
    local all = f:read("*a")
    f:close()
    local lines = {}
    for l in all:gmatch("[^\n]+") do lines[#lines + 1] = l end
    while EKT.pos < #lines do
      EKT.pos = EKT.pos + 1
      local kind, id, rest = lines[EKT.pos]:match("^(%a) (%S+) ?(.*)$")
      if kind == "T" then
        expandAlias(rest, true)
        out(id, "OK")
      elseif kind == "L" then
        local fn, err = loadstring(rest)
        local ok, res
        if fn then ok, res = pcall(fn) else ok, res = false, err end
        out(id, (ok and "OK " or "ERR ") .. tostring(res))
      end
    end
  end, true)
  EKT.lines = io.open(dir .. "/lines.txt", "a")
  EKT.trig = tempRegexTrigger("^(.*)$", function()
    EKT.lines:write((isPrompt() and "P " or "L ") .. line .. "\n")
    EKT.lines:flush()
  end)
end
