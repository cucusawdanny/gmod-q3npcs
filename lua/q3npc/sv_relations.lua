-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Who fights whom.
--   Hostile (FFA): everything that lives, including other hostile bots.
--   Friendly:      allied with players and other friendly bots only; fights every NPC / nextbot and all
--                  other bots.
--   Red / Blue:    fight the other colour, hostile and friendly bots, players on the other team, and
--                  every NPC (q3npc_team_attack_npcs, on by default); teamless players optionally.
-- NPCs fight the bots back (HL2 NPCs are made to hate them; VJ Base NPCs attack nextbots anyway), and
-- anyone who hurts a bot becomes its enemy for a while (Q3 vengefulness), except team mates.

local T_FFA, T_FRIENDLY, T_RED, T_BLUE = Q3NPC.TEAM_FFA, Q3NPC.TEAM_FRIENDLY, Q3NPC.TEAM_RED, Q3NPC.TEAM_BLUE

local ignoreClasses = {
	npc_bullseye = true, npc_enemyfinder = true, npc_furniture = true, npc_launcher = true,
	npc_missiledefense = true, npc_grenade_frag = true, npc_satchel = true, npc_tripmine = true,
	npc_cranedriver = true, npc_apcdriver = true, npc_heli_avoidsphere = true, npc_puppet = true,
	npc_template_maker = true, npc_maker = true, npc_antlion_template_maker = true,
}

local hostileClasses = {
	[CLASS_COMBINE or 9] = true, [CLASS_ZOMBIE or 19] = true, [CLASS_ANTLION or 3] = true,
	[CLASS_HEADCRAB or 12] = true, [CLASS_BARNACLE or 4] = true, [CLASS_MANHACK or 13] = true,
	[CLASS_METROPOLICE or 14] = true, [CLASS_MILITARY or 15] = true, [CLASS_SCANNER or 16] = true,
	[CLASS_STALKER or 17] = true, [CLASS_COMBINE_GUNSHIP or 10] = true, [CLASS_COMBINE_HUNTER or 25] = true,
}

local cvIgnorePlayers = GetConVar("ai_ignoreplayers")

-- cached list of everything a bot could fight
Q3NPC.Targets = Q3NPC.Targets or {}
local nextRebuild = 0

local function isLiving(ent)
	if not IsValid(ent) then return false end
	if ent:IsPlayer() then return ent:Alive() end
	if Q3NPC.IsBot(ent) then return not ent:GetDead() end
	return ent:Health() > 0
end

