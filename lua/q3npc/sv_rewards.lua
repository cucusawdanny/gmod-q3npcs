-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Hit feedback, awards and the lead announcer for players (g_combat.c / g_weapon.c / cg_playerstate.c).
--   hit sound:    any damage a player deals to a living target, once per tick (PERS_HITS)
--   excellent:    two kills within CARNAGE_REWARD_TIME (3 s)
--   impressive:   two railgun hits in a row (accurateCount)
--   humiliation:  a gauntlet kill (medal "gauntlet")
--   lead:         taken / tied / lost, from the frag count of every player and bot
util.AddNetworkString("q3npc_hit")
util.AddNetworkString("q3npc_reward")

local CARNAGE_REWARD_TIME = 3

local function living(ent)
	if not IsValid(ent) then return false end
	if ent:IsPlayer() then return true end
	if Q3NPC.IsBot(ent) then return true end
	return ent:IsNPC() or ent:IsNextBot()
end

---------------------------------------------------------------------------
-- hit sound
---------------------------------------------------------------------------
local pendingHits = {}
hook.Add("PostEntityTakeDamage", "Q3NPC_HitSound", function(target, dmg, took)
	if not took then return end
	local att = dmg:GetAttacker()
	if not (IsValid(att) and att:IsPlayer()) or att == target or not living(target) then return end
	if target:IsPlayer() and not target:Alive() and target:Health() <= 0 and dmg:GetDamage() <= 0 then return end
	local team = Q3NPC.IsBot(target) and Q3NPC.SameTeam(target, att)
	-- a teammate hit wins over normal hits in the same tick, like the PERS_HITS decrease
	pendingHits[att] = pendingHits[att] or team or false
end)

hook.Add("Tick", "Q3NPC_HitSound", function()
	if next(pendingHits) == nil then return end
	for ply, team in pairs(pendingHits) do
		if IsValid(ply) then
			net.Start("q3npc_hit", true)
			net.WriteBool(team)
			net.Send(ply)
		end
	end
	pendingHits = {}
end)

---------------------------------------------------------------------------
-- awards
---------------------------------------------------------------------------
local function award(ply, kind)
	ply.q3medals = ply.q3medals or {}
	ply.q3medals[kind] = (ply.q3medals[kind] or 0) + 1
	net.Start("q3npc_reward")
	net.WriteString(kind)
	net.WriteUInt(ply.q3medals[kind], 16)
	net.Send(ply)
end
Q3NPC.Award = award

-- weapon_railgun_fire: two hits in a row make an "impressive"
function Q3NPC.RailAccuracy(ply, hit)
	if not (IsValid(ply) and ply:IsPlayer()) then return end
	if hit then
		ply.q3accurate = (ply.q3accurate or 0) + 1
		if ply.q3accurate >= 2 then
			ply.q3accurate = ply.q3accurate - 2
			award(ply, "impressive")
		end
	else
		ply.q3accurate = 0
	end
end

---------------------------------------------------------------------------
-- frags and the lead (Q3 ranks every client; here every player and bot lineage)
---------------------------------------------------------------------------
local frags = {}
local deaths, caps, names = {}, {}, {}
local boardDirty = true
local function fragKey(ent)
	if Q3NPC.IsBot(ent) then return ent.Lineage or ent end
	if IsValid(ent) and ent:IsPlayer() then return ent end
end

-- 0 = alone in the lead, 1 = tied for the lead, 2 = behind
local function leadState(ply)
	local mine = frags[ply] or 0
	local best, tied = nil, false
	for k, n in pairs(frags) do
		if k ~= ply and (not isentity(k) or IsValid(k)) then
			if not best or n > best then best, tied = n, false end
		end
	end
	if not best then return nil end
	if mine > best then return 0 end
	if mine == best then return 1 end
	return 2
end

local function updateLead()
	for _, ply in ipairs(player.GetAll()) do
		local st = leadState(ply)
		if st and ply.q3lead ~= nil and st ~= ply.q3lead then
			award(ply, st == 0 and "takenlead" or st == 1 and "tiedlead" or "lostlead")
		end
		ply.q3lead = st
	end
end

