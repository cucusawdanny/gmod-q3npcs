-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III "Game Server" lobby (client): the screen of Quake III's multiplayer start server menu, shown in the
-- void level (maps/q3map_void.bsp) of the map loader. Server side: sv_match.lua.
-- Laid out in Quake III's 640x480 menu space.
local VW, VH = 640, 480
local lobby, setupFrame
local data -- the last lobby state from the server: { cfg, humans, hosts, state, hostname, dedicated }
local mapMats = {}

net.Receive("q3npc_lobby", function()
	data = util.JSONToTable(net.ReadString() or "") or data
end)
net.Receive("q3npc_lobby_open", function() Q3NPC.OpenLobby() end)

local MODE_NAMES = { ffa = "Free For All", tourney = "Tournament", tdm = "Team Deathmatch", ctf = "Capture The Flag" }
local MODE_ORDER = { "ffa", "tourney", "tdm", "ctf" }
local FRAG_VALUES = { 0, 5, 10, 15, 20, 25, 30, 40, 50, 75, 100 }
local TIME_VALUES = { 0, 1, 2, 3, 5, 10, 15, 20, 30, 45, 60 }
local CAP_VALUES = { 0, 1, 2, 3, 5, 8, 10, 15, 20 }
local TEAM_NAMES = { [0] = "Auto", [2] = "Red", [3] = "Blue" }

local ORANGE, YELLOW, RED = Color(255, 128, 0), Color(255, 255, 0), Color(230, 0, 0)
local TEAMCOL = { [0] = ORANGE, [2] = Color(255, 90, 90), [3] = Color(110, 150, 255) }

local function isHost()
	if not (data and data.hosts) then return false end
	return table.HasValue(data.hosts, LocalPlayer():UserID())
end
local function teamMode() return data and data.cfg and (data.cfg.mode == "tdm" or data.cfg.mode == "ctf") end

local function sendCfg()
	if not (data and data.cfg) then return end
	net.Start("q3npc_lobby_cfg")
	net.WriteString(util.TableToJSON(data.cfg))
	net.SendToServer()
end
-- change a setting (host only): applied here at once, then the server confirms to everybody
local function mod(fn)
	if not (isHost() and data and data.cfg and data.state == 0) then return end
	fn(data.cfg)
	sendCfg()
end

