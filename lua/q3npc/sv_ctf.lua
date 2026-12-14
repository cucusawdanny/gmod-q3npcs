-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Capture the Flag scores and announcements (g_team.c). The flags themselves are q3npc_flag_red / _blue.
util.AddNetworkString("q3npc_ctf")

local function teamName(t) return t == Q3NPC.TEAM_RED and "Red" or "Blue" end
local function who(ent)
	if not IsValid(ent) then return nil end
	if ent:IsPlayer() then return ent:Nick() end
	if ent.GetBotName then return ent:GetBotName() end
	return nil
end

-- kind: "taken" / "return" / "capture"; flagTeam: whose flag; ent: who did it (may be nil)
function Q3NPC.CTFEvent(kind, flagTeam, ent)
	net.Start("q3npc_ctf")
	net.WriteString(kind)
	net.WriteUInt(flagTeam, 2)
	net.WriteEntity(IsValid(ent) and ent or NULL)
	net.WriteUInt(0, 2)
	net.Broadcast()
	local name = who(ent)
	if kind == "return" and Q3NPC.CTFReturned then Q3NPC.CTFReturned(ent) end
	local flag = teamName(flagTeam) .. " flag"
	if kind == "taken" then
		PrintMessage(HUD_PRINTTALK, string.format("[Q3 CTF] %s got the %s!", name or "Someone", flag))
	elseif kind == "return" then
		PrintMessage(HUD_PRINTTALK, name and string.format("[Q3 CTF] %s returned the %s.", name, flag) or string.format("[Q3 CTF] The %s has returned.", flag))
	end
end

-- Team_CaptureFlagSound / AddTeamScore
function Q3NPC.CTFScore(team, ent)
	local key = team == Q3NPC.TEAM_RED and "Q3CTFRed" or "Q3CTFBlue"
	local otherKey = team == Q3NPC.TEAM_RED and "Q3CTFBlue" or "Q3CTFRed"
	-- AddTeamScore: the announcer says "teams are tied" / "<team> takes the lead" / "<team> scores"
	local mine, other = GetGlobal2Int(key, 0), GetGlobal2Int(otherKey, 0)
	local lead = 0 -- scored
	if mine + 1 == other then lead = 2 -- tied
	elseif mine <= other and mine + 1 > other then lead = 1 end -- took the lead
	SetGlobal2Int(key, mine + 1)
	net.Start("q3npc_ctf")
	net.WriteString("capture")
	net.WriteUInt(team, 2)
	net.WriteEntity(IsValid(ent) and ent or NULL)
	net.WriteUInt(lead, 2)
	net.Broadcast()
	PrintMessage(HUD_PRINTTALK, string.format("[Q3 CTF] %s captured the %s flag! Red %d - Blue %d", who(ent) or teamName(team),
		teamName(team == Q3NPC.TEAM_RED and Q3NPC.TEAM_BLUE or Q3NPC.TEAM_RED), GetGlobal2Int("Q3CTFRed", 0), GetGlobal2Int("Q3CTFBlue", 0)))
	-- the capturing bot gets the credit like a frag (and may taunt)
	if Q3NPC.IsBot(ent) and ent.OnCapture then ent:OnCapture() end
	if Q3NPC.AddCapture then Q3NPC.AddCapture(ent) end
	if Q3NPC.CTFCaptured then Q3NPC.CTFCaptured(ent, team) end
	if Q3NPC.BoardChanged then Q3NPC.BoardChanged() end
	-- capturelimit: that team wins the match; after 6 seconds a new one starts (scores to 0, flags home)
	local limit = Q3NPC.cv.capturelimit:GetInt()
	if limit > 0 and GetGlobal2Int(key, 0) >= limit and not GetGlobal2Bool("Q3CTFOver", false) then
		SetGlobal2Bool("Q3CTFOver", true)
		SetGlobal2Int("Q3CTFWinner", team)
		SetGlobal2Float("Q3CTFOverTime", CurTime())
		PrintMessage(HUD_PRINTTALK, string.format("[Q3 CTF] Capturelimit hit. %s team wins %d to %d!", teamName(team),
			GetGlobal2Int(key, 0), GetGlobal2Int(team == Q3NPC.TEAM_RED and "Q3CTFBlue" or "Q3CTFRed", 0)))
		timer.Create("Q3NPC_CTFNewMatch", 6, 1, function()
			SetGlobal2Int("Q3CTFRed", 0)
			SetGlobal2Int("Q3CTFBlue", 0)
			SetGlobal2Bool("Q3CTFOver", false)
			for _, t in ipairs({ Q3NPC.TEAM_RED, Q3NPC.TEAM_BLUE }) do
				local f = Q3NPC.CTFFlag(t)
				if f and f:GetState() ~= Q3NPC.FLAG_BASE then f:ResetToBase() end
			end
			PrintMessage(HUD_PRINTTALK, "[Q3 CTF] New match!")
		end)
	end
end

concommand.Add("q3npc_ctf_reset", function(ply)
	if IsValid(ply) and not ply:IsAdmin() then return end
	SetGlobal2Int("Q3CTFRed", 0)
	SetGlobal2Int("Q3CTFBlue", 0)
	for _, t in ipairs({ Q3NPC.TEAM_RED, Q3NPC.TEAM_BLUE }) do
		local f = Q3NPC.CTFFlag(t)
		if f and f:GetState() ~= Q3NPC.FLAG_BASE then f:ReturnHome(nil) end
	end
end)