---------------------------------------------------------------------------
-- Capture the Flag bonuses and medals (g_team.c Team_FragBonuses / Team_CaptureFlag / Team_ReturnFlag): killing an
-- enemy flag carrier +2 (and an assist for whoever helps the capture within 10 s), defending your own flag or your
-- carrier within 1000 units +1 (Defend medal), returning your flag +1 (and an assist if a team mate captures within
-- 4 s), the capture itself gives the carrier the Capture medal.
---------------------------------------------------------------------------
local CTF_RADIUS = 1000 * Q3NPC.SCALE
local zOff = Vector(0, 0, Q3NPC.ORIGIN_Z)
local sightTr = { mask = MASK_SOLID_BRUSHONLY }
local function sees(a, b)
	sightTr.start, sightTr.endpos = a, b
	return not util.TraceLine(sightTr).Hit
end
local function bonus(ent, n)
	local k = fragKey(ent)
	if k then frags[k] = (frags[k] or 0) + n boardDirty = true end
end
local function medal(ent, kind)
	if IsValid(ent) and ent:IsPlayer() then award(ent, kind) end
end

local function ctfKill(victim, attacker)
	if not (Q3NPC.CTFActive and Q3NPC.CTFActive()) or not IsValid(attacker) or attacker == victim then return end
	local at, vt = Q3NPC.EntTeam(attacker), Q3NPC.EntTeam(victim)
	if at == 0 or vt == 0 or at == vt then return end
	if Q3NPC.CarriedFlag(victim) then
		bonus(attacker, 2) -- CTF_FRAG_CARRIER_BONUS
		attacker.q3fragCarrier = CurTime()
		return
	end
	local vp, ap = victim:GetPos() + zOff, attacker:GetPos() + zOff
	-- protecting your own carrier (he carries the flag of the victim's team)
	local theirs = Q3NPC.CTFFlag(vt)
	local carrier = IsValid(theirs) and theirs:GetState() == Q3NPC.FLAG_TAKEN and theirs:GetCarrier() or nil
	if IsValid(carrier) and carrier ~= attacker then
		local cp = carrier:GetPos() + zOff
		if (vp:DistToSqr(cp) < CTF_RADIUS ^ 2 or ap:DistToSqr(cp) < CTF_RADIUS ^ 2) and (sees(cp, vp) or sees(cp, ap)) then
			bonus(attacker, 1)
			medal(attacker, "defend")
			return
		end
	end
	-- defending your own flag (at its base or lying where it was dropped)
	local own = Q3NPC.CTFFlag(at)
	if IsValid(own) and own:GetState() ~= Q3NPC.FLAG_TAKEN then
		local fp = own:GetPos() + zOff
		if (vp:DistToSqr(fp) < CTF_RADIUS ^ 2 or ap:DistToSqr(fp) < CTF_RADIUS ^ 2) and (sees(fp, vp) or sees(fp, ap)) then
			bonus(attacker, 1) -- CTF_FLAG_DEFENSE_BONUS
			medal(attacker, "defend")
		end
	end
end

-- a flag of your team went home because of you
function Q3NPC.CTFReturned(ent)
	if not IsValid(ent) then return end
	ent.q3lastReturn = CurTime()
	bonus(ent, 1) -- CTF_RECOVERY_BONUS
end

-- a team scored: the carrier's medal, and the assists of the team mates who helped just before
function Q3NPC.CTFCaptured(ent, team)
	medal(ent, "capture")
	local now = CurTime()
	local mates = player.GetAll()
	for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do mates[#mates + 1] = b end
	for _, e in ipairs(mates) do
		if e ~= ent and IsValid(e) and Q3NPC.EntTeam(e) == team then
			if (e.q3lastReturn or -99) + 4 > now then
				bonus(e, 1) -- CTF_RETURN_FLAG_ASSIST_BONUS
				medal(e, "assist")
			elseif (e.q3fragCarrier or -99) + 10 > now then
				bonus(e, 2) -- CTF_FRAG_CARRIER_ASSIST_BONUS
				medal(e, "assist")
			end
		end
	end
end

local function onKill(victim, attacker, inflictor)
	-- bots killing players or other NPCs get their kill taunt too (bot victims already call it in Die)
	if Q3NPC.IsBot(attacker) and attacker ~= victim and IsValid(victim) and not Q3NPC.IsBot(victim) and attacker.OnKilledEnemy then
		attacker:OnKilledEnemy(victim)
	end
	if not (IsValid(victim) and (victim:IsPlayer() or Q3NPC.IsBot(victim))) then
		-- other NPCs still count for the player's awards, not for the score
		if IsValid(attacker) and attacker:IsPlayer() and living(victim) then
			local now = CurTime()
			if IsValid(inflictor) and inflictor:GetClass() == "weapon_q3a_gauntlet" then award(attacker, "gauntlet") end
			if now - (attacker.q3lastKill or -10) < CARNAGE_REWARD_TIME then award(attacker, "excellent") end
			attacker.q3lastKill = now
		end
		return
	end
	local vk, ak = fragKey(victim), fragKey(attacker)
	if vk then deaths[vk] = (deaths[vk] or 0) + 1 end
	boardDirty = true
	if ak and ak == vk then
		frags[ak] = (frags[ak] or 0) - 1 -- suicide
	elseif ak then
		frags[ak] = (frags[ak] or 0) + 1
	end
	if vk and frags[vk] == nil then frags[vk] = 0 end
	if IsValid(attacker) and attacker:IsPlayer() and attacker ~= victim then
		local now = CurTime()
		if IsValid(inflictor) and inflictor:GetClass() == "weapon_q3a_gauntlet" then award(attacker, "gauntlet") end
		if now - (attacker.q3lastKill or -10) < CARNAGE_REWARD_TIME then award(attacker, "excellent") end
		attacker.q3lastKill = now
	end
	ctfKill(victim, attacker)
	updateLead()
end

hook.Add("OnNPCKilled", "Q3NPC_Rewards", function(npc, attacker, inflictor) onKill(npc, attacker, inflictor) end)
hook.Add("PlayerDeath", "Q3NPC_Rewards", function(victim, inflictor, attacker) onKill(victim, attacker, inflictor) end)
hook.Add("PostCleanupMap", "Q3NPC_Rewards", function()
	frags, deaths, caps = {}, {}, {}
	boardDirty = true
	for _, ply in ipairs(player.GetAll()) do ply.q3lead = nil end
end)
-- everything back to zero: frags, deaths, captures, medals, the CTF score, and both flags home
function Q3NPC.ResetScores()
	frags, deaths, caps = {}, {}, {}
	for _, p in ipairs(player.GetAll()) do p.q3lead, p.q3medals, p.q3accurate = nil, nil, nil end
	SetGlobal2Int("Q3CTFRed", 0)
	SetGlobal2Int("Q3CTFBlue", 0)
	SetGlobal2Bool("Q3CTFOver", false)
	for _, t in ipairs({ Q3NPC.TEAM_RED, Q3NPC.TEAM_BLUE }) do
		local f = Q3NPC.CTFFlag and Q3NPC.CTFFlag(t)
		if f and (f:GetState() ~= Q3NPC.FLAG_BASE or f:GetPos() ~= f.BasePos) then f:ResetToBase() end
	end
	boardDirty = true
end
concommand.Add("q3npc_resetscores", function(ply)
	if IsValid(ply) and not ply:IsAdmin() then return end
	Q3NPC.ResetScores()
	PrintMessage(HUD_PRINTTALK, "[Q3 NPCs] Scores, medals and flags reset.")
end)

-- a flag capture counts for the leaderboard of whoever carried it in
function Q3NPC.AddCapture(ent)
	local k = fragKey(ent)
	if k then caps[k] = (caps[k] or 0) + 1 boardDirty = true end
end

---------------------------------------------------------------------------
-- leaderboard: every player and bot (a bot and its respawns are one entry), sent to everyone when
-- it changes (at most twice a second)
---------------------------------------------------------------------------
util.AddNetworkString("q3npc_board")
local teams = {}
local function boardEntries()
	local list, seen = {}, {}
	local function row(key, isBot, ping)
		-- score: frags, plus Quake III's CTF_CAPTURE_BONUS of 5 for each flag captured
		list[#list + 1] = { name = names[key] or "?", frags = (frags[key] or 0) + 5 * (caps[key] or 0), deaths = deaths[key] or 0, caps = caps[key] or 0,
			team = teams[key] or 0, bot = isBot, ping = ping or 0 }
	end
	local function add(ent, key, isBot)
		if seen[key] then return end
		seen[key] = true
		names[key] = isBot and ent:GetBotName() or ent:Nick()
		teams[key] = (isBot and ent:GetQ3Team() or Q3NPC.PlayerTeam(ent)) or 0
		row(key, isBot, not isBot and ent:Ping() or 0)
	end
	for _, p in ipairs(player.GetAll()) do add(p, p, false) end
	-- bots: one entry per bot and its respawns (its lineage). A corpse whose bot already respawned
	-- isn't listed again; a bot waiting to respawn stays listed with its name and score
	for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do
		if b.Lineage or not b:GetDead() then add(b, b.Lineage or b, true) end
	end
	for key in pairs(names) do
		if not seen[key] and istable(key) and key.pending and not key.cancelled then
			seen[key] = true
			row(key, true, 0)
		end
	end
	table.sort(list, function(a, b) if a.frags ~= b.frags then return a.frags > b.frags end return a.name < b.name end)
	return list
end

Q3NPC.BoardEntries = boardEntries
local lastCount, nextBoard = -1, 0
hook.Add("Tick", "Q3NPC_Board", function()
	local now = CurTime()
	if now < nextBoard then return end
	nextBoard = now + 0.5
	local count = #ents.FindByClass("q3npc_bot*") + player.GetCount()
	if count ~= lastCount then lastCount, boardDirty = count, true end
	if not boardDirty then return end
	boardDirty = false
	local list = boardEntries()
	net.Start("q3npc_board")
	net.WriteUInt(math.min(#list, 255), 8)
	for i = 1, math.min(#list, 255) do
		local e = list[i]
		net.WriteString(e.name)
		net.WriteInt(e.frags, 16)
		net.WriteUInt(math.min(e.deaths, 65535), 16)
		net.WriteUInt(math.min(e.caps, 255), 8)
		net.WriteUInt(e.team, 2)
		net.WriteBool(e.bot)
		net.WriteUInt(math.min(e.ping, 999), 10)
	end
	net.Broadcast()
end)
function Q3NPC.BoardChanged() boardDirty = true end

---------------------------------------------------------------------------
-- kill feed: bots by their name (GMod only names NPCs, a NextBot showed as "Quake III Bot") and
-- the Quake III weapon they killed with instead of the machinegun icon of the bot class
---------------------------------------------------------------------------
util.AddNetworkString("q3npc_obit")
local function weaponClassOf(bot)
	local w = Q3NPC.IsBot(bot) and Q3NPC.Weapons[bot.weapon or 0]
	return w and w.class or nil
end
hook.Add("PostGamemodeLoaded", "Q3NPC_KillFeed", function()
	local gm = GAMEMODE
	if not (gm and gm.SendDeathNotice) or gm.Q3NPC_KillFeed then return end
	gm.Q3NPC_KillFeed = true
	local origSend, origName = gm.SendDeathNotice, gm.GetDeathNoticeEntityName
	if origName then
		gm.GetDeathNoticeEntityName = function(self, ent)
			if Q3NPC.IsBot(ent) then return ent:GetBotName() end
			return origName(self, ent)
		end
	end
	gm.SendDeathNotice = function(self, attacker, inflictor, victim, flags)
		local killer = Q3NPC.KillFeedKiller
		-- Quake III's obituary line (the client prints it top left when its kill feed setting is on): who, by whom, which weapon
		local wi = 0
		for i = 1, 9 do if Q3NPC.Weapons[i].class == inflictor then wi = i break end end
		if inflictor == "q3npc_bot_npc" then inflictor = "q3npc_bot" end
		if wi == 0 and (inflictor == "q3npc_bot" or inflictor == "q3npc_missile") then wi = IsValid(killer) and killer.weapon or 5 end
		local an = isstring(attacker) and attacker or (IsValid(attacker) and (Q3NPC.IsBot(attacker) and attacker:GetBotName() or attacker:Nick())) or ""
		local vn = isstring(victim) and victim or (IsValid(victim) and (Q3NPC.IsBot(victim) and victim:GetBotName() or victim:Nick())) or ""
		net.Start("q3npc_obit")
		net.WriteString(vn)
		net.WriteString(an)
		net.WriteUInt(math.Clamp(wi, 0, 15), 4)
		net.Broadcast()
		if inflictor == "q3npc_bot" and IsValid(killer) then inflictor = weaponClassOf(killer) or inflictor end
		if Q3NPC.IsBot(attacker) then attacker = attacker:GetBotName() end
		if Q3NPC.IsBot(victim) then victim = victim:GetBotName() end
		Q3NPC.LastDeathNotice = { attacker, inflictor, victim } -- (read by the autotest)
		return origSend(self, attacker, inflictor, victim, flags)
	end
	-- remember which bot is the killer while the gamemode builds the notice
	for _, ev in ipairs({ "OnNPCKilled", "PlayerDeath" }) do
		local orig = gm[ev]
		if orig then
			gm[ev] = function(self, a, b, c)
				local attacker = ev == "OnNPCKilled" and b or c
				Q3NPC.KillFeedKiller = Q3NPC.IsBot(attacker) and attacker or nil
				local r1, r2 = orig(self, a, b, c)
				Q3NPC.KillFeedKiller = nil
				return r1, r2
			end
		end
	end
end)
if GAMEMODE then hook.GetTable().PostGamemodeLoaded.Q3NPC_KillFeed() end