local function cycle(list, cur, dir)
	local idx = 1
	for i, v in ipairs(list) do if v == cur then idx = i break end end
	return list[(idx - 1 + dir) % #list + 1]
end

local function sortedBots()
	local t = {}
	for key, prof in pairs(Q3NPC.BotProfiles or {}) do t[#t + 1] = { key = key, name = prof.name or key } end
	table.sort(t, function(a, b) return a.name < b.name end)
	return t
end

local function mapList()
	local out = {}
	if Q3MAP and Q3MAP.FS then
		if not Q3MAP.FS.Mounted and Q3MAP.FS.Mount then Q3MAP.FS.Mount() end
		if Q3MAP.FS.Mounted then
			local ctf = data and data.cfg and data.cfg.mode == "ctf"
			local all = Q3MAP.FS.Maps() or {}
			for _, m in ipairs(all) do
				if not ctf or string.find(m.name, "ctf", 1, true) then out[#out + 1] = m end
			end
			if #out == 0 then out = all end
		end
	end
	return out
end

local function mapMaterial(name)
	if mapMats[name] ~= nil then return mapMats[name] or nil end
	local mat = false
	if Q3MAP and Q3MAP.FS and Q3MAP.FS.Mounted then
		for _, m in ipairs(Q3MAP.FS.Maps() or {}) do
			if m.name == name then
				if m.thumb then mat = Material(m.thumb, "smooth")
				elseif m.levelshot and Q3MAP.GetImageMaterial then mat = Q3MAP.GetImageMaterial(m.levelshot, true) or false end
				break
			end
		end
	end
	mapMats[name] = mat
	return mat or nil
end

local function longName(name)
	if Q3MAP and Q3MAP.FS and Q3MAP.FS.Mounted then
		for _, m in ipairs(Q3MAP.FS.Maps() or {}) do
			if m.name == name then return m.longname end
		end
	end
end

---------------------------------------------------------------------------
-- the screens: Quake III's own look (ui_startserver.c, ui_playersettings.c): bigchars text, the font2_prop banners,
-- the back / fight bitmaps, spin controls that change on a click (right click goes back), menu sounds
---------------------------------------------------------------------------
local SND_IN, SND_MOVE, SND_OUT, SND_BUZZ = "q3npc/misc/menu1.wav", "q3npc/misc/menu2.wav", "q3npc/misc/menu3.wav", "q3npc/misc/menu4.wav"
local mats = {}
local function M(path)
	local m = mats[path]
	if m == nil then m = Material(path, "smooth") mats[path] = m end
	return m
end
local COL_ORANGE, COL_YELLOW, COL_GREY = Color(255, 110, 0), Color(255, 255, 0), Color(150, 90, 40)

local page, mapPage, modelPage = "main", 0, 0
local nameEntry

local function teamOfMe()
	for _, hm in ipairs(data and data.humans or {}) do if hm.uid == LocalPlayer():UserID() then return hm.team end end
	return 0
end

local function slotNameText(s)
	if s.bot == "random" or not Q3NPC.BotProfiles[s.bot] then return "Random" end
	return Q3NPC.BotProfiles[s.bot].name or s.bot
end

local function botKeys()
	local t = { "random" }
	for _, b in ipairs(sortedBots()) do t[#t + 1] = b.key end
	return t
end

local function setSlotKind(i, dirn)
	mod(function(c)
		local s = c.slots[i]
		local nk = cycle({ "open", "closed", "bot" }, s.kind, dirn)
		if nk == "bot" then c.slots[i] = { kind = "bot", bot = s.bot or "random", skill = 0, team = s.team or 0 }
		else c.slots[i] = { kind = nk } end
	end)
end

function Q3NPC.OpenLobby(startPage)
	if IsValid(lobby) then lobby:MakePopup() return lobby end
	net.Start("q3npc_lobby_req")
	net.SendToServer()
	page = startPage or "main"
	local sc = math.min(ScrW() / VW, ScrH() / VH)
	local ox, oy = (ScrW() - VW * sc) / 2, (ScrH() - VH * sc) / 2
	local fontN = "Q3LobbyEntry" .. math.floor(sc * 100)
	surface.CreateFont(fontN, { font = "Verdana", size = math.max(10, math.floor(15 * sc)), weight = 800 })

	local p = vgui.Create("DPanel")
	lobby = p
	p:SetPos(0, 0)
	p:SetSize(ScrW(), ScrH())
	p:MakePopup()
	p:SetKeyboardInputEnabled(false)

	local spots = {}
	local function spot(x, y, w, h, fn, hostOnly, sound)
		spots[#spots + 1] = { x = x, y = y, w = w, h = h, fn = fn, host = hostOnly, snd = sound }
	end
	local function dir(btn) return btn == MOUSE_RIGHT and -1 or 1 end

	-- Quake III text: UI_DrawString in the small font (8 x 16 of 640 x 480), with its drop shadow
	local function Big(text, x, y, col, align, cw, ch)
		cw, ch = cw or 8, ch or 16
		local w = #text * cw
		if align == TEXT_ALIGN_CENTER then x = x - w / 2 elseif align == TEXT_ALIGN_RIGHT then x = x - w end
		surface.SetMaterial(M("q3npc/gfx/2d/bigchars.png"))
		for pass = 1, 2 do
			if pass == 1 then surface.SetDrawColor(0, 0, 0, 255) else surface.SetDrawColor(col.r, col.g, col.b, 255) end
			local d = pass == 1 and 1 or 0
			for i = 1, #text do
				local c = string.byte(text, i)
				if c ~= 32 then
					local u0, v0 = (c % 16) / 16, math.floor(c / 16) / 16
					surface.DrawTexturedRectUV(ox + (x + (i - 1) * cw + d) * sc, oy + (y + d) * sc, cw * sc, ch * sc, u0, v0, u0 + 1 / 16, v0 + 1 / 16)
				end
			end
		end
	end
	local function Img(path, x, y, w, h, a)
		surface.SetMaterial(M(path))
		surface.SetDrawColor(255, 255, 255, a or 255)
		surface.DrawTexturedRect(ox + x * sc, oy + y * sc, w * sc, h * sc)
	end
	local function Banner(slug)
		local path = "q3npc/menu/art/banner_" .. slug .. ".png"
		local m = M(path)
		local w, h = m:Width(), m:Height()
		Img(path, 320 - w / 2, 14, w, h)
	end
	local function mapImage(name, x, y, w, h)
		local mat = mapMaterial(name)
		if mat then
			surface.SetMaterial(mat)
			surface.SetDrawColor(255, 255, 255, 255)
			surface.DrawTexturedRect(ox + x * sc, oy + y * sc, w * sc, h * sc)
		end
	end

	local buildSpots
	local function leaveSetup()
		if IsValid(nameEntry) then
			local v = string.Trim(nameEntry:GetValue())
			if v ~= "" and v ~= LocalPlayer():Nick() then RunConsoleCommand("name", v) end
			nameEntry:Remove()
		end
	end
	local function goPage(np)
		if page == "setup" then leaveSetup() end
		page = np
		buildSpots()
	end
	Q3NPC.LobbyGoto = function(pg) goPage(pg) end
	local function teamSpin(btn)
		net.Start("q3npc_lobby_team")
		net.WriteUInt(cycle({ 0, 2, 3 }, teamOfMe(), dir(btn)), 2)
		net.SendToServer()
	end

	buildSpots = function()
		spots = {}
		if page == "main" then
			spot(40, 90, 330, 22, function(btn) mod(function(c) c.skill = cycle({ 1, 2, 3, 4, 5 }, c.skill, dir(btn)) end) end, true)
			for i = 2, 12 do
				local y = 118 + (i - 1) * 19.7
				spot(40, y, 60, 19, function(btn) setSlotKind(i, dir(btn)) end, true)
				spot(104, y, 150, 19, function(btn)
					if data.cfg.slots[i].kind ~= "bot" then return end
					mod(function(c) c.slots[i].bot = cycle(botKeys(), c.slots[i].bot or "random", dir(btn)) end)
				end, true)
				spot(262, y, 60, 19, function(btn)
					if data.cfg.slots[i].kind ~= "bot" or not teamMode() then return end
					mod(function(c) c.slots[i].team = cycle({ 0, 2, 3 }, c.slots[i].team or 0, dir(btn)) end)
				end, true)
			end
			spot(40, 118, 280, 19, function() goPage("setup") end)
			spot(354, 86, 160, 120, function() goPage("maps") end, true)
			spot(330, 228, 200, 20, function(btn) mod(function(c)
				c.mode = cycle(MODE_ORDER, c.mode, dir(btn))
				if c.mode == "ctf" and not string.find(c.map, "ctf", 1, true) then
					for _, e in ipairs(mapList()) do c.map = e.name break end
				end
			end) end, true)
			spot(300, 277, 240, 17, function(btn)
				mod(function(c)
					if c.mode == "ctf" then c.capturelimit = cycle(CAP_VALUES, c.capturelimit, dir(btn))
					else c.fraglimit = cycle(FRAG_VALUES, c.fraglimit, dir(btn)) end
				end)
			end, true)
			spot(300, 295, 240, 17, function(btn) mod(function(c) c.timelimit = cycle(TIME_VALUES, c.timelimit, dir(btn)) end) end, true)
			spot(300, 313, 240, 17, function() mod(function(c) c.ff = not c.ff end) end, true)
			spot(300, 349, 240, 17, teamSpin)
			spot(300, 367, 240, 17, function() goPage("setup") end)
			spot(0, 416, 128, 64, function() RunConsoleCommand("disconnect") end, false, SND_OUT)
			spot(512, 416, 128, 64, function()
				if not (isHost() and data and data.state == 0) then return end
				net.Start("q3npc_lobby_fight")
				net.SendToServer()
			end, true)
		elseif page == "maps" then
			local list = mapList()
			for k = 0, 8 do
				local e = list[mapPage * 9 + k + 1]
				if e then
					local cx, cy = 90 + (k % 3) * 170, 78 + math.floor(k / 3) * 112
					spot(cx, cy, 128, 100, function()
						mod(function(c) c.map = e.name end)
						goPage("main")
					end, true)
				end
			end
			spot(230, 408, 40, 20, function() if mapPage > 0 then mapPage = mapPage - 1 buildSpots() end end)
			spot(370, 408, 40, 20, function() if (mapPage + 1) * 9 < #mapList() then mapPage = mapPage + 1 buildSpots() end end)
			spot(0, 416, 128, 64, function() goPage("main") end, false, SND_OUT)
		else
			for k = 0, 11 do
				local e = (Q3NPC.PlyModelList or {})[modelPage * 12 + k + 1]
				if e then
					local cx, cy = 90 + (k % 4) * 118, 120 + math.floor(k / 4) * 92
					spot(cx, cy, 64, 64, function() RunConsoleCommand("q3npc_cl_model", e.id) end)
				end
			end
			spot(220, 408, 40, 20, function() if modelPage > 0 then modelPage = modelPage - 1 buildSpots() end end)
			spot(380, 408, 40, 20, function() if (modelPage + 1) * 12 < #(Q3NPC.PlyModelList or {}) then modelPage = modelPage + 1 buildSpots() end end)
			spot(300, 84, 200, 17, teamSpin)
			spot(430, 408, 180, 20, function() RunConsoleCommand("q3npc_cl_model", "") end)
			spot(0, 416, 128, 64, function() goPage("main") end, false, SND_OUT)
		end
	end

	local function makeNameEntry()
		if IsValid(nameEntry) then return end
		nameEntry = vgui.Create("DTextEntry", p)
		nameEntry:SetFont(fontN)
		nameEntry:SetValue(LocalPlayer():Nick())
		nameEntry:SetPos(ox + 200 * sc, oy + 56 * sc)
		nameEntry:SetSize(220 * sc, 22 * sc)
		nameEntry.Paint = function(s, w, h)
			surface.SetDrawColor(0, 0, 0, 255)
			surface.DrawRect(0, 0, w, h)
			surface.SetDrawColor(COL_ORANGE)
			surface.DrawOutlinedRect(0, 0, w, h, 1)
			s:DrawTextEntryText(COL_ORANGE, Color(255, 110, 0, 120), COL_YELLOW)
		end
		nameEntry.OnGetFocus = function() p:SetKeyboardInputEnabled(true) end
		nameEntry.OnLoseFocus = function() p:SetKeyboardInputEnabled(false) end
		nameEntry.OnEnter = function() p:SetKeyboardInputEnabled(false) end
	end

	local lastHover
	buildSpots()

	p.Paint = function(self, w, h)
		surface.SetDrawColor(0, 0, 0, 255)
		surface.DrawRect(0, 0, w, h)
		local mx, my = self:LocalCursorPos()
		local hovered
		for idx, s in ipairs(spots) do
			if mx >= ox + s.x * sc and mx <= ox + (s.x + s.w) * sc and my >= oy + s.y * sc and my <= oy + (s.y + s.h) * sc and (not s.host or isHost()) then hovered = idx end
		end
		if hovered ~= lastHover then
			lastHover = hovered
			if hovered then surface.PlaySound(SND_MOVE) end
		end
		local function hov(x, y, ww)
			return hovered and spots[hovered].x == x and spots[hovered].y == y and spots[hovered].w == ww
		end
		local function col(x, y, ww, enabled)
			if enabled == false then return COL_GREY end
			return hov(x, y, ww) and COL_YELLOW or COL_ORANGE
		end

		if not data or not data.cfg then
			Banner("game_server")
			Big("Waiting for the server...", 320, 240, COL_ORANGE, TEXT_ALIGN_CENTER)
			return
		end
		local c = data.cfg
		local host = isHost()
		local backHov = hovered and spots[hovered].x == 0 and spots[hovered].y == 416

		if page == "main" then
			Banner("game_server")
			local cs = col(40, 90, 330, host)
			Big("Bot Skill:", 45, 95, cs)
			Big(Q3NPC.SkillNames[c.skill] or tostring(c.skill), 155, 95, cs)
			local queue = {}
			for k, hm in ipairs(data.humans or {}) do if k > 1 then queue[#queue + 1] = hm end end
			local me = data.humans and data.humans[1]
			local mc = hov(40, 118, 280) and COL_YELLOW or COL_ORANGE
			Big("Human", 45, 122, mc)
			Big(me and me.n or LocalPlayer():Nick(), 109, 122, mc)
			if teamMode() and me then Big(TEAM_NAMES[me.team], 265, 122, mc) end
			for i = 2, 12 do
				local y = 118 + (i - 1) * 19.7
				local s = c.slots[i]
				local typeText, nameText, h = "Open", nil, nil
				if s.kind == "closed" then typeText = i > 8 and "...." or "Closed"
				elseif s.kind == "bot" then typeText, nameText = "Bot", slotNameText(s)
				else
					h = table.remove(queue, 1)
					if h then typeText, nameText = "Human", h.n end
				end
				Big(typeText, 45, y + 4, col(40, y, 60, host))
				if nameText then
					Big(nameText, 109, y + 4, h and COL_ORANGE or col(104, y, 150, host))
					if teamMode() then Big(TEAM_NAMES[h and h.team or s.team or 0], 265, y + 4, h and COL_ORANGE or col(262, y, 60, host)) end
				end
			end
			-- the map: levelshot in the frame, name and game type below
			Img("q3npc/menu/art/maps_select.png", 318, 47, 311, 311, hov(354, 86, 160) and 255 or 200)
			mapImage(c.map, 356, 88, 156, 117)
			Big(string.upper(c.map), 434, 210, COL_ORANGE, TEXT_ALIGN_CENTER)
			local ln = longName(c.map)
			if ln then Big(ln, 434, 224, COL_ORANGE, TEXT_ALIGN_CENTER, 6, 12) end
			Big(MODE_NAMES[c.mode], 434, 237, col(330, 228, 200, host), TEXT_ALIGN_CENTER)
			-- the rules
			local ctf = c.mode == "ctf"
			local function row(label, val, y, cc)
				Big(label, 448, y, cc, TEXT_ALIGN_RIGHT)
				Big(val, 466, y, cc)
			end
			row(ctf and "Capture Limit:" or "Frag Limit:", tostring(ctf and c.capturelimit or c.fraglimit), 279, col(300, 277, 240, host))
			row("Time Limit:", tostring(c.timelimit), 297, col(300, 295, 240, host))
			row("Friendly Fire:", c.ff and "on" or "off", 315, col(300, 313, 240, host))
			row("Dedicated:", data.dedicated and "Yes" or "No", 333, COL_ORANGE)
			row("Your Team:", teamMode() and TEAM_NAMES[teamOfMe()] or "-", 351, col(300, 349, 240))
			row("Setup:", "Player", 369, col(300, 367, 240))
			row("Hostname:", tostring(data.hostname or ""), 387, COL_ORANGE)
			Img("q3npc/menu/art/back_" .. (backHov and "1" or "0") .. ".png", 0, 416, 128, 64)
			if host and data.state == 0 then
				local fh = hovered and spots[hovered].x == 512
				Img("q3npc/menu/art/fight_" .. (fh and "1" or "0") .. ".png", 512, 416, 128, 64)
			else
				Big(data.state ~= 0 and "Match running" or "Waiting for the host", 620, 448, COL_ORANGE, TEXT_ALIGN_RIGHT)
			end
		elseif page == "maps" then
			Banner("choose_level")
			local list = mapList()
			for k = 0, 8 do
				local e = list[mapPage * 9 + k + 1]
				if e then
					local cx, cy = 90 + (k % 3) * 170, 78 + math.floor(k / 3) * 112
					local on = e.name == c.map or hov(cx, cy, 128)
					mapImage(e.name, cx, cy, 128, 96)
					if on then
						surface.SetDrawColor(255, e.name == c.map and 255 or 110, 0, 255)
						surface.DrawOutlinedRect(ox + (cx - 3) * sc, oy + (cy - 3) * sc, 134 * sc, 102 * sc, 2)
					end
					Big(string.upper(e.name), cx + 64, cy + 98, on and COL_YELLOW or COL_ORANGE, TEXT_ALIGN_CENTER)
				end
			end
			Big("<<", 250, 410, col(230, 408, 40), TEXT_ALIGN_CENTER)
			Big(string.format("%d/%d", mapPage + 1, math.max(1, math.ceil(#list / 9))), 320, 410, COL_ORANGE, TEXT_ALIGN_CENTER)
			Big(">>", 390, 410, col(370, 408, 40), TEXT_ALIGN_CENTER)
			Img("q3npc/menu/art/back_" .. (backHov and "1" or "0") .. ".png", 0, 416, 128, 64)
		else
			Banner("player_settings")
			makeNameEntry()
			Big("Name:", 190, 60, COL_ORANGE, TEXT_ALIGN_RIGHT)
			Big("Team:", 290, 88, COL_ORANGE, TEXT_ALIGN_RIGHT)
			Big(TEAM_NAMES[teamOfMe()], 300, 88, col(300, 84, 200))
			local chosen = GetConVar("q3npc_cl_model"):GetString()
			for k = 0, 11 do
				local e = (Q3NPC.PlyModelList or {})[modelPage * 12 + k + 1]
				if e then
					local cx, cy = 90 + (k % 4) * 118, 120 + math.floor(k / 4) * 92
					local sel = chosen == e.id
					Img(e.icon or "icon16/user.png", cx, cy, 64, 64)
					if sel or hov(cx, cy, 64) then
						surface.SetDrawColor(255, sel and 255 or 110, 0, 255)
						surface.DrawOutlinedRect(ox + (cx - 2) * sc, oy + (cy - 2) * sc, 68 * sc, 68 * sc, 2)
					end
					Big(string.upper(e.label), cx + 32, cy + 68, sel and COL_YELLOW or COL_ORANGE, TEXT_ALIGN_CENTER, 7, 14)
				end
			end
			Big("<<", 240, 410, col(220, 408, 40), TEXT_ALIGN_CENTER)
			Big(string.format("%d/%d", modelPage + 1, math.max(1, math.ceil(#(Q3NPC.PlyModelList or {}) / 12))), 320, 410, COL_ORANGE, TEXT_ALIGN_CENTER)
			Big(">>", 400, 410, col(380, 408, 40), TEXT_ALIGN_CENTER)
			Big("My GMod model", 520, 410, col(430, 408, 180), TEXT_ALIGN_CENTER)
			Img("q3npc/menu/art/back_" .. (backHov and "1" or "0") .. ".png", 0, 416, 128, 64)
		end
	end

	p.OnMousePressed = function(self, btn)
		if not data or not data.cfg then return end
		local mx, my = self:LocalCursorPos()
		for idx = #spots, 1, -1 do
			local s = spots[idx]
			if mx >= ox + s.x * sc and mx <= ox + (s.x + s.w) * sc and my >= oy + s.y * sc and my <= oy + (s.y + s.h) * sc then
				if s.host and not isHost() then surface.PlaySound(SND_BUZZ) return end
				surface.PlaySound(s.snd or SND_IN)
				s.fn(btn)
				return
			end
		end
	end
	p.OnRemove = function() if IsValid(nameEntry) then nameEntry:Remove() end end
	return p
end

-- the player settings screen (the lobby's Setup)
function Q3NPC.OpenPlayerSetup() return Q3NPC.OpenLobby("setup") end

function Q3NPC.CloseLobby()
	if IsValid(lobby) then lobby:Remove() end
	if IsValid(setupFrame) then setupFrame:Remove() end
end
Q3NPC.LobbyOpen = function() return IsValid(lobby) end
Q3NPC.LobbyData = function() return data end
-- (the autotest changes settings through the same path as a click)
Q3NPC.LobbyMod = mod
Q3NPC.LobbyFight = function()
	net.Start("q3npc_lobby_fight")
	net.SendToServer()
end

-- the map is in the lobby level: opens it. Anywhere else the host is taken to the lobby level first
concommand.Add("q3npc_lobby", function()
	if game.GetMap() == "q3map_void" or not file.Exists("maps/q3map_void.bsp", "GAME") then
		Q3NPC.OpenLobby()
	else
		net.Start("q3npc_lobby_enter")
		net.SendToServer()
	end
end)

-- the lobby level opens it by itself when the map loader isn't there to do it
hook.Add("InitPostEntity", "Q3NPC_LobbyAuto", function()
	timer.Simple(5, function()
		if game.GetMap() == "q3map_void" and GetGlobalBool("q3map_empty", false) and not (Q3MAP and Q3MAP.OpenPicker) and not IsValid(lobby) then
			Q3NPC.OpenLobby()
		end
	end)
end)

hook.Add("PopulateToolMenu", "Q3NPC_LobbyMenu", function()
	spawnmenu.AddToolMenuOption("Quake3Settings", "Game Server", "q3npc_q3_lobby", "Game Server", "", "", function(panel)
		panel:ClearControls()
		panel:Help("The Quake III Game Server screen: bot skill, game type, bots per slot, map, frag / time / capture limit and friendly fire. FIGHT loads the map for everyone and starts the match; at the limit the winner is shown and everyone is back in the lobby. Other players join from the server and show up as Human in the slot list.")
		panel:Button("Open the Game Server lobby", "q3npc_lobby")
		panel:Button("Player setup (name, model, team)", "q3npc_setup")
		panel:Button("Abort the running match", "q3npc_match_abort")
	end)
end)
concommand.Add("q3npc_setup", function() Q3NPC.OpenPlayerSetup() end)

---------------------------------------------------------------------------
-- during the match: limits and the winner
---------------------------------------------------------------------------
local function shadow(text, size, x, y, col, align)
	local bm = Material("q3npc/gfx/2d/bigchars.png", "smooth")
	local w = #text * size
	if align == TEXT_ALIGN_CENTER then x = x - w / 2 end
	surface.SetMaterial(bm)
	for pass = 1, 2 do
		if pass == 1 then surface.SetDrawColor(0, 0, 0, 255) else surface.SetDrawColor(col.r, col.g, col.b, 255) end
		local d = pass == 1 and size / 16 or 0
		for n = 1, #text do
			local c = string.byte(text, n)
			if c ~= 32 then
				local u0, v0 = (c % 16) / 16, math.floor(c / 16) / 16
				surface.DrawTexturedRectUV(x + (n - 1) * size + d, y + d, size, size, u0, v0, u0 + 1 / 16, v0 + 1 / 16)
			end
		end
	end
end
hook.Add("HUDPaint", "Q3NPC_MatchHUD", function()
	local st = GetGlobal2Int("Q3MatchState", 0)
	if st == 0 or (Q3NPC.SpecHUDOff and Q3NPC.SpecHUDOff()) then return end
	local mode = GetGlobal2String("Q3MatchMode", "ffa")
	local fl, tl, cl = GetGlobal2Int("Q3MatchFragLimit", 0), GetGlobal2Int("Q3MatchTimeLimit", 0), GetGlobal2Int("Q3MatchCaptureLimit", 0)
	local parts = { MODE_NAMES[mode] or "" }
	if fl > 0 then parts[#parts + 1] = "Fraglimit " .. fl end
	if cl > 0 then parts[#parts + 1] = "Capturelimit " .. cl end
	if tl > 0 then
		local left = math.max(0, tl * 60 - (CurTime() - GetGlobal2Float("Q3MatchStart", CurTime())))
		parts[#parts + 1] = string.format("Time %d:%02d", math.floor(left / 60), math.floor(left % 60))
	end
	shadow(table.concat(parts, "  "), ScrH() / 480 * 12, ScrW() / 2, ScrH() / 480 * 4, color_white, TEXT_ALIGN_CENTER)
	if st == 2 then
		local w = GetGlobal2String("Q3MatchWinner", "")
		local team = GetGlobal2Int("Q3MatchWinTeam", 0)
		local col = TEAMCOL[team] or color_white
		shadow(w ~= "" and string.upper(w) .. " WINS" or "DRAW", ScrH() / 480 * 32, ScrW() / 2, ScrH() * 0.2, col, TEXT_ALIGN_CENTER)
		shadow("Back to the lobby in a moment", ScrH() / 480 * 16, ScrW() / 2, ScrH() * 0.2 + ScrH() / 480 * 40, color_white, TEXT_ALIGN_CENTER)
	end
end)
