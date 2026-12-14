-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- A player drawn as a Quake III character (sh_plymodel.lua) talks like one: the character's own pain,
-- death, jump, fall and falling-scream sounds replace GMod's player sounds, as for the bots
-- (bot ENT:PlayVoice / FallScream / CrashLand, ent init.lua). It also dies as one: the client draws the
-- character's death animation (cl_plymodel.lua) from the NW2 values set here, and GMod's ragdoll is hidden.
local S = Q3NPC.SCALE
local voiceExists = {}

-- plays sound/q3npc/player/<model>/<name>.wav (the Sarge / Major one without it); false when the player
-- isn't a Quake III character
function Q3NPC.PlayerVoice(ply, name)
	local m = ply:GetNW2String("Q3PlyModel", "")
	if m == "" then return false end
	local path = Q3NPC.Sound(Q3NPC.PlyVoiceDir(m) .. name .. ".wav")
	local ok = voiceExists[path]
	if ok == nil then ok = file.Exists("sound/" .. path, "GAME") voiceExists[path] = ok end
	if not ok then path = Q3NPC.Sound("player/sarge/" .. name .. ".wav") end
	ply:EmitSound(path, 85, 100, 1, CHAN_VOICE)
	return true, path
end

local function onQ3Map() return Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() end

-- a character sound the map asks for: target_speaker with a "*name.wav" noise (the activator speaks:
-- Quake III's maps put "*falling1.wav" speakers behind their pits, which is where the scream starts).
-- Bots and players; the map pack calls this when such a speaker is used.
function Q3NPC.CharacterSound(ent, name)
	if not IsValid(ent) then return end
	name = string.gsub(string.gsub(name, "^%*", ""), "%.wav$", "")
	-- one scream per fall: a speaker used while the fall check already screamed (or a second pit trigger on the
	-- way down) must not start it again, over the first
	if name == "falling1" and (ent.q3screamed or ent.screamed) then return end
	if ent:IsPlayer() then
		local ok, path = Q3NPC.PlayerVoice(ent, name)
		if ok and name == "falling1" then ent.q3screamed, ent.q3screamSnd = true, path end
	elseif Q3NPC.IsBot(ent) and ent.PlayVoice and not ent:GetDead() then
		ent:PlayVoice(name)
		if name == "falling1" then
			ent.screamed = true
			ent.screamEnd = CurTime() + SoundDuration(Q3NPC.Sound(ent.SoundDir .. "falling1.wav"))
			ent.screamSound = Q3NPC.Sound(ent.SoundDir .. "falling1.wav")
		end
	end
end

-- EV_JUMP_PAD: the character grunts its jump sound when a jump pad throws it (players and bots; the pad and the map
-- pack call this)
function Q3NPC.JumpPadGrunt(ent)
	if not IsValid(ent) then return end
	if ent:IsPlayer() then Q3NPC.PlayerVoice(ent, "jump1")
	elseif Q3NPC.IsBot(ent) and ent.PlayVoice and not ent:GetDead() then ent:PlayVoice("jump1") end
end

-- GMod's own pain and death sounds of the player model are off while a character is chosen
hook.Add("EntityEmitSound", "Q3NPC_PlyVoice", function(data)
	local ent = data.Entity
	if not (IsValid(ent) and ent:IsPlayer() and Q3NPC.PlyChosen(ent)) then return end
	local n = string.lower(data.SoundName)
	if string.sub(n, 1, 6) == "q3npc/" then return end
	if string.find(n, "pain", 1, true) or string.find(n, "pl_die", 1, true) or string.find(n, "death", 1, true) or string.find(n, "falldamage", 1, true) then
		return false
	end
end)
hook.Add("PlayerDeathSound", "Q3NPC_PlyVoice", function(ply)
	if Q3NPC.PlyChosen(ply) then return true end
end)

-- death: *death1..3 (*drown when drowned), the falling scream stops, and the character's dead body is made:
-- a q3npc_corpse entity (entities/q3npc_corpse.lua) that acts as a bot's dead body: the character's death
-- animation, riding movers and falling with the floor, q3npc_corpse_time seconds, then sinking away, shot to
-- gibs at -40 health. It stays after the player respawns, like a bot's body after its respawn.
-- the health a hit leaves (a bot's q3HealthAfter): GIB_HEALTH (-40) or less at death bursts the body into gibs
hook.Add("EntityTakeDamage", "Q3NPC_PlyVoice", function(ent, dmg)
	if ent:IsPlayer() and ent:Alive() and Q3NPC.PlyChosen(ent) then ent.q3HealthAfter = ent:Health() - dmg:GetDamage() end
end)

hook.Add("PlayerSpawn", "Q3NPC_PlyVoice", function(ply)
	ply.q3HealthAfter = nil
end)

hook.Add("DoPlayerDeath", "Q3NPC_PlyVoice", function(ply, att, dmg)
	if not Q3NPC.PlyChosen(ply) then return end
	ply.q3screamed = nil
	local n = math.random(1, 3)
	local hp = ply.q3HealthAfter or ply:Health()
	-- LookAtKiller: the dead view turns to the inflictor, else the attacker (not itself, not the world), else stays
	local yaw = ply:EyeAngles().y
	local src = dmg and dmg:GetInflictor()
	if not (IsValid(src) and src ~= ply and not src:IsWorld()) then src = IsValid(att) and att ~= ply and not att:IsWorld() and att or nil end
	if src then
		local d = src:GetPos() - ply:GetPos()
		if d.x ~= 0 or d.y ~= 0 then yaw = math.deg(math.atan2(d.y, d.x)) end
	end
	ply:SetNW2Float("Q3DeadYaw", yaw)
	ply:SetNW2Entity("Q3Corpse", NULL)
	if hp <= -40 then
		-- bursts at once (a bot that bursts at death makes no death cry either)
		local force = dmg and dmg:GetDamageForce() or Vector()
		Q3NPC.FXGibs(ply:GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z), force:GetNormalized() * math.min(force:Length() / 300, 400))
		-- (no death cry: a falling scream already playing is not cut, as in Quake III)
		ply.q3screamSnd = nil
		return
	end
	-- the death cry takes over the voice channel: the scream ends
	if ply.q3screamSnd then ply:StopSound(ply.q3screamSnd) ply.q3screamSnd = nil end
	if dmg and dmg:IsDamageType(DMG_DROWN) then Q3NPC.PlayerVoice(ply, "drown")
	else Q3NPC.PlayerVoice(ply, "death" .. n) end
	local m = ply:GetNW2String("Q3PlyModel", "")
	local info = Q3NPC.PlayerModels[m]
	local c = ents.Create("q3npc_corpse")
	if not (IsValid(c) and info) then return end
	local team = ply:GetNW2Int("Q3NPCTeam", 0)
	local skin = ply:GetNW2String("Q3PlySkin", "default")
	if not info.skins[skin] then skin = "default" end
	if team == Q3NPC.TEAM_RED and info.skins.red then skin = "red" elseif team == Q3NPC.TEAM_BLUE and info.skins.blue then skin = "blue" end
	c.corpseHealth = hp
	c:SetPos(ply:GetPos())
	c:Spawn()
	local now, anim = CurTime(), Q3NPC.ANIM["BOTH_DEATH" .. n]
	c:SetQ3Model(m)
	c:SetQ3Skin(skin)
	c:SetQ3Team(team)
	c:SetDead(true)
	c:SetLegsAnim(anim) c:SetTorsoAnim(anim)
	c:SetLegsAnimTime(now) c:SetTorsoAnimTime(now)
	c:SetViewYaw(ply:EyeAngles().y)
	c:SetRailColor(ply:GetNW2Vector("Q3Color1", Vector(1, 0, 0)))
	c:SetNW2Entity("Q3Owner", ply)          -- (the owner does not see this body in the dead view: Q3 draws it in a mirror only)
	ply:SetNW2Entity("Q3Corpse", c)         -- (the dead view follows it: cl_plymodel.lua)
end)

-- GMod's own ragdoll of the player is not wanted: the Quake III body is the entity above and the dead view is the
-- Quake III one, so it goes in the tick it is made (PostPlayerDeath comes right after the gamemode made it): the
-- clients never see it and nothing simulates it
hook.Add("PostPlayerDeath", "Q3NPC_PlyVoice", function(ply)
	if not Q3NPC.PlyChosen(ply) then return end
	local rag = ply:GetRagdollEntity()
	if IsValid(rag) then rag:Remove() else timer.Simple(0, function() if IsValid(ply) then local r = ply:GetRagdollEntity() if IsValid(r) then r:Remove() end end end) end
end)

-- pain: *pain25_1 / 50 / 75 / 100 by the health left, at most every 0.7 s (painTime); a fall is *fall1
-- (10 damage) or *pain100_1 (5); under water the gurgle; drowning has its own gurgle (sh_movement.lua)
hook.Add("PostEntityTakeDamage", "Q3NPC_PlyVoice", function(ent, dmg, took)
	if not (took and ent:IsPlayer() and ent:Alive() and Q3NPC.PlyChosen(ent)) then return end
	if dmg:IsDamageType(DMG_DROWN) then return end
	local now = CurTime()
	if dmg:IsFallDamage() or dmg:IsDamageType(DMG_FALL) then
		Q3NPC.PlayerVoice(ent, dmg:GetDamage() >= 10 and "fall1" or "pain100_1")
		ent.q3nextPain = now + 0.2
		return
	end
	if now < (ent.q3nextPain or 0) then return end
	ent.q3nextPain = now + 0.7
	if ent:WaterLevel() >= 3 or (ent.Q3WaterLevel or 0) >= 3 then
		ent:EmitSound(Q3NPC.Sound("player/gurp" .. math.random(1, 2) .. ".wav"), 85, 100, 1, CHAN_VOICE)
		return
	end
	local hp = ent:Health()
	Q3NPC.PlayerVoice(ent, hp < 25 and "pain25_1" or hp < 50 and "pain50_1" or hp < 75 and "pain75_1" or "pain100_1")
end)

-- a jump with GMod's own movement (Quake III movement plays it itself, sh_movement.lua)
hook.Add("KeyPress", "Q3NPC_PlyVoiceJump", function(ply, key)
	if key ~= IN_JUMP or ply.q3moveOn or not ply:OnGround() or ply:GetMoveType() ~= MOVETYPE_WALK then return end
	if Q3NPC.PlyChosen(ply) then Q3NPC.PlayerVoice(ply, "jump1") end
end)

-- The falling scream. On a Quake III map it starts where the map says (a "*falling1.wav" target_speaker
-- behind each pit, used by the map pack: Q3NPC.CharacterSound above), never from the speed alone, so a
-- long jump pad flight is silent. Without such a map (a pit or a high drop in any other map) the scream
-- starts only in a long, deep fall: 600 Quake III units a second with no floor within 600 units below,
-- and never in a flight a jump pad threw.
-- REVISED: exactly the bots' rule (ENT:FallScream): dropping at 300 Quake III units a second with no ground
-- within 400 below, on any map (a drop from high up in gm_flatgrass screams too); only a long jump pad's
-- flight (it climbed faster than PAD_UP) is silent. The map's "*falling1.wav" speakers still play it too.
-- FINAL: the same as the bots'. A Quake III map uses its own trigger only (the "*falling1.wav" speakers,
-- CharacterSound above): a hop from a trap door to a lower platform or a long jump pad flight is silent, as in
-- Quake III. On any other map the addon's own trigger: dropping at 300 Quake III units a second with no ground
-- within 400 below (a drop from high up in gm_flatgrass screams).
local SCREAM_SPEED, SCREAM_DEPTH = 300, 400
local nextCheck = 0
hook.Add("Think", "Q3NPC_PlyScream", function()
	local now = CurTime()
	if now < nextCheck then return end
	nextCheck = now + 0.1
	local q3map = onQ3Map()
	for _, ply in ipairs(player.GetHumans()) do
		if ply.q3screamed then
			if not ply:Alive() or ply:OnGround() or ply:GetMoveType() ~= MOVETYPE_WALK then
				if ply.q3screamSnd then ply:StopSound(ply.q3screamSnd) ply.q3screamSnd = nil end
				ply.q3screamed = nil
			end
		elseif not q3map and ply:Alive() and ply:GetMoveType() == MOVETYPE_WALK and not ply:OnGround() and Q3NPC.PlyChosen(ply) then
			if -ply:GetVelocity().z / S >= SCREAM_SPEED then
				local p = ply:GetPos()
				local tr = util.TraceLine(Q3NPC.WorldTr({ start = p, endpos = p - Vector(0, 0, SCREAM_DEPTH * S), mask = MASK_PLAYERSOLID_BRUSHONLY }))
				if not tr.Hit then
					local _, path = Q3NPC.PlayerVoice(ply, "falling1")
					ply.q3screamed, ply.q3screamSnd = true, path
				end
			end
		end
	end
end)

-- landing from a long fall stops the scream before the fall sound (the Q3 CrashLand does the same)
hook.Add("OnPlayerHitGround", "Q3NPC_PlyScreamStop", function(ply)
	if ply.q3screamSnd then ply:StopSound(ply.q3screamSnd) ply.q3screamSnd = nil end
	ply.q3screamed = nil
end)

-- admin: every setting of the addon back to its default (the menu button resets the client's own settings itself)
concommand.Add("q3npc_reset_settings", function(ply)
	if IsValid(ply) and not ply:IsAdmin() then return end
	for _, name in ipairs(Q3NPC.CvarNames or {}) do
		local cv = GetConVar(name)
		if cv then cv:Revert() end
	end
end)
