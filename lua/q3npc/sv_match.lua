-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III "Game Server" lobby and match flow (server). The lobby UI is cl_lobby.lua.
-- The host sets the game in the lobby (a void level, maps/q3map_void.bsp of the map loader); FIGHT stores the
-- match (data/q3npc/match.json), changes level to the chosen Quake III map, spawns the chosen bots there, ends the
-- match at the frag / time / capture limit with the winner shown, then everybody returns to the lobby.
util.AddNetworkString("q3npc_lobby")       -- server -> client: the lobby state (JSON)
util.AddNetworkString("q3npc_lobby_req")   -- client -> server: send me the lobby state
util.AddNetworkString("q3npc_lobby_cfg")   -- client (host) -> server: the new settings (JSON)
util.AddNetworkString("q3npc_lobby_fight") -- client (host) -> server: FIGHT
util.AddNetworkString("q3npc_lobby_team")  -- client -> server: my team (0 none / auto, 2 red, 3 blue)
util.AddNetworkString("q3npc_lobby_enter") -- client (host) -> server: go to the lobby level
util.AddNetworkString("q3npc_lobby_open")  -- server -> client: open the lobby window

local CFG_FILE, MATCH_FILE = "q3npc/lobby.json", "q3npc/match.json"
local MAX_SLOTS = 12
local VOID = "q3map_void"
local MODES = { ffa = true, tourney = true, tdm = true, ctf = true }
-- settings the match overrides, put back when it ends
local OVERRIDES = { "q3npc_friendlyfire", "q3npc_ctf_capturelimit", "q3npc_respawn" }
Q3NPC.MatchEndDelay = 10 -- seconds the winner is shown before everyone goes back to the lobby

file.CreateDir("q3npc")

local function defaults()
	local slots = { { kind = "human" } }
	for i = 2, MAX_SLOTS do slots[i] = { kind = i <= 8 and "open" or "closed" } end
	return { skill = 2, mode = "ffa", map = "q3dm17", fraglimit = 20, timelimit = 0, capturelimit = 8, ff = true, slots = slots, hteam = {} }
end

local function clampInt(v, lo, hi, d) return math.Clamp(math.floor(tonumber(v) or d), lo, hi) end

local function sanitize(c, old)
	local d = defaults()
	if type(c) ~= "table" then return d end
	local out = {}
	out.skill = clampInt(c.skill, 1, 5, 2)
	out.mode = MODES[c.mode] and c.mode or "ffa"
	out.map = string.lower((string.gsub(tostring(c.map or d.map), "[^%w_%-]", "")))
	if out.map == "" then out.map = d.map end
	out.fraglimit = clampInt(c.fraglimit, 0, 999, 20)
	out.timelimit = clampInt(c.timelimit, 0, 999, 0)
	out.capturelimit = clampInt(c.capturelimit, 0, 100, 8)
	out.ff = c.ff ~= false
	out.slots = { { kind = "human" } }
	for i = 2, MAX_SLOTS do
		local s = istable(c.slots) and c.slots[i]
		local o = { kind = "closed" }
		if istable(s) then
			if s.kind == "open" then o.kind = "open"
			elseif s.kind == "bot" then
				local key = string.lower(tostring(s.bot or "random"))
				if key ~= "random" and not Q3NPC.BotProfiles[key] then key = "random" end
				o = { kind = "bot", bot = key, skill = clampInt(s.skill, 0, 5, 0), team = (s.team == 2 or s.team == 3) and s.team or 0 }
			end
		end
		out.slots[i] = o
	end
	out.hteam = {}
	local h = old and old.hteam or c.hteam
	if istable(h) then
		for k, v in pairs(h) do
			if (v == 2 or v == 3) and string.match(tostring(k), "^%d+$") then out.hteam[tostring(k)] = v end
		end
	end
	return out
end

local cfg
local function saveCfg() file.Write(CFG_FILE, util.TableToJSON(cfg)) end
do
	local raw = file.Read(CFG_FILE, "DATA")
	cfg = sanitize(raw and util.JSONToTable(raw) or nil)
