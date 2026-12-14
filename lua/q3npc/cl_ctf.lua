-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Capture the Flag on the client: Quake III's team sounds (cg_event.c EV_GLOBAL_TEAM_SOUND, from the
-- local player's side) and a small score / flag status HUD while both flags are on the map.
local cvAnnouncer = GetConVar("q3npc_cl_announcer")

local function snd(path)
	surface.PlaySound(Q3NPC.Sound((string.find(path, "/", 1, true) and "" or "teamplay/") .. path .. ".wav"))
end
local function voice(path, delay)
	if cvAnnouncer and not cvAnnouncer:GetBool() then return end
	timer.Simple(delay or 0.9, function() snd(path) end)
end

net.Receive("q3npc_ctf", function()
	local kind, flagTeam, ent = net.ReadString(), net.ReadUInt(2), net.ReadEntity()
	local lead = net.ReadUInt(2)
	local me = LocalPlayer()
	local myTeam = IsValid(me) and Q3NPC.PlayerTeam(me) or 0
	local red = Q3NPC.TEAM_RED
	if kind == "capture" then
		-- flagTeam is the capturing team here
		-- your team's fanfare; no siren for the other team's capture (only the announcer)
		if myTeam == flagTeam then snd("flagcapture_yourteam") end
		-- AddTeamScore's announcer: tied, took the lead, or just scored
		if lead == 2 then voice("feedback/teamstied")
		elseif lead == 1 then voice("feedback/" .. (flagTeam == red and "redleads" or "blueleads"))
		else voice(flagTeam == red and "voc_red_scores" or "voc_blue_scores") end
	elseif kind == "return" then
		snd(myTeam == flagTeam and "flagreturn_yourteam" or "flagreturn_opponent")
		voice(flagTeam == red and "voc_red_returned" or "voc_blue_returned")
	elseif kind == "taken" then
		if ent == me then
			snd("flagtaken_yourteam")
			voice("voc_you_flag")
		elseif myTeam == flagTeam then
			snd("flagtaken_opponent")
			voice("voc_enemy_flag")
		elseif myTeam ~= 0 then
			snd("flagtaken_yourteam")
			voice("voc_team_flag")
		else
			snd(flagTeam == red and "flagtk_red" or "flagtk_blu")
		end
	end
	local dbg = Q3NPC.Debug
	if dbg then dbg.ctfEvents = (dbg.ctfEvents or "") .. kind .. ":" .. flagTeam .. " " end
end)

-- CG_DrawTeamScores-like box: red and blue score with the flag icon of each team (dim while dropped,
-- blinking while taken), top right
local icons = {}
local function icon(path)
	local m = icons[path]
	if not m then m = Material(path, "smooth"); icons[path] = m end
	return m
end
-- shown while a flag is on the map (any team), gone when the last one is removed; only the teams that
-- have a flag get a box
local cvCtfHud = GetConVar("q3npc_cl_ctfbox")
hook.Add("HUDPaint", "Q3NPC_CTF", function()
if not cvCtfHud:GetBool() or Q3NPC.SpecHUDOff() then return end
	local fr, fb = GetGlobal2Int("Q3CTFFlag2", 0), GetGlobal2Int("Q3CTFFlag3", 0)
	if fr == 0 and fb == 0 then return end
	local u = ScrH() / 864
	local w, h = 64 * u, 40 * u
	local x, y = ScrW() - 2 * w - 24 * u, 24 * u
	local col = 0
	for _, t in ipairs({ Q3NPC.TEAM_RED, Q3NPC.TEAM_BLUE }) do
		local g = GetGlobal2Int("Q3CTFFlag" .. t, 0)
		if g == 0 then continue end
		col = col + 1
		local bx = x + (col - 1) * w
		local red = t == Q3NPC.TEAM_RED
		surface.SetDrawColor(red and 200 or 40, 40, red and 40 or 200, 160)
		surface.DrawRect(bx, y, w - 4 * u, h)
		draw.SimpleTextOutlined(tostring(GetGlobal2Int(red and "Q3CTFRed" or "Q3CTFBlue", 0)), "DermaLarge", bx + (w - 4 * u) / 2, y + h / 2,
			color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, 1, color_black)
		local s = g - 1
		local a = 255
		if s == Q3NPC.FLAG_DROPPED then a = 110 elseif s == Q3NPC.FLAG_TAKEN then a = (math.floor(CurTime() * 2) % 2 == 0) and 255 or 60 end
		surface.SetDrawColor(255, 255, 255, a)
		surface.SetMaterial(icon(red and "q3npc/icons/iconf_red.png" or "q3npc/icons/iconf_blu.png"))
		surface.DrawTexturedRect(bx + (w - 4 * u) / 2 - 16 * u, y + h + 2 * u, 32 * u, 32 * u)
	end
end)
