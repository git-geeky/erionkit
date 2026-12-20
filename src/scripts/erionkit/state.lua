-- Who is playing and what the last prompt said. Kept across 'ek reload'.
local St = EK.keep("state")
local U = EK.util

St.char = St.char or nil
St.session = St.session or nil
St.logged_in = St.logged_in or false
St.cur = St.cur or {}
St.prev = St.prev or {}
St.last_progress = 0

function St.connect()
  St.session = U.newid()
  St.logged_in = false
  local p = azmud.profile() or {}
  EK.db.insert("sessions", { id = St.session, start = U.now(), host = p.host, kit = EK.VERSION })
  EK.emit("connect")
end

function St.disconnect()
  if St.session then
    EK.db.exec("UPDATE sessions SET stop = " .. EK.db.q(U.now()) .. " WHERE id = " .. EK.db.q(St.session))
  end
  EK.emit("disconnect")
  St.logged_in = false
  EK.db.flush()
end

function St.login(name)
  St.char = name
  St.logged_in = true
  if not St.session then St.connect() end
  EK.db.exec("UPDATE sessions SET char = " .. EK.db.q(name) .. " WHERE id = " .. EK.db.q(St.session))
  EK.db.upsert("meta", { k = "last_char", v = name }, { "k" }, "v = excluded.v")
  EK.emit("login", name)
end

-- The kit was (re)loaded while you were already in the game: an in-game prompt is the evidence.
function St.in_game()
  if St.logged_in then return end
  St.logged_in = true
  if not St.session then St.connect() end
  if St.char then
    EK.db.exec("UPDATE sessions SET char = " .. EK.db.q(St.char) .. " WHERE id = " .. EK.db.q(St.session) .. " AND char IS NULL")
  end
  EK.emit("in_game", St.char)
end

-- Common columns for rows written by other modules.
function St.base(extra)
  local row = { ts = U.now(), session = St.session, char = St.char }
  for k, v in pairs(extra or {}) do row[k] = v end
  return row
end

-- The room: from the kit's prompt, else from the room text or MSDP the mapper saw.
function St.room()
  if St.cur.vnum then return St.cur.vnum end
  local here = EK.mapper and EK.mapper.here
  return here and here.vnum or nil
end
function St.area()
  if St.cur.area then return St.cur.area end
  local here = EK.mapper and EK.mapper.here
  return here and here.area or nil
end
function St.hppct() return U.pct(St.cur.hp, St.cur.maxhp) end
-- In a fight: the prompt shows a target, or (blinded: "You are blinded!" hides it, seen live) damage is still flying.
function St.fighting()
  if (St.cur.target or "") ~= "" or St.cur.tpct ~= nil then return true end
  local f = EK.combat and EK.combat.fight
  return f ~= nil and f.blind and f.last_dmg ~= nil and U.now() - f.last_dmg < 4
end

-- Blind (live: 48 times since, each 180 s, "Your physical/magical blindness clears." at the end): the prompt shows
-- "darkness" and "none" for the room and its exits, 'look' answers "You can't see a thing!", items are "something.",
-- corpses and mobs cannot be found by name. Started by any of those answers, ended by the clearing line, a prompt
-- that names a room again, or 200 s with no sign of it.
St.blind_info = St.blind_info
function St.on_blind(line)
  local t = U.now()
  local b = St.blind_info
  if not b then
    b = { since = t, n = 0, skipped = {} }
    St.blind_info = b
    EK.events.record("blind", tostring(line or ""):sub(1, 120), nil)
    EK.emit("blind", true)
  end
  b.last = t
end
function St.blind_end(why)
  local b = St.blind_info
  if not b then return end
  St.blind_info = nil
  local parts = {}
  for k, n in pairs(b.skipped) do parts[#parts + 1] = k .. " x" .. n end
  table.sort(parts)
  EK.events.record("blind_end", string.format("%.0f s, %s", U.now() - b.since, tostring(why)),
    #parts > 0 and ("not sent: " .. table.concat(parts, ", ")):sub(1, 400) or nil)
  EK.emit("blind", false)
end
function St.blind()
  local b = St.blind_info
  if not b then return false end
  if U.now() - (b.last or b.since) > 200 then St.blind_end("no sign for 200 s"); return false end
  return true
end

function St.on_prompt(cur, prev)
  if St.blind_info and (cur.room or "") ~= "" and U.lower(cur.room) ~= "darkness" then St.blind_end("the prompt names the room") end
  -- progress samples: every level change, otherwise at most once a minute while something moved
  local now = U.now()
  local moved = cur.xp ~= prev.xp or cur.gold ~= prev.gold or cur.qp ~= prev.qp or cur.level ~= prev.level
  if moved and (cur.level ~= prev.level or now - St.last_progress >= 60) then
    St.last_progress = now
    EK.db.insert("progress", St.base({ level = cur.level, xp = cur.xp, tnl = cur.tnl, gold = cur.gold, qp = cur.qp,
      hp = cur.hp, maxhp = cur.maxhp, mana = cur.mana, maxmana = cur.maxmana, room = cur.vnum }))
  end
end

function St.init()
  local last = EK.db.one("SELECT v FROM meta WHERE k = 'last_char'")
  if not St.char and last then St.char = last.v end
  EK.trigger("login", [[^Logging in as (\w+)\.]], function(name) St.login(name) end)
  EK.trigger("blind_on", [[(blinds you!|^You are blinded|^You can't see a thing!|^But you can't see anything!)]], function()
    St.on_blind(azmud.line and azmud.line.text)
  end)
  EK.trigger("blind_off", [[^Your (?:\w+ )?blindness clears]], function() St.blind_end(azmud.line and azmud.line.text) end)
  EK.trigger("acctmenu", [[^Welcome to the account menu of]], function() St.logged_in = false end)
  EK.on("onConnect", St.connect)
  EK.on("onDisconnect", St.disconnect)
  EK.listen("prompt", St.on_prompt)
  if azmud.isconnected() and not St.session then St.connect() end
end

return St