function Q3NPC.GetTargets()
	local now = CurTime()
	if now < nextRebuild and Q3NPC.Targets then return Q3NPC.Targets end -- (nil: rebuild now, e.g. a player started spectating)
	nextRebuild = now + 0.5
	local list = {}
	for _, ply in ipairs(player.GetAll()) do
		if ply:Alive() and not ply.q3Spec then list[#list + 1] = ply end -- (spectators: sv_spectate.lua)
	end
	for _, ent in ents.Iterator() do
		if (ent:IsNPC() and not ignoreClasses[ent:GetClass()]) or ent:IsNextBot() then
			if isLiving(ent) then list[#list + 1] = ent end
		end
	end
	Q3NPC.Targets = list
	return list
end

-- does this NPC fight players?
function Q3NPC.HatesPlayers(npc)
	if npc:IsNextBot() and not Q3NPC.IsBot(npc) then return true end
	if not npc.Disposition then return false end
	local ply = player.GetAll()[1]
	if IsValid(ply) then
		return npc:Disposition(ply) == D_HT or npc:Disposition(ply) == D_FR
	end
	return hostileClasses[npc:Classify()] or false
end

function Q3NPC.SameTeam(bot, ent)
	local team = bot:GetQ3Team()
	if Q3NPC.IsBot(ent) then
		local other = ent:GetQ3Team()
		if team == T_FFA or other == T_FFA then return false end
		return team == other
	end
	if ent:IsPlayer() then
		if team == T_FRIENDLY then return true end
		local pt = Q3NPC.PlayerTeam(ent)
		return (team == T_RED or team == T_BLUE) and pt == team
	end
	return false
end

-- on the bot's side: a team mate (a player, or a bot of the same team; NPCs never are). Allies don't
-- get grudges and aren't shot through.
function Q3NPC.IsAlly(bot, ent)
	if not IsValid(ent) or ent == bot then return false end
	if ent:IsPlayer() or Q3NPC.IsBot(ent) then return Q3NPC.SameTeam(bot, ent) end
	return false
end

function Q3NPC.IsEnemy(bot, ent)
	if ent == bot or not isLiving(ent) then return false end
	if ent:IsFlagSet(FL_NOTARGET) then return false end
	local team = bot:GetQ3Team()

	if Q3NPC.SameTeam(bot, ent) then return false end
	-- revenge on whoever hurt us
	local g = bot.grudge and bot.grudge[ent]
	if g and g > CurTime() then
		if not (ent:IsPlayer() and cvIgnorePlayers:GetBool()) then return true end
	end

	if Q3NPC.IsBot(ent) then
		-- (same team was handled above: friendly + friendly, red + red, blue + blue)
		return true
	end

	if ent:IsPlayer() then
		if cvIgnorePlayers:GetBool() then return false end
		if team == T_FFA then return true end
		if team == T_FRIENDLY then return false end
		local pt = Q3NPC.PlayerTeam(ent)
		if pt == 0 then return Q3NPC.cv.team_vs_players:GetBool() end
		return pt ~= team
	end

	-- NPCs and other nextbots: hostile and friendly bots fight them all; red / blue bots too unless
	-- q3npc_team_attack_npcs is off, and then still anything that's out to get them
	if team == T_FFA or team == T_FRIENDLY then return true end
	if Q3NPC.cv.team_vs_npcs:GetBool() then return true end
	return ent.Disposition ~= nil and ent:Disposition(bot) == D_HT
end

-- make engine NPCs react to bots the same way
local function relation(npc, bot)
	if not (IsValid(npc) and npc.AddEntityRelationship and IsValid(bot)) or bot:GetDead() then return end
	-- VJ Base NPCs redo their relationships every think from VJ_NPC_Class (see SetModClass)
	if npc.IsVJBaseSNPC then return end
	local team = bot:GetQ3Team()
	local d = D_HT
	if (team == T_RED or team == T_BLUE) and not Q3NPC.cv.team_vs_npcs:GetBool() and not (npc.q3hurtBy and npc.q3hurtBy[bot]) then
		d = D_NU
	end
	npc:AddEntityRelationship(bot, d, 50)
end

-- NPC base mods pick their enemies themselves and attack nextbots by default. VJ Base reads
-- VJ_NPC_Class (allies share a class): Q3 bots get their own classes, so no VJ NPC sides with them.
local modClass = { [T_FRIENDLY] = "CLASS_Q3_FRIENDLY", [T_RED] = "CLASS_Q3_RED", [T_BLUE] = "CLASS_Q3_BLUE" }
function Q3NPC.SetModClass(bot)
	local c = modClass[bot:GetQ3Team()]
	bot.VJ_NPC_Class = c and { c } or nil
	bot.AlliedWithPlayerAllies = nil
	bot.PlayerFriendly = nil
end

-- an NPC hurt by a bot fights back (even a red / blue bot it was neutral to)
hook.Add("PostEntityTakeDamage", "Q3NPC_FightBack", function(target, dmg, took)
	local a = dmg:GetAttacker()
	if not (took and IsValid(target) and target:IsNPC() and Q3NPC.IsBot(a)) then return end
	target.q3hurtBy = target.q3hurtBy or {}
	if not target.q3hurtBy[a] then
		target.q3hurtBy[a] = true
		if target.AddEntityRelationship and not target.IsVJBaseSNPC then target:AddEntityRelationship(a, D_HT, 99) end
	end
end)

function Q3NPC.UpdateRelations(bot)
	for _, ent in ents.Iterator() do
		if ent:IsNPC() and not ent.IsQ3NPC and not ignoreClasses[ent:GetClass()] then relation(ent, bot) end
	end
end

hook.Add("OnEntityCreated", "Q3NPC_Relations", function(ent)
	timer.Simple(0.1, function()
		if not (IsValid(ent) and ent:IsNPC() and not ent.IsQ3NPC) then return end
		for _, bot in ipairs(ents.FindByClass("q3npc_bot*")) do relation(ent, bot) end
	end)
end)

timer.Create("Q3NPC_Relations", 3, 0, function()
	-- (the NPCs found once for all bots: a walk over every entity per bot was a hitch with 50 bots)
	local bots = ents.FindByClass("q3npc_bot*")
	if #bots == 0 then return end
	local npcs = {}
	for _, ent in ents.Iterator() do
		if ent:IsNPC() and not ent.IsQ3NPC and not ignoreClasses[ent:GetClass()] then npcs[#npcs + 1] = ent end
	end
	if #npcs == 0 then return end
	for _, bot in ipairs(bots) do
		for _, npc in ipairs(npcs) do relation(npc, bot) end
	end
end)

---------------------------------------------------------------------------
-- players joining a team
---------------------------------------------------------------------------
local teamArgs = { none = 0, red = 2, blue = 3, ["0"] = 0, ["2"] = 2, ["3"] = 3 }

concommand.Add("q3npc_jointeam", function(ply, _, args)
	if not IsValid(ply) then return end
	local t = teamArgs[string.lower(args[1] or "")]
	if not t then
		ply:ChatPrint("Usage: q3npc_jointeam red | blue | none")
		return
	end
	ply:SetNW2Int("Q3NPCTeam", t)
	ply:ChatPrint("[Q3 NPCs] You are now " .. (t == 2 and "on the RED team" or t == 3 and "on the BLUE team" or "not on a team"))
end)
