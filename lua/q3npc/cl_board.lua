-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III leaderboard (cg_scoreboard.c): every player and bot with score, deaths, captures and ping,
-- highest score first, on the scoreboard key (Tab) while q3npc_cl_leaderboard is on; red/blue team
-- totals on top when the CTF flags are out. Also the CTF "team wins" banner at the capture limit.
local cvBoard = CreateClientConVar("q3npc_cl_leaderboard", "0", true, false, "Show the Quake III leaderboard on the scoreboard key (Tab) instead of GMod's")

local board = {}
net.Receive("q3npc_board", function()
	local n = net.ReadUInt(8)
	local list = {}
	for i = 1, n do
		list[i] = { name = net.ReadString(), frags = net.ReadInt(16), deaths = net.ReadUInt(16), caps = net.ReadUInt(8),
			team = net.ReadUInt(2), bot = net.ReadBool(), ping = net.ReadUInt(10) }
	end
	board = list
end)
Q3NPC.Leaderboard = function() return board end

surface.CreateFont("Q3NPC_BoardTitle", { font = "Verdana", size = ScreenScale(12), weight = 800 })
surface.CreateFont("Q3NPC_BoardRow", { font = "Verdana", size = ScreenScale(8), weight = 700 })
surface.CreateFont("Q3NPC_Banner", { font = "Verdana", size = ScreenScale(22), weight = 900 })

local showing = false
hook.Add("ScoreboardShow", "Q3NPC_Board", function()
	if not cvBoard:GetBool() then return end
	showing = true
	return true
end)
hook.Add("ScoreboardHide", "Q3NPC_Board", function()
	if not showing then return end
	showing = false
	return true
end)

local TEAMCOL = {
	[0] = Color(255, 255, 255), [1] = Color(160, 255, 160),
	[Q3NPC.TEAM_RED] = Color(255, 90, 90), [Q3NPC.TEAM_BLUE] = Color(110, 150, 255),
}

local function shadowText(text, font, x, y, col, align)
	draw.SimpleText(text, font, x + 2, y + 2, Color(0, 0, 0, 220), align or TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
	draw.SimpleText(text, font, x, y, col, align or TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
end

hook.Add("HUDPaint", "Q3NPC_Board", function()
	if Q3NPC.SpecHUDOff() then return end
	-- capturelimit: the winning team, big, for the few seconds before the next match
	if GetGlobal2Bool("Q3CTFOver", false) and not showing then
		local w = GetGlobal2Int("Q3CTFWinner", 0)
		local red = w == Q3NPC.TEAM_RED
		shadowText(red and "RED TEAM WINS" or "BLUE TEAM WINS", "Q3NPC_Banner", ScrW() / 2, ScrH() * 0.2, red and TEAMCOL[Q3NPC.TEAM_RED] or TEAMCOL[Q3NPC.TEAM_BLUE], TEXT_ALIGN_CENTER)
		shadowText(string.format("Capturelimit hit  %d - %d", GetGlobal2Int("Q3CTFRed", 0), GetGlobal2Int("Q3CTFBlue", 0)), "Q3NPC_BoardRow",
			ScrW() / 2, ScrH() * 0.2 + ScreenScale(26), color_white, TEXT_ALIGN_CENTER)
	end
	if not showing then return end
	local W = math.min(ScrW() * 0.6, ScreenScale(300))
	local x0 = (ScrW() - W) / 2
	local y = ScrH() * 0.12
	local rowH = ScreenScale(10)
	local rows = math.min(#board, math.floor((ScrH() * 0.8 - ScreenScale(40)) / rowH))
	surface.SetDrawColor(0, 0, 0, 170)
	surface.DrawRect(x0 - 12, y - 10, W + 24, ScreenScale(38) + rows * rowH)
	local ctf = GetGlobal2Int("Q3CTFFlag2", 0) ~= 0 or GetGlobal2Int("Q3CTFFlag3", 0) ~= 0
	if ctf then
		if GetGlobal2Bool("Q3CTFOver", false) then
			local red = GetGlobal2Int("Q3CTFWinner", 0) == Q3NPC.TEAM_RED
			shadowText(red and "RED TEAM WINS" or "BLUE TEAM WINS", "Q3NPC_BoardTitle", x0 + W / 2, y - ScreenScale(16), red and TEAMCOL[Q3NPC.TEAM_RED] or TEAMCOL[Q3NPC.TEAM_BLUE], TEXT_ALIGN_CENTER)
		end
		shadowText("Red " .. GetGlobal2Int("Q3CTFRed", 0), "Q3NPC_BoardTitle", x0 + W * 0.25, y, TEAMCOL[Q3NPC.TEAM_RED], TEXT_ALIGN_CENTER)
		shadowText("Blue " .. GetGlobal2Int("Q3CTFBlue", 0), "Q3NPC_BoardTitle", x0 + W * 0.75, y, TEAMCOL[Q3NPC.TEAM_BLUE], TEXT_ALIGN_CENTER)
		local lim = GetConVar("q3npc_ctf_capturelimit")
		if lim and lim:GetInt() > 0 then
			shadowText("Capturelimit " .. lim:GetInt(), "Q3NPC_BoardRow", x0 + W / 2, y + ScreenScale(4), color_white, TEXT_ALIGN_CENTER)
		end
	else
		shadowText("QUAKE III LEADERBOARD", "Q3NPC_BoardTitle", x0 + W / 2, y, color_white, TEXT_ALIGN_CENTER)
	end
	y = y + ScreenScale(18)
	local cols = { { "Score", 0.08 }, { "Deaths", 0.2 }, { "Caps", 0.31 }, { "Ping", 0.41 }, { "Name", 0.5 } }
	for _, c in ipairs(cols) do
		shadowText(c[1], "Q3NPC_BoardRow", x0 + W * c[2], y, Color(255, 220, 0), c[1] == "Name" and TEXT_ALIGN_LEFT or TEXT_ALIGN_CENTER)
	end
	y = y + rowH * 1.3
	local me = LocalPlayer():Nick()
	for i = 1, rows do
		local e = board[i]
		if e.name == me and not e.bot then
			surface.SetDrawColor(255, 255, 255, 40)
			surface.DrawRect(x0 - 6, y - 1, W + 12, rowH)
		end
		local col = TEAMCOL[e.team] or color_white
		shadowText(tostring(e.frags), "Q3NPC_BoardRow", x0 + W * 0.08, y, col, TEXT_ALIGN_CENTER)
		shadowText(tostring(e.deaths), "Q3NPC_BoardRow", x0 + W * 0.2, y, col, TEXT_ALIGN_CENTER)
		shadowText(tostring(e.caps), "Q3NPC_BoardRow", x0 + W * 0.31, y, col, TEXT_ALIGN_CENTER)
		shadowText(e.bot and "BOT" or tostring(e.ping), "Q3NPC_BoardRow", x0 + W * 0.41, y, col, TEXT_ALIGN_CENTER)
		shadowText(e.name, "Q3NPC_BoardRow", x0 + W * 0.5, y, col)
		y = y + rowH
	end
end)

-- the leaderboard became off by default: a saved "on" from the old default is reset once
local cvVer = CreateClientConVar("q3cfgver_cl", "0", true, false, "Addon settings version (one-time default changes)")
hook.Add("InitPostEntity", "Q3NPC_BoardDefault", function()
	if cvVer:GetInt() < 2 then
		RunConsoleCommand("q3npc_cl_leaderboard", "0")
		RunConsoleCommand("q3cfgver_cl", "2")
	end
end)