end
Q3NPC.LobbyConfig = function() return cfg end

local function readMatch()
	local raw = file.Read(MATCH_FILE, "DATA")
	return raw and util.JSONToTable(raw) or nil
end
local function writeMatch(m) file.Write(MATCH_FILE, util.TableToJSON(m)) end

local function isHost(p)
	return IsValid(p) and (p:IsListenServerHost() or p:IsSuperAdmin())
end
local function pid(p) return p:SteamID64() or ("u" .. p:UserID()) end

local function state() return GetGlobal2Int("Q3MatchState", 0) end

local function humansList()
	local t = {}
	for _, p in ipairs(player.GetHumans()) do
		t[#t + 1] = { n = p:Nick(), id = pid(p), uid = p:UserID(), host = isHost(p), team = cfg.hteam[pid(p)] or 0, model = p:GetInfo("q3npc_cl_model") or "" }
	end
	table.sort(t, function(a, b)
		if a.host ~= b.host then return a.host end
		return a.uid < b.uid
	end)
	return t
end

local function send(ply)
	local hosts = {}
	for _, p in ipairs(player.GetHumans()) do if isHost(p) then hosts[#hosts + 1] = p:UserID() end end
	net.Start("q3npc_lobby")
	net.WriteString(util.TableToJSON({ cfg = cfg, humans = humansList(), hosts = hosts, state = state(), hostname = GetHostName(), dedicated = game.IsDedicated() }))
	if IsValid(ply) then net.Send(ply) else net.Broadcast() end
end
Q3NPC.LobbySend = send

net.Receive("q3npc_lobby_req", function(_, ply) send(ply) end)
net.Receive("q3npc_lobby_cfg", function(_, ply)
	if not isHost(ply) or state() ~= 0 then return end
	local c = util.JSONToTable(net.ReadString() or "")
	cfg = sanitize(c, cfg)
	saveCfg()
	send()
end)
net.Receive("q3npc_lobby_team", function(_, ply)
	local t = net.ReadUInt(2)
	if t ~= 2 and t ~= 3 then t = 0 end
	cfg.hteam[pid(ply)] = (t ~= 0) and t or nil
	if state() == 0 then saveCfg() end
	send()
end)
hook.Add("PlayerInitialSpawn", "Q3NPC_LobbyJoin", function() timer.Simple(2, send) end)
hook.Add("PlayerDisconnected", "Q3NPC_LobbyLeave", function() timer.Simple(0.5, send) end)

---------------------------------------------------------------------------
-- level changes
---------------------------------------------------------------------------
local function voidAvailable() return file.Exists("maps/" .. VOID .. ".bsp", "GAME") end

local function goLevel(name)
	if file.Exists("maps/" .. name .. ".bsp", "GAME") then
		file.Delete("q3map/next_map.txt")
		RunConsoleCommand("changelevel", name)
		return true
	end
	if voidAvailable() and Q3MAP and Q3MAP.FS and Q3MAP.FS.Exists("maps/" .. name .. ".bsp") then
		file.CreateDir("q3map")
		file.Write("q3map/next_map.txt", name) -- (the map loader builds this map in the void level)
		RunConsoleCommand("changelevel", VOID)
		return true
	end
	return false
end

local function restoreOverrides(m)
	for name, v in pairs(m and m.saved or {}) do
		local cv = GetConVar(name)
		if cv and cv:GetString() ~= v then RunConsoleCommand(name, v) end
	end
	if m then m.saved = nil end
end

local function removeBots()
	timer.Remove("Q3NPC_MatchSpawn")
	for _, e in ipairs(ents.FindByClass("q3npc_bot*")) do e:Remove() end
end

-- the match is over (or aborted): settings back, bots away, everyone to the lobby
local function toLobby()
	timer.Remove("Q3NPC_MatchCheck")
	timer.Remove("Q3NPC_MatchReturn")
	local m = readMatch()
	if m then
		restoreOverrides(m)
		m.active = false
		writeMatch(m)
	end
	removeBots()
	SetGlobal2Int("Q3MatchState", 0)
	Q3NPC.ResetScores()
	if game.GetMap() ~= VOID and voidAvailable() then
		file.Delete("q3map/next_map.txt")
		RunConsoleCommand("changelevel", VOID)
	else
		send()
		net.Start("q3npc_lobby_open")
		net.Broadcast()
	end
end
Q3NPC.MatchToLobby = toLobby

---------------------------------------------------------------------------
-- starting
---------------------------------------------------------------------------
local function teamModeOf(mode) return mode == "tdm" or mode == "ctf" end

-- the bots the settings ask for: { key, skill, team }
local function botRoster(c)
	local list, counts = {}, { [2] = 0, [3] = 0 }
	local team = teamModeOf(c.mode)
	-- humans on a team count for it
	for _, p in ipairs(player.GetHumans()) do
		local t = c.hteam[pid(p)]
		if team and t then counts[t] = counts[t] + 1 end
	end
	for i = 2, MAX_SLOTS do
		local s = c.slots[i]
		if s.kind == "bot" and not (c.mode == "tourney" and #list >= 1) then
			local t = 0
			if team then
				t = s.team
				if t == 0 then t = counts[2] <= counts[3] and 2 or 3 end
				counts[t] = counts[t] + 1
			end
			list[#list + 1] = { key = s.bot or "random", skill = s.skill > 0 and s.skill or c.skill, team = t }
		end
	end
	return list
end

local function applyOverrides(c, m)
	m.saved = m.saved or {}
	for _, n in ipairs(OVERRIDES) do
		if m.saved[n] == nil and GetConVar(n) then m.saved[n] = GetConVar(n):GetString() end
	end
	writeMatch(m)
	RunConsoleCommand("q3npc_friendlyfire", c.ff and "1" or "0")
	RunConsoleCommand("q3npc_respawn", "2") -- (Quake III: a new spawn point each time)
	if c.mode == "ctf" then RunConsoleCommand("q3npc_ctf_capturelimit", tostring(c.capturelimit)) end
end

local function assignHumanTeam(p, c, counts)
	if not teamModeOf(c.mode) then p:SetNW2Int("Q3NPCTeam", 0) return end
	local t = c.hteam[pid(p)]
	if not t then
		t = counts[2] <= counts[3] and 2 or 3
	end
	counts[t] = counts[t] + 1
	p:SetNW2Int("Q3NPCTeam", t)
end

local function teamScore(entries, t)
	local s = 0
	for _, e in ipairs(entries) do if e.team == t then s = s + e.frags end end
	return s
end

local function finish(text, team)
	if state() ~= 1 then return end
	SetGlobal2Int("Q3MatchState", 2)
	SetGlobal2String("Q3MatchWinner", text)
	SetGlobal2Int("Q3MatchWinTeam", team or 0)
	timer.Remove("Q3NPC_CTFNewMatch") -- (the CTF flow starts its own new match: the lobby follows instead)
	PrintMessage(HUD_PRINTTALK, text ~= "" and string.format("[Q3 Match] %s wins the match!", text) or "[Q3 Match] The match is a draw.")
	Q3NPC.MatchResult = { winner = text, team = team or 0, entries = Q3NPC.BoardEntries and Q3NPC.BoardEntries() or {} }
	timer.Create("Q3NPC_MatchReturn", Q3NPC.MatchEndDelay, 1, toLobby)
end

local function check()
	if state() ~= 1 then return end
	local mode = GetGlobal2String("Q3MatchMode", "ffa")
	local entries = Q3NPC.BoardEntries and Q3NPC.BoardEntries() or {}
	local fl = GetGlobal2Int("Q3MatchFragLimit", 0)
	local tl = GetGlobal2Int("Q3MatchTimeLimit", 0)
	local timeUp = tl > 0 and CurTime() - GetGlobal2Float("Q3MatchStart", CurTime()) >= tl * 60
	if mode == "ctf" then
		if GetGlobal2Bool("Q3CTFOver", false) then
			local t = GetGlobal2Int("Q3CTFWinner", 0)
			return finish(t == Q3NPC.TEAM_RED and "Red team" or "Blue team", t)
		end
		if timeUp then
			local r, b = GetGlobal2Int("Q3CTFRed", 0), GetGlobal2Int("Q3CTFBlue", 0)
			if r == b then return finish("", 0) end
			return finish(r > b and "Red team" or "Blue team", r > b and Q3NPC.TEAM_RED or Q3NPC.TEAM_BLUE)
		end
	elseif mode == "tdm" then
		local r, b = teamScore(entries, Q3NPC.TEAM_RED), teamScore(entries, Q3NPC.TEAM_BLUE)
		if fl > 0 and (r >= fl or b >= fl) then
			return finish(r >= b and "Red team" or "Blue team", r >= b and Q3NPC.TEAM_RED or Q3NPC.TEAM_BLUE)
		end
		if timeUp then
			if r == b then return finish("", 0) end
			return finish(r > b and "Red team" or "Blue team", r > b and Q3NPC.TEAM_RED or Q3NPC.TEAM_BLUE)
		end
	else
		local top, second = entries[1], entries[2]
		if top and fl > 0 and top.frags >= fl then return finish(top.name, 0) end
		if timeUp and top then
			if second and second.frags == top.frags then return finish("", 0) end
			return finish(top.name, 0)
		end
	end
end

local function beginMatch(m)
	if state() ~= 0 then return end
	local c = sanitize(m.cfg)
	c.hteam = m.cfg and istable(m.cfg.hteam) and sanitize({ hteam = m.cfg.hteam }).hteam or {}
	m.started = true
	writeMatch(m)
	applyOverrides(c, m)
	Q3NPC.ResetScores()
	local mode = c.mode
	SetGlobal2String("Q3MatchMode", mode)
	SetGlobal2Int("Q3MatchFragLimit", mode == "ctf" and 0 or c.fraglimit)
	SetGlobal2Int("Q3MatchTimeLimit", c.timelimit)
	SetGlobal2Int("Q3MatchCaptureLimit", mode == "ctf" and c.capturelimit or 0)
	SetGlobal2Float("Q3MatchStart", CurTime())
	SetGlobal2String("Q3MatchWinner", "")
	SetGlobal2Int("Q3MatchWinTeam", 0)
	SetGlobal2Int("Q3MatchState", 1)

	local roster = botRoster(c)
	Q3NPC.MatchRoster = roster
	-- humans: their team (lobby choice, else the smaller team), a fresh spawn
	local counts = { [2] = 0, [3] = 0 }
	for _, r in ipairs(roster) do if r.team ~= 0 then counts[r.team] = counts[r.team] + 1 end end
	for _, p in ipairs(player.GetHumans()) do
		assignHumanTeam(p, c, counts)
		p:Spawn()
	end
	local i = 0
	if #roster > 0 then timer.Create("Q3NPC_MatchSpawn", 0.25, #roster, function()
		i = i + 1
		local r = roster[i]
		if not r then return end
		local pos, ang = Q3NPC.RandomSpawnPoint(r.team)
		if not pos then return end
		local e = Q3NPC.SpawnBot({ profile = r.key, team = r.team, skill = r.skill }, pos, ang)
		if IsValid(e) then e.q3Match = true end
	end) end
	local names = { ffa = "Free For All", tourney = "Tournament", tdm = "Team Deathmatch", ctf = "Capture the Flag" }
	PrintMessage(HUD_PRINTTALK, string.format("[Q3 Match] %s on %s: %s %d, time limit %d, %d bots, %s.", names[mode], game.GetMap(),
		mode == "ctf" and "capture limit" or "frag limit", mode == "ctf" and c.capturelimit or c.fraglimit, c.timelimit, #roster, Q3NPC.SkillName(c.skill)))
	if mode == "ctf" and not Q3NPC.CTFFlag(Q3NPC.TEAM_RED) then
		PrintMessage(HUD_PRINTTALK, "[Q3 Match] This map has no CTF flags: pick a CTF map for Capture the Flag.")
	end
	timer.Create("Q3NPC_MatchCheck", 0.5, 0, check)
end

-- FIGHT: change level to the map (the lobby is the void level), the match starts there
function Q3NPC.StartMatch(ply)
	if state() ~= 0 then return false, "a match is running" end
	local c = sanitize(cfg, cfg)
	local m = { active = true, started = false, cfg = c, stamp = os.time(), saved = {} }
	for _, n in ipairs(OVERRIDES) do if GetConVar(n) then m.saved[n] = GetConVar(n):GetString() end end
	writeMatch(m)
	if game.GetMap() == c.map or not (voidAvailable() and Q3MAP) then
		-- (already on it, or no level changes possible: begin here)
		timer.Simple(0.5, function() beginMatch(readMatch()) end)
		return true
	end
	if not goLevel(c.map) then
		m.active = false
		writeMatch(m)
		return false, "map " .. c.map .. " not found"
	end
	return true
end
net.Receive("q3npc_lobby_fight", function(_, ply)
	if not isHost(ply) then return end
	local ok, why = Q3NPC.StartMatch(ply)
	if not ok and IsValid(ply) then ply:ChatPrint("[Q3 Match] " .. tostring(why)) end
end)
net.Receive("q3npc_lobby_enter", function(_, ply)
	if not isHost(ply) then return end
	if state() ~= 0 or (readMatch() or {}).active then toLobby() return end
	if game.GetMap() ~= VOID and voidAvailable() then
		file.Delete("q3map/next_map.txt")
		RunConsoleCommand("changelevel", VOID)
	end
end)
concommand.Add("q3npc_match_abort", function(ply)
	if IsValid(ply) and not isHost(ply) then return end
	toLobby()
end)
concommand.Add("q3npc_match_start", function(ply)
	if IsValid(ply) and not isHost(ply) then return end
	Q3NPC.StartMatch(ply)
end)

-- a level that was loaded for a match: begin once the Quake III map is built
local pending
hook.Add("InitPostEntity", "Q3NPC_MatchLevel", function()
	local m = readMatch()
	if not (m and m.active) then return end
	if m.started then
		-- (a match left unfinished, a level change in between: settings back)
		restoreOverrides(m)
		m.active = false
		writeMatch(m)
		return
	end
	pending = m
	if not Q3MAP then timer.Simple(3, function() if pending then local p = pending pending = nil beginMatch(p) end end) end
	-- (never waits for ever)
	timer.Simple(180, function() if pending then local p = pending pending = nil beginMatch(p) end end)
end)
hook.Add("Q3MapLoaded", "Q3NPC_MatchLevel", function()
	if not pending then return end
	local p = pending
	pending = nil
	timer.Simple(2.5, function() beginMatch(p) end)
end)

-- a player joining a running match: a team in the team modes
hook.Add("PlayerInitialSpawn", "Q3NPC_MatchJoin", function(ply)
	timer.Simple(1, function()
		if not IsValid(ply) or state() == 0 then return end
		local counts = { [2] = 0, [3] = 0 }
		for _, e in ipairs(player.GetAll()) do
			local t = e ~= ply and Q3NPC.EntTeam and Q3NPC.EntTeam(e) or 0
			if counts[t] then counts[t] = counts[t] + 1 end
		end
		for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do
			local t = b:GetQ3Team()
			if counts[t] then counts[t] = counts[t] + 1 end
		end
		assignHumanTeam(ply, sanitize({ mode = GetGlobal2String("Q3MatchMode", "ffa"), hteam = cfg.hteam }), counts)
	end)
end)
