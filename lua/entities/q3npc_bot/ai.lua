-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III bot AI, ported from id Software's GPL source:
--   game/ai_dmnet.c  (AI nodes: Seek_LTG, Seek_NBG, Battle_Fight, Battle_Chase,
--                     Battle_Retreat, Battle_NBG, Stand)
--   game/ai_dmq3.c   (BotFindEnemy, BotEntityVisible, BotAimAtEnemy, BotCheckAttack,
--                     BotAttackMove, BotAggression, BotWantsToRetreat/Chase, BotChooseWeapon)
--   game/ai_main.c   (BotChangeViewAngles)
-- AAS routing is replaced by the Source navmesh (NextBot PathFollower).
-- Distances are Quake units multiplied by Q3NPC.SCALE.

local S = Q3NPC.SCALE
local A = Q3NPC.ANIM
local W = Q3NPC.Weapons
local C = Q3NPC.CharFloat

local IDEAL_ATTACKDIST = 140
local MAX_NODESWITCHES = 50

local function AngleMod(a) return a % 360 end
local function AngleDifference(a1, a2)
	local d = (a1 - a2) % 360
	if d > 180 then d = d - 360 end
	return d
end
local function crandom() return math.Rand(-1, 1) end
local function random() return math.random() end
local function sq(x) return x * x end

local vec_up = Vector(0, 0, 1)
local cvDisabled = GetConVar("ai_disabled")

---------------------------------------------------------------------------
-- entity info (BotEntityInfo equivalents)
---------------------------------------------------------------------------
local function entOrigin(ent)
	if Q3NPC.IsBot(ent) then return ent:GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z) end
	local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
	return ent:GetPos() + Vector(0, 0, mins.z + (maxs.z - mins.z) * 0.43)
end

local function entMiddle(ent)
	local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
	return ent:GetPos() + (mins + maxs) * 0.5, mins, maxs
end

local function entAngles(ent)
	if ent:IsPlayer() then return ent:EyeAngles() end
	if Q3NPC.IsBot(ent) then return Angle(ent:GetAimPitch(), ent.view and ent.view.y or ent:GetAngles().y, 0) end
	return ent:GetAngles()
end

local function entShooting(ent)
	if ent:IsPlayer() then return ent:KeyDown(IN_ATTACK) end
	if Q3NPC.IsBot(ent) then return ent:GetFiring() or CurTime() - ent:GetFlashTime() < 0.5 end
	-- an NPC / nextbot in combat counts as shooting (EF_FIRING): bots notice it from any side and
	-- engage it like a firing bot, instead of ignoring it and wandering off
	if ent.GetEnemy then
		local ok, e = pcall(ent.GetEnemy, ent)
		return ok and IsValid(e)
	end
	return false
end

local function entDead(ent)
	if not IsValid(ent) then return true end
	if ent:IsPlayer() then return not ent:Alive() end
	if Q3NPC.IsBot(ent) then return ent:GetDead() end
	return ent:Health() <= 0
end

-- "client" in Q3 terms: something that plays (players and bots)
local function isClient(ent)
	return IsValid(ent) and (ent:IsPlayer() or Q3NPC.IsBot(ent))
end

-- InFieldOfVision
-- (pitch, then yaw, as numbers: two new tables every call were garbage, and every bot calls it for
-- every enemy it considers)
local function fovAxis(v, t, fov)
	local angle = AngleMod(v)
	local a = AngleMod(t)
	local diff = a - angle
	if a > angle then
		if diff > 180 then diff = diff - 360 end
	else
		if diff < -180 then diff = diff + 360 end
	end
	if diff > 0 then return not (diff > fov * 0.5) end
	return not (diff < -fov * 0.5)
end
local function InFieldOfVision(view, fov, ang)
	return fovAxis(view.p, ang.p, fov) and fovAxis(view.y, ang.y, fov)
end
local function InFieldOfVisionNum(vp, vy, fov, ap, ay)
	return fovAxis(vp, ap, fov) and fovAxis(vy, ay, fov)
end
-- entOrigin as numbers (no new vectors)
local function entOriginXYZ(ent)
	local x, y, z = ent:GetPos():Unpack()
	if Q3NPC.IsBot(ent) then return x, y, z + Q3NPC.ORIGIN_Z end
	local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
	return x, y, z + mins.z + (maxs.z - mins.z) * 0.43
end

---------------------------------------------------------------------------
-- init / frame
---------------------------------------------------------------------------
function ENT:AIInit()
	self.ainode = "seek_ltg"
	self.enemy = nil
	self.lasthealth = self:Health()
	self.check_time = 0
	self.attackstrafe_time = 0
	self.attackcrouch_time = 0
	self.attackjump_time = 0
	self.attackchase_time = 0
	self.firethrottlewait_time = 0
	self.firethrottleshoot_time = 0
	self.weaponchange_time = 0
	self.enemysight_time = 0
	self.enemyvisible_time = 0
	self.enemyposition_time = 0
	self.enemydeath_time = 0
	self.strafeRight = false
	self.thinktime = 0.1
	-- BotScheduleBotThink (ai_main.c): each bot's think phase is spread over the think time
	-- (botthink_residual = bot_thinktime * botnum / numbots), so a crowd that spawned together doesn't
	-- run all of its AI frames in the same server tick
	Q3NPC.botThinkSlot = ((Q3NPC.botThinkSlot or 0) + 1) % 10
	self.nextAIFrame = CurTime() + Q3NPC.botThinkSlot * 0.01
	self.ENEMY_HEIGHT = 0
	self.ENEMY_HORIZONTAL_DIST = 0
	self.aimtarget = self:EyePosQ3()
	self.enemyvelocity = Vector()
	self.enemyorigin = Vector()
	self.teleport_time = CurTime()
	Q3NPC.LastTeleportIn = { pos = self:GetPos(), t = CurTime() }
end
hook.Add("PlayerSpawn", "Q3NPC_TeleportIn", function(ply)
	timer.Simple(0, function()
		if IsValid(ply) then Q3NPC.LastTeleportIn = { pos = ply:GetPos(), t = CurTime() } end
	end)
end)

-- the bot's think time (Quake III's bot_thinktime): 100 ms, or 200 ms (the cvar's upper limit in
-- Quake III) while every player is further than q3npc_bot_far_dist away (0: every bot counts as far).
-- The distance is checked twice a second; the AI scales what it does with self.thinktime, as Quake III's.
local player_GetHumans = player.GetHumans
function ENT:AIThinkTime(now)
	local cv = Q3NPC.cv
	if not cv.far_think:GetBool() then self.farThink = nil return 0.1 end
	-- in water (Quake III liquids or GMod's): always the full rate, so swimming out of a stall keeps
	-- Quake III's 100 ms checks wherever the bot is
	if (self.q3WaterLevel or 0) > 0 or self:WaterLevel() > 0 then return 0.1 end
	if now >= (self.farCheck or 0) then
		self.farCheck = now + 0.5
		local d = cv.far_dist:GetFloat()
		local far = true
		if d > 0 then
			local d2 = d * d
			local p = self:GetPos()
			for _, ply in ipairs(player_GetHumans()) do
				if ply:GetPos():DistToSqr(p) < d2 then far = false break end
			end
		end
		self.farThink = far
	end
	return self.farThink and 0.2 or 0.1
end

function ENT:RunBehaviour()
	while true do
		if self:GetDead() then
			self.moveCmd = nil
			self.aiStarted = nil
		elseif cvDisabled:GetBool() then
			self.moveCmd = nil
			self.attackButton = false
		else
			local now = CurTime()
			-- a newly spawned bot starts thinking after a random 0-0.3 s (Quake III's bots start at
			-- different times too): 20 bots spawned together no longer all route in the same frame
			if not self.aiStarted then
				self.aiStarted = true
				self.nextAIFrame = now + math.Rand(0, 0.3)
			end
			if now >= (self.nextAIFrame or 0) then
				local tt = self:AIThinkTime(now)
				self.thinktime = tt
				self.nextAIFrame = now + tt
				self:AIFrame()
			end
			self:ExecuteMovement()
		end
		coroutine.yield()
	end
end

function ENT:Enter(node)
	self.ainode = node
	self.stallPos = nil -- progress is measured per node
	if node == "battle_chase" then self.chase_time = CurTime() end
	return false
end

-- the Bot Commander tool's orders: { type = "move", pos } or { type = "attack", ent }
function ENT:AttackOrder()
	local o = self.order
	if o and o.type == "attack" then
		if IsValid(o.ent) and not entDead(o.ent) then return o.ent end
		self.order = nil
	end
	return nil
end

-- mind off: no thinking of its own, only the given order (walk there / shoot that from here)
function ENT:MindlessFrame()
	local o = self.order
	local target = self:AttackOrder()
	if target then
		if self.enemy ~= target then self:Q3SetEnemy(target) end
		self:UpdateBattleInventory(target)
		self:ChooseWeapon()
		self:BotAimAtEnemy()
		self:BotCheckAttack()
	else
		self.enemy = nil
		if o and o.type == "move" and o.pos:DistToSqr(self:GetPos()) > sq(24 * S) then
			self:MoveToGoal(o.pos)
			self:MovementView(o.pos)
		end
	end
end

-- "AINode_" .. node, built once per node name (the concatenation ran on every node switch of every frame)
local NODE_KEY = setmetatable({}, { __index = function(t, k) local v = "AINode_" .. k t[k] = v return v end })
function ENT:AIFrame()
	self.attackButton = false
	self.moveCmd = nil
	self.idealViewSet = false
	if self.mindOff then
		self:MindlessFrame()
		return
	end
	-- an attack order: that target, whatever the teams and however far
	local forced = self:AttackOrder()
	if forced and self.enemy ~= forced then
		self:Q3SetEnemy(forced)
		self.ainode = "battle_fight"
	end
	-- an enemy that stopped being one (joined our team, teams changed): let go at once,
	-- whatever battle node we're in; a dying enemy is still handled by battle_fight
	local e = self.enemy
	if IsValid(e) and e ~= forced and not entDead(e) and not Q3NPC.IsEnemy(self, e) then
		self.enemy = nil
		if string.StartWith(self.ainode or "", "battle_") then self.ainode = "seek_ltg" end
	end
	self:TrackEnemy()
	-- BotChat_Kill: one second after a kill, with the character's chat_kill chance, stand and taunt
	-- (unless a new enemy is already being fought)
	if self.tauntAt and CurTime() >= self.tauntAt then
		self.tauntAt = nil
		local busy = IsValid(self.enemy) and not entDead(self.enemy) and self.enemy ~= self.lastKilled
		self.lastTaunt = { roll = not busy, at = CurTime() }
		if not busy and self:TauntRoll() then
			self.enemy = nil
			self.enemydeath_time = 0
			self.lastTaunt.done = true
			self:EnterStand(2)
		end
	end
	-- (BotDeathmatchAI: BotTeamAI every frame)
	self:BotTeamAI()
	-- BotChat_EnterGame: its first frame in the game (not after a respawn)
	if Q3NPC.BotChat_EnterGame then Q3NPC.BotChat_EnterGame(self) end
	for _ = 1, MAX_NODESWITCHES do
		local fn = self[NODE_KEY[self.ainode]]
		if not fn or fn(self) then break end
	end
	self:MapScripts()
	if self.rjViewT and CurTime() - self.rjViewT < 0.15 then self.ideal = Angle(90, self.rjViewYaw or self.view.y, 0) end
	-- EF_TALK: the chat balloon is up while it stands to chat (trap_EA_Talk in AINode_Stand)
	local talk = self.ainode == "stand"
	if talk ~= (self.q3talk == true) then
		self.q3talk = talk
		self:SetNW2Bool("Q3Talk", talk)
	end
	self.lasthitcount = self.q3hits or 0 -- (PERS_HITS, for BotChat_HitNoKill)
	self.lastframe_health = self:Health()
	-- (EA_Crouch lasts the frame it was asked for: ducking in a fight, BotAttackMove)
	self:SetDuck((self.duckT or 0) > CurTime())
end

---------------------------------------------------------------------------
-- view (BotChangeViewAngles, "over reaction" model)
---------------------------------------------------------------------------
function ENT:ChangeViewAngles(thinktime)
	local ideal = self.ideal
	if ideal.p > 180 then ideal.p = ideal.p - 360 end
	local factor, maxchange
	if IsValid(self.enemy) then
		factor = C(self.char, "view_factor", 0.01, 1)
		maxchange = C(self.char, "view_maxchange", 1, 1800)
	else
		factor = 0.05
		maxchange = 360
	end
	if maxchange < 240 then maxchange = 240 end
	maxchange = maxchange * thinktime
	local view = self.view
	local keys = { "p", "y" }
	for i = 1, 2 do
		local k = keys[i]
		view[k] = AngleMod(view[k])
		ideal[k] = AngleMod(ideal[k])
		local diff = AngleDifference(view[k], ideal[k])
		local desired = diff * factor
		local spd = self.viewSpeed[i]
		spd = spd + (spd - desired)
		if spd > 180 then spd = maxchange end
		if spd < -180 then spd = -maxchange end
		local anglespeed = math.Clamp(spd, -maxchange, maxchange)
		view[k] = AngleMod(view[k] + anglespeed)
		self.viewSpeed[i] = spd * 0.45 * (1 - factor)
	end
	if view.p > 180 then view.p = view.p - 360 end
	view.p = math.Clamp(view.p, -89, 89)
	view.r = 0
end

---------------------------------------------------------------------------
-- movement
---------------------------------------------------------------------------
local hullMins, hullMaxs = Q3NPC.HULL_MINS, Q3NPC.HULL_MAXS

-- trap_BotMoveInDirection: refuses to walk into walls or off ledges
---------------------------------------------------------------------------
-- BotWalkInDirection (be_ai_move.c): every combat move (strafe, dodge, attack jump) is checked first.
-- A gap within 100 units ahead turns the move into a jump over it; a jump is played out for up to
-- 3 s (AAS_PredictClientMovement) and only made when it lands, without fall damage, not in lava or
-- slime, and not next to another gap. Without this, bots hopped sideways off Quake III platforms.
---------------------------------------------------------------------------
local GRAVITY = 800 * S
-- (the static world only, like Quake III's AAS traces: no bodies, and no moving platforms, which won't
-- be where they are now by the time the jump comes down)
local function solidOnly(e)
	if e:IsPlayer() or e:IsNPC() or e:IsNextBot() then return false end
	local c = e:GetClass()
	return c ~= "q3map_mover" and c ~= "q3map_trigger"
end
local gapTr = { mask = MASK_NPCSOLID, filter = solidOnly, start = Vector(), endpos = Vector(), output = {},
	mins = Vector(-15 * S, -15 * S, 0), maxs = Vector(15 * S, 15 * S, 32 * S) } -- (AAS_TraceClientBBox, PRESENCE_CROUCH)
local probe = Vector()
-- liquid contents at a point: a loaded Quake III map's (water 32, slime 16, lava 8), else the engine's
local function liquidAt(p)
	if Q3MAP and Q3MAP.LiquidAt and Q3MAP.IsLoaded and Q3MAP.IsLoaded() then return Q3MAP.LiquidAt(Q3MAP.World, p) end
	return bit.band(util.PointContents(p), CONTENTS_WATER + CONTENTS_SLIME)
end
-- BotGapDistance: from `origin` (feet) along (dx, dy), the distance to the first drop deeper than a
-- step (18 + 8) within 100 units, tested every 8; 0 for none, 1 when there's no floor under it at all
local function gapDistance(origin, dx, dy)
	gapTr.start:SetUnpacked(origin.x, origin.y, origin.z + 2)
	gapTr.endpos:SetUnpacked(origin.x, origin.y, origin.z - 60 * S)
	local tr = util.TraceHull(gapTr)
	if tr.Fraction >= 1 then return 1 end
	local startz = tr.HitPos.z
	for dist = 8, 100, 8 do
		local x, y = origin.x + dx * dist * S, origin.y + dy * dist * S
		gapTr.start:SetUnpacked(x, y, startz + 24 * S)
		gapTr.endpos:SetUnpacked(x, y, startz + 24 * S - (48 + 32) * S) -- (48 + sv_maxbarrier)
		tr = util.TraceHull(gapTr)
		if not tr.StartSolid then -- (in solid: this sample is skipped)
			local ez = tr.HitPos.z
			if ez < startz - (18 + 8) * S then
				-- (water below isn't a gap)
				probe:SetUnpacked(x, y, ez + 4 * S)
				if bit.band(liquidAt(probe), 32) ~= 0 then break end
				return dist
			end
			startz = ez
		end
	end
	return 0
end
-- BotCheckBarrierJump: something to jump up on right ahead, higher than a step (18) and no higher than
-- a barrier jump reaches (32): straight up 32, 20 ahead (half a think at full speed), back down
local bjTr = { mask = MASK_NPCSOLID, filter = solidOnly, mins = Vector(Q3NPC.HULL_MINS) + Vector(1, 1, 0), maxs = Vector(Q3NPC.HULL_MAXS) - Vector(1, 1, 0), output = {} }
local bjA, bjB = Vector(), Vector()
local function barrierAhead(origin, dx, dy, ahead)
	ahead = (ahead or 20) * S
	local oz = origin.z + 1
	bjA:SetUnpacked(origin.x, origin.y, oz)
	bjB:SetUnpacked(origin.x, origin.y, oz + 32 * S)
	bjTr.start, bjTr.endpos = bjA, bjB
	local tr = util.TraceHull(bjTr)
	if tr.StartSolid then return false end
	local topz = tr.HitPos.z
	if topz - oz < 18 * S then return false end -- (a very low ceiling)
	bjA:SetUnpacked(origin.x, origin.y, topz)
	bjB:SetUnpacked(origin.x + dx * ahead, origin.y + dy * ahead, topz)
	tr = util.TraceHull(bjTr)
	if tr.StartSolid then return false end
	local hx, hy = tr.HitPos.x, tr.HitPos.y
	bjA:SetUnpacked(hx, hy, topz)
	bjB:SetUnpacked(hx, hy, oz)
	tr = util.TraceHull(bjTr)
	if tr.StartSolid or tr.Fraction >= 1 then return false end
	return tr.HitPos.z - oz >= 18 * S
end
-- AAS_PredictClientMovement as BotWalkInDirection runs it for a jump (be_aas_move.c 505-987,
-- be_ai_move.c 1139-1185): 0.1 s frames for at most 3 s, from the bot's own velocity. Frame 0 on the
-- ground: a frame of gravity, the prediction's ground friction (phys_waterfriction 1: Quake III swaps the
-- two), the jump (270 less a frame of gravity, + 5 a frame) and air acceleration (1) towards the move at
-- its speed (at most 320): a standing bot jumps nearly straight up, a running one carries its speed. Every
-- frame the box moves and slides along whatever it hits (the velocity clipped to the plane); a wall met
-- more than two frames after the jump is stepped up if a step (18) is there. It ends on the ground
-- (AAS_OnGround: a floor within 10 under the box), going down into water, slime or lava, or on hitting
-- the ground hard (delta over 40). Returns where it lands (feet), its velocity along the ground then,
-- what it lands on ("water" for water) and the take-off velocity along the ground; nil: no landing in
-- 3 s, a landing that hurts, lava or slime
-- (the walker's own box: anything it would clip in the air, the prediction clips too; a landing on
-- just a corner is ruled out by the floor check under its middle)
local predTr = { mask = MASK_NPCSOLID, filter = solidOnly, mins = Vector(Q3NPC.HULL_MINS), maxs = Vector(Q3NPC.HULL_MAXS), start = Vector(), endpos = Vector(), output = {} }
local stepTr = { mask = MASK_NPCSOLID, filter = solidOnly, mins = Vector(Q3NPC.HULL_MINS), maxs = Vector(Q3NPC.HULL_MAXS), start = Vector(), endpos = Vector(), output = {} }
local onTr = { mask = MASK_NPCSOLID, filter = solidOnly, mins = Vector(Q3NPC.HULL_MINS), maxs = Vector(Q3NPC.HULL_MAXS), start = Vector(), endpos = Vector(), output = {} }
local supTr = { mask = MASK_NPCSOLID, filter = solidOnly, start = Vector(), endpos = Vector(), output = {} }
local function predictJump(self, dx, dy, speed)
	local pos = self:GetPos()
	local px, py, pz = pos.x, pos.y, pos.z + 0.75 -- (origin + 0.5, + 0.25)
	local v = self.loco:GetVelocity()
	local g = self.loco:GetGravity() -- (the flight powerup's is a quarter)
	if g <= 0 then g = GRAVITY end
	local ft = 0.1
	local vx, vy = v.x, v.y
	-- frame 0: friction 1, the jump, air acceleration 1
	local hs = math.sqrt(vx * vx + vy * vy)
	if hs > 0 then
		local ns = hs - ft * math.max(hs, 100 * S)
		if ns < 0 then ns = 0 end
		vx, vy = vx * ns / hs, vy * ns / hs
	end
	local vz = 270 * S - g * ft + 50 * S
	local ws = math.min(speed, 320 * S)
	local add = ws - (vx * dx + vy * dy)
	if add > 0 then
		local acc = math.min(ft * ws, add)
		vx, vy = vx + acc * dx, vy + acc * dy
	end
	local tvx, tvy = vx, vy
	for n = 0, 29 do
		if n > 0 then vz = vz - g * ft end
		local lx, ly, lz = vx * ft, vy * ft, vz * ft
		local ex, ey = px + lx, py + ly -- (where the frame's move would end: a step keeps the rest of it)
		local onground = false
		for _ = 1, 20 do
			predTr.start:SetUnpacked(px, py, pz)
			predTr.endpos:SetUnpacked(px + lx, py + ly, pz + lz)
			local tr = util.TraceHull(predTr)
			if tr.StartSolid then return nil end
			local hp = tr.HitPos
			px, py, pz = hp.x, hp.y, hp.z
			if not tr.Hit or tr.Fraction >= 1 then break end
			local nrm = tr.HitNormal
			local nx, ny, nz = nrm.x, nrm.y, nrm.z
			local stepped = false
			if math.abs(nz) < 0.001 and n > 2 then
				-- (a vertical wall, not right after the jump: a step up there?)
				local sx, sy = px - 0.25 * nx, py - 0.25 * ny
				stepTr.start:SetUnpacked(sx, sy, pz + 18 * S)
				stepTr.endpos:SetUnpacked(sx, sy, pz)
				local st = util.TraceHull(stepTr)
				if not st.StartSolid and st.Hit and st.HitNormal.z > 0.7 and st.HitPos.z > pz + 0.1 then
					lx, ly, lz = ex - st.HitPos.x, ey - st.HitPos.y, 0
					vz = 0
					pz = st.HitPos.z
					stepped = true
				end
			end
			if not stepped then
				-- PM_ClipVelocity-like: what's left of the move and the velocity along the plane
				local d = lx * nx + ly * ny + lz * nz
				lx, ly, lz = lx - d * nx, ly - d * ny, lz - d * nz
				local ovz = vz
				d = vx * nx + vy * ny + vz * nz
				vx, vy, vz = vx - d * nx, vy - d * ny, vz - d * nz
				if nz > 0.7 then onground = true end
				-- SE_HITGROUNDDAMAGE: the speed lost against the plane
				local delta = 0
				if ovz < 0 and vz > ovz and not onground then delta = ovz
				elseif onground then delta = vz - ovz end
				if delta ~= 0 then
					delta = delta / S
					if delta * delta * 0.0001 > 40 then return nil end
				end
			end
			if lx * lx + ly * ly + lz * lz < 1e-6 then break end
		end
		-- going down: liquid at the feet (2 over them: Quake III's origin less 22)
		if vz <= 100 * S then
			probe:SetUnpacked(px, py, pz + 2 * S)
			local c = liquidAt(probe)
			if bit.band(c, 8 + 16) ~= 0 then return nil end
			if bit.band(c, 32) ~= 0 then return Vector(px, py, pz), vx, vy, "water", tvx, tvy end
		end
		-- AAS_OnGround: a floor within 10 under the box
		onTr.start:SetUnpacked(px, py, pz)
		onTr.endpos:SetUnpacked(px, py, pz - 10 * S)
		local og = util.TraceHull(onTr)
		if not og.StartSolid and og.Hit and og.HitNormal.z >= 0.7 then
			-- (floor right under the middle of it, not just under a corner)
			supTr.start:SetUnpacked(px, py, pz + 4)
			supTr.endpos:SetUnpacked(px, py, pz - 24 * S)
			if not util.TraceLine(supTr).Hit then return nil end
			return Vector(px, py, pz), vx, vy, og.Entity, tvx, tvy
		end
	end
	return nil
end
-- (the autotest's handle on the prediction)
function ENT:PredictJumpQ3(dir, speed)
	local l = math.sqrt(dir.x * dir.x + dir.y * dir.y)
	if l < 0.0001 then return nil end
	return predictJump(self, dir.x / l, dir.y / l, speed or self.loco:GetDesiredSpeed())
end
function ENT:GapAhead(dir) return gapDistance(self:GetPos(), dir.x, dir.y) end

-- (walkOnly: a sidestep out of a snag never turns into a jump, not even over a gap or into water)
function ENT:MoveInDirection(dir, jump, walkOnly)
	dir = Vector(dir.x, dir.y, 0)
	if dir:LengthSqr() < 0.0001 then self.mvFail = "zero" return false end
	dir:Normalize()
	-- BotMoveInDirection: AAS_Swimming -> BotSwimInDirection, which just moves that way (no gap or
	-- floor checks: over deep water they all failed, and a bot fighting in water held still)
	if self.swimming then
		self.moveCmd = { type = "dir", dir = dir }
		return true
	end
	local pos = self:GetPos()
	-- (in the air: nothing to check, the move goes on; after a barrier jump, on in its direction)
	if not self:OnGroundQ3() then
		self.moveCmd = { type = "dir", dir = dir }
		return true
	end
	-- (BotCheckBarrierJump first: a barrier ahead that it can jump on)
	if not walkOnly and not self:Crouched() and barrierAhead(pos, dir.x, dir.y) then
		self.moveCmd = { type = "dir", dir = dir }
		self.wantJump = true
		self.barrierJumpT = CurTime()
		return true
	end
	if not jump and gapDistance(pos, dir.x, dir.y) > 0 then
		if walkOnly then self.mvFail = "walkonly gap" return false end
		jump = true
	end
	if jump then
		if self:Crouched() then self.mvFail = "crouched jump" return false end
		local land, lvx, lvy, on, tvx, tvy = predictJump(self, dir.x, dir.y, self.loco:GetDesiredSpeed())
		if not land then self.mvFail = "predict" return false end
		if Q3NPC.Debug then self.lastPredict = string.format("predicted land dz %.0f dist %.0f on %s", land.z - pos.z, (land - pos):Length2D(), tostring(on)) end
		-- (the two gap checks are for a landing on the ground, SE_HITGROUND: a jump into water is fine)
		if on ~= "water" then
			local lv = math.sqrt(lvx * lvx + lvy * lvy)
			if lv > 1 and gapDistance(land, lvx / lv, lvy / lv) > 0 then self.mvFail = "land gap vel" return false end
			if gapDistance(land, dir.x, dir.y) > 0 then self.mvFail = "land gap dir" return false end
		end
		-- (the bot is blocked by something: under speed * thinktime * 0.5 along the ground, 400 x 0.1 x 0.5)
		local bx, by = land.x - pos.x, land.y - pos.y
		if bx * bx + by * by < sq(20 * S) then self.mvFail = "blocked" return false end
		self.jumpTVX, self.jumpTVY = tvx, tvy
		self.moveCmd = { type = "dir", dir = dir }
		self.wantJump = "predicted"
		return true
	end
	local step = Vector(0, 0, 18 * S)
	local target = pos + dir * 48 * S
	local tr = util.TraceHull({ start = pos + step, endpos = target + step, mins = Vector(hullMins.x, hullMins.y, 0),
		maxs = Vector(hullMaxs.x, hullMaxs.y, hullMaxs.z - step.z), filter = self, mask = MASK_NPCSOLID })
	if tr.Fraction < 0.6 then self.mvFail = "hull" return false end
	-- combat moves (strafes, dodges) never step off more than a short ledge (40 Q3 units)
	local g = util.TraceLine({ start = target + step, endpos = target - Vector(0, 0, 40 * S), filter = self, mask = MASK_NPCSOLID })
	if not g.Hit then
		-- (no floor, but water to wade or swim into: Quake III walks in)
		local c = liquidAt(target - Vector(0, 0, 30 * S))
		if bit.band(c, 32) == 0 or bit.band(c, 8 + 16) ~= 0 then self.mvFail = "no floor" return false end
	else
		if bit.band(util.PointContents(g.HitPos + Vector(0, 0, 4)), CONTENTS_SLIME) ~= 0 then self.mvFail = "slime" return false end
		-- never strafe or dodge into a kill / hurt volume (pits, lava pools)
		if Q3NPC.InHazard and Q3NPC.InHazard(g.HitPos + Vector(0, 0, 16 * S)) then self.mvFail = "hazard" return false end
	end
	self.moveCmd = { type = "dir", dir = dir }
	return true
end

function ENT:MoveToGoal(pos)
	self.moveCmd = { type = "goal", pos = pos }
end

-- true when a goal move made no progress (under 24 units) in the last 2 seconds
function ENT:Stalled()
	local now = CurTime()
	local p = self:GetPos()
	if not self.stallPos or p:DistToSqr(self.stallPos) > sq(24 * S) then
		self.stallPos, self.stallTime = p, now
		return false
	end
	return now - self.stallTime > 2
end

---------------------------------------------------------------------------
-- jump pads (TRAVEL_JUMPPAD reachabilities in Q3's AAS): launched when stepping on one, and used
-- as a shortcut when pad + flight + walk from the landing spot beats walking, or the goal can't
-- be walked to at all
---------------------------------------------------------------------------
local padWallTr = { mask = MASK_NPCSOLID, mins = Vector(Q3NPC.HULL_MINS), maxs = Vector(Q3NPC.HULL_MAXS), output = {},
	filter = function(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) and e:GetClass() ~= "q3map_trigger" end }
function ENT:JumpPadLaunch(v)
	-- off the pad's surface first: standing on the pad entity, the locomotion kept the bot grounded
	-- and the throw was lost
	local p0 = self:GetPos() + Vector(0, 0, 4)
	-- pressed against a wall the throw leans into (a bot that fell back down beside the pad's ledge): the
	-- walker dropped the whole throw there and the bot stood on the pad for good. Like PM_SlideMove, the
	-- throw is clipped along the wall, and the bot starts a touch away from it.
	local hx, hy = v.x, v.y
	local hl = math.sqrt(hx * hx + hy * hy)
	if hl > 1 then
		padWallTr.start = p0
		padWallTr.endpos = Vector(p0.x + hx / hl * 8 * S, p0.y + hy / hl * 8 * S, p0.z)
		local tr = util.TraceHull(padWallTr)
		if tr.Hit and not tr.StartSolid and math.abs(tr.HitNormal.z) < 0.7 then
			local n = tr.HitNormal
			-- (PM_ClipVelocity, bg_slidemove.c: the whole velocity against the plane, only when it goes into
			-- it. The same as before for an upright wall; on a slope too steep to stand on (normal z under 0.7,
			-- coralctf's pad ramp in the water) a throw up and away from it is no longer cut to straight up.)
			local into = v.x * n.x + v.y * n.y + v.z * n.z
			if into < 0 then v = Vector(v.x - n.x * into, v.y - n.y * into, v.z - n.z * into) end
			p0 = Vector(p0.x + n.x * 2, p0.y + n.y * 2, p0.z)
		end
	end
	self:SetPos(p0)
	self.loco:Jump()
	self.loco:SetVelocity(v)
	-- (the map pack gives it again every tick the bot is still in the trigger, as BG_TouchJumpPad does)
	self.padVel = v
	self.padVia = nil
	self.jumpFlight = nil
	self.padCheck = CurTime() + 1.5 -- no new pad plans while flying
	self.stallPos = nil
	-- where the throw comes down (the reachability's end): BotFinishTravel_JumpPad steers for it in the air
	local now = CurTime()
	local pos = self:GetPos()
	-- a Quake III map: where the pad's reachability ends (BotFinishTravel_JumpPad; also for a bot that
	-- used the pad "without knowing"). Some pads throw straight up beside a ledge, and only the steering
	-- in the air gets the bot onto it: taken for a throw that goes nowhere, it was steered off the pad
	-- and never got up.
	-- The route's jump pad step only when it starts at this pad: q3ctf4's side launchers throw the bot straight
	-- onto a 45 degree pad, and with the first pad's step still current (it ends right there) the second pad's
	-- throw was steered back down onto that pad, again and again.
	local st = self.aasStep
	local pr
	if st and st.type == "jumppad" and st.from then
		local dx, dy = st.from.x - pos.x, st.from.y - pos.y
		if dx * dx + dy * dy < sq(128 * S) and math.abs(st.from.z - pos.z) < 120 * S then pr = st end
	end
	pr = pr or (Q3NPC.AASPadReach and Q3NPC.AASPadReach(pos, self.aasGoal))
	local goal, nz, ft
	if pr then
		goal = pr.to - Vector(0, 0, 24 * S) -- (the reachability's end is at origin height)
	else
		goal, nz, ft = self:ThrowLanding(v)
	end
	-- (a ceiling or wall met in the first 0.6 s, not a slope the throw lands on at its far end)
	if goal and not pr and ((nz < 0.3 and ft < 0.6) or (goal.z < pos.z + 32 * S and (goal - pos):Length2DSqr() < sq(96 * S))) then
		-- a throw that goes nowhere: into a ceiling or a wall, or straight back down onto the pad (stepped
		-- on from the wrong side, under an overhang). Thrown again and again it bumped its head on the
		-- ceiling for good. Air control off the pad instead: towards where it was going, 160 units out.
		local to = self.aasStep and self.aasStep.to or (self.moveCmd and self.moveCmd.pos) or nil
		local dx, dy = 0, 0
		if to then dx, dy = to.x - pos.x, to.y - pos.y end
		if dx * dx + dy * dy < 1 then dx, dy = v.x, v.y end
		if dx * dx + dy * dy < 1 then local f = self:GetForward() dx, dy = f.x, f.y end
		local len = math.sqrt(dx * dx + dy * dy)
		goal = Vector(pos.x + dx / len * 160 * S, pos.y + dy / len * 160 * S, pos.z)
		self.padBlocked = (self.padBlocked or 0) + 1
	end
	self.padFlight = { goal = goal, start = now, untilT = now + 6 }
	-- (bots stay solid to each other in the air: two that crash head-on over a gap lose their momentum
	-- and fall together, AirStall)
end

-- where a throw from here with velocity v first touches something: the exact parabola, with the bot's
-- box, in 0.05 s steps for up to 5 s (nil: nothing)
local throwTr = { mask = MASK_NPCSOLID, mins = Vector(Q3NPC.HULL_MINS), maxs = Vector(Q3NPC.HULL_MAXS), output = {} }
local function throwFilter(e)
	if e:IsPlayer() or e:IsNPC() or e:IsNextBot() then return false end
	return e:GetClass() ~= "q3map_trigger"
end
throwTr.filter = throwFilter
function ENT:ThrowLanding(v)
	local p0 = self:GetPos()
	local g = self.loco:GetGravity()
	if g <= 0 then return nil end
	local last = p0
	for k = 1, 100 do
		local t = k * 0.05
		local q = Vector(p0.x + v.x * t, p0.y + v.y * t, p0.z + v.z * t - 0.5 * g * t * t)
		throwTr.start, throwTr.endpos = last, q
		local tr = util.TraceHull(throwTr)
		if tr.Hit and k > 2 then return tr.HitPos, tr.HitNormal.z, t end
		last = q
	end
	return nil
end

-- BotAirControl + PM_AirMove (be_ai_move.c, bg_pmove.c): flying towards `goal`, find where the fall
-- crosses the goal's height; the miss there is the direction to steer, at 13 units of speed per unit
-- of miss (up to 32), with Quake III's air acceleration (1): a bot nudged off its arc by a hit over
-- the void still comes down on the platform. No help for a throw that falls short along its flight
-- (air acceleration can't add to a speed above the run speed), as in Quake III.
function ENT:AirControl(goal)
	local loco = self.loco
	local pos, vel = self:GetPos(), loco:GetVelocity()
	local g = loco:GetGravity()
	local disc = vel.z * vel.z + 2 * g * (pos.z - goal.z)
	if g <= 0 or disc < 0 then return end
	local t = (vel.z + math.sqrt(disc)) / g
	if t <= 0 then return end
	local dx, dy = goal.x - (pos.x + vel.x * t), goal.y - (pos.y + vel.y * t)
	local dist = math.sqrt(dx * dx + dy * dy)
	if dist < 1 then return end
	dx, dy = dx / dist, dy / dist
	local wishspeed = 320 * S * math.min(13 * math.min(dist / S, 32), 400) / 400
	local add = wishspeed - (vel.x * dx + vel.y * dy)
	if add <= 0 then return end
	local acc = math.min(FrameTime() * wishspeed, add)
	vel.x, vel.y = vel.x + dx * acc, vel.y + dy * acc
	loco:SetVelocity(vel)
end

-- BotCanAndWantsToRocketJump: a rocket launcher with ammo and at least 60 health
-- BotCanAndWantsToRocketJump: a launcher and 3 rockets, never with the quad, health 60 (and armor 40
-- unless health is 90), and a character that rocket jumps at all (weapon jumping 0.5)
function ENT:CanRocketJump()
	if self:GauntletOnly() then return false end
	local inv = self.inv
	if not (inv and inv.weapons[5]) or (inv.ammo[5] or 0) < 3 then return false end
	if self:HasPowerup("quad") then return false end
	local hp = self:Health()
	if hp < 60 then return false end
	if hp < 90 and self:GetQ3Armor() < 40 then return false end
	if C(self.char, "weaponjumping", 0, 1) < 0.5 then return false end
	return true
end

function ENT:JumpPadVia(goal)
	local pads = Q3NPC.JumpPads or {}
	local links = Q3NPC.ActiveRouteLinks and Q3NPC.ActiveRouteLinks()
	if links and Q3NPC.AASActive and Q3NPC.AASActive() then links = nil end -- (the route planner takes them)
	if next(pads) == nil and not links then return nil end
	local my = self:GetPos()
	local direct = my:Distance(goal)
	-- the walking route there, when it was planned for this goal: compare with its real length (round
	-- the platforms of a Q3 map it's far longer than the straight line), like Q3's travel times do
	if self.walkLen and self.walkLenGoal and self.walkLenGoal:DistToSqr(goal) < sq(64 * S) then
		direct = math.max(direct, self.walkLen)
	end
	-- the walk there failed recently: on foot it's (nearly) unreachable
	if (self.pathFailed or 0) > CurTime() - 2 and self.pathGoal and self.pathGoal:DistToSqr(goal) < sq(64 * S) then
		direct = direct + 4000 * S
	end
	local best, bestCost
	for pad in pairs(pads) do
		if IsValid(pad) and pad.LandPos then
			local cost = my:Distance(pad:GetPos()) + pad.LandPos:Distance(goal) + 150 * S -- flight time
			if cost < direct * 0.75 and pad.LandPos:Distance(goal) < direct and (not bestCost or cost < bestCost) then
				best, bestCost = pad, cost
			end
		end
	end
	-- a loaded Quake III map's route links (jumps, barrier jumps, ledge drops, rocket jumps): the walk to
	-- the take-off point, the link's own Q3 travel time, then on from where it lands
	if links then
		local canRJ = self:CanRocketJump()
		local perTime = 0.01 * 320 * S -- Q3 travel time (1/100 s) as running distance
		for i = 1, #links do
			local l = links[i]
			if l.type ~= "rocketjump" or canRJ then
				local rest = l.to:Distance(goal)
				local dbg = Q3NPC.Debug and Q3NPC.Debug.linkRatio
				if dbg then
					local c = my:Distance(l.from) + l.time * perTime + rest
					local r = c / math.max(1, direct)
					if r < (dbg[l.type] or math.huge) then dbg[l.type] = r end
				end
				if rest < direct then
					local cost = my:Distance(l.from) + l.time * perTime + rest
					-- (Quake III bots take whichever way is quicker: only a small margin against the estimate)
					if cost < direct * 0.9 and (not bestCost or cost < bestCost) then best, bestCost = l, cost end
				end
			end
		end
	end
	return best
end

-- a route link of a Quake III map, taken at its take-off point (TRAVEL_JUMP / BARRIERJUMP /
-- WALKOFFLEDGE / ROCKETJUMP): a jump that lands on the link's landing point, a deliberate walk off the
-- ledge (the ledge guards stay out of it), or a rocket at its own feet and the launch
-- (Quake III reachability points are player origins, 24 units above the feet)
local Q3_ORIGIN_UP = Vector(0, 0, 24 * S)
function ENT:TraverseLink(l)
	local now = CurTime()
	-- (take-off points sit right against walls: out of one first, the jump next think)
	if self:Unembed() then return end
	local from, to = self:GetPos(), l.to - (l.q3origin == false and vector_origin or Q3_ORIGIN_UP)
	if l.type == "walkoffledge" then
		-- start and end nearly above each other: slowly (100) over the edge; else the speed that falls
		-- onto the end (AAS_HorizontalVelocityForJump with no jump), or full speed if that is over 320
		local rh = Vector(l.to.x - l.from.x, l.to.y - l.from.y, 0):Length() / S
		local speed = 400
		if rh < 20 then
			speed = 100
		else
			local h = (l.from.z - l.to.z) / S
			if h > 0 then
				local v = rh / math.sqrt(h / 400)
				if v <= 320 then speed = v end
			end
		end
		self.linkTravel = { link = l, start = now, untilT = now + l.time * 0.01 + 2.5, speed = speed }
		return
	end
	local g = self.loco:GetGravity()
	local dz = to.z - from.z
	local vz
	if l.type == "rocketjump" then
		-- (just enough to clear the landing spot by a little: a fixed big launch overshot it)
		vz = math.max(270 * S, math.sqrt(2 * g * math.max(0, dz + 48 * S)))
	else
		vz = math.max(270 * S, math.sqrt(2 * g * math.max(0, dz + 16 * S)))
	end
	local disc = vz * vz - 2 * g * dz
	if disc < 0 then vz = math.sqrt(2 * g * dz) + 8 * S disc = vz * vz - 2 * g * dz end
	local t = (vz + math.sqrt(math.max(0, disc))) / g
	local v = Vector(to.x - from.x, to.y - from.y, 0) / math.max(t, 0.05)
	v.z = vz
	if l.type == "rocketjump" then
		-- the rocket at its feet: splash damage and the bang, but the launch is the planned one
		self:Q3SelectWeapon(5, true)
		self.noKnockUntil = now + 0.4
		local eye = self:EyePosQ3()
		Q3NPC.FireMissile(self, W[5], eye, Vector(0, 0, -1))
		if not Q3NPC.cv.infinite_ammo:GetBool() then self.inv.ammo[5] = math.max(0, (self.inv.ammo[5] or 0) - 1) end
	else
		self:PlayVoice("jump1")
	end
	self:SetPos(self:GetPos() + Vector(0, 0, 4))
	self.loco:Jump()
	self.loco:SetVelocity(v)
	self.linkTravel = { link = l, start = now, untilT = now + t + 0.6 }
	local dbg = Q3NPC.Debug
	if dbg and dbg.linkLog then
		dbg.linkLog[#dbg.linkLog + 1] = string.format("%s: dz %.0f flat %.0f vz %.0f vxy %.0f t %.2f", l.type, dz, Vector(to.x - from.x, to.y - from.y, 0):Length(), vz, Vector(v.x, v.y, 0):Length(), t)
	end
end

-- path costs: the default rules (step height, jump height, no drop that would hurt: Q3's 250 units)
-- plus a big extra cost for dropping off a ledge higher than 64 Q3 units, so bots take the stairs or a
-- ramp when there is one instead of walking off the edge; on maps with hurt / kill volumes, no nav
-- area inside an active hazard
local LEDGE = 64 * S
local function pathCost(bot)
	local loco = bot.loco
	local hazards = Q3NPC.HasHazards and Q3NPC.HasHazards()
	return function(area, fromArea, ladder, elevator, length)
		if not IsValid(fromArea) then return 0 end
		if not loco:IsAreaTraversable(area) then return -1 end
		local dist = ladder and ladder:GetLength() or (length > 0 and length or area:GetCenter():Distance(fromArea:GetCenter()))
		local cost = dist + fromArea:GetCostSoFar()
		local dz = fromArea:ComputeAdjacentConnectionHeightChange(area)
		if dz >= loco:GetStepHeight() then
			if dz >= loco:GetMaxJumpHeight() then return -1 end
			cost = cost + 5 * dist
		elseif dz < -loco:GetDeathDropHeight() then
			return -1
		elseif dz < -LEDGE then
			cost = cost + 3 * dist + 6 * (-dz)
		end
		if hazards and Q3NPC.InHazard(area:GetCenter() + Vector(0, 0, 16 * S)) then return -1 end
		return cost
	end
end

-- a drop deeper than maxDrop just ahead in that direction (the edge of a ledge or a pit)
-- (floor only: a player or bot standing right at the edge isn't ground to walk on. A crazy
-- gauntlet bot followed the enemy it was punching off a Quake III platform into the void.)
local function floorOnly(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) end
local ledgeTr = { mask = MASK_NPCSOLID, filter = floorOnly, start = Vector(), endpos = Vector(), output = {} }
local function ledgeAhead(self, dir, maxDrop)
	local dx, dy = dir.x, dir.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 0.01 then return false end
	local pos = self:GetPos()
	local ax, ay, az = pos.x + dx / len * 32 * S, pos.y + dy / len * 32 * S, pos.z + 18 * S
	ledgeTr.start:SetUnpacked(ax, ay, az)
	ledgeTr.endpos:SetUnpacked(ax, ay, az - 18 * S - maxDrop)
	return not util.TraceLine(ledgeTr).Hit
end
function ENT:LedgeAhead(dir, maxDrop) return ledgeAhead(self, dir, maxDrop) end
-- walking straight at a spot (no path, or round a hazard): stop at a ledge instead of walking off
function ENT:SafeApproach(pos)
	local via = self.padVia
	local toLink = via and not isentity(via) and via.from:DistToSqr(pos) < 1 -- (a route link's take-off point at an edge)
	if not toLink and self:OnGroundQ3() and ledgeAhead(self, pos - self:GetPos(), LEDGE) then
		self.ledgeStop = CurTime()
		return false
	end
	self:MoveToward(pos, 1)
	return true
end

-- the next step would enter a hurt / kill volume: go round it by the corner of its box (grown by the
-- bot's width) that makes the shortest way to the goal
local function hazardDetour(self, goal)
	if not (Q3NPC.HazardAt and Q3NPC.HasHazards and Q3NPC.HasHazards()) then return nil end
	local p = self:GetPos()
	local dir = goal - p
	dir.z = 0
	if dir:LengthSqr() < 1 then return nil end
	dir:Normalize()
	-- look a body width (and a bit) ahead, with the bot's half width as margin
	local up = Vector(0, 0, 16 * S)
	local t = Q3NPC.HazardAt(p + dir * 24 * S + up, 24 * S) or Q3NPC.HazardAt(p + dir * 56 * S + up, 24 * S)
	if not t then
		-- the path's own next point may turn into the volume even when the goal is straight on
		local seg = self.Path:IsValid() and self.Path:GetCurrentGoal()
		if seg then
			local d2 = seg.pos - p
			d2.z = 0
			if d2:LengthSqr() > 1 then
				d2:Normalize()
				t = Q3NPC.HazardAt(p + d2 * 40 * S + up, 24 * S)
			end
		end
	end
	if not t then return nil end
	local mn, mx = t:WorldSpaceAABB()
	local pad = 56 * S
	local best, bestCost
	for _, c in ipairs({ Vector(mn.x - pad, mn.y - pad, p.z), Vector(mn.x - pad, mx.y + pad, p.z), Vector(mx.x + pad, mn.y - pad, p.z), Vector(mx.x + pad, mx.y + pad, p.z) }) do
		local mid = (p + c) * 0.5
		if not Q3NPC.HazardAt(mid + Vector(0, 0, 16 * S), 16 * S) then
			local cost = p:Distance(c) + c:Distance(goal)
			if not bestCost or cost < bestCost then best, bestCost = c, cost end
		end
	end
	if best then
		local dbg = Q3NPC.Debug
		if dbg then dbg.hazardDetours = (dbg.hazardDetours or 0) + 1 end
	end
	return best
end

-- standing on something: the locomotor's own flag, or (on a Quake III map's brush entities, which a
-- NextBot's ground check doesn't always report) not moving up with solid ground right underfoot
-- (a hull trace: at a ledge's edge, where Q3's jumps start, the feet's centre can be over the drop)
local groundTr = { mask = MASK_NPCSOLID, mins = Vector(), maxs = Vector(), start = Vector(), endpos = Vector() }
function ENT:OnGroundQ3()
	if self.loco:IsOnGround() then return true end
	-- (only a Quake III map's brush entities need the extra check: elsewhere the flag is right)
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return false end
	if self.loco:GetVelocity().z > 20 * S then return false end
	local pos = self:GetPos()
	local mins, maxs = self:OBBMins(), self:OBBMaxs()
	groundTr.start:Set(pos) groundTr.start.z = pos.z + 4
	groundTr.endpos:Set(pos) groundTr.endpos.z = pos.z - 6 * S
	groundTr.mins:SetUnpacked(mins.x * 0.9, mins.y * 0.9, 0)
	groundTr.maxs:SetUnpacked(maxs.x * 0.9, maxs.y * 0.9, 2)
	groundTr.filter = self
	return util.TraceHull(groundTr).Hit
end

-- Quake III route planning on a loaded Q3 map (sv_q3route.lua): the bot's area and the goal's area,
-- the quickest next reachability, and how to travel it (BotTravel_*): walk to where it starts and on to
-- where it lands; jumps, barrier jumps and rocket jumps at the start (TraverseLink); ledge drops walked
-- off on purpose; jump pads and teleporters by walking onto them. Returns false when the planner can't
-- help (no area data, the bot or goal outside the areas, no route, no progress): the navmesh takes over.
local AAS_JUMPS = { jump = true, barrierjump = true, rocketjump = true }
local grenadeList, grenadeT = {}, -1
local function grenadeSpots()
	local now = CurTime()
	if now - grenadeT >= 0.1 then
		grenadeT = now
		grenadeList = {}
		for _, m in ipairs(ents.FindByClass("q3npc_missile")) do
			if m.GetKind and m:GetKind() == 2 then grenadeList[#grenadeList + 1] = m:GetPos() end
		end
	end
	return grenadeList
end
-- BotReachabilityTime: how long (s) a reachability is kept before another is looked for
local REACH_TIME = { walk = 5, crouch = 5, barrierjump = 5, ladder = 6, walkoffledge = 5, jump = 5, swim = 5, waterjump = 5,
	teleport = 5, elevator = 10, rocketjump = 6, jumppad = 10, funcbob = 10 }
-- the platform of a func_bobbing / elevator reachability (its face number holds the brush model number):
-- the entity, its box at rest, and for a func_bobbing where along its axis the ride starts and ends
-- (BotFuncBobStartEnd: the edge number's two halves), as offsets from the rest position
local function platformOf(r)
	local w = Q3MAP and Q3MAP.World
	local ent = w and w.moverByModel and w.moverByModel[bit.band(r.face or 0, 0xFFFF)]
	if not (IsValid(ent) and ent.mover and ent.rest) then return nil end
	local info = r.q3npcMover
	if not info or info.ent ~= ent then
		local m, sc = ent.mover, w.scale
		local mn, mx = m.model.mins, m.model.maxs
		local off = m.offset or vector_origin
		local lo = Q3MAP.ToWorld(w, mn[1], mn[2], mn[3]) + off
		local hi = Q3MAP.ToWorld(w, mx[1], mx[2], mx[3]) + off
		info = { ent = ent, cx = (lo.x + hi.x) * 0.5, cy = (lo.y + hi.y) * 0.5, top = math.max(lo.z, hi.z),
			hx = math.abs(hi.x - lo.x) * 0.5, hy = math.abs(hi.y - lo.y) * 0.5 }
		if r.type == "funcbob" then
			local flags = bit.rshift(r.face or 0, 16)
			local a = bit.band(flags, 1) ~= 0 and 1 or (bit.band(flags, 2) ~= 0 and 2 or 3)
			local n0, n1 = bit.rshift(r.edge or 0, 16), bit.band(r.edge or 0, 0xFFFF)
			if n0 > 0x7FFF then n0 = n0 - 0x10000 end
			if n1 > 0x7FFF then n1 = n1 - 0x10000 end
			local mid = (mn[a] + mx[a]) * 0.5 + (m.origin and m.origin[a] or 0)
			info.axis, info.s0, info.s1 = a, (n0 - mid) * sc, (n1 - mid) * sc
		end
		r.q3npcMover = info
	end
	return info
end
-- (PM_SlideMove: two Quake III players pushing into each other slide along each other's box and get past;
-- two NextBots stop dead, face to face. On a platform a body right in the way, 8 units ahead, is passed on
-- the side away from it: the aim moves 40 units that way, kept 12 units inside the platform's edges)
local slideTr = { mask = MASK_NPCSOLID, mins = Vector(-15 * S, -15 * S, 18 * S), maxs = Vector(15 * S, 15 * S, 40 * S), output = {},
	start = Vector(), endpos = Vector() }
local function slidePast(self, my, target, info, cx, cy)
	local dx, dy = target.x - my.x, target.y - my.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 then return target end
	dx, dy = dx / len, dy / len
	slideTr.start:SetUnpacked(my.x, my.y, my.z)
	slideTr.endpos:SetUnpacked(my.x + dx * 8 * S, my.y + dy * 8 * S, my.z)
	slideTr.filter = self
	local tr = util.TraceHull(slideTr)
	local e = tr.Entity
	if not (tr.Hit and IsValid(e) and (e:IsPlayer() or e:IsNPC() or e:IsNextBot())) then return target end
	local op = e:GetPos()
	local sx, sy = -dy, dx
	if (op.x - my.x) * sx + (op.y - my.y) * sy > 0 then sx, sy = dy, -dx end
	local ax, ay = my.x + dx * 16 * S + sx * 40 * S, my.y + dy * 16 * S + sy * 40 * S
	local hx, hy = math.max((info.hx or 0) - 12 * S, 0), math.max((info.hy or 0) - 12 * S, 0)
	ax, ay = math.Clamp(ax, cx - hx, cx + hx), math.Clamp(ay, cy - hy, cy + hy)
	return Vector(ax, ay, target.z)
end
-- BotTravel_FuncBobbing / BotTravel_Elevator. On the platform: to its middle, and off towards where the
-- reachability ends once the platform is there. Not on it: up to where the reachability starts, waiting
-- there while the platform is away; onto its middle when it has come. False without the platform.
function ENT:TravelPlatform(r, my, now)
	local info = platformOf(r)
	if not info then return false end
	local ent = info.ent
	local disp = ent:GetPos() - ent.rest
	local cx, cy = info.cx + disp.x, info.cy + disp.y
	local there, away
	if r.type == "funcbob" then
		local c = info.axis == 1 and disp.x or (info.axis == 2 and disp.y or disp.z)
		there = math.abs(c - info.s1) < 24 * S -- (near the end of the ride)
		away = math.abs(c - info.s0) > 16 * S -- (not where the ride starts)
	else
		there = math.abs(my.z + 24 * S - r.to.z) < 32 * S
		away = not (info.top + disp.z < r.from.z) -- (MoverDown: its top below where the reachability starts)
	end
	local toEnd = r.to - Q3_ORIGIN_UP
	self.aasLook = r.to
	if self.rideOn == ent or not away then self.platMoveT = now end -- (on it, or stepping onto it: no ledge guard)
	if self.rideOn == ent then
		-- (on it Quake III moves without BotCheckBlocked: a bot getting off and one getting on at the
		-- same edge push past each other. With the step-aside of a blocked bot here both stood still,
		-- face to face, until the platform took them back: rides of 20-40 s, back and forth)
		local gm = self.goalMove
		self.goalMove = nil
		if there then
			local dx, dy = toEnd.x - my.x, toEnd.y - my.y
			local len = math.sqrt(dx * dx + dy * dy)
			if len > 1 and self:OnGroundQ3() and barrierAhead(my, dx / len, dy / len, 5) then self.wantJump = true end
			self:MoveToward(slidePast(self, my, toEnd, info, cx, cy), 1)
		else
			local dx, dy = cx - my.x, cy - my.y
			local dist = math.sqrt(dx * dx + dy * dy) / S
			if dist > 10 then self:MoveToward(slidePast(self, my, Vector(cx, cy, my.z), info, cx, cy), 1, 4 * math.min(dist, 100)) end
		end
		self.goalMove = gm
		return true
	end
	-- very near where it ends: there, and this reachability is done with
	local e = toEnd - my
	local dist = e:Length() / S
	if dist < 64 then
		local speed = 6 * math.min(dist, 60)
		if speed > 5 then self:MoveToward(toEnd, 1, speed) end
		self.reachTime = 0
		return true
	end
	local sFeet = r.from - Q3_ORIGIN_UP
	local ax, ay = sFeet.x - my.x, sFeet.y - my.y
	local dist1 = math.sqrt(ax * ax + ay * ay) / S
	if away then
		-- (waiting for it: up to where the reachability starts, the edge; the last steps are left out,
		-- the ledge guard would count them as a goal it can't walk to)
		if dist1 > 48 then self:MoveToward(sFeet, 1, 6 * math.min(dist1, 60)) end
		self.platWaitT = now
		return true
	end
	local bx, by = cx - my.x, cy - my.y
	local dist2 = math.sqrt(bx * bx + by * by) / S
	if dist1 < 20 or dist2 < dist1 or ax * bx + ay * by < 0 then
		self:MoveToward(Vector(cx, cy, my.z), 1, 6 * math.min(dist2, 60))
	else
		self:MoveToward(sFeet, 1, 6 * math.min(dist1, 60))
	end
	return true
end

-- a goal's area (AAS_BestReachableArea, be_aas_reach.c 360-448): the point's own area, else "fudge
-- around a little" (up to 16 up and 16 to the sides, 4 at a time), else the areas its box touches
-- (here: rings out to 64). On coralctf the red flag's spot is in no area, so the blue bots had no
-- route to it and swam straight at it, into the walls. (Remembered per spot.)
local goalAreaCache = {}
local fudgeP = Vector()
local function goalAreaNear(goal)
	local n = Q3NPC.AASGoalArea(goal)
	if n ~= 0 then return n end
	local aa = Q3NPC.AASActive()
	if not (aa and Q3MAP.AreaAt) then return 0 end
	if goalAreaCache.world ~= aa.world then goalAreaCache = { world = aa.world } end
	local key = string.format("%d %d %d", math.floor(goal.x), math.floor(goal.y), math.floor(goal.z))
	if goalAreaCache[key] then return goalAreaCache[key] end
	local first
	local function at(dx, dy, dz)
		fudgeP:SetUnpacked(goal.x + dx * S, goal.y + dy * S, goal.z + dz * S)
		local a = Q3MAP.AreaAt(aa.world, fudgeP, false)
		if a == 0 then a = Q3MAP.AreaAt(aa.world, fudgeP) end
		a = a or 0
		-- (AAS_BestReachableLinkArea: an area some reachability leads into; else the first one found)
		if a ~= 0 and not aa.incoming[a] then first = first or a a = 0 end
		return a
	end
	local found = 0
	for i = 0, 4 do
		for j = 0, 4 do
			for k = -1, 1 do
				for l = -1, 1 do
					found = at(j * 4 * k, j * 4 * l, i * 4)
					if found ~= 0 then break end
				end
				if found ~= 0 then break end
			end
			if found ~= 0 then break end
		end
		if found ~= 0 then break end
	end
	if found == 0 then
		for _, rad in ipairs({ 24, 32, 48, 64 }) do
			for a = 0, 7 do
				local ang = a * math.pi / 4
				for _, dz in ipairs({ 0, 16, -16, 32 }) do
					found = at(math.cos(ang) * rad, math.sin(ang) * rad, dz)
					if found ~= 0 then break end
				end
				if found ~= 0 then break end
			end
			if found ~= 0 then break end
		end
	end
	if found == 0 then found = first or 0 end
	goalAreaCache[key] = found
	return found
end

Q3NPC.AASGoalAreaNear = goalAreaNear -- (the autotest asks it too)

-- BotFuzzyPointReachabilityArea (be_ai_move.c): the area the bot moves from is its point's area only when
-- that area has reachabilities; else the nearest one that has, 4 above, then 8 to the sides and 12 up /
-- level / down. In water, a thin area along a wall or under a ledge often has none: the bot took the
-- route of the area it had left, whose start was beyond a ledge above it, and pushed into the ledge.
-- (Used in liquids; the Quake III version also does it on the ground.)
local fuzzyP = Vector()
local function fuzzyReachArea(feet, a)
	local aa = Q3NPC.AASActive()
	if not aa then return a end
	local ar = a ~= 0 and aa.areas[a]
	if ar and ar.reach and #ar.reach > 0 then return a end
	local function has(n) local x = n ~= 0 and aa.areas[n] return x and x.reach and #x.reach > 0 end
	fuzzyP:SetUnpacked(feet.x, feet.y, feet.z + 4 * S)
	local n = Q3NPC.AASArea(fuzzyP)
	if has(n) then return n end
	for z = 1, -1, -1 do
		local best, bd
		for x = -1, 1 do
			for y = -1, 1 do
				fuzzyP:SetUnpacked(feet.x + x * 8 * S, feet.y + y * 8 * S, feet.z + z * 12 * S)
				n = Q3NPC.AASArea(fuzzyP)
				if has(n) then
					local d = x * x * 64 + y * y * 64 + z * z * 144
					if not bd or d < bd then best, bd = n, d end
				end
			end
		end
		if best then return best end
	end
	return a
end

function ENT:AASFollow(goal)
	if not (Q3NPC.AASActive and Q3NPC.AASActive()) then return false end
	local now = CurTime()
	if (self.aasFailUntil or 0) > now then return false end
	if now > (self.aasAreaT or 0) or not self.aasArea then
		self.aasAreaT = now + 0.1
		local a = Q3NPC.AASArea(self:GetPos())
		if (self.q3WaterLevel or 0) >= 1 and not Q3NPC_SWIM_OLD then a = fuzzyReachArea(self:GetPos(), a) end
		if a ~= 0 then
			if a ~= self.aasArea then self.aasArea, self.aasAreaSince = a, now end
		elseif not self:OnGroundQ3() then
			-- in the air (a jump, a drop): keep the last area
		else
			self.aasArea = 0
		end
	end
	-- standing on a platform (BotMoveToGoal's "on top of a func_bobbing / func_plat"): its reachability,
	-- the one the bot came by or else the platform's first, whatever area the bot is in up there
	local ride = self.rideOn
	if IsValid(ride) and (ride.class == "func_bobbing" or ride.class == "func_plat") and ride.mover
		and not ((self.aasArea or 0) ~= 0 and self.aasArea == Q3NPC.AASGoalArea(goal)) then
		local aa = Q3NPC.AASActive()
		local pr = self.reachI and aa.reach[self.reachI]
		if not (pr and (pr.type == "funcbob" or pr.type == "elevator") and bit.band(pr.face or 0, 0xFFFF) == ride.mover.modelIndex) then
			local pi = Q3NPC.AASModelReach(ride.mover.modelIndex)
			pr = pi and aa.reach[pi]
			if pr then self.reachI, self.reachTime = pi, now + 10 end
		end
		if pr then
			self.aasStep = pr
			if self:TravelPlatform(pr, self:GetPos(), now) then return true end
		end
	end
	local from = self.aasArea or 0
	if from == 0 then return false end
	if not self.aasGoalPos or self.aasGoalPos:DistToSqr(goal) > sq(32 * S) then
		self.aasGoalPos, self.aasGoal = goal, Q3NPC_SWIM_OLD and Q3NPC.AASGoalArea(goal) or goalAreaNear(goal)
	end
	local to = self.aasGoal or 0
	if to == 0 then return false end
	if (self.q3WaterLevel or 0) >= 1 then
		-- (in water: a wide stretch of open water is one area, and at half speed crossing it takes
		-- long; moving on counts)
		local p = self:GetPos()
		if not self.aasProgPos or p:DistToSqr(self.aasProgPos) > sq(64 * S) then self.aasProgPos, self.aasAreaSince = p, now end
	end
	-- a safety net under Quake III's own (the reachability timeouts and the avoid list below, which give
	-- up on a step after some 25 s): the same area for 30 s while trying to leave it
	if from ~= to and now - (self.aasAreaSince or now) > 30 then
		self.aasFailUntil = now + 3
		self.aasAreaSince = now
		self.reachI = nil
		return false
	end
	local my = self:GetPos()
	if from == to then
		-- BotMoveInGoalArea: straight at the goal, slower over the last 100 units (4 x the distance),
		-- not at all within 2.5
		self.aasStep, self.reachI = nil, nil
		self.reachGoal, self.reachArea = to, nil
		local gx, gy = goal.x - my.x, goal.y - my.y
		local speed = 4 * math.min(math.sqrt(gx * gx + gy * gy) / S, 100)
		if self.CrazyGauntlet == true or self.Warrior == true then speed = 400 end -- (their charge at an enemy: not a Quake III goal)
		self:MoveToward(goal, 1, speed < 10 and 0 or speed)
		self.aasLook = goal
		return true
	end
	local canRJ = self.ainode ~= "battle_retreat" and self:CanRocketJump() -- (AINode_Battle_Retreat never rocket jumps)
	local inLiquid = bit.band(self.q3WaterType or 0, 8 + 16) ~= 0 -- (in lava / slime: routes out through it)
	local aa = Q3NPC.AASActive()
	-- BotMoveToGoal: the reachability of the think before stays until the goal's area or the bot's area
	-- changes or its time is up (BotReachabilityTime); a platform's until the bot is where it leads
	local ri = self.reachI
	local r = ri and aa.reach[ri]
	if r then
		if r.type == "elevator" or r.type == "funcbob" then
			if from == r.toArea or now > (self.reachTime or 0) then r = nil end
		elseif self.reachGoal ~= to or self.reachArea ~= from or now > (self.reachTime or 0) then
			r = nil
		elseif r.type == "rocketjump" and not canRJ then
			r = nil
		end
	end
	if not r then
		-- (the avoid list, one entry as in Quake III: a reachability picked more than 4 times, each
		-- within 6 s of the pick before, is left out)
		local av = self.avoidReach
		local skip = av and av.t >= now and av.tries > 4 and av.ri or nil
		local spots = grenadeSpots()
		ri, r = Q3NPC.AASChoose(from, to, my, self.reachGoal == to and self.reachArea or nil, skip, canRJ, inLiquid, spots)
		if r then
			self.aasRouteArea, self.aasRouteT = from, now
		elseif self.aasRouteArea and now - (self.aasRouteT or 0) < 2 then
			-- a sliver of an area with no way out of its own (along a wall, an edge): the route of the
			-- area it just left still leads on
			ri, r = Q3NPC.AASChoose(self.aasRouteArea, to, my, nil, skip, canRJ, inLiquid, spots)
		end
		if r then
			self.reachTime = now + (REACH_TIME[r.type] or 8)
			if av and av.ri == ri then
				av.tries = av.t > now and av.tries + 1 or 1
				av.t = now + 6
			elseif not av or av.t < now then
				self.avoidReach = { ri = ri, t = now + 6, tries = 1 }
			end
		end
	end
	self.reachGoal, self.reachArea = to, from
	if not r then
		-- no way on from here (moveresult.failure): the avoid list is cleared and the goal given up
		self.reachI, self.avoidReach = nil, nil
		if self.goalMove then
			local n = self.ainode
			if n == "seek_nbg" or n == "battle_nbg" then
				if self.nbg then self.nbg.timeout = 0 end
			elseif (n == "seek_ltg" or n == "battle_retreat") and self.ltg then
				self.ltg.timeout = 0
			end
		end
		return false
	end
	self.reachI = ri
	self.aasStep = r
	local d = r.from - Q3_ORIGIN_UP - my -- (the reachability's start at feet height)
	local hd = d:Length2D() / S -- (how far it is, in Quake III units)
	local level = math.abs(d.z) < 32 * S
	local atStart = hd < 40 and level
	if self.swimming or r.type == "swim" or r.type == "waterjump" then atStart = d:LengthSqr() < sq(48 * S) end
	local onGround = self:OnGroundQ3()
	if r.type == "jump" then
		-- BotTravel_Jump: to the run start first (up to 80 units behind where the jump starts, as far as
		-- the area goes), slower the nearer it is; from there, or anywhere between the two, a run at
		-- where it lands and the jump within 24 units of the start
		local sx, sy = r.from.x, r.from.y
		local run = r.q3npcRun
		if not run then
			local hx, hy = sx - r.to.x, sy - r.to.y
			local hl = math.sqrt(hx * hx + hy * hy)
			local back = 0
			if hl > 0.01 then
				hx, hy = hx / hl, hy / hl
				back = 80
				for dd = 0, 70, 10 do
					if Q3NPC.AASArea(Vector(sx + hx * (dd + 10) * S, sy + hy * (dd + 10) * S, r.from.z - 24 * S + 2)) ~= r.fromArea then back = dd break end
				end
			else
				hx, hy = 0, 0
			end
			run = Vector(sx + hx * back * S, sy + hy * back * S, r.from.z - 24 * S)
			r.q3npcRun = run
		end
		local ax, ay = my.x - sx, my.y - sy
		local bx, by = my.x - run.x, my.y - run.y
		local dist1, dist2 = math.sqrt(ax * ax + ay * ay), math.sqrt(bx * bx + by * by)
		local dot = (dist1 > 0.01 and dist2 > 0.01) and (ax * bx + ay * by) / (dist1 * dist2) or 1
		if dot < -0.8 or dist2 < 5 * S then
			if dist1 < 24 * S and level and onGround then
				self:TraverseLink(r)
				return true
			end
			self:MoveToward(r.to - Q3_ORIGIN_UP, 1)
		else
			self:MoveToward(run, 1, 5 * math.min(dist2 / S, 80))
		end
		self.aasLook = r.to
	elseif r.type == "barrierjump" then
		-- BotTravel_BarrierJump: up to where it starts, slower over the last 60 units (6 x the distance),
		-- the jump within 9 (or held up against the barrier a little short of that)
		local held = hd < 24 and self.loco:GetVelocity():Length2DSqr() < sq(20 * S)
		if held then self.bjHeld = self.bjHeld or now else self.bjHeld = nil end
		if level and onGround and (hd < 9 or (held and now - self.bjHeld > 0.25)) then
			self.bjHeld = nil
			self:TraverseLink(r)
			return true
		end
		self:MoveToward(r.from, 1, 6 * math.min(hd, 60))
		self.aasLook = r.to
	elseif r.type == "rocketjump" then
		-- BotTravel_RocketJump: up to where it starts, slower over the last 80 units (5 x the distance),
		-- looking straight down with the launcher out; the jump within 5 units once the view is down
		-- (or held up a little short of the spot)
		self.rjViewT, self.rjViewYaw = now, math.deg(math.atan2(d.y, d.x))
		if self.weapon ~= 5 and self.Q3SelectWeapon then self:Q3SelectWeapon(5) end
		local held = hd < 24 and self.loco:GetVelocity():Length2DSqr() < sq(20 * S)
		if held then self.rjHeld = self.rjHeld or now else self.rjHeld = nil end
		if level and onGround and (hd < 5 or (held and now - self.rjHeld > 0.25)) and math.abs(AngleDifference(self.view.p, 90)) < 5 then
			self.rjHeld = nil
			self:TraverseLink(r)
			return true
		end
		self:MoveToward(r.from, 1, 5 * math.min(hd, 80))
		self.aasLook = r.to
	elseif r.type == "walkoffledge" then
		-- BotTravel_WalkOffLedge: within 48 units of the edge, for where it lands (TraverseLink); a drop
		-- straight down is walked up to a little slower
		if hd < 48 and level and onGround then
			self:TraverseLink(r)
			return true
		end
		local rh = Vector(r.to.x - r.from.x, r.to.y - r.from.y, 0):Length() / S
		self:MoveToward(r.from, 1, rh < 20 and 144 + 4 * math.min(hd, 64) or 400)
		self.aasLook = r.to
	elseif r.type == "jumppad" or r.type == "teleport" then
		-- walk onto it: the pad / teleporter does the rest (a teleporter at half speed over the last 30)
		self:MoveToward(r.from, 1, (r.type == "teleport" and hd < 30) and 200 or 400)
		self.aasLook = r.from
	elseif (r.type == "funcbob" or r.type == "elevator") and self:TravelPlatform(r, my, now) then
		-- (BotTravel_FuncBobbing / BotTravel_Elevator)
	elseif r.type == "waterjump" then
		-- to where the jump starts (at the surface, by the wall) first: from below the ledge's lip
		-- there's no getting out. There, BotTravel_WaterJump: for where it lands (SwimMove)
		self.wjReady = (r.from - (my + Q3_ORIGIN_UP)):LengthSqr() < sq(40 * S) or (self.wjReady and self.wjReadyStep == r)
		self.wjReadyStep = r
		self:MoveToward(self.wjReady and r.to or r.from)
		self.aasLook = r.to
	else
		-- walk, crouch, ladder, swim
		-- (BotTravel_Crouch ducks all the way; a walk ducks within 20 units of an area only a crouched bot fits in)
		local ta, fa = r.toArea and aa.areas[r.toArea], aa.areas[from]
		if r.type == "crouch" or (fa and bit.band(fa.presence or 2, 2) == 0)
			or (ta and bit.band(ta.presence or 2, 2) == 0 and hd < 20) then
			self.duckT = now + 0.3
		end
		local toEnd, speed = atStart, 400
		if r.type == "crouch" then
			toEnd = true -- (BotTravel_Crouch: straight for where it ends)
		elseif r.type == "walk" then
			-- BotTravel_Walk: to where it starts, from 10 units on to where it ends; slower towards a
			-- gap within 100 units (40 + 2 x the distance to it); a "walker" character walks (200)
			toEnd = hd < 10 and level
			if onGround and not self.swimming then
				local tgt = toEnd and r.to or r.from
				local gx, gy = tgt.x - my.x, tgt.y - my.y
				local len = math.sqrt(gx * gx + gy * gy)
				if len > 1 then
					if now > (self.gapT or 0) then
						self.gapT = now + 0.1
						self.gapD = gapDistance(my, gx / len, gy / len)
					end
					local gd = self.gapD or 0
					if C(self.char, "walker", 0, 1) > 0.5 then
						speed = gd > 0 and 20 + gd or 200
					else
						speed = gd > 0 and 40 + 2 * gd or 400
					end
				end
			end
		end
		local tgt = toEnd and r.to or r.from
		if r.type == "swim" and not Q3NPC_SWIM_OLD then
			-- BotTravel_Swim (be_ai_move.c 1532-1551) swims at full speed (EA_Move 400) for the shared face
			-- (reach->start, its centre) and so goes through it into the next area. The face is only 2 units
			-- from the reachability's end (INSIDEUNITS, be_aas_reach.c AAS_Reachability_Swim), inside the
			-- swim move's 4-unit stop, and the end the map pack gives can lie on the near side of the face:
			-- a bot hovered there in its own area. Aim 24 past the face, towards the next area's centre
			-- (areas are convex: that line runs inside it).
			local inn = r.q3npcSwimIn
			if inn == nil then
				inn = false
				local ta = r.toArea and aa.areas[r.toArea]
				if ta and ta.center and Q3MAP.ToWorld then
					local c = Q3MAP.ToWorld(aa.world, ta.center[1], ta.center[2], ta.center[3])
					local d = c - r.from
					local l = d:Length()
					if l > 0.1 then inn = r.from + d * (math.min(l, 24 * S) / l) end
				end
				r.q3npcSwimIn = inn
			end
			if inn then tgt = inn end
		end
		self:MoveToward(tgt, 1, speed)
		self.aasLook = tgt
	end
	return true
end

function ENT:FollowPathTo(pos)
	local now = CurTime()
	-- standing on a mover that is in the way (MOVERESULT_ONTOPOFOBSTACLE): getting off it, no travel
	if self:OnTopOfObstacle() then return end
	-- a Quake III map with its route data: Quake III's own routes first
	if self:AASFollow(pos) then return end
	self.aasStep = nil
	if self.swimming or ((self.q3WaterLevel or 0) == 1 and not self:OnGroundQ3()) then self:MoveToward(pos) return end
	local detour = hazardDetour(self, pos)
	if detour then
		self:SafeApproach(detour)
		return
	end
	-- re-plan pad use once a second (only on the ground)
	if self.loco:IsOnGround() and now > (self.padCheck or 0) then
		self.padCheck = now + 1
		self.padVia = self:JumpPadVia(pos)
	end
	local via = self.padVia
	if via and not isentity(via) then
		-- a route link: head for its take-off point, and go once there
		local d = via.from - self:GetPos()
		if d:Length2DSqr() < sq(64 * S) and math.abs(d.z) < 48 * S and self:OnGroundQ3() then
			self.padVia = nil
			self:TraverseLink(via)
			return
		end
		pos = via.from
	elseif IsValid(via) then
		pos = via:GetPos()
	end
	if navmesh.GetNavAreaCount() > 0 then
		local path = self.Path
		if not path:IsValid() or not self.pathGoal or self.pathGoal:DistToSqr(pos) > sq(48 * S) or now > (self.pathRecompute or 0) then
			path:SetMinLookAheadDistance(64 * S)
			path:SetGoalTolerance(16 * S)
			local ok = path:Compute(self, pos, pathCost(self))
			self.pathGoal = pos
			-- (the walking length to the real goal, for the route choice above)
			if ok and path:IsValid() and not self.padVia then self.walkLen, self.walkLenGoal = path:GetLength(), pos end
			self.pathRecompute = now + 1.5
			-- a partial path (goal off the navmesh, in the air) ends short of the goal: Q3's
			-- reachability would call that unreachable too
			if ok and path:IsValid() and path:GetEnd():DistToSqr(pos) > sq(64 * S) then ok = false end
			if not ok then self.pathFailed = now end
		end
		if path:IsValid() then
			-- standing off the navmesh (on a prop platform, a ledge the mesh doesn't cover): the path
			-- starts on the ground below, so head for its goal straight on, stopping at any ledge
			if self.loco:IsOnGround() and not navmesh.GetNavArea(self:GetPos(), 40 * S) then
				local seg = path:GetCurrentGoal()
				local target = pos
				if seg and seg.pos then
					local d = seg.pos - self:GetPos()
					d.z = 0
					if d:LengthSqr() > sq(32 * S) then target = seg.pos end
				end
				self:SafeApproach(target)
				return
			end
			if self.swimming then
				local seg = path:GetCurrentGoal()
				self:MoveToward(seg and seg.pos or pos)
			else
				-- (BotTravel_Walk with MFL_WALK, ai_dmq3.c: a character with walker > 0.5 walks, 200 of 400, on every route)
				if (self.speedF or 1) ~= 0.5 and C(self.char, "walker", 0, 1) > 0.5 then self.speedF = 0.5 self:UpdateSpeed() end
				path:Update(self)
			end
			return
		end
	end
	-- no path there (no navmesh, the goal is off it): straight on, but never off a ledge
	self:SafeApproach(pos)
end

-- walk at a spot, or in water swim at it (SwimMove)
-- BotCheckBlocked / BotAIBlocked: walking to a goal with someone (a player, a bot, an NPC) right in the
-- way, 3 units ahead: a step sideways (to the side that worked last), else back and to the other side.
-- Blocked for 0.4 s, the goal is dropped for another. True when it stepped aside.
-- (Quake III's trace stops at anything solid: a body or a mover in the way blocks, the world doesn't)
local blockSelf
local BLOCK_MOVERS = { q3map_mover = true, func_door = true, func_door_rotating = true, prop_door_rotating = true, func_movelinear = true }
local function blocker(e) return e:IsPlayer() or e:IsNPC() or e:IsNextBot() or BLOCK_MOVERS[e:GetClass()] == true end
local blockTr = { mask = MASK_NPCSOLID, mins = Vector(), maxs = Vector(), output = {},
	filter = function(e)
		if e == blockSelf then return false end
		if e:IsPlayer() then return e:Alive() end
		if e.GetDead and e:GetDead() then return false end
		return e:GetClass() ~= "q3map_trigger"
	end }
function ENT:BlockedAvoid(pos)
	local now = CurTime()
	local my = self:GetPos()
	local dx, dy = pos.x - my.x, pos.y - my.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len < 1 or not self:OnGroundQ3() then self.notblocked_time = now return false end
	dx, dy = dx / len, dy / len
	local mins, maxs = self:OBBMins(), self:OBBMaxs()
	blockTr.mins:SetUnpacked(mins.x, mins.y, mins.z + 18 * S)
	blockTr.maxs:SetUnpacked(maxs.x, maxs.y, maxs.z - 10 * S)
	blockSelf = self
	blockTr.start = my
	blockTr.endpos = Vector(my.x + dx * 3 * S, my.y + dy * 3 * S, my.z)
	local tr = util.TraceHull(blockTr)
	-- ed91: the bot's own enemy in the way is what a melee bot walks up to, not an obstacle to dodge
	if not tr.Hit or tr.Entity == self or not IsValid(tr.Entity) or not blocker(tr.Entity) or tr.Entity == self.enemy then
		self.notblocked_time = now
		return false
	end
	-- (blocked: the reachability's time runs out ten times as fast, BotMoveToGoal 3503)
	if now >= (self.blockDecT or 0) then
		self.blockDecT = now + 0.1
		self.reachTime = (self.reachTime or 0) - 1
	end
	local side = Vector(dy, -dx, 0) -- (hordir x up)
	if self.avoidRight then side = -side end
	local moved = self:MoveInDirection(side, false, true)
	if not moved then
		self.avoidRight = not self.avoidRight
		moved = self:MoveInDirection(side - Vector(dx, dy, 0), false, true)
	end
	if (self.notblocked_time or now) < now - 0.4 then
		if self.ainode == "seek_nbg" and self.nbg then self.nbg.timeout = 0
		elseif self.ainode == "seek_ltg" and self.ltg then self.ltg.timeout = 0 end
	end
	local cmd = self.moveCmd
	if moved and cmd and cmd.type == "dir" then
		self.loco:Approach(my + cmd.dir * 200, 1)
		return true
	end
	return false
end

-- BotOnTopOfEntity and what BotMoveToGoal makes of it (be_ai_move.c 549-562, 3086-3180), BotCheckBlocked's
-- checkbottom (1307-1320), on a loaded Quake III map: standing on a mover (the bot's box 3 units down,
-- brushes only, no bodies). A func_plat / func_bobbing is ridden (its reachability, AASFollow) unless the
-- route data has none for it; a door only blocks out of the areas with reachabilities; any other mover
-- (func_rotating, func_pendulum, a button) always: MOVERESULT_ONTOPOFOBSTACLE, no travel. Then BotAIBlocked's
-- dodge (ai_dmq3.c 4479-4521): the move result has no direction, so a random one each think, a move sideways
-- to it (the side that worked last), else back and to the other side (a jump if BotWalkInDirection's
-- prediction says so); blocked over 0.4 s, the goal is dropped; the reachability's time runs out ten times
-- as fast. True while it stands on one.
local topTr = { mask = MASK_NPCSOLID, mins = Vector(), maxs = Vector(), start = Vector(), endpos = Vector(), output = {},
	filter = function(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) end }
function ENT:OnTopOfObstacle()
	local now = CurTime()
	if now >= (self.onTopT or 0) then
		self.onTopT = now + 0.1
		local e
		if Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and not self.swimming and self:OnGroundQ3() then
			local pos = self:GetPos()
			topTr.mins:Set(self:OBBMins())
			topTr.maxs:Set(self:OBBMaxs())
			topTr.start:SetUnpacked(pos.x, pos.y, pos.z + 1)
			topTr.endpos:SetUnpacked(pos.x, pos.y, pos.z - 3 * S)
			local tr = util.TraceHull(topTr)
			e = not tr.StartSolid and tr.Hit and tr.Entity
			if not (IsValid(e) and e:GetClass() == "q3map_mover") then e = nil end
		end
		local blocked = false
		if e then
			local c = e.class
			local aa = Q3NPC.AASActive and Q3NPC.AASActive()
			if c == "func_plat" or c == "func_bobbing" then
				blocked = aa and not (e.mover and Q3NPC.AASModelReach(e.mover.modelIndex)) or false
			elseif c == "func_door" then
				local area = aa and Q3NPC.AASArea(self:GetPos()) or 0
				local ar = area ~= 0 and aa.areas[area]
				blocked = aa and not (ar and ar.reach and #ar.reach > 0) or false
			else
				blocked = true
			end
		end
		self.q3onTop = blocked and e or nil
		self.onTopMove = nil
		if blocked then
			local ang = math.random() * 2 * math.pi
			local hx, hy = math.cos(ang), math.sin(ang)
			local sx, sy = hy, -hx -- (hordir x up)
			if self.avoidRight then sx, sy = -sx, -sy end
			self.wantJump = false
			local moved = self:MoveInDirection(Vector(sx, sy, 0))
			if not moved then
				self.avoidRight = not self.avoidRight
				moved = self:MoveInDirection(Vector(sx - hx, sy - hy, 0))
				if not moved then
					-- ed92: BotAIBlocked's dodge is made whatever BotWalkInDirection's checks say: standing on a mover, the
					-- gap / hull checks see only the world (no floor under a rotor: a gap everywhere), so the plain sidestep
					self.onTopFallback = (self.onTopFallback or 0) + 1
					self.moveCmd = { type = "dir", dir = Vector(sx, sy, 0) }
					moved = true
				end
			end
			local cmd = self.moveCmd
			if moved and cmd and cmd.type == "dir" then
				self.onTopMove = cmd.dir
				if self.wantJump == "predicted" then self.onTopJump = cmd end
			end
			if (self.notblocked_time or now) < now - 0.4 then
				if self.ainode == "seek_nbg" and self.nbg then self.nbg.timeout = 0
				elseif self.ainode == "seek_ltg" and self.ltg then self.ltg.timeout = 0 end
			end
			self.reachTime = (self.reachTime or 0) - 1
		end
	end
	if not IsValid(self.q3onTop) then self.q3onTop = nil return false end
	local d = self.onTopMove
	if d then self.loco:Approach(self:GetPos() + d * 200, 1) end
	return true
end

-- (speed: EA_Move's, out of Quake III's 400 = full speed; none given = full)
function ENT:MoveToward(pos, _, speed)
	if self.goalMove and not self.swimming and self:BlockedAvoid(pos) then return end
	if self.swimming then
		self.swimTarget = pos
		local cmd = self.moveCmd
		if cmd and cmd.type == "goal" then self.swimLookPos, self.swimLookT = pos, CurTime() end
		return
	end
	-- ankle deep with no floor underfoot (come up to the surface of deep water): PM_AirMove (WadeAirMove)
	if (self.q3WaterLevel or 0) == 1 and not self:OnGroundQ3() then self.wadeTarget = pos return end
	-- never a step towards a drop that would hurt (checked before moving: stopped only afterwards, a
	-- bot held at an edge still crept over it a few units a tick). Not on a planned jump / ledge drop.
	if not self:LedgeExempt(pos) and self:OnGroundQ3() then
		local my = self:GetPos()
		if ledgeAhead(self, pos - my, self.loco:GetDeathDropHeight()) then
			local now = CurTime()
			if not self.ledgeHoldSince or now - (self.ledgeStop or 0) > 0.3 then self.ledgeHoldSince = now end
			self.ledgeStop = now
			-- held at the edge for 1.5 s: this goal can't be walked to, another one (BotAIBlocked)
			if now - self.ledgeHoldSince > 1.5 then
				self.ledgeHoldSince = nil
				if self.ltg and IsValid(self.ltg.item) then self.avoid[self.ltg.item] = now + 10 end
				if self.nbg and IsValid(self.nbg.item) then self.avoid[self.nbg.item] = now + 10 end
				self.ltg, self.nbg = nil, nil
				self.ctfCampUntil = 0
			end
			return
		end
	end
	local f = speed and math.Clamp(speed / 400, 0, 1) or 1
	do
		-- (the move is split into forward and sideways keys along the view, and the faster of the two
		-- sets the speed: BotInputToUserCommand + PM_CmdScale)
		local my = self:GetPos()
		local dx, dy = pos.x - my.x, pos.y - my.y
		local len = math.sqrt(dx * dx + dy * dy)
		if len > 1 and self.view then
			local yaw = math.rad(self.view.y)
			local c, sn = math.cos(yaw), math.sin(yaw)
			f = f * math.max(math.abs(dx * c + dy * sn), math.abs(dy * c - dx * sn)) / len
		end
	end
	f = math.Round(f, 2)
	if f ~= (self.speedF or 1) then
		self.speedF = f
		self:UpdateSpeed()
	end
	if f > 0 then self.loco:Approach(pos, 1) end
end

-- heading for `pos` is part of a planned move that leaves the ground on purpose: a route link being
-- travelled, the take-off of a planned jump or ledge drop (within 48 units of its start, heading the
-- way it lands), a shortcut link, a teleporter's exit throw
function ENT:LedgeExempt(pos)
	if self.linkTravel or (self.throwUntil or 0) > CurTime() then return true end
	local my = self:GetPos()
	local via = self.padVia
	if via and not isentity(via) and via.from:DistToSqr(my) < sq(160 * S) then return true end
	local step = self.aasStep
	-- (walking up to where a route step starts: the take-off of a jump or a drop is the edge itself)
	if step and pos:DistToSqr(step.from) < 1 then return true end
	if step and step.q3npcRun and pos:DistToSqr(step.q3npcRun) < 1 then return true end
	if (self.platMoveT or 0) > CurTime() - 0.1 then return true end
	if step and step.type == "walk" and step.toArea and self.aasGoal and self.aasGoal ~= 0 then
		local c = self.ledgeNext
		if not c or c.step ~= step or c.goal ~= self.aasGoal then
			local _, nr = Q3NPC.AASNext(step.toArea, self.aasGoal, false, false)
			c = { step = step, goal = self.aasGoal, nr = nr }
			self.ledgeNext = c
		end
		local nr = c.nr
		if nr and nr.from and (nr.type == "jump" or nr.type == "barrierjump" or nr.type == "walkoffledge") then
			local d = nr.from - Q3_ORIGIN_UP - my
			if d:Length2DSqr() < sq(80 * S) and math.abs(d.z) < 32 * S then return true end
		end
	end
	if step and (step.type == "jump" or step.type == "barrierjump" or step.type == "rocketjump" or step.type == "walkoffledge") then
		local d = step.from - Q3_ORIGIN_UP - my
		local e = step.to - my
		if d:Length2DSqr() < sq(48 * S) and math.abs(d.z) < 32 * S and e.x * (pos.x - my.x) + e.y * (pos.y - my.y) > 0 then return true end
	end
	return false
end

-- PM_WaterMove for a bot (BotTravel_Swim: straight at the target in 3D): water friction (1 per
-- water level), acceleration 4 up to the swim speed (half the run speed), sinking slowly with
-- nothing to swim to, and PM_CheckWaterJump: waist deep, facing a wall with room above it, out of
-- the water with 200 forward and 350 up
local DOWN = Vector(0, 0, -1)
local wjTr = { mask = MASK_PLAYERSOLID, mins = Vector(-1, -1, -1), maxs = Vector(1, 1, 1) }
local wjSpot, wjUp = Vector(), Vector()
local function solidAt(self, p)
	wjTr.start, wjTr.endpos, wjTr.filter = p, p, self
	local tr = util.TraceHull(wjTr)
	return tr.StartSolid or tr.Hit
end
function ENT:SwimMove()
	local dt = FrameTime()
	local loco = self.loco
	if loco:GetGravity() ~= 0 then loco:SetGravity(0) end
	local pos = self:GetPos()
	local level = self.q3WaterLevel or 2
	local target = self.airGoal or self.swimTarget
	-- BotAIBlocked (ai_dmq3.c 4430-4446): a bot in no usable area moves in a random direction
	-- (BotRandomMove, 4405-4417) in the hope to get out; and a reachability that doesn't get it on goes
	-- on the avoid list (BotMoveToGoal's reachability time-out + avoid reach). Here: swimming for 3 s
	-- with somewhere to go but less than 32 units moved (pushing into a ledge above it, a wall, a
	-- corner): 1 s in a random direction, slightly up, and the reachability avoided.
	if not Q3NPC_SWIM_OLD then
		local now = CurTime()
		local sp = self.swimProg
		local far = target and not self.airGoal and target:DistToSqr(pos + Q3_ORIGIN_UP) > (48 * S) ^ 2
		if not far or not sp or pos:DistToSqr(sp.pos) > (32 * S) ^ 2 then
			if not sp then sp = { pos = Vector() } self.swimProg = sp end
			sp.pos:Set(pos) sp.t = now
		elseif now - sp.t > 3 then
			sp.pos:Set(pos) sp.t = now
			local a = math.random() * 2 * math.pi
			self.swimRandom = { dir = Vector(math.cos(a), math.sin(a), 0.5):GetNormalized(), untilT = now + 1 }
			if self.reachI then self.avoidReach = { ri = self.reachI, t = now + 6, tries = 5 } end
			self.reachI, self.aasRouteArea = nil, nil
			if Q3NPC.Debug then Q3NPC.Debug.swimUnstuck = (Q3NPC.Debug.swimUnstuck or 0) + 1 end -- (the autotest counts them)
		end
		local rnd = self.swimRandom
		if rnd then
			if now < rnd.untilT then target = pos + Q3_ORIGIN_UP + rnd.dir * (200 * S) else self.swimRandom = nil end
		end
	end
	local vel = loco:GetVelocity()
	local speed = vel:Length()
	if speed > 0 then vel:Mul(math.max(speed - speed * level * dt, 0) / speed) end
	local wishdir, wishspeed
	if target then
		local d = target - (pos + Q3_ORIGIN_UP)
		local len = d:Length()
		if len > 4 * S then wishdir, wishspeed = d / len, 320 * S * 0.5 * (self:HasPowerup("haste") and 1.3 or 1) end
	end
	-- BotTravel_WaterJump: flat at the reachability's end (unless it is steeply up / down), and up as
	-- well within 40 units of it, so the water jump can throw it out
	local step = self.aasStep
	if wishdir and step and step.type == "waterjump" and self.wjReady and not self.airGoal then
		local d = target - (pos + Q3_ORIGIN_UP)
		local dist = d:Length()
		if dist > 0 then
			d:Div(dist)
			if math.abs(d.z) < 0.7 then d.z = 0 d:Normalize() end
			if dist < 40 * S then d.z = d.z + 1 d:Normalize() end
			wishdir = d
		end
	end
	if not wishdir then wishdir, wishspeed = DOWN, 60 * S end
	-- PM_CheckWaterJump (bg_pmove.c 400-440): waist deep, along the view (flat): solid 30 ahead at 4 over
	-- the origin (28 over the feet) and nothing at all 16 above that (no wall, no water either); out with
	-- 200 along the whole view forward and 350 up. On every move in the water, whatever it swims for.
	if level == 2 then
		local yaw, pitch = math.rad(self.view.y), math.rad(self.view.p)
		local fx, fy, cp = math.cos(yaw), math.sin(yaw), math.cos(pitch)
		do
			wjSpot:SetUnpacked(pos.x + fx * 30 * S, pos.y + fy * 30 * S, pos.z + 28 * S)
			wjUp:SetUnpacked(wjSpot.x, wjSpot.y, wjSpot.z + 16 * S)
			if solidAt(self, wjSpot) and not solidAt(self, wjUp) and liquidAt(wjUp) == 0 then
				fx, fy = fx * cp, fy * cp
				local now = CurTime()
				-- (4 up first: standing on the bottom, the walker otherwise stays grounded and drops the throw)
				self.waterJump = { start = now, untilT = now + 2, v = Vector(fx * 200 * S, fy * 200 * S, 350 * S) }
				self:SetSwimming(false)
				self:SetPos(pos + Vector(0, 0, 4))
				loco:Jump()
				loco:SetVelocity(self.waterJump.v)
				return
			end
		end
	end
	local add = wishspeed - vel:Dot(wishdir)
	if add > 0 then vel:Add(wishdir * math.min(4 * dt * wishspeed, add)) end
	-- PM_WaterMove (bg_pmove.c 522-531): on the bottom, a move into it slides along it at the same speed
	local onFloor = loco:IsOnGround()
	-- (resting on the bottom with no upward speed, the walker zeroed the speed every tick, so a bot on the
	-- bottom of a pool crept at 11 units/s: a slight rise keeps it swimming just over the bottom)
	if not Q3NPC_SWIM_OLD and (onFloor or self:OnGroundQ3()) and vel.z <= 0 and wishdir ~= DOWN then
		local sp = vel:Length()
		vel.z = 0
		local hl = vel:Length()
		if hl > 1 then vel:Mul(sp / hl) end
		vel.z = 8 * S
	end
	-- (off the floor when swimming up, or along the bottom: on the ground the walker drops the swim speed)
	if onFloor and (vel.z > 1 or wishdir.z > 0.05 or (wishdir ~= DOWN and vel:Length2DSqr() > 100 and not Q3NPC_SWIM_OLD)) then
		self:SetPos(pos + Vector(0, 0, 2))
		loco:Jump()
	end
	loco:SetVelocity(vel)
end

-- (ed92: the autotest's handle on PM_CheckWaterJump's terms: water level, solid 30 ahead at 28 over the feet,
-- that spot's 16 above solid, and liquid there; along the bot's view)
function ENT:WaterJumpProbe()
	local pos = self:GetPos()
	local yaw = math.rad(self.view.y)
	wjSpot:SetUnpacked(pos.x + math.cos(yaw) * 30 * S, pos.y + math.sin(yaw) * 30 * S, pos.z + 28 * S)
	wjUp:SetUnpacked(wjSpot.x, wjSpot.y, wjSpot.z + 16 * S)
	return self.q3WaterLevel or 0, solidAt(self, wjSpot), solidAt(self, wjUp), liquidAt(wjUp) ~= 0
end

-- PM_AirMove at water level 1 (bg_pmove.c): a swimmer that comes up at the surface of deep water is no
-- longer swimming (that takes water level 2) and has no floor to walk on. Quake III moves it as in the
-- air: gravity, air acceleration (1) towards where it is going, and the water's friction (1 per water
-- level). It dips back in, swims up again, and so crosses the water along its surface. The walker does
-- nothing in the air, so a bot that came up stayed where it was, bobbing.
function ENT:WadeAirMove(target)
	local dt = FrameTime()
	local loco = self.loco
	local pos = self:GetPos()
	local vel = loco:GetVelocity()
	local speed = vel:Length()
	if speed > 0 then vel:Mul(math.max(speed - speed * (self.q3WaterLevel or 1) * dt, 0) / speed) end
	local dx, dy = target.x - pos.x, target.y - pos.y
	local len = math.sqrt(dx * dx + dy * dy)
	if len > 4 * S then
		dx, dy = dx / len, dy / len
		local wishspeed = 320 * S
		local add = wishspeed - (vel.x * dx + vel.y * dy)
		if add > 0 then
			local a = math.min(dt * wishspeed, add)
			vel.x, vel.y = vel.x + dx * a, vel.y + dy * a
		end
	end
	loco:SetVelocity(vel)
end

-- riding a Quake III map's moving platform (func_bobbing, func_plat, func_door...): the map pack moves
-- them by setting their position every tick, which lowers a bot standing on one but never carries it
-- along, so it slid off into the void. Like a Quake III player (the mover pushes what stands on it),
-- it moves with the platform, every way it goes.
local rideTr = { mask = MASK_NPCSOLID, start = Vector(), endpos = Vector(), output = {} }
local function moverOnly(e) return e:GetClass() == "q3map_mover" end
rideTr.filter = moverOnly
local restTr = { mask = MASK_NPCSOLID, mins = Vector(), maxs = Vector(), start = Vector(), endpos = Vector(), output = {},
	filter = function(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) and e:GetClass() ~= "q3map_trigger" end }
-- a moving platform that left from under a bot: the NextBot keeps the platform as its ground entity and
-- reports "on ground" with nothing under it (no gravity: it stands in mid-air). Re-tested 4 times a second
-- while it stands off a platform; when nothing solid is within 6 units below, it falls with the walker's
-- own gravity (a step each tick, only while falling).
local ghostTr = { mask = MASK_NPCSOLID, mins = Vector(), maxs = Vector(), start = Vector(), endpos = Vector(), output = {} }
function ENT:GhostGround()
	local now = CurTime()
	local pos = self:GetPos()
	local vz = self.ghostVz
	if not vz then
		if now < (self.ghostNext or 0) then return end
		self.ghostNext = now + 0.25
		if self.swimming or (self.q3WaterLevel or 0) > 0 or self:GetDead() or self:HasPowerup("flight") or not self.loco:IsOnGround() then return end
		if self.loco:GetVelocity().z > 20 * S then return end
		vz = 0
	end
	local mins, maxs = self:OBBMins(), self:OBBMaxs()
	ghostTr.mins:SetUnpacked(mins.x * 0.9, mins.y * 0.9, 0)
	ghostTr.maxs:SetUnpacked(maxs.x * 0.9, maxs.y * 0.9, 2)
	ghostTr.filter = self
	ghostTr.start:SetUnpacked(pos.x, pos.y, pos.z + 4)
	if not self.ghostVz then
		ghostTr.endpos:SetUnpacked(pos.x, pos.y, pos.z - 6 * S)
		local t = util.TraceHull(ghostTr)
		if t.Hit then return end
		self.ghostVz, self.ghostT = 0, nil
		return
	end
	local dt = math.Clamp(now - (self.ghostT or now - 0.015), 0.005, 0.1)
	self.ghostT = now
	vz = vz - 800 * S * dt
	local nz = pos.z + vz * dt
	ghostTr.endpos:SetUnpacked(pos.x, pos.y, nz)
	local t = util.TraceHull(ghostTr)
	if t.StartSolid then self.ghostVz, self.ghostT, self.ghostNext = nil, nil, now + 0.25 return end
	if t.Hit then
		nz = t.HitPos.z
		self.ghostVz, self.ghostT, self.ghostNext = nil, nil, now + 0.25
	else
		self.ghostVz = vz
	end
	pos.z = nz
	self:SetPos(pos)
end

function ENT:RideMover()
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return end
	local pos = self:GetPos()
	rideTr.start:SetUnpacked(pos.x, pos.y, pos.z + 4)
	rideTr.endpos:SetUnpacked(pos.x, pos.y, pos.z - 8 * S)
	local tr = util.TraceLine(rideTr)
	local m = tr.Hit and tr.Entity
	if not (IsValid(m) and m:GetClass() == "q3map_mover") then self.rideOn = nil self:GhostGround() return end
	self.ghostVz = nil
	-- (Quake III: a player rides what its box stands on, its ground entity. A bot stepping off at the edge,
	-- its box already on the floor, which is higher than the platform, isn't carried away on it any more:
	-- it was taken back over the pit, and its route put it on the ride back)
	local mins, maxs = self:OBBMins(), self:OBBMaxs()
	restTr.mins:SetUnpacked(mins.x + 1, mins.y + 1, 0)
	restTr.maxs:SetUnpacked(maxs.x - 1, maxs.y - 1, 1)
	restTr.start:SetUnpacked(pos.x, pos.y, pos.z + 4)
	restTr.endpos:SetUnpacked(pos.x, pos.y, pos.z - 8 * S)
	local rt = util.TraceHull(restTr)
	if rt.Hit and rt.Entity ~= m then self.rideOn = nil return end
	local mp = m:GetPos()
	if self.rideOn == m and self.rideLast then
		local dx, dy, dz = mp.x - self.rideLast.x, mp.y - self.rideLast.y, mp.z - self.rideLast.z
		-- (down as well: a bobbing platform dropping faster than gravity left the bot behind in the air,
		-- where Quake III's ground snap keeps a player on it)
		if dx ~= 0 or dy ~= 0 or dz ~= 0 then self:SetPos(Vector(pos.x + dx, pos.y + dy, pos.z + dz)) end
	end
	self.rideOn, self.rideLast = m, mp
end

-- two bots that run into each other in the air (both thrown by a jump pad, a jump into a faller)
-- used to hang there, one on the other, each blocking the other's fall. A bot in the air that hasn't
-- moved for 0.3 s has lost its momentum: it drops straight down, through whoever it hangs on, and is
-- solid to others again once it has landed and stands clear of them.
local stallTr = { mask = MASK_NPCSOLID, mins = Vector(-14, -14, 0), maxs = Vector(14, 14, 2), output = {},
	filter = function(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) end }
function ENT:AirStall(now)
	local sf = self.stallFall
	if sf then
		if now >= sf.check then
			sf.check = now + 0.2
			local clear = true
			if (self:OnGroundQ3() and (not sf.flight or now - (sf.untilT - 6) > 0.4)) or now > sf.untilT then
				local pos = self:GetPos()
				for _, e in ipairs(ents.FindInBox(pos + Q3NPC.HULL_MINS, pos + Q3NPC.HULL_MAXS)) do
					if e ~= self and (e:IsPlayer() or e:IsNextBot() or e:IsNPC()) and not (e.GetDead and e:GetDead()) then clear = false break end
				end
				if clear then
					self.stallFall = nil
					if not self:GetDead() then self:SetCollisionGroup(sf.group) end
				end
			end
		end
		return
	end
	if self.swimming or (self.q3WaterLevel or 0) > 0 or self:HasPowerup("flight") or self:OnGroundQ3() then self.airStallPos = nil return end
	local pos = self:GetPos()
	-- (standing on something the walker doesn't call ground, a prop or a pad, isn't hanging in the air:
	-- only with nothing solid but other bodies right under it)
	stallTr.start, stallTr.endpos = pos + Vector(0, 0, 4), pos - Vector(0, 0, 10 * S)
	if util.TraceHull(stallTr).Hit then self.airStallPos = nil return end
	if not self.airStallPos or pos:DistToSqr(self.airStallPos) > 4 then
		self.airStallPos, self.airStallT = pos, now
		return
	end
	if now - self.airStallT < 0.3 then return end
	self.airStallPos = nil
	self.stallFall = { group = self:GetCollisionGroup(), untilT = now + 1.5, check = now + 0.2 }
	self:SetCollisionGroup(COLLISION_GROUP_DEBRIS)
	self.padFlight, self.jumpFlight, self.linkTravel, self.waterJump = nil, nil, nil, nil
	self.loco:SetVelocity(Vector(0, 0, -60 * S))
end

function ENT:ExecuteMovement()
	-- (a slower step's speed lasts for the move that asked for it)
	if self.speedF and self.speedF ~= 1 then
		self.speedF = 1
		self:UpdateSpeed()
	end
	self:RideMover()
	-- (what it rides, for the client: the drawn body stands calmly on a moving platform, cl_player)
	if self.rideNet ~= self.rideOn then self.rideNet = self.rideOn self:SetNW2Entity("Q3Ride", self.rideOn or NULL) end
	self:AirStall(CurTime())
	-- a planned combat jump in flight: keeps its take-off speed along the ground (a wall it slides on
	-- slows it: from then on the walker's own speed)
	local jf = self.jumpFlight
	if jf then
		local now = CurTime()
		if now > jf.untilT or (now - jf.start > 0.2 and self:OnGroundQ3()) then
			self.jumpFlight = nil
		else
			local v = self.loco:GetVelocity()
			if v.x * v.x + v.y * v.y < 0.25 * (jf.vx * jf.vx + jf.vy * jf.vy) then
				jf.vx, jf.vy = v.x, v.y
			elseif v.x ~= jf.vx or v.y ~= jf.vy then
				v.x, v.y = jf.vx, jf.vy
				self.loco:SetVelocity(v)
			end
			self:FaceYaw(self.view.y)
			return
		end
	end
	-- thrown by a jump pad (BotFinishTravel_JumpPad): air control for where the throw lands, until it does
	local pf = self.padFlight
	if pf then
		local now = CurTime()
		if now > pf.untilT or (self.q3WaterLevel or 0) >= 2 or (now - pf.start > 0.25 and self:OnGroundQ3()) then
			self.padFlight = nil
		else
			if pf.goal then self:AirControl(pf.goal) end
			self:FaceYaw(self.view.y)
			return
		end
	end
	-- jumping out of the water (PMF_TIME_WATERJUMP): no control until it comes down or 2 s pass
	local wj = self.waterJump
	if wj then
		local now = CurTime()
		if now > wj.untilT or (now - wj.start > 0.1 and self.loco:GetVelocity().z < 0) then
			self.waterJump = nil
		elseif now - wj.start < 0.1 and self.loco:GetVelocity().z < wj.v.z * 0.5 then
			-- (the throw didn't take yet: again)
			self:SetPos(self:GetPos() + Vector(0, 0, 2))
			self.loco:SetVelocity(wj.v)
			self:FaceYaw(self.view.y)
			return
		else
			self:FaceYaw(self.view.y)
			return
		end
	end
	-- waist deep in a Quake III map's water, lava or slime: swimming
	self:SetSwimming((self.q3WaterLevel or 0) >= 2)
	self.swimTarget, self.wadeTarget = nil, nil
	-- taking a route link: the jump flies on its own; a ledge drop walks straight at the landing spot
	local lt = self.linkTravel
	if lt then
		local now = CurTime()
		local onGround = self:OnGroundQ3()
		local d = lt.link.to - self:GetPos()
		if now > lt.untilT or (onGround and now - lt.start > 0.25 and (lt.link.type ~= "walkoffledge" or d:Length2DSqr() < sq(32 * S))) then
			self.linkTravel = nil
			self.pathGoal, self.stallPos = nil, nil
			self.padCheck = now + 0.5
		else
			if lt.link.type == "walkoffledge" then
				if onGround then
					self:MoveToward(lt.link.to, 1, lt.speed)
				else
					-- falling: steer for the landing spot (BotFinishTravel_WalkOffLedge's air move), at
					-- the speed that comes down on it, not the run speed that sails past it
					local pos, vel = self:GetPos(), self.loco:GetVelocity()
					local to = lt.link.to - (lt.link.q3origin == false and vector_origin or Q3_ORIGIN_UP)
					local h = pos.z - to.z
					if h > 0 then
						local g = self.loco:GetGravity()
						local t = (vel.z + math.sqrt(math.max(0, vel.z * vel.z + 2 * g * h))) / g
						local dx, dy = to.x - pos.x, to.y - pos.y
						local dist = math.sqrt(dx * dx + dy * dy)
						if dist > 1 then
							local cur = math.sqrt(vel.x * vel.x + vel.y * vel.y)
							local sp = math.min(dist / math.max(t, 0.1), math.max(cur, 320 * S))
							self.loco:SetVelocity(Vector(dx / dist * sp, dy / dist * sp, vel.z))
						end
					end
				end
			end
			self:FaceYaw(self.view.y)
			return
		end
	end
	local cmd = self.moveCmd
	if cmd then
		if cmd.type == "goal" then
			self.goalMove = true
			self:FollowPathTo(cmd.pos)
			self.goalMove = nil
			self.moveCmd = cmd -- (a step round someone leaves its own command behind)
		elseif cmd.type == "dir" then
			-- (BotWalkInDirection: combat moves only on the ground; in the air, after a jump pad or a
			-- hit, no steering off the arc)
			if self.swimming then
				-- (BotSwimInDirection: from the middle of the body, as the swim move aims)
				self:MoveToward(self:GetPos() + Q3_ORIGIN_UP + cmd.dir * 200, 1)
			elseif self:OnGroundQ3() then
				self:MoveToward(self:GetPos() + cmd.dir * 200, 1)
			elseif self.barrierJumpT and CurTime() - self.barrierJumpT < 1 then
				-- (MFL_BARRIERJUMP: near the top of the jump or coming down, on over the barrier)
				local v = self.loco:GetVelocity()
				if v.z < 50 * S then
					local sp = self.loco:GetDesiredSpeed()
					self.loco:SetVelocity(Vector(cmd.dir.x * sp, cmd.dir.y * sp, v.z))
				end
			end
		end
	end
	if self.swimming then
		self.wantJump = false
		self:SwimMove()
		self:FaceYaw(self.view.y)
		return
	end
	if self.wadeTarget then
		self.wantJump = false
		self:WadeAirMove(self.wadeTarget)
		self:FaceYaw(self.view.y)
		return
	end
	if self.wantJump then
		local predicted = self.wantJump == "predicted"
		self.wantJump = false
		local cmd = self.onTopJump or self.moveCmd
		self.onTopJump = nil
		local tvx, tvy = self.jumpTVX, self.jumpTVY
		self.jumpTVX, self.jumpTVY = nil, nil
		if self:DoJump(cmd and cmd.dir or nil, predicted) and predicted and cmd and cmd.dir then
			-- the jump BotWalkInDirection played out: that take-off speed, and no steering in the air
			-- (Quake III bots don't air-steer combat moves), so it lands where the prediction did
			local sp = self.loco:GetDesiredSpeed()
			local now = CurTime()
			-- (along the ground the take-off velocity the prediction worked out from the bot's own)
			tvx, tvy = tvx or cmd.dir.x * sp, tvy or cmd.dir.y * sp
			self.jumpFlight = { vx = tvx, vy = tvy, start = now, untilT = now + 3 }
			self.loco:SetVelocity(Vector(tvx, tvy, 270 * S))
		end
	end
	-- last resort: running on the ground straight at a drop that would hurt, stop (not on the way to the
	-- take-off point of a route link: a Q3 map's jumps and ledge drops start right at the edge)
	local vel = self.loco:GetVelocity()
	local via = self.padVia
	local toLink = via and not isentity(via) and via.from:DistToSqr(self:GetPos()) < sq(160 * S)
	-- (a planned Quake III route: its steps never walk off an edge it doesn't mean to)
	-- (only right at the start of a planned jump / ledge drop, heading for it: landing off a jump pad
	-- next to some other edge, the guard still stops it)
	local step = self.aasStep
	if step and (AAS_JUMPS[step.type] or step.type == "walkoffledge") then
		local d = step.from - Q3_ORIGIN_UP - self:GetPos()
		local e = step.to - self:GetPos()
		-- (and moving towards where the step lands, not off some other side of the edge)
		if d:Length2DSqr() < sq(48 * S) and math.abs(d.z) < 32 * S and e.x * vel.x + e.y * vel.y > 0 then toLink = true end
	end
	if (self.throwUntil or 0) > CurTime() then toLink = true end -- (a teleporter's exit throw)
	if (self.platMoveT or 0) > CurTime() - 0.1 then toLink = true end -- (on or onto a platform)
	-- (at any walking speed: creeping at an edge, bots used to step off it slowly)
	if not toLink and self:OnGroundQ3() and vel:Length2DSqr() > sq(8 * S) and ledgeAhead(self, vel, self.loco:GetDeathDropHeight()) then
		self.loco:SetVelocity(Vector(0, 0, vel.z))
		self.ledgeStop = CurTime()
	end
	self:FaceYaw(self.view.y)
end

-- view along the path when not fighting (BotMovementViewTarget)
-- BotMovementViewTarget: the point `look` units ahead along the route (from the bot to where its
-- reachability starts, on to where it ends, the next one ...), never past a teleporter or a rocket
-- jump; a jump pad's or a platform's ride doesn't count as distance. nil with no route step.
local function addToTarget(sx, sy, sz, e, look, dist, out)
	local dx, dy, dz = e.x - sx, e.y - sy, e.z - sz
	local cur = math.sqrt(dx * dx + dy * dy + dz * dz)
	if dist + cur < look then
		out:SetUnpacked(e.x, e.y, e.z)
		return dist + cur, false
	end
	local k = cur > 0 and (look - dist) / cur or 0
	out:SetUnpacked(sx + dx * k, sy + dy * k, sz + dz * k)
	return look, true
end
local viewTarget = Vector()
function ENT:MovementViewTarget(goal, look)
	local aa = Q3NPC.AASActive and Q3NPC.AASActive()
	local ri, to = self.reachI, self.aasGoal
	if not (aa and ri and to and self.aasStep) then return nil end
	local my = self:GetPos()
	local ex, ey, ez = my.x, my.y, my.z + 24 * S
	local dist, done = 0, false
	local canRJ = self.ainode ~= "battle_retreat" and self:CanRocketJump()
	local inLiquid = bit.band(self.q3WaterType or 0, 8 + 16) ~= 0
	local out = viewTarget
	for _ = 1, 16 do
		local r = aa.reach[ri]
		if not (r and r.from and r.to) then return nil end
		dist, done = addToTarget(ex, ey, ez, r.from, look, dist, out)
		if done or r.type == "teleport" or r.type == "rocketjump" then return out end
		if r.type ~= "jumppad" and r.type ~= "elevator" and r.type ~= "funcbob" then
			dist, done = addToTarget(r.from.x, r.from.y, r.from.z, r.to, look, dist, out)
			if done then return out end
		end
		ex, ey, ez = r.to.x, r.to.y, r.to.z
		if r.toArea == to then
			out:SetUnpacked(goal.x, goal.y, goal.z + 16 * S)
			addToTarget(ex, ey, ez, Vector(out), look, dist, out)
			return out
		end
		if not r.toArea then return nil end
		ri = Q3NPC.AASNext(r.toArea, to, canRJ, inLiquid)
		if not ri then return nil end
	end
	return nil
end
function ENT:MovementView(goal)
	local target = goal
	local ahead = self:MovementViewTarget(goal, 300 * S)
	if ahead then
		local my = self:GetPos()
		local dx, dy, dz = ahead.x - my.x, ahead.y - my.y, ahead.z - (my.z + 24 * S)
		if dx * dx + dy * dy + dz * dz >= 1 then
			local ang = Vector(dx, dy, dz):Angle()
			self.ideal = Angle(AngleDifference(ang.p, 0), ang.y, 0)
			return
		end
	end
	if self.aasStep and self.aasLook then
		target = self.aasLook
	elseif self.Path:IsValid() and not (Q3NPC.AASActive and Q3NPC.AASActive()) then
		local seg = self.Path:GetCurrentGoal()
		if seg and seg.pos then target = seg.pos end
	end
	if not target then return end
	local dir = (target + Vector(0, 0, Q3NPC.VIEW_Z)) - self:EyePosQ3()
	if dir:LengthSqr() < 1 then return end
	local ang = dir:Angle()
	self.ideal = Angle(AngleDifference(ang.p, 0), ang.y, 0)
end
-- BotRoamGoal: a look around. 10 tries at a spot 100 - 900 units off along x and / or y, a little up or
-- down: the first one more than 200 away (pulled 40 short of a wall) over a floor that is no lava or slime
function ENT:RoamView()
	local o = self:GetPos() + Q3_ORIGIN_UP
	local best
	for _ = 1, 10 do
		best = Vector(o)
		local rnd = random()
		if rnd > 0.25 then best.x = best.x + (random() < 0.5 and -1 or 1) * (800 * random() + 100) * S end
		if rnd < 0.75 then best.y = best.y + (random() < 0.5 and -1 or 1) * (800 * random() + 100) * S end
		best.z = best.z + 2 * 48 * crandom() * S
		local tr = util.TraceLine(Q3NPC.WorldTr({ start = o, endpos = best, mask = MASK_SOLID_BRUSHONLY }))
		local dir = tr.HitPos - o
		local len = dir:Length()
		if len > 200 * S then
			dir:Normalize()
			best = o + dir * (len * tr.Fraction - 40 * S)
			local down = util.TraceLine(Q3NPC.WorldTr({ start = best, endpos = best - Vector(0, 0, 800 * S), mask = MASK_SOLID_BRUSHONLY }))
			if not down.StartSolid and bit.band(liquidAt(down.HitPos + Vector(0, 0, 1)), 8 + 16) == 0 then break end
		end
	end
	local d = best - o
	if d:LengthSqr() < 1 then return end
	local ang = d:Angle()
	self.ideal = Angle(AngleDifference(ang.p, 0), ang.y, 0)
	self.idealViewSet = true
end
function ENT:MapScripts()
	local w = Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and Q3MAP.World
	if not w or w.name ~= "q3tourney6" then return end
	if self.ainode == "battle_fight" or self.ainode == "stand" then return end
	local function under(ent)
		local x, y, z = Q3MAP.ToQ3(w, ent:GetPos() + Q3_ORIGIN_UP)
		return x > 700 and x < 964 and y > 204 and y < 468 and z < 672
	end
	if under(self) then return end
	local shoot = false
	for _, ent in ipairs(Q3NPC.GetTargets()) do
		if ent ~= self and IsValid(ent) and not entDead(ent) and (ent:IsPlayer() or Q3NPC.IsBot(ent)) and under(ent) then
			if Q3NPC.IsAlly(self, ent) then
				shoot = false
				break
			end
			shoot = true
		end
	end
	if not shoot then return end
	local ang = (Q3MAP.ToWorld(w, 304, 352, 920) - self:EyePosQ3()):Angle()
	local off = 8 * (1 - C(self.char, "aim_accuracy", 0, 1))
	local ideal = Angle(AngleDifference(ang.p, 0) + off * crandom(), ang.y + off * crandom(), 0)
	self.ideal = ideal
	self.idealViewSet = true
	if InFieldOfVision(self.view, 20, ideal) then self.attackButton = true end
end
-- EA_Gesture: the taunt animation and voice (with taunts switched on)
function ENT:Gesture()
	if not Q3NPC.cv.chat:GetBool() then return end
	self:SetTorso(A.TORSO_GESTURE, true)
	self:PlayVoice("taunt")
end
-- standing at its post (in formation, at a camp spot): now and then it ducks for 5 - 20 s (croucher)
function ENT:PostCrouch(now)
	if self.attackcrouch_time < now - 5 then
		local cr = C(self.char, "croucher", 0, 1)
		if random() < self.thinktime * cr then self.attackcrouch_time = now + 5 + cr * 15 end
	end
	if self.swimming then self.attackcrouch_time = now - 1 end
end
-- BotHasPersistantPowerupAndWeapon (without the mission pack's powerups): healthy and well armed
function ENT:WellArmed()
	local hp = self:Health()
	if hp < 60 then return false end
	if hp < 80 and self:GetQ3Armor() < 40 then return false end
	local ammo = self.inv.ammo
	local function has(i, n) return self:HasWeapon(i) and (ammo[i] or 0) > n end
	return has(9, 7) or has(7, 5) or has(6, 50) or has(5, 5) or has(8, 20)
end
-- BotWantsToCamp / BotGoCamp: a camper with a long-range weapon, feeling strong, near one of the map's
-- camp spots (info_camp, within 1.5 s) goes there for 2 - 5 minutes
function ENT:WantsToCamp()
	local camper = C(self.char, "camper", 0, 1)
	if camper < 0.1 then return false end
	if self.camp or self.HL2Mode or self.order then return false end
	if self:CTFRole() ~= "-" then return false end
	local now = CurTime()
	if (self.camp_time or 0) > now - 60 + 300 * (1 - camper) then return false end
	if random() > camper then
		self.camp_time = now
		return false
	end
	if self:BotAggression() < 50 then return false end
	-- (the launcher's ammo test reads a wrong slot in Quake III: having the launcher is enough)
	local ammo = self.inv.ammo
	if not (self:HasWeapon(5) or (self:HasWeapon(7) and (ammo[7] or 0) >= 10) or (self:HasWeapon(9) and (ammo[9] or 0) >= 10)) then return false end
	local w = Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and Q3MAP.World
	if not (w and w.camps) then return false end
	local best, bestT
	for _, c in ipairs(w.camps) do
		local t = self:AASTravel(c.pos)
		if t and t > 0 and (not bestT or t < bestT) then best, bestT = c, t end
	end
	if not best or bestT > 1.5 then return false end
	self.camp = { pos = best.pos, untilT = camper > 0.99 and now + 99999 or now + 120 + 180 * camper + random() * 15 }
	self.camp_time = now
	return true
end
-- swimming somewhere (BotTravel_Swim): the view goes where it swims. True if it does.
function ENT:SwimView()
	if not self.swimming or not self.swimLookPos or CurTime() - (self.swimLookT or 0) > 0.3 then return false end
	local dir = self.swimLookPos - (self:GetPos() + Q3_ORIGIN_UP)
	if dir:LengthSqr() < sq(8 * S) then return false end
	local ang = dir:Angle()
	self.ideal = Angle(AngleDifference(ang.p, 0), ang.y, 0)
	self.idealViewSet = true
	return true
end

---------------------------------------------------------------------------
-- goals: items (BotChooseLTGItem / BotChooseNBGItem with the fuzzy weights
-- from botfiles/fw_items.c) and roaming
---------------------------------------------------------------------------
-- botfiles/fw_items.c, as the game ships it. Every weight is a "balance" value: the fuzzy logic
-- (FuzzyWeightUndecided) rolls it anew for every choice, between 30 under and 30 over (never below 0),
-- so two bots in the same spot don't always pick the same thing and a small weight can win.
local function balance(w) return math.Rand(math.max(0, w - 30), w + 30) end
-- A fuzzy "case N" is "less than N". FuzzyWeightUndecided_r: below the first case its weight; from
-- case a up to the next case b the two rolled weights blended, scale = (x - a) / (b - a), as written in
-- Quake III: scale x the weight of a + (1 - scale) x the weight of b; past the last case the default.
-- `w` = one weight per case (the cases are step, 2 x step, ...) and the default last; a weight of 0 is
-- a plain "return 0".
local function fuzzy(w, step, x, scale)
	local n = #w - 1
	local function roll(v)
		v = v * scale
		if v <= 0 then return 0 end
		return balance(v)
	end
	if x < step then return roll(w[1]) end
	for i = 1, n do
		local a = step * i
		local b = i < n and step * (i + 1) or 999999
		if x < b then
			local sc = (x - a) / (b - a)
			return sc * roll(w[i]) + (1 - sc) * roll(w[i + 1])
		end
	end
	return roll(w[n + 1])
end
local HEALTH_W = {
	mega = { 110, 110, 110, 110, 100, 100, 90, 90, 80, 80, 50 },
	large = { 100, 100, 100, 100, 90, 90, 80, 80, 50, 50, 0 },
	normal = { 90, 90, 90, 90, 80, 80, 60, 60, 50, 50, 0 },
	small = { 80, 80, 80, 80, 70, 70, 60, 60, 50, 50, 0 },
}
local function armorCases(a, b, c)
	local t = {}
	for i = 1, 20 do t[i] = i <= 5 and a or (i <= 10 and b or c) end
	t[21] = 1
	return t
end
local ARMOR_W = { body = armorCases(90, 50, 20), combat = armorCases(60, 50, 40), shard = armorCases(20, 15, 10) }
local function healthWeight(it, hp, scale)
	local a = it.amount
	return fuzzy(a >= 100 and HEALTH_W.mega or a >= 50 and HEALTH_W.large or a >= 25 and HEALTH_W.normal or HEALTH_W.small, 10, hp, scale)
end
local function armorWeight(it, ar, scale)
	return fuzzy(it.amount >= 100 and ARMOR_W.body or it.amount >= 50 and ARMOR_W.combat or ARMOR_W.shard, 10, ar, scale)
end

function ENT:ItemWeight(item)
	local it = item:GetDef()
	if not it then return 0 end
	local iw = self.Profile.itemweights
	-- (HEALTH_SCALE / ARMOR_SCALE: the character's own factors)
	if it.kind == "health" then return healthWeight(it, self:Health(), iw.fs_health or 1) end
	if it.kind == "armor" then return armorWeight(it, self:GetQ3Armor(), iw.fs_armor or 1) end
	if it.kind == "weapon" then
		if self:GauntletOnly() then return 0 end
		local w = W[it.weapon]
		-- a weapon it has: 1 (the "weapons stay" weights are switched off in the game's file)
		if self:HasWeapon(it.weapon) then return 1 end
		local base = iw["w_" .. w.itemKey] or 50
		local low = (it.weapon == 3 and 10) or (it.weapon == 2 and 40) or nil
		if low and (self.inv.ammo[it.weapon] or 0) < low then base = base - 10 end
		return balance(base)
	end
	if it.kind == "ammo" then
		if self:GauntletOnly() then return 0 end
		-- any ammo under 200, for a weapon it has or not
		if self:AmmoCount(it.weapon) >= Q3NPC.MAX_AMMO then return 0 end
		return balance(20)
	end
	if it.kind == "powerup" then
		if it.powerup == "flight" then return 0 end -- (item_flight: return 0)
		return balance(iw["w_" .. (it.powerup == "invis" and "invisibility" or it.powerup)] or 400)
	end
	if it.kind == "holdable" then
		if self:GetHoldable() ~= "" then return 0 end
		return balance(iw["w_" .. it.holdable] or 60)
	end
	return 0
end
-- how long a chosen item is left alone (botfiles/items.c respawntime: what the bot "knows" about when
-- it is back; AVOID_DROPPED_TIME for a dropped one)
local function avoidTime(item)
	if item.Dropped then return 10 end
	local it = item:GetDef()
	if not it then return 30 end
	if it.kind == "armor" then return 20 end
	if it.kind == "powerup" or (it.kind == "holdable" and it.holdable == "teleporter") then return 60 end
	return 30
end

local function travelTime(a, b)
	return a:Distance(b) * 1.2 / 320 + 0.1
end

-- best item goal; maxTravel limits to nearby goals (NBG)
-- Quake III picks its goals through the route data: an item, a roam spot or a camp spot counts only
-- when there is a route to it, and the travel time is the route's (trap_AAS_AreaTravelTimeToGoalArea).
-- Seconds to `pos` on a loaded Quake III map; nil when there is no route; false without route data
-- (or when the bot's own area is unknown: a straight-line guess is used then).
-- (what the planner is asked for the bot's travel flags, kept for the server tick: a goal choice asks it for
-- every item, and none of it changes between those calls)
local flagsTick = engine.TickCount
function ENT:AASTravel(pos, area)
	local a = Q3NPC.AASActive and Q3NPC.AASActive()
	if not a then return false end
	local from = self.aasArea or 0
	if from == 0 then from = Q3NPC.AASArea(self:GetPos()) end
	if from == 0 then return false end
	local to = area or Q3NPC.AASGoalArea(pos)
	if to == 0 then return nil end
	if from == to then return 0.01 end -- (AAS_AreaTravelTimeToGoalArea: 1 within the same area)
	local tick, node = flagsTick(), self.ainode
	if self.q3tfTick ~= tick or self.q3tfNode ~= node then
		self.q3tfTick, self.q3tfNode = tick, node
		self.q3tfRJ = node ~= "battle_retreat" and self:CanRocketJump()
		self.q3tfLiq = bit.band(self.q3WaterType or 0, 8 + 16) ~= 0
	end
	-- (the same start area, goal area and flags within one server tick: the goal choices of one think ask
	-- for the same items again, and the answer cannot differ; the bot's position is the same in a tick)
	local cache = self.q3atCache
	if not cache or self.q3atTick ~= tick or self.q3atFrom ~= from or self.q3atNode ~= node then
		cache = {}
		self.q3atCache, self.q3atTick, self.q3atFrom, self.q3atNode = cache, tick, from, node
	end
	local hit = cache[to]
	if hit ~= nil then
		if hit == -1 then return nil end
		return hit
	end
	local _, r, t = Q3NPC.AASNext(from, to, self.q3tfRJ, self.q3tfLiq)
	if not t then cache[to] = -1 return nil end
	if r then
		local p, f = self:GetPos(), r.from
		local dx, dy, dz = f.x - Q3_ORIGIN_UP.x - p.x, f.y - Q3_ORIGIN_UP.y - p.y, f.z - Q3_ORIGIN_UP.z - p.z
		t = t + math.sqrt(dx * dx + dy * dy + dz * dz) / S * Q3NPC.AASAreaFactor(from)
	end
	t = math.max(0.01, t / 100)
	cache[to] = t
	return t
end

-- a random spot the routes reach (BotRoamGoal on a Quake III map): the centre of a grounded, dry area,
-- the farthest of a few tries (or the farthest from `awayFrom`), within `near` units of `nearPos` if given
function ENT:AASRandomSpot(awayFrom, nearPos, near)
	local a = Q3NPC.AASActive and Q3NPC.AASActive()
	if not a then return nil end
	local areas, world = a.areas, a.world
	local n = #areas
	if n == 0 then return nil end
	local pos = self:GetPos()
	-- (a few candidates by the cheap tests, then a route search for the best three at most: each new
	-- goal area costs one search over the whole map)
	local cand = {}
	for _ = 1, nearPos and 60 or 16 do
		local i = math.random(n)
		local ar = areas[i]
		if ar and bit.band(ar.flags or 0, 1) ~= 0 and bit.band(ar.contents or 0, 1 + 2 + 4 + 256) == 0 then
			local c = ar.center
			local p = Q3MAP.ToWorld(world, c[1], c[2], c[3] - 24)
			if not nearPos or p:DistToSqr(nearPos) < near * near then
				local d = awayFrom and p:DistToSqr(awayFrom) or p:DistToSqr(pos)
				if nearPos or d > sq(300 * S) then cand[#cand + 1] = { p = p, d = d, i = i } end
			end
		end
	end
	table.sort(cand, function(x, y) return x.d > y.d end)
	for k = 1, math.min(3, #cand) do
		if self:AASTravel(cand[k].p, cand[k].i) then return cand[k].p end
	end
	return nil
end

-- BotInitLevelItems (be_ai_goal.c 537-672): what the botlib knows of a map's items. On a Quake III map the
-- map pack keeps the BSP's entity list: an item with a "notbot" key is never a goal (IFL_NOTBOT); an
-- item_botroam, which the game never spawns, is a goal worth 1 x its "weight" key (IFL_ROAM, fw_items.c).
-- A suspended item (spawnflags 1) out of water and more than 32 units over the floor is a goal only when a
-- jump pad throws a player through it: its goal area is that pad's (AAS_BestReachableFromJumpPadArea),
-- otherwise it is no goal at all.
local GOAL_BOX = 15 -- (items.c: every item's mins / maxs are -15 .. 15)
local itemMins, itemMaxs = Vector(-15 * S, -15 * S, -15 * S), Vector(15 * S, 15 * S, 15 * S)
local padMins, padMaxs = Vector(-15 * S, -15 * S, -24 * S), Vector(15 * S, 15 * S, 32 * S) -- (PRESENCE_NORMAL)
local levelWorld, levelRoam, levelNotBot, levelPads, levelGen = false, {}, {}, nil, 0
local function levelItems(world)
	if levelWorld == world then return end
	levelWorld, levelRoam, levelNotBot, levelPads, levelGen = world, {}, {}, nil, levelGen + 1
	if not (world and world.bsp and world.bsp.entities and Q3MAP.ParseVec) then return end
	for _, e in ipairs(world.bsp.entities) do
		local cls = e.classname
		if cls and e.origin then
			local x, y, z = Q3MAP.ParseVec(e.origin)
			if cls == "item_botroam" then
				levelRoam[#levelRoam + 1] = { x = x, y = y, z = z, weight = tonumber(e.weight) or 0,
					suspended = bit.band(tonumber(e.spawnflags) or 0, 1) ~= 0 }
			elseif (tonumber(e.notbot) or 0) ~= 0 and Q3MAP.ItemClass then
				levelNotBot[#levelNotBot + 1] = { x = x, y = y, z = z, class = Q3MAP.ItemClass(cls) }
			end
		end
	end
end
function Q3NPC.BotLevelItemsReset() levelWorld = false end
-- IFL_NOTBOT: the map's item with a "notbot" key (same class, same x / y, dropped from the map's origin)
local function notBot(item, world)
	if item.Q3NotBot then return true end
	if not (world and item.Q3MapItem) or #levelNotBot == 0 then return false end
	if item.q3nbGen ~= levelGen then
		item.q3nbGen, item.q3nb = levelGen, false
		local x, y, z = Q3MAP.ToQ3(world, item:GetPos())
		local cls = item:GetClass()
		for _, n in ipairs(levelNotBot) do
			if n.class == cls and math.abs(n.x - x) < 1 and math.abs(n.y - y) < 1 and z <= n.z + 1 then
				item.q3nb = true
				break
			end
		end
	end
	return item.q3nb
end
-- AAS_BestReachableArea's goal origin: a crouching player's origin let down 50 units from the item, 24 over
-- the floor (or 50 under the item with no floor that close)
local function floorOrigin(ip)
	local tr = util.TraceLine(Q3NPC.WorldTr({ start = ip + Vector(0, 0, 4 * S), endpos = ip - Vector(0, 0, 74 * S), mask = MASK_PLAYERSOLID_BRUSHONLY }))
	if tr.Hit and not tr.StartSolid then return Vector(ip.x, ip.y, tr.HitPos.z + 24 * S) end
	return Vector(ip.x, ip.y, ip.z - 50 * S)
end
-- AAS_GetJumpPadInfo for every trigger_push: the start (where a crouching player's origin is on the pad),
-- the botlib's launch velocity (horizontal x 1.1), and the biggest jump pad area the trigger is in
local AREACONTENTS_JUMPPAD = 128
local function jumpPads(world, a)
	if levelPads then return levelPads end
	levelPads = {}
	local g = 800 * S -- (phys_gravity)
	for _, t in ipairs(world.triggers or {}) do
		local c, dest, m = t.center, t.destPos, t.model
		if t.class == "trigger_push" and c and dest and m and m.mins and m.maxs then
			local start = Vector(c)
			local tr = util.TraceLine(Q3NPC.WorldTr({ start = c + Vector(0, 0, 64 * S), endpos = c - Vector(0, 0, 24 * S), mask = MASK_PLAYERSOLID_BRUSHONLY }))
			if tr.Hit and not tr.StartSolid and tr.HitPos.z + 24 * S > c.z then start.z = tr.HitPos.z + 24 * S end
			start.z = start.z + 0.125 * S
			local height = dest.z - c.z
			local time = height > 0 and math.sqrt(height / (0.5 * g)) or 0
			if time > 0 then
				local vel = Vector((dest.x - c.x) / time * 1.1, (dest.y - c.y) / time * 1.1, time * g)
				-- (AAS_LinkEntityClientBBox with a crouching player's box, AAS_AreaJumpPad, AAS_AreaVolume)
				local mn, mx = m.mins, m.maxs
				local best, bestV
				for i, ar in pairs(a.areas) do
					local amn, amx = ar.mins, ar.maxs
					if bit.band(ar.contents or 0, AREACONTENTS_JUMPPAD) ~= 0 and amn and amx
						and amx[1] >= mn[1] - 15 and amn[1] <= mx[1] + 15 and amx[2] >= mn[2] - 15 and amn[2] <= mx[2] + 15
						and amx[3] >= mn[3] - 16 and amn[3] <= mx[3] + 24 then
						local v = (amx[1] - amn[1]) * (amx[2] - amn[2]) * (amx[3] - amn[3])
						if not bestV or v >= bestV then best, bestV = i, v end
					end
				end
				if best then
					-- where to walk for such an item: a spot on the pad whose goal area is that area
					local move = t.top or c
					if Q3NPC.AASGoalArea(move) ~= best then
						local ac = a.areas[best].center
						local alt = ac and Q3MAP.ToWorld(world, ac[1], ac[2], ac[3]) - Vector(0, 0, 24 * S)
						if alt and Q3NPC.AASGoalArea(alt) == best then move = alt end
					end
					levelPads[#levelPads + 1] = { start = start, vel = vel, area = best, move = move, trigger = t }
				end
			end
		end
	end
	return levelPads
end
-- AAS_ClipToBBox: does the segment p -> e cross the box?
local function slab(p, d, mn, mx, t0, t1)
	if d == 0 then
		if p < mn or p > mx then return nil end
		return t0, t1
	end
	local u, v = (mn - p) / d, (mx - p) / d
	if u > v then u, v = v, u end
	if u > t0 then t0 = u end
	if v < t1 then t1 = v end
	if t0 > t1 then return nil end
	return t0, t1
end
local function segHitsBox(p, e, mn, mx)
	local t0, t1 = slab(p.x, e.x - p.x, mn.x, mx.x, 0, 1)
	if not t0 then return false end
	t0, t1 = slab(p.y, e.y - p.y, mn.y, mx.y, t0, t1)
	if not t0 then return false end
	return slab(p.z, e.z - p.z, mn.z, mx.z, t0, t1) ~= nil
end
-- AAS_ClientMovementHitBBox: 30 frames of 0.1 s from the pad without input; the player's box touches the
-- item's (the item box grown by the player box: x / y -30 .. 30, z -47 .. 39 round the item's origin)
local function padThrowsThrough(pad, ip)
	local mn = Vector(ip.x - 30 * S, ip.y - 30 * S, ip.z - 47 * S)
	local mx = Vector(ip.x + 30 * S, ip.y + 30 * S, ip.z + 39 * S)
	local p, v = Vector(pad.start), Vector(pad.vel)
	local g = 800 * S
	pad.hitSolid, pad.hitFrame = nil, nil
	for frame = 1, 30 do
		v.z = v.z - g * 0.1 -- (gravity at the start of the frame)
		local e = p + v * 0.1
		local tr = util.TraceHull(Q3NPC.WorldTr({ start = p, endpos = e, mins = padMins, maxs = padMaxs, mask = MASK_PLAYERSOLID_BRUSHONLY }))
		if tr.StartSolid then
			-- (a pad model's own collision or a lip: AAS_PredictClientMovement only knows the map's brushes)
			pad.hitSolid = pad.hitSolid or frame
			tr.Hit, tr.HitPos = false, e
		end
		if segHitsBox(p, tr.HitPos, mn, mx) then return true end
		if tr.Hit then
			-- (PM_SlideMove: the velocity loses what goes into the plane, the throw goes on)
			pad.hitFrame = pad.hitFrame or frame
			p = tr.HitPos
			local d = v:Dot(tr.HitNormal)
			if d < 0 then v:Sub(tr.HitNormal * d) end
		else
			p = e
		end
	end
	return false
end
function Q3NPC.BotJumpPads()
	local a = Q3NPC.AASActive and Q3NPC.AASActive()
	if not a then return {} end
	levelItems(Q3MAP.World)
	return jumpPads(a.world, a)
end
-- a level item's goal: goal area (q3aasArea), goal origin (q3gOrigin, BotTouchingGoal's box is round it),
-- where to walk for it (q3gMove: the jump pad, for an item hanging over one), or no goal (q3gSkip)
local function itemGoalInfo(obj, ip, world, suspended)
	if obj.q3aasWorld == world and obj.q3aasPos == ip and obj.q3gOrigin then return end
	obj.q3aasWorld, obj.q3aasPos = world, ip
	obj.q3gMove, obj.q3gSkip = nil, false
	local a = world and Q3NPC.AASActive and Q3NPC.AASActive()
	if a and suspended and bit.band(liquidAt(ip), 32) == 0 then
		local tr = util.TraceHull(Q3NPC.WorldTr({ start = ip, endpos = ip - Vector(0, 0, 32 * S), mins = itemMins, maxs = itemMaxs, mask = MASK_PLAYERSOLID_BRUSHONLY }))
		if not tr.Hit then
			obj.q3aasArea, obj.q3gOrigin, obj.q3gSkip = 0, ip, true
			for _, pad in ipairs(jumpPads(world, a)) do
				if padThrowsThrough(pad, ip) then
					obj.q3aasArea, obj.q3gMove, obj.q3gSkip = pad.area, pad.move, false
					break
				end
			end
			return
		end
	end
	obj.q3aasArea = a and Q3NPC.AASGoalArea(ip) or 0
	obj.q3gOrigin = floorOrigin(ip)
end
local function levelItemOK(item, world)
	if notBot(item, world) then return false end
	itemGoalInfo(item, item:GetPos(), world, item.Q3Suspended)
	return not item.q3gSkip
end
-- AAS_AreaTravelTimeToGoalArea from a goal origin (seconds): the walk to the route's first step as well;
-- 0 without a route (which BotChooseNBGItem's "t <= ltg_time" lets through), 0.01 within the same area
local function areaTravel(from, fromOrigin, to, rj, liq)
	if from == 0 or to == 0 then return 0 end
	if from == to then return 0.01 end
	local _, r, t = Q3NPC.AASNext(from, to, rj, liq)
	if not t then return 0 end
	if r and r.from then t = t + r.from:Distance(fromOrigin) / S * Q3NPC.AASAreaFactor(from) end
	return math.max(0.01, t / 100)
end
local function goalOriginOf(g)
	if g.origin then return g.origin end
	local it = g.item
	if IsValid(it) then
		itemGoalInfo(it, it:GetPos(), Q3MAP and Q3MAP.World, it.Q3Suspended)
		return it.q3gOrigin
	end
	return nil
end
-- BotTouchingGoal (be_ai_goal.c 1608-1630): the bot's origin inside the goal's box grown by a standing
-- player's (-15 -15 -24 .. 15 15 32). An item (-15 .. 15): x / y -30 .. 30, z -47 .. 39 round the goal
-- origin. g.bx / g.bz: the goal box's half sizes (items 15, the chase goal 8, the air goal 15 / 1).
function ENT:BotTouchingGoal(g)
	local o = goalOriginOf(g)
	if not o then return false end
	local p = self:GetPos()
	local bx, bz = (g.bx or GOAL_BOX) + 15, g.bz or GOAL_BOX
	local dx, dy, dz = (p.x - o.x) / S, (p.y - o.y) / S, (p.z - o.z) / S + 24
	return dx >= -bx and dx <= bx and dy >= -bx and dy <= bx and dz >= -bz - 32 and dz <= bz + 24
end
-- BotReachedGoal (ai_dmnet.c 250-258): in the goal's area, inside its box on x / y (right above or below
-- it), not swimming
local swimProbe = Vector()
function ENT:BotInGoalArea(g)
	local area = g.area or (IsValid(g.item) and g.item.q3aasArea) or 0
	if area == 0 or (self.aasArea or 0) ~= area then return false end
	local o = goalOriginOf(g)
	if not o then return false end
	local p = self:GetPos()
	local b = (g.bx or GOAL_BOX) * S
	if not (p.x > o.x - b and p.x < o.x + b and p.y > o.y - b and p.y < o.y + b) then return false end
	swimProbe:SetUnpacked(p.x, p.y, p.z + 22 * S) -- (AAS_Swimming: 2 under the origin)
	return bit.band(liquidAt(swimProbe), 8 + 16 + 32) == 0
end
-- the goal ChooseItemGoal would make of an item (for the tests)
function ENT:ItemGoal(item)
	local world = Q3MAP and Q3MAP.World
	levelItems(world)
	local nb = notBot(item, world)
	itemGoalInfo(item, item:GetPos(), world, item.Q3Suspended)
	return { pos = item.q3gMove or item:GetPos(), origin = item.q3gOrigin, area = item.q3aasArea, item = item,
		skip = item.q3gSkip, notbot = nb, timeout = CurTime() + 20 }
end

-- the pickup items (ents.FindByClass with a wildcard walks every entity and builds a new table: every bot
-- did it twice a second, and the powerup watch again): kept, and rebuilt when an item is created or every 3 s
local itemListCache, itemListDirty, itemListT = {}, true, 0
hook.Add("OnEntityCreated", "Q3NPC_ItemList", function(ent)
	if IsValid(ent) and string.sub(ent:GetClass(), 1, 11) == "q3npc_item_" then itemListDirty = true end
end)
hook.Add("EntityRemoved", "Q3NPC_ItemList", function(ent)
	if string.sub(ent:GetClass(), 1, 11) == "q3npc_item_" then itemListDirty = true end
end)
local function itemList()
	local now = CurTime()
	if itemListDirty or now >= itemListT then
		itemListDirty, itemListT = false, now + 3
		itemListCache = ents.FindByClass("q3npc_item_*")
	end
	return itemListCache
end
-- BotChooseLTGItem / BotChooseNBGItem. Like Quake III's bots, a bot doesn't know whether an item is
-- there: it goes to where the item spawns, and gives up when it sees the empty spot (goalValid). What it
-- chooses is left alone for the time the item takes to come back (the avoid list), unless it would get
-- there just as that time is up: that is what sends bots round the map from item to item.
-- maxTravel: nearby goals only (seconds). ltg: the long-term goal a nearby goal must not lead away from.
function ENT:ChooseItemGoal(maxTravel, retreat, ltg)
	local now = CurTime()
	local pos = self:GetPos()
	local best, bestScore
	local world = Q3MAP and Q3MAP.World
	local ltgTime, ltgArea
	levelItems(world)
	local rj = self.ainode ~= "battle_retreat" and self:CanRocketJump()
	local liq = bit.band(self.q3WaterType or 0, 8 + 16) ~= 0
	if maxTravel and ltg then
		-- (BotChooseNBGItem: the travel time to the long-term goal's area, 0 when there is no route)
		ltgTime = self:AASTravel(ltg.pos, ltg.area)
		if ltgTime == false then ltgTime = pos:Distance(ltg.pos) / (320 * S)
		elseif ltgTime == nil then ltgTime = 0 end
		if world then ltgArea = ltg.area or (Q3NPC.AASGoalArea and Q3NPC.AASGoalArea(ltg.pos)) or 0 end
	end
	for _, item in ipairs(itemList()) do
		-- (IFL_NOTBOT, or an item hanging where no jump pad throws a player through it: no goal)
		local w = IsValid(item) and item.GetDef and levelItemOK(item, world) and self:ItemWeight(item) or 0
		if item.Dropped then w = w + 1000 end -- (droppedweight: what a dead player left is worth going for)
		-- (item respawn switched off: what is gone stays gone, nothing to go back for)
		if w > 0 and not item:GetAvailable() and not item.respawnAt then w = 0 end
		if w > 0 then
			local ip = item:GetPos()
			local t = pos:Distance(ip) / (320 * S) + 0.01
			-- (a Quake III map: the route's travel time, and no item without a route to it)
			itemGoalInfo(item, ip, world, item.Q3Suspended) -- (goal area: the floor's, or the jump pad's)
			local rt = self:AASTravel(ip, world and item.q3aasArea or nil)
			if rt then t = rt end
			if rt ~= nil and (not maxTravel or t < maxTravel) then
				-- left alone until it is back, unless the bot gets there as that time is up
				if (self.avoid[item] or 0) - now - t * 0.9 <= 0 then
					local score = w / t
					if not bestScore or score > bestScore then
						-- a nearby goal: no further from the long-term goal than the bot is now
						local back = 0
						if ltgTime and not item.Dropped then
							if ltgArea and ltgArea ~= 0 and (item.q3aasArea or 0) ~= 0 then
								-- (AAS_AreaTravelTimeToGoalArea from the item's goal origin, the bot's
								-- travel flags; no route is 0, which passes as in Quake III)
								back = areaTravel(item.q3aasArea, item.q3gOrigin or ip, ltgArea, rj, liq)
							else
								back = ip:Distance(ltg.pos) / (320 * S)
							end
						end
						if not ltgTime or back <= ltgTime then best, bestScore = item, score end
					end
				end
			end
		end
	end
	-- item_botroam (IFL_ROAM): weight 1 x the map's "weight", never gone; dropped to the floor like an item
	local bestRoam
	for _, r in ipairs(levelRoam) do
		if world and r.weight > 0 then
			if not r.pos then
				local p = Q3MAP.ToWorld(world, r.x, r.y, r.z)
				if not r.suspended then
					-- (AAS_DropToFloor: 100 units down)
					local tr = util.TraceHull(Q3NPC.WorldTr({ start = p, endpos = p - Vector(0, 0, 100 * S), mins = itemMins, maxs = itemMaxs, mask = MASK_PLAYERSOLID_BRUSHONLY }))
					if not tr.StartSolid then p = tr.HitPos end
				end
				r.pos = p
			end
			itemGoalInfo(r, r.pos, world, r.suspended)
			if not r.q3gSkip and (r.q3aasArea or 0) ~= 0 then
				local t = self:AASTravel(r.q3gMove or r.pos, r.q3aasArea)
				if t == false then t = pos:Distance(r.pos) / (320 * S) + 0.01 end
				if t and (not maxTravel or t < maxTravel) and (self.avoid[r] or 0) - now - t * 0.9 <= 0 then
					local score = r.weight / t
					if not bestScore or score > bestScore then
						local back = 0
						if ltgTime and ltgArea and ltgArea ~= 0 then back = areaTravel(r.q3aasArea, r.q3gOrigin, ltgArea, rj, liq) end
						if not ltgTime or back <= ltgTime then best, bestRoam, bestScore = nil, r, score end
					end
				end
			end
		end
	end
	if Q3NPC.CTFActive and Q3NPC.CTFActive() then
		local team = self:GetQ3Team()
		if team == Q3NPC.TEAM_RED or team == Q3NPC.TEAM_BLUE then
			local carried = Q3NPC.CarriedFlag(self)
			local bestFlag
			for _, ft in ipairs({ Q3NPC.TEAM_RED, Q3NPC.TEAM_BLUE }) do
				local f = Q3NPC.CTFFlag(ft)
				if f and f ~= carried then
					local fw = carried and 200 or (self.Profile.itemweights.flag_weight or 50)
					for k = 1, 2 do
						local dropped = k == 2
						if not dropped or f:GetState() == Q3NPC.FLAG_DROPPED then
							local fp = dropped and f:GetPos() or f.BasePos
							local key = dropped and ("flagdrop" .. ft) or f
							local t = self:AASTravel(fp)
							if t == false then t = pos:Distance(fp) / (320 * S) + 0.01 end
							if t and (not maxTravel or t < maxTravel) and (self.avoid[key] or 0) - now - t * 0.9 <= 0 then
								local score = (fw + (dropped and 1000 or 0)) / t
								if not bestScore or score > bestScore then
									bestScore = score
									bestFlag = { pos = fp, flag = f, dropped = dropped, key = key, timeout = now + 20 }
								end
							end
						end
					end
				end
			end
			if bestFlag then
				self.avoid[bestFlag.key] = now + (bestFlag.dropped and 10 or 30)
				return bestFlag
			end
		end
	end
	local dbg = Q3NPC.Debug
	if dbg then
		local k = maxTravel and "nbg" or "ltg"
		dbg.goalCalls = dbg.goalCalls or {}
		dbg.goalCalls[k] = (dbg.goalCalls[k] or 0) + 1
		if best then
			local key = k .. " " .. tostring(best:GetItemKey())
			dbg.goalCalls[key] = (dbg.goalCalls[key] or 0) + 1
		end
	end
	if best then
		self.avoid[best] = now + avoidTime(best)
		-- (an item long-term goal is kept for 20 s, then chosen again)
		return { pos = best.q3gMove or best:GetPos(), origin = best.q3gOrigin, area = best.q3aasArea, item = best, timeout = now + 20 }
	end
	if bestRoam then
		-- (item_botroam has no respawn time: AVOID_DEFAULT_TIME)
		self.avoid[bestRoam] = now + 30
		return { pos = bestRoam.q3gMove or bestRoam.pos, origin = bestRoam.q3gOrigin, area = bestRoam.q3aasArea, roam = bestRoam, timeout = now + 20 }
	end
end

-- BotRoamGoal
function ENT:RoamGoal(awayFrom)
	local pos = self:GetPos()
	-- a Quake III map: somewhere the routes lead (a straight line to a far spot crossed the void, and
	-- the bot stood at the platform's edge looking at it)
	local spot = self:AASRandomSpot(awayFrom)
	if spot then return { pos = spot, timeout = CurTime() + 15 } end
	if navmesh.GetNavAreaCount() > 0 then
		local areas = navmesh.Find(pos, 2500 * S, 200 * S, 200 * S)
		local best, bestD
		for _ = 1, 8 do
			local a = areas[math.random(#areas)]
			if a and not a:IsUnderwater() then
				local c = a:GetCenter()
				local d = c:DistToSqr(pos)
				if awayFrom then d = c:DistToSqr(awayFrom) end
				if d > sq(300 * S) and (not bestD or d > bestD) then best, bestD = c, d end
				if not awayFrom and best then break end
			end
		end
		if best then return { pos = best, timeout = CurTime() + 15 } end
	end
	for _ = 1, 8 do
		local dir = Vector(math.Rand(-1, 1), math.Rand(-1, 1), 0):GetNormalized()
		if awayFrom then
			local away = (pos - awayFrom)
			away.z = 0
			dir = (dir + away:GetNormalized() * 1.5):GetNormalized()
		end
		local tr = util.TraceHull({ start = pos + Vector(0, 0, 20 * S), endpos = pos + Vector(0, 0, 20 * S) + dir * 1000 * S,
			mins = hullMins, maxs = hullMaxs - Vector(0, 0, 20 * S), filter = self, mask = MASK_NPCSOLID })
		if tr.Fraction > 0.2 then
			return { pos = tr.HitPos - dir * 24 * S, timeout = CurTime() + 8 }
		end
	end
	return { pos = pos, timeout = CurTime() + 2 }
end

local function goalEnd(why)
	local dbg = Q3NPC.Debug
	if dbg then
		dbg.goalEnds = dbg.goalEnds or {}
		dbg.goalEnds[why] = (dbg.goalEnds[why] or 0) + 1
	end
	return false
end
-- BotReachedGoal -> BotSetAvoidGoalTime(-1): left alone again for its respawn time (not a dropped one)
local function goalReached(self, g)
	if IsValid(g.item) and not g.item.Dropped then self.avoid[g.item] = CurTime() + avoidTime(g.item) end
	if g.roam then self.avoid[g.roam] = CurTime() + 30 end
	return goalEnd(g.item and "item reached" or "roam reached")
end
local function goalValid(self, g)
	if not g then return false end
	if CurTime() > g.timeout then return goalEnd(g.item and "item timeout" or "timeout") end
	if g.flag and (not IsValid(g.flag) or (g.dropped and g.flag:GetState() ~= Q3NPC.FLAG_DROPPED)) then return false end
	if g.item then
		if not IsValid(g.item) then return false end
		-- (BotReachedGoal: touching it comes first)
		if self:BotTouchingGoal(g) then return goalReached(self, g) end
		if not g.item:GetAvailable() then
			-- BotItemGoalInVisButNotVisible: the spot is in sight and the item isn't there
			local tr = { start = self:EyePosQ3(), endpos = g.item:GetPos() + Vector(0, 0, 16 * S), filter = self, mask = MASK_SOLID_BRUSHONLY }
			if not util.TraceLine(Q3NPC.WorldTr and Q3NPC.WorldTr(tr) or tr).Hit then return goalEnd("gone " .. tostring(g.item:GetItemKey()) .. (self:GetPos():DistToSqr(g.pos) < sq(64 * S) and " (near)" or " (far)")) end
		end
		if (self.pathFailed or 0) > CurTime() - 0.2 then
			self.avoid[g.item] = CurTime() + 10
			return goalEnd("path failed")
		end
	end
	if g.item or g.roam then
		-- (BotReachedGoal: touching it, or in its area right above or below it and not swimming)
		if (g.roam and self:BotTouchingGoal(g)) or self:BotInGoalArea(g) then return goalReached(self, g) end
		return true
	end
	if g.air then
		-- (GFL_AIR: touching the spot at the surface, or air within the last second)
		if self:BotTouchingGoal(g) or (self.lastAirTime or 0) > CurTime() - 1 then return goalEnd("air") end
		return true
	end
	local d = g.pos - self:GetPos()
	if d:Length2DSqr() < sq(24 * S) and math.abs(d.z) < 48 * S then
		return goalEnd("reached")
	end
	return true
end

function ENT:LongTermGoal(retreat)
	-- a move order from the Bot Commander: go there and hold the spot
	local o = self.order
	if o and o.type == "move" then
		local g = { pos = o.pos, timeout = CurTime() + 2, order = true }
		self.ltg, self.ltgRetreat = g, retreat
		return g
	end
	-- CTF objectives come first, fighting or not (a carrier retreats towards home)
	local ctf = self:CTFGoal(retreat)
	if ctf then
		self.ltg, self.ltgRetreat = ctf, retreat
		return ctf
	end
	if self.ltg and (self.ltg.ctf or self.ltg.order or self.ltg.camp) then self.ltg = nil end
	-- camping (LTG_CAMP): to the spot; there it stays, looks around, ducks now and then. Over when the
	-- time is up or its eyes are under water.
	local camp = self.camp
	if camp and not retreat then
		local now = CurTime()
		local g = { pos = camp.pos, timeout = now + 2, camp = true }
		if camp.untilT < now then self.camp = nil end
		local d = camp.pos - (self:GetPos() + Q3_ORIGIN_UP)
		if d:Length2DSqr() < sq(60 * S) and math.abs(d.z) < 60 * S then
			if random() < self.thinktime * 0.8 then self:RoamView() end
			self:PostCrouch(now)
			if self.attackcrouch_time > now then self.duckT = now + 0.25 end
			if (self.q3WaterLevel or 0) >= 3 then self.camp = nil end
			g.hold = true
		end
		self.ltg, self.ltgRetreat = g, retreat
		return g
	end
	if not goalValid(self, self.ltg) then
		local g = self:ChooseItemGoal(nil, retreat)
		if not g then
			-- (BotGetItemLongTermGoal: no goal to be had, the avoid list is reset)
			self.avoid = {}
			g = self:ChooseItemGoal(nil, retreat)
		end
		self.ltg = g or self:RoamGoal(retreat and IsValid(self.enemy) and self.enemy:GetPos() or nil)
		self.ltgRetreat = retreat
	end
	return self.ltg
end

-- BotGetAirGoal (ai_dmnet.c 116-149): a box (-15 -15 -2 .. 15 15 2) traced 1000 up to solid, and from there
-- down to the liquid: the surface, when there is one under the ceiling and it is in an area
local airMins, airMaxs, airProbe = Vector(-15 * S, -15 * S, -2 * S), Vector(15 * S, 15 * S, 2 * S), Vector()
function ENT:BotGetAirGoal()
	local world = Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and Q3MAP.World
	if not (world and Q3MAP.LiquidAt) then return nil end
	local o = self:GetPos() + Q3_ORIGIN_UP
	local tr = util.TraceHull(Q3NPC.WorldTr({ start = o, endpos = o + Vector(0, 0, 1000 * S), mins = airMins, maxs = airMaxs, mask = MASK_PLAYERSOLID_BRUSHONLY }))
	local function wet(z) -- (the box's bottom, 2 under its centre, in a liquid)
		airProbe:SetUnpacked(o.x, o.y, z - 2 * S)
		return Q3MAP.LiquidAt(world, airProbe) ~= 0
	end
	local dry = tr.HitPos.z
	if wet(dry) then return nil end -- (fraction 0: the liquid reaches the ceiling)
	local found
	while dry > o.z do
		local z = math.max(o.z, dry - 8 * S)
		if wet(z) then found = z break end
		dry = z
	end
	if not found then return nil end
	for _ = 1, 4 do
		local m = (dry + found) * 0.5
		if wet(m) then found = m else dry = m end
	end
	local p = Vector(o.x, o.y, dry - 2 * S)
	if Q3NPC.AASActive and Q3NPC.AASActive() and (Q3MAP.AreaAt(world, p, false) or 0) == 0 then return nil end
	return p
end
-- BotNearbyGoal (range is travel time 150 = 1.5s); ltg: the goal a nearby item must not lead away from (the
-- long-term goal, or the chase goal)
function ENT:NearbyGoal(range, ltg)
	range = range or 1.5
	ltg = ltg or self.ltg
	-- BotGoForAir (ai_dmnet.c 156-184): 6 s without air
	local now = CurTime()
	if (self.q3WaterLevel or 0) >= 3 and (self.lastAirTime or now) < now - 6 then
		local air = self.airGoal or self:BotGetAirGoal()
		if air then
			return { pos = air - Q3_ORIGIN_UP, origin = air, air = true, bx = 15, bz = 1, timeout = now + 10 }
		end
		-- no surface above: a nearby item that is not in a liquid (each one chosen goes on the avoid list)
		for _ = 1, 64 do
			local g = self:ChooseItemGoal(range, false, ltg)
			if not g then break end
			if bit.band(liquidAt(g.origin or g.pos), 8 + 16 + 32) == 0 then return g end
		end
		self.avoid = {} -- (BotResetAvoidGoals)
	end
	return self:ChooseItemGoal(range, false, ltg)
end

---------------------------------------------------------------------------
-- inventory-based decisions
---------------------------------------------------------------------------
function ENT:UpdateBattleInventory(enemy)
	if not IsValid(enemy) then return end
	local d = entOrigin(enemy) - entOrigin(self)
	self.ENEMY_HEIGHT = d.z / S
	self.ENEMY_HORIZONTAL_DIST = d:Length2D() / S
end

function ENT:BotAggression()
	local has, ammo = self.HasWeapon, self.AmmoCount
	if self:HasPowerup("quad") then
		if self.weapon ~= Q3NPC.WP_GAUNTLET or self.ENEMY_HORIZONTAL_DIST < 80 then return 70 end
	end
	if self.ENEMY_HEIGHT > 200 then return 0 end
	local hp, ar = self:Health(), self:GetQ3Armor()
	if hp < 60 then return 0 end
	if hp < 80 and ar < 40 then return 0 end
	if has(self, 9) and ammo(self, 9) > 7 then return 100 end
	if has(self, 7) and ammo(self, 7) > 5 then return 95 end
	if has(self, 6) and ammo(self, 6) > 50 then return 90 end
	if has(self, 5) and ammo(self, 5) > 5 then return 90 end
	if has(self, 8) and ammo(self, 8) > 40 then return 85 end
	if has(self, 4) and ammo(self, 4) > 10 then return 80 end
	if has(self, 3) and ammo(self, 3) > 10 then return 50 end
	return 0
end

-- BotWantsToRetreat / BotWantsToChase: a flag carrier always retreats (heads home fighting); an
-- enemy carrying a flag is always chased
local function carriesFlag(ent) return Q3NPC.CarriedFlag ~= nil and Q3NPC.CarriedFlag(ent) ~= nil end
-- an unreached move order: head for the spot while fighting (battle_retreat moves to the order)
local function movingToOrder(self)
	local o = self.order
	return o and o.type == "move" and o.pos:DistToSqr(self:GetPos()) > sq(48 * S)
end
-- Crazy gauntlet mode: they rush their enemy without fear, never retreat and always give chase
-- (the plain "Gauntlet only" weapon choice behaves like any bot with a weak weapon)
local function berserk(self) return self.CrazyGauntlet == true end
-- Warrior behavior: every weapon and the normal way of fighting, but never retreats and always
-- goes after an enemy it lost; with no enemy left it goes back to items and roaming
local function fearless(self) return self.CrazyGauntlet == true or self.Warrior == true end
-- on its way to the enemy flag (bs->ltgtype == LTG_GETFLAG)
local function gettingFlag(self)
	local l = self.Lineage
	return l ~= nil and l.ctf ~= nil and l.ctf.ltgtype == "getflag" and Q3NPC.CTFActive ~= nil and Q3NPC.CTFActive()
end
-- BotWantsToRetreat / BotWantsToChase (ai_dmq3.c), in Quake III's order: a flag carrier always retreats
-- (runs home) and never chases; an enemy flag carrier is always fought and chased; a bot getting the
-- flag keeps going for it (it fights on the move) and doesn't chase
-- BotBattleUseItems (in a fight and on a retreat only): the teleporter when hurt badly, but never with
-- the flag; the medkit when hurt
function ENT:BattleUseItems()
	local h, hp = self:GetHoldable(), self:Health()
	if (h == "teleporter" and hp < 40 and not carriesFlag(self)) or (h == "medkit" and hp < 60) then self:UseHoldable() end
end
function ENT:WantsToRetreat()
	if carriesFlag(self) or movingToOrder(self) then return true end
	if fearless(self) then return false end
	if IsValid(self.enemy) and carriesFlag(self.enemy) then return false end
	if gettingFlag(self) then return true end
	return self:BotAggression() < 50
end
function ENT:WantsToChase()
	if carriesFlag(self) or movingToOrder(self) then return false end
	if IsValid(self.enemy) and carriesFlag(self.enemy) then return true end
	if fearless(self) then return true end
	if gettingFlag(self) then return false end
	return self:BotAggression() > 50
end

---------------------------------------------------------------------------
-- Capture the Flag (ai_team.c BotTeamAI / BotCTFOrders, ai_dmq3.c BotCTFSeekGoals, ai_dmnet.c
-- BotGetLongTermGoal). A team's leader hands out orders 3 s after the flags' status or the team's size
-- changes: the team mates are sorted by how far they are from their own base, the nearest defend and
-- the farthest attack, in numbers that depend on which flags are away. On top of that every bot makes
-- its own decisions: a carrier rushes home, a bot that sees its team's carrier escorts it, with its own
-- flag gone it goes for the enemy base. What a bot is doing (bs->ltgtype) stays with it through its
-- respawns, as in Quake III.
---------------------------------------------------------------------------
local ctfTeams = {}
local function flagAway(f) return f:GetState() ~= Q3NPC.FLAG_BASE end
local function ctfSt(self)
	local l = self.Lineage
	if not l then
		self.ctfLocal = self.ctfLocal or {}
		return self.ctfLocal
	end
	l.ctf = l.ctf or {}
	return l.ctf
end
-- seconds from a team mate to a spot (BotSortTeamMatesByBaseTravelTime)
local function mateTravel(m, pos)
	local b = m.bot
	if IsValid(b) and b:IsPlayer() then m.lastPos = b:GetPos() end
	if IsValid(b) and not b:IsPlayer() and not b:GetDead() then
		m.lastPos = b:GetPos()
		local t = b:AASTravel(pos)
		if t then return t end
	end
	return (m.lastPos or pos):Distance(pos) / (320 * S)
end
local function giveOrder(m, kind, mate, now)
	if not (m and m.st) then return end -- (a player: told by chat in Quake III)
	local st = m.st
	st.ltgtype, st.ordered, st.teamgoal_time = kind, true, now + 600
	if kind == "accompany" then st.teammate, st.teammatevisible_time = mate, now end
	if kind == "defend" then st.defendaway_time = 0 end
end
-- BotCTFOrders: status 0 both flags home, 1 the team has the enemy flag, 2 the enemy has the team's, 3 both
local function ctfOrders(T, list, team, mine, theirs, status, now)
	local n = #list
	if n < 2 then return end
	for _, m in ipairs(list) do m.baseT = mateTravel(m, mine.BasePos) end
	table.sort(list, function(a, b) return a.baseT < b.baseT end)
	local carrier = theirs:GetState() == Q3NPC.FLAG_TAKEN and theirs:GetCarrier() or nil
	local function isCarrier(m) return carrier ~= nil and m.bot == carrier end
	local function count(f, max) return math.min(math.floor(n * f + 0.5), max) end
	local function first(k, kind, mate) for i = 1, k do if list[i] and not isCarrier(list[i]) then giveOrder(list[i], kind, mate, now) end end end
	local function last(k, kind, mate) for i = 1, k do local m = list[n - i + 1] if m and not isCarrier(m) then giveOrder(m, kind, mate, now) end end end
	local agg = T.aggressive
	if status == 0 then
		if n == 2 then giveOrder(list[1], "defend", nil, now) giveOrder(list[2], "getflag", nil, now)
		elseif n == 3 then
			giveOrder(list[1], "defend", nil, now) giveOrder(list[2], agg and "getflag" or "defend", nil, now) giveOrder(list[3], "getflag", nil, now)
		elseif agg then first(count(0.4, 4), "defend") last(count(0.5, 5), "getflag")
		else first(count(0.5, 5), "defend") last(count(0.4, 4), "getflag") end
	elseif status == 1 then
		if n <= 3 then
			for _, m in ipairs(list) do if not isCarrier(m) then giveOrder(m, "defend", nil, now) end end
		else
			first(count(0.6, 6), "defend")
			if carrier then last(count(0.3, 3), "accompany", carrier) else last(count(0.3, 3), "getflag") end
		end
	elseif status == 2 then
		if n == 2 then giveOrder(list[1], agg and "getflag" or "defend", nil, now) giveOrder(list[2], "getflag", nil, now)
		elseif n == 3 then giveOrder(list[1], "defend", nil, now) giveOrder(list[2], "getflag", nil, now) giveOrder(list[3], "getflag", nil, now)
		elseif agg then first(count(0.2, 2), "defend") last(count(0.7, 7), "getflag")
		else first(count(0.3, 3), "defend") last(count(0.7, 6), "getflag") end
	else
		if n == 2 then
			for _, m in ipairs(list) do if not isCarrier(m) then giveOrder(m, "getflag", nil, now) end end
		elseif n == 3 then
			local a = isCarrier(list[1]) and list[2] or list[1]
			local b = isCarrier(list[3]) and list[2] or list[3]
			if carrier then giveOrder(a, "accompany", carrier, now) else giveOrder(a, "getflag", nil, now) end
			giveOrder(b, "getflag", nil, now)
		else
			if carrier then first(count(0.4, 4), "accompany", carrier) else first(count(0.4, 4), "getflag") end
			last(count(0.5, 5), "getflag")
		end
	end
end
-- wp1_team: Team leader (ai_team.c BotTeamAI / BotValidTeamLeader / FindHumanTeamLeader, ai_main.c
-- BotTeamLeader, ai_cmd.c BotMatch_StartTeamLeaderShip / BotMatch_WhoIsTeamLeader). Each bot has its own
-- idea of who leads (bs->teamleader: a bot's lineage or a player); it holds while that one is in the game
-- (a dead leader stays leader; a bot leader that is removed, or a player leaving the team, ends it).
-- Without a leader: the first player on the team leads at once (FindHumanTeamLeader) and a bot that has
-- no order defends the base (BotVoiceChat_Defend); else a bot in the game for less than 10 s asks who
-- leads after 5 - 15 s (a bot leader answers) and takes the lead 8 - 18 s after asking, one in the game
-- longer takes it after 5 - 15 s; the first to take it tells the team ("iamteamleader"). A player who
-- gives a team mate an order with the Bot Commander claims the lead (Q3NPC.TeamLeaderClaim, "I'm the
-- leader"). Only a bot leader hands out orders, and only under a bot leader do the others wait for them.
local teamIter = player.Iterator or function() return ipairs(player.GetAll()) end
local function validLeader(T, team, key)
	if key == nil then return false end
	if isentity(key) then return IsValid(key) and key:IsPlayer() and Q3NPC.PlayerTeam(key) == team end
	-- (a bot: the one that told this team it leads, still on it)
	return T.leaderKey == key and not key.cancelled and T.members[key] ~= nil
end
-- the per-bot part of BotTeamAI; true when this bot is the team leader
local function botTeamAI(self, st, T, team, now, ctf)
	st.entergame_time = st.entergame_time or now
	if not validLeader(T, team, st.teamleader) then
		st.teamleader = nil
		for _, pl in teamIter() do
			if Q3NPC.PlayerTeam(pl) == team then
				st.teamleader = pl
				-- (not yet ordered to do anything: on defense, BotSetLastOrderedTask / BotVoiceChat_Defend)
				if ctf and not (st.ordered and st.ltgtype) then
					st.ltgtype, st.ordered, st.teamgoal_time, st.defendaway_time = "defend", true, now + 600, 0
				end
				break
			end
		end
		if not st.teamleader then
			local ask, become = st.askteamleader_time or 0, st.becometeamleader_time or 0
			if ask == 0 and become == 0 then
				if st.entergame_time + 10 > now then ask = now + 5 + random() * 10 else become = now + 5 + random() * 10 end
			end
			if ask ~= 0 and ask < now then
				-- "whoisteamleader": a bot leader answers "I'm the team leader"
				ask, become = 0, now + 8 + random() * 10
				local L = T.leaderKey
				local lm = L and T.members[L]
				if lm and lm.st and lm.st.teamleader == L then st.teamleader = L end
			end
			local l = self.Lineage
			if not st.teamleader and become ~= 0 and become < now and l then
				-- "iamteamleader": the team takes this bot as leader (its own count of team mates starts
				-- at none: orders follow soon)
				become = 0
				T.leaderKey, T.n = l, -1
				for _, m in pairs(T.members) do if m.st then m.st.teamleader = l end end
				st.teamleader = l
			end
			st.askteamleader_time, st.becometeamleader_time = ask, become
			if not st.teamleader then
				st.botTeamLeader = false
				return false
			end
		end
	end
	st.askteamleader_time, st.becometeamleader_time = 0, 0
	st.botTeamLeader = not isentity(st.teamleader)
	return st.teamleader == self.Lineage
end
-- only a bot leader gives orders; the team mates it counts and sorts are the bots and the players on the
-- team (BotNumTeamMates / BotSortTeamMates*: every client on the team)
local function teamOrdersList(T, team, list)
	local L = T.leaderKey
	local lm = L and T.members[L]
	if not (lm and lm.st and lm.st.teamleader == L) then return false end
	T.humans = T.humans or setmetatable({}, { __mode = "k" })
	for _, pl in teamIter() do
		if Q3NPC.PlayerTeam(pl) == team then
			local h = T.humans[pl]
			if not h then h = { lineage = pl, bot = pl, seq = pl:EntIndex() - 10000 } T.humans[pl] = h end
			list[#list + 1] = h
		end
	end
	return true
end
local function ctfTeamAI(self, st, team, mine, theirs, now)
	local T = ctfTeams[team]
	if not T then
		-- (who leads: botTeamAI)
		T = { members = {}, lastCap = now, aggressive = false, n = 0, status = -1 }
		ctfTeams[team] = T
	end
	local l = self.Lineage
	if l then
		local m = T.members[l]
		if not m then m = { lineage = l } T.members[l] = m end
		m.bot, m.st = self, st
	end
	if T.t == now then return T end
	T.t = now
	local list = {}
	for ml, m in pairs(T.members) do
		local alive = IsValid(m.bot) and m.bot.Lineage == ml and m.bot:GetQ3Team() == team
		-- (a respawn: the old body hands the lineage over before the new bot registers (up to a second or two); a client that
		-- dies and comes back stays in the game, so is not dropped for a moment, which cost its team the leader)
		if alive or ml.pending then m.seenT = T.t end
		if ml.cancelled or not (alive or ml.pending or (m.seenT or 0) > T.t - 2) then T.members[ml] = nil else list[#list + 1] = m end
	end
	if #list == 0 then ctfTeams[team] = nil return T end
	if not teamOrdersList(T, team, list) then return T end
	local status = (flagAway(mine) and 2 or 0) + (flagAway(theirs) and 1 or 0)
	if #list ~= T.n or status ~= T.status then T.orderAt, T.n, T.status = now, #list, status end
	-- (a change in either flag's state or carrier: compared as they are, no strings built every tick)
	local ms, mc, ts, tc = mine:GetState(), mine:GetCarrier(), theirs:GetState(), theirs:GetCarrier()
	if not T.flagSeen or ms ~= T.fsM or mc ~= T.fcM or ts ~= T.fsT or tc ~= T.fcT then
		if T.flagSeen then
			T.orderAt = now
			if IsValid(mc) or IsValid(tc) then T.lastCap = now end
		end
		T.flagSeen, T.fsM, T.fcM, T.fsT, T.fcT = true, ms, mc, ts, tc
	end
	-- no capture for 4 minutes: maybe another strategy
	local score = GetGlobal2Int("Q3CTFRed", 0) + GetGlobal2Int("Q3CTFBlue", 0)
	if score ~= T.score then T.score, T.lastCap = score, now end
	if T.lastCap < now - 240 then
		T.lastCap = now
		if random() < 0.4 then T.aggressive, T.orderAt = not T.aggressive, now end
	end
	if T.orderAt and T.orderAt < now - 3 then
		T.orderAt = nil
		ctfOrders(T, list, team, mine, theirs, status, now)
	end
	return T
end
-- BotTeamFlagCarrierVisible
local function teamCarrierVisible(self, theirs)
	if theirs:GetState() ~= Q3NPC.FLAG_TAKEN then return nil end
	local c = theirs:GetCarrier()
	if not IsValid(c) or c == self or not Q3NPC.IsAlly(self, c) then return nil end
	if self:EntityVisible(c, 360) <= 0 then return nil end
	return c
end
local function accompany(st, c, now)
	st.arrive_time = 0
	st.ordered, st.teammate, st.teammatevisible_time = false, c, now
	st.teamgoal_time, st.ltgtype, st.owndecision_time = now + 600, "accompany", now + 5
end
-- BotCTFSeekGoals
local function ctfSeek(self, st, T, mine, theirs, now)
	if theirs:GetState() == Q3NPC.FLAG_TAKEN and theirs:GetCarrier() == self then
		if st.ltgtype ~= "rushbase" then
			st.ltgtype, st.teamgoal_time, st.rushbaseaway_time, st.ordered = "rushbase", now + 120, 0, false
		elseif (st.rushbaseaway_time or 0) > now and not flagAway(mine) then
			st.rushbaseaway_time = 0 -- (the flag is back)
		end
		return
	end
	if st.ltgtype == "accompany" and not st.ordered then
		if not (IsValid(st.teammate) and carriesFlag(st.teammate)) then st.ltgtype = nil end
	end
	local status = (flagAway(mine) and 2 or 0) + (flagAway(theirs) and 1 or 0)
	local own = (st.owndecision_time or 0) < now
	if status == 1 then
		if own and st.ltgtype ~= "defend" then
			local c = teamCarrierVisible(self, theirs)
			if c and (st.ltgtype ~= "accompany" or st.teammate ~= c) then accompany(st, c, now) end
		end
		return
	elseif status == 2 then
		if own and st.ltgtype ~= "getflag" and st.ltgtype ~= "returnflag" and st.ltgtype ~= "accompany" then
			st.ordered = false
			st.ltgtype = random() < 0.5 and "getflag" or "returnflag"
			st.teamgoal_time, st.owndecision_time = now + 600, now + 5
		end
		return
	elseif status == 3 then
		if own and st.ltgtype ~= "returnflag" and st.ltgtype ~= "accompany" then
			local c = teamCarrierVisible(self, theirs)
			if c then
				accompany(st, c, now)
			else
				st.ordered, st.ltgtype, st.teamgoal_time, st.owndecision_time = false, "returnflag", now + 180, now + 5
			end
		end
		return
	end
	-- (with a bot as team leader: wait for its orders, BotTeamLeader)
	if st.botTeamLeader then return end
	if st.ltgtype then return end
	if not own or (st.ctfroam_time or 0) > now then return end
	if self:BotAggression() < 50 then return end
	local rnd = random()
	st.ordered = false
	if rnd < 0.4 then
		st.ltgtype, st.teamgoal_time = "getflag", now + 600
	elseif rnd < 0.7 then
		st.ltgtype, st.teamgoal_time, st.defendaway_time = "defend", now + 600, 0
	else
		st.ltgtype, st.ctfroam_time = nil, now + 60
	end
	st.owndecision_time = now + 5
end

-- what the bot is doing for its team (for the tests' log)
function ENT:CTFRole() return ctfSt(self).ltgtype or "-" end

local function touching(self, pos)
	local d = pos - self:GetPos()
	return d:Length2DSqr() < sq(40 * S) and math.abs(d.z) < 64 * S
end
-- LTG_TEAMACCOMPANY: escorting a team mate: up to it, then in formation 3.5 m around it; given up when
-- its time is over or the mate has been out of sight for 60 s
local function accompanyGoal(self, st, now)
	local my = self:GetPos()
	local function goal(pos, kind) return { pos = pos, timeout = now + 2, ctf = kind } end
	if (st.teamgoal_time or 0) < now then st.ltgtype = nil end
	local mate = st.teammate
	if not IsValid(mate) or entDead(mate) then
		st.ltgtype = nil
		return nil
	end
	st.teamgoalPos = mate:GetPos() -- (where the mate is, seen or not)
	if self:EntityVisible(mate, 360) > 0 then
		st.teammatevisible_time = now
		if my:DistToSqr(st.teamgoalPos) < sq(3.5 * 32 * S) then
			-- in formation: out of the mate's way when it walks into the bot, a duck now and then, a
			-- gesture on arriving and once in a while, a look at the mate for 2 s and then around
			local dm = my - st.teamgoalPos
			if math.abs(dm.x) < 34 * S and math.abs(dm.y) < 34 * S and math.abs(dm.z) < 60 * S then
				local fwd = entAngles(mate):Forward()
				fwd.z = 0
				fwd:Normalize()
				local away = dm:GetNormalized()
				if fwd:Dot(away) > 0.7 then self:MoveInDirection(away, false, true) end
			end
			self:PostCrouch(now)
			local arrive = st.arrive_time or 0
			if arrive < now - 2 then
				if arrive == 0 then
					self:Gesture()
					st.arrive_time = now
					arrive = now
				elseif self.attackcrouch_time > now then
					self.duckT = now + 0.25
				elseif random() < self.thinktime * 0.05 then
					self:Gesture()
				end
			end
			if arrive > now - 2 then
				local dir = st.teamgoalPos - my
				if dir:LengthSqr() > 1 then
					local ang = dir:Angle()
					self.ideal = Angle(AngleDifference(ang.p, 0), ang.y, 0)
				end
			elseif random() < self.thinktime * 0.8 then
				self:RoamView()
			end
			local g = goal(my, "accompany")
			g.hold = true
			return g
		end
	end
	if (st.teammatevisible_time or 0) < now - 60 then
		st.ltgtype = nil
		st.teammatevisible_time = now
	end
	return goal(st.teamgoalPos or mate:GetPos(), "accompany")
end

-- BotTeamOrders (team deathmatch, no flags): 5 s after the team's size changes, and every 2 minutes, the
-- team mates are paired up: the second of a pair (the third too in a team of five) escorts the first
local tdmTeams = {}
local function tdmTeamAI(self, st, team, now)
	local T = tdmTeams[team]
	if not T then
		T = { members = {}, n = 0 }
		tdmTeams[team] = T
	end
	local l = self.Lineage
	if l then
		local m = T.members[l]
		if not m then
			T.seq = (T.seq or 0) + 1
			m = { lineage = l, seq = T.seq }
			T.members[l] = m
		end
		m.bot, m.st = self, st
	end
	-- (the mate it was told to escort, in its body of now)
	local lead = st.tdmLead and T.members[st.tdmLead]
	if lead and IsValid(lead.bot) and not entDead(lead.bot) then st.teammate = lead.bot end
	if T.t == now then return end
	T.t = now
	local list = {}
	for ml, m in pairs(T.members) do
		local alive = IsValid(m.bot) and m.bot.Lineage == ml and m.bot:GetQ3Team() == team
		-- (a respawn: the old body hands the lineage over before the new bot registers (up to a second or two); a client that
		-- dies and comes back stays in the game, so is not dropped for a moment, which cost its team the leader)
		if alive or ml.pending then m.seenT = T.t end
		if ml.cancelled or not (alive or ml.pending or (m.seenT or 0) > T.t - 2) then T.members[ml] = nil else list[#list + 1] = m end
	end
	if #list == 0 then tdmTeams[team] = nil return end
	if not teamOrdersList(T, team, list) then return end
	if #list ~= T.n then T.n, T.orderAt = #list, now end
	if not (T.orderAt and T.orderAt < now - 5) then return end
	T.orderAt = now + 120
	table.sort(list, function(x, y) return x.seq < y.seq end)
	local function group(first, size)
		local head = list[first]
		for k = first + 1, first + size - 1 do
			local m = list[k]
			if m and m.st and head then
				local ms = m.st
				ms.ltgtype, ms.ordered, ms.teamgoal_time = "accompany", true, now + 600
				ms.tdmLead, ms.teammate, ms.teammatevisible_time, ms.arrive_time = head.lineage, head.bot, now, 0
			end
		end
	end
	local n = #list
	if n == 3 then
		group(1, 2)
	elseif n == 4 then
		group(1, 2) group(3, 2)
	elseif n == 5 then
		group(1, 2) group(3, 3)
	elseif n > 5 and n <= 10 then
		for g = 0, math.floor(n / 2) - 1 do group(g * 2 + 1, 2) end
	end
end

-- ai_cmd.c BotMatch_StartTeamLeaderShip: a player on the team claims the lead (an order given with the
-- Bot Commander stands for Quake III's "I'm the leader" chat): every bot of the team takes it as leader
function Q3NPC.TeamLeaderClaim(pl)
	if not IsValid(pl) then return end
	local team = Q3NPC.PlayerTeam(pl)
	if team ~= Q3NPC.TEAM_RED and team ~= Q3NPC.TEAM_BLUE then return end
	local function tell(T)
		if not T then return end
		for _, m in pairs(T.members) do
			local st = m.st
			if st then st.teamleader, st.askteamleader_time, st.becometeamleader_time, st.botTeamLeader = pl, 0, 0, false end
		end
	end
	tell(ctfTeams[team])
	tell(tdmTeams[team])
end
-- BotDeathmatchAI runs BotTeamAI every frame: who leads (the orders go with the team goal, CTFGoal)
function ENT:BotTeamAI()
	local team = self:GetQ3Team()
	if team ~= Q3NPC.TEAM_RED and team ~= Q3NPC.TEAM_BLUE then return end
	local l = self.Lineage
	if not l then return end
	local ctf = Q3NPC.CTFActive ~= nil and Q3NPC.CTFActive()
	local T = (ctf and ctfTeams or tdmTeams)[team]
	if not (T and T.members[l]) then return end
	botTeamAI(self, ctfSt(self), T, team, CurTime(), ctf)
end

-- the team goal (BotGetLongTermGoal), or nil: item goals
function ENT:CTFGoal(retreat)
	if not (Q3NPC.CTFActive and Q3NPC.CTFActive()) then
		-- team deathmatch: only the escort order
		local tm = self:GetQ3Team()
		if tm ~= Q3NPC.TEAM_RED and tm ~= Q3NPC.TEAM_BLUE then return nil end
		local tnow = CurTime()
		local tst = ctfSt(self)
		tdmTeamAI(self, tst, tm, tnow)
		if tst.ltgtype ~= "accompany" then tst.ltgtype = nil end
		-- (the mate is dead: the order stands, on with it when the mate is back)
		if tst.ltgtype == "accompany" and not retreat and IsValid(tst.teammate) and not entDead(tst.teammate) then
			return accompanyGoal(self, tst, tnow)
		end
		return nil
	end
	local team = self:GetQ3Team()
	if team ~= Q3NPC.TEAM_RED and team ~= Q3NPC.TEAM_BLUE then return nil end
	local other = team == Q3NPC.TEAM_RED and Q3NPC.TEAM_BLUE or Q3NPC.TEAM_RED
	local mine, theirs = Q3NPC.CTFFlag(team), Q3NPC.CTFFlag(other)
	local now = CurTime()
	local st = ctfSt(self)
	local T = ctfTeamAI(self, st, team, mine, theirs, now)
	if retreat then
		-- BotCTFRetreatGoals: only the carrier's rush home
		if theirs:GetState() == Q3NPC.FLAG_TAKEN and theirs:GetCarrier() == self and st.ltgtype ~= "rushbase" then
			st.ltgtype, st.teamgoal_time, st.rushbaseaway_time, st.ordered = "rushbase", now + 120, 0, false
		end
	else
		ctfSeek(self, st, T, mine, theirs, now)
	end
	local function goal(pos, kind) return { pos = pos, timeout = now + 2, ctf = kind } end
	local lt = st.ltgtype
	local my = self:GetPos()
	-- escorting the carrier: up to it while it is in sight, then keeping 3.5 m; given up after 60 s unseen
	if lt == "accompany" and not retreat then return accompanyGoal(self, st, now) end
	-- defending the base: to the flag, then 3 - 6 s away on item goals, and straight back when that
	-- takes it more than 3.5 s from the flag
	if lt == "defend" then
		local t = self:AASTravel(mine.BasePos)
		if t == false then t = my:Distance(mine.BasePos) / (320 * S) end
		if t and t > (st.defendaway_range or 3.5) then st.defendaway_time = 0 end
	end
	if lt == "defend" and not retreat and (st.defendaway_time or 0) < now then
		if (st.teamgoal_time or 0) < now then st.ltgtype = nil end
		if my:DistToSqr(mine.BasePos) < sq(70 * S) then
			st.defendaway_time = now + 3 + 3 * random()
			st.defendaway_range = self:WellArmed() and 1 or 3.5 -- (travel time 100 / 350)
		end
		return goal(mine.BasePos, "defend")
	end
	-- to the enemy flag's stand
	if lt == "getflag" then
		if touching(self, theirs.BasePos) then st.ltgtype = nil end -- (there: it has the flag now, or the flag is gone)
		if (st.teamgoal_time or 0) < now then st.ltgtype = nil end
		return goal(theirs.BasePos, "getflag")
	end
	-- home with the flag; with its own flag gone it can't capture: 5 - 15 s around the base on item goals
	if lt == "rushbase" and (st.rushbaseaway_time or 0) < now then
		local carrying = theirs:GetState() == Q3NPC.FLAG_TAKEN and theirs:GetCarrier() == self
		if not carrying then st.ltgtype = nil end
		if (st.teamgoal_time or 0) < now then st.ltgtype = nil end
		if touching(self, mine.BasePos) then
			if carrying and flagAway(mine) then st.rushbaseaway_time = now + 5 + 10 * random() else st.ltgtype = nil end
		end
		return goal(mine.BasePos, "rushbase")
	end
	-- its own flag is gone: to the enemy base, where the carrier is headed (LTG_RETURNFLAG)
	if lt == "returnflag" then
		if touching(self, theirs.BasePos) then st.ltgtype = nil end
		if (st.teamgoal_time or 0) < now then st.ltgtype = nil end
		return goal(theirs.BasePos, "returnflag")
	end
	return nil
end
-- BotNearbyGoal's range in seconds: short for a carrier, wide for a defender
function ENT:NearbyRange(retreat)
	if carriesFlag(self) then return 0.5 end
	if not retreat and Q3NPC.CTFActive and Q3NPC.CTFActive() and ctfSt(self).ltgtype == "defend" then return 4 end
	return 1.5
end

-- trap_BotChooseBestFightWeapon with botfiles/fw_weap.c weights
local defaultWeights = { gauntlet = 10, shotgun = 250, machinegun = 30, grenadelauncher = 40, rocketlauncher = 100,
	railgun = 70, bfg10k = 95, lightning = 80, plasmagun = 175 }

function ENT:BestWeapon()
	local ww = self.Profile.weaponweights
	local best, bestW = 1, -1
	for i = 1, 9 do
		if self:HasWeapon(i) and self:HasAmmo(i) then
			local w = W[i]
			local weight = ww[w.weightKey] or defaultWeights[w.weightKey] or 10
			if i == Q3NPC.WP_LIGHTNING and (self.ENEMY_HORIZONTAL_DIST or 0) > 768 then weight = math.floor(weight * 0.1) end
			if weight > bestW then best, bestW = i, weight end
		end
	end
	return best
end

function ENT:ChooseWeapon()
	if self.weaponState ~= "ready" then return end
	local best = self:BestWeapon()
	if best ~= self.weapon then
		self.weaponchange_time = CurTime()
		self:Q3SelectWeapon(best)
	end
end

---------------------------------------------------------------------------
-- enemies
---------------------------------------------------------------------------
-- BotEntityVisible (fog and water ignored)
local SIGHT_MASK = bit.bor(CONTENTS_SOLID, CONTENTS_MOVEABLE, CONTENTS_OPAQUE, CONTENTS_MONSTER)
-- (one trace input and output and one end point, refilled, and the geometry in numbers: three traces
-- with new tables and ~20 new vectors per look were most of the AI's garbage with 50 bots)
local visEnd, visOut, visEye = Vector(), {}, Vector()
local visIn = { endpos = visEnd, output = visOut }
-- (the sight traces of one bot towards one entity, remembered for the server tick with the exact points
-- they ran between: a battle node checks its enemy and BotAimAtEnemy checks it again in the same frame.
-- Nothing in the world moves between two calls in one tick; any change of either point traces again.)
local tickCount = engine.TickCount
local function visCached(self, ent, tick, ex, ey, ez, mx, my, mz, nz, xz, q3)
	local c = self.q3visCache
	if c and c.ent == ent and c.tick == tick and c.ex == ex and c.ey == ey and c.ez == ez and c.mx == mx and c.my == my
		and c.mz == mz and c.nz == nz and c.xz == xz and c.q3 == q3 then return c.res end
	return nil
end
local function visRemember(self, ent, tick, ex, ey, ez, mx, my, mz, nz, xz, q3, res)
	local c = self.q3visCache
	if not c then c = {} self.q3visCache = c end
	c.ent, c.tick, c.ex, c.ey, c.ez, c.mx, c.my, c.mz, c.nz, c.xz, c.q3, c.res = ent, tick, ex, ey, ez, mx, my, mz, nz, xz, q3, res
	return res
end
function ENT:EntityVisible(ent, fov)
	local eye = self:EyePosQ3Into(visEye)
	local ex, ey, ez = eye:Unpack()
	local px, py, pz = ent:GetPos():Unpack()
	local mins, maxs = ent:OBBMins(), ent:OBBMaxs()
	local nx, ny, nz = mins:Unpack()
	local xx, xy, xz = maxs:Unpack()
	local mx, my, mz = px + (nx + xx) * 0.5, py + (ny + xy) * 0.5, pz + (nz + xz) * 0.5
	-- the direction's angles (Vector:Angle)
	local dx, dy, dz = mx - ex, my - ey, mz - ez
	local yaw, pitch = 0, 0
	if dx == 0 and dy == 0 then
		pitch = dz > 0 and 270 or 90
	else
		yaw = math.deg(math.atan2(dy, dx))
		if yaw < 0 then yaw = yaw + 360 end
		pitch = math.deg(math.atan2(-dz, math.sqrt(dx * dx + dy * dy)))
		if pitch < 0 then pitch = pitch + 360 end
	end
	local view = self.view
	if not InFieldOfVisionNum(view.p, view.y, fov, pitch, yaw) then return 0 end
	-- (a Quake III map: its walls are the map pack's brush entities, which the sight mask went straight
	-- through, so bots saw and tracked their enemies across the whole map. There: the map's world only,
	-- as in Quake III, CONTENTS_SOLID | CONTENTS_PLAYERCLIP.)
	local q3 = Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()
	local tick = tickCount()
	local known = visCached(self, ent, tick, ex, ey, ez, mx, my, mz, nz, xz, q3)
	if known then return known end
	-- (a fully blocked result is remembered for 0.1 s per target while neither the eye nor the target's centre
	-- moved 16 units: one table per target, reused; the bot's think time is 0.1 s, so this only skips repeats)
	local now = CurTime()
	local blocked = self.q3blockedSight
	local ei = ent:EntIndex()
	local bc = blocked and blocked[ei]
	if bc and now - bc.t < 0.1 then
		local a, b, c2 = ex - bc.ex, ey - bc.ey, ez - bc.ez
		if a * a + b * b + c2 * c2 < 256 then
			a, b, c2 = mx - bc.mx, my - bc.my, mz - bc.mz
			if a * a + b * b + c2 * c2 < 256 then return 0 end
		end
	end
	visIn.start = eye
	for i = 1, 3 do
		-- the middle, then near the feet, then near the top
		local z = mz
		if i == 2 then z = mz + nz - (nz + xz) * 0.5 + 4 elseif i == 3 then z = mz + (xz - nz) * 0.5 - 4 end
		visEnd:SetUnpacked(mx, my, z)
		if q3 then
			visIn.mask, visIn.filter = MASK_SOLID_BRUSHONLY, nil
			Q3NPC.WorldTr(visIn)
		else
			-- (the engine only tests props and other non-brush solids when the mask asks for bodies too:
			-- bodies are in the mask and filtered out again, so props block the view; glass and grates don't)
			visIn.mask, visIn.filter = SIGHT_MASK, floorOnly
		end
		util.TraceLine(visIn)
		if not visOut.Hit then return visRemember(self, ent, tick, ex, ey, ez, mx, my, mz, nz, xz, q3, 1) end
	end
	if not blocked then blocked = {} self.q3blockedSight = blocked end
	bc = blocked[ei]
	if not bc then bc = {} blocked[ei] = bc end
	bc.t, bc.ex, bc.ey, bc.ez, bc.mx, bc.my, bc.mz = now, ex, ey, ez, mx, my, mz
	return visRemember(self, ent, tick, ex, ey, ez, mx, my, mz, nz, xz, q3, 0)
end

function ENT:Q3SetEnemy(ent, older)
	if self.enemy ~= ent then
		self.enemyTrackPos = nil
		self.enemyposition_time = 0
	end
	self.enemy = ent
	local now = CurTime()
	self.enemysight_time = older and now - 2 or now
	self.enemydeath_time = 0
	self.enemyvisible_time = now
	self.lastenemyorigin = entOrigin(ent)
end

function ENT:BotFindEnemy(curenemy)
	local alertness = C(self.char, "alertness", 0, 1)
	local hp = self:Health()
	local healthdecrease = (self.lasthealth or hp) > hp
	self.lasthealth = hp
	local my = entOrigin(self)
	local myx, myy, myz = my:Unpack()
	local cursq = 0
	if IsValid(curenemy) then cursq = (entOrigin(curenemy) - my):LengthSqr() else curenemy = nil end
	if curenemy and carriesFlag(curenemy) then return false end -- (BotFindEnemy: the flag carrier stays the enemy)
	local maxsq = sq((900 + alertness * 4000) * S)
	local easyfragger = C(self.char, "easy_fragger", 0, 1)
	local lt = Q3NPC.LastTeleportIn
	if lt and CurTime() - lt.t >= 3 then lt = nil end

	for _, ent in ipairs(Q3NPC.GetTargets()) do
		-- (the distance tests first: with an enemy, most bots are further away than it and are passed
		-- over before the costlier enemy test; the same checks, in another order)
		local d2
		if ent ~= curenemy and ent ~= self and IsValid(ent) and not entDead(ent) then
			local ox, oy, oz = entOriginXYZ(ent)
			local dx, dy, dz = ox - myx, oy - myy, oz - myz
			d2 = dx * dx + dy * dy + dz * dz
			if (curenemy and d2 > cursq and not carriesFlag(ent)) or d2 > maxsq then d2 = nil end
		end
		-- an invisible enemy that isn't shooting can't be seen (BotFindEnemy)
		if d2 and Q3NPC.IsEnemy(self, ent) and not (Q3NPC.IsInvisible(ent) and not entShooting(ent)) then
			local pass = (easyfragger < 0.5 and Q3NPC.EntityIsChatting(ent)) or (lt and lt.pos:DistToSqr(ent:GetPos()) < sq(70 * S))
			if not pass then
				local shooting = entShooting(ent)
				local f
				if not curenemy and (healthdecrease or shooting) then
					f = 360
				else
					local q = math.min(d2 / (S * S), 810 * 810)
					f = 90 + 90 - (90 - q / (810 * 9))
				end
				if self:EntityVisible(ent, f) > 0 then
					local skip = false
					if not curenemy and d2 > sq(100 * S) and not healthdecrease and not shooting then
						local away = (my - entOrigin(ent)):Angle()
						if not InFieldOfVision(entAngles(ent), 90, away) then
							self:UpdateBattleInventory(ent)
							if self:WantsToRetreat() then skip = true end
						end
					end
					if not skip then
						self:Q3SetEnemy(ent, curenemy ~= nil)
						return true
					end
				end
			end
		end
	end
	return false
end

function ENT:TrackEnemy()
	local e = self.enemy
	if not IsValid(e) then
		self.enemy = nil
		return
	end
	local now = CurTime()
	local o = entOrigin(e)
	if self.enemyTrackPos and now > self.enemyTrackTime then
		self.enemyVel = (o - self.enemyTrackPos) / (now - self.enemyTrackTime)
	end
	self.enemyVel = self.enemyVel or Vector()
	self.enemyTrackPos, self.enemyTrackTime = o, now
end

-- a kill (bot, player or NPC): like AINode_Battle_Fight, a second later the bot may stop for a
-- kill taunt. Remembered here because a gibbed victim is gone before that second is up.
function ENT:OnKilledEnemy(victim)
	self.lastKilled = victim
	self.lastKilledPos = IsValid(victim) and victim:GetPos() or nil
	self.killedenemy_time = CurTime()
	self.tauntAt = CurTime() + 1
	if Q3NPC.ChatNoteKill then Q3NPC.ChatNoteKill(self, victim) end -- (the name and means of death BotChat_Kill uses)
end

---------------------------------------------------------------------------
-- aiming (BotAimAtEnemy)
---------------------------------------------------------------------------
-- (constant offsets and trace inputs made once: the same values as the Vector(...) / { ... } built per call)
local AIM_UP8, AIM_DOWN20, AIM_UP1, AIM_DOWN64 = Vector(0, 0, 8 * S), Vector(0, 0, 20 * S), Vector(0, 0, 1), Vector(0, 0, 64 * S)
local aimHullTr = { mins = Vector(-4, -4, -4), maxs = Vector(4, 4, 4), mask = MASK_SHOT }
local aimPredTr, aimDownTr, aimGroundTr, aimBackTr, aimAtTr = {}, { mask = MASK_SHOT }, { mask = MASK_SHOT }, { mask = MASK_SHOT }, { mask = MASK_SHOT }
function ENT:BotAimAtEnemy()
	local enemy = self.enemy
	if not IsValid(enemy) then return end
	local now = CurTime()
	local char = self.char
	local aim_skill = C(char, "aim_skill", 0, 1)
	local aim_accuracy = C(char, "aim_accuracy", 0, 1)

	if aim_skill > 0.95 then
		local reactiontime = 0.5 * C(char, "reactiontime", 0, 1)
		if self.enemysight_time > now - reactiontime then return end
		if (self.teleport_time or 0) > now - reactiontime then return end
	end

	local w = W[self.weapon] or W[2]
	if w.accKey then aim_accuracy = C(char, w.accKey, 0, 1) end
	if w.skillKey then aim_skill = C(char, w.skillKey, 0, 1) end
	if aim_accuracy <= 0 then aim_accuracy = 0.0001 end
	-- if the enemy is invisible then shoot crappy most of the time (BotAimAtEnemy)
	if Q3NPC.IsInvisible and Q3NPC.IsInvisible(enemy) and random() > 0.1 then aim_accuracy = aim_accuracy * 0.4 end

	local origin = entOrigin(enemy)
	local enemyvelocity = self.enemyVel or Vector()
	if self.enemyposition_time < now then
		self.enemyposition_time = now + 0.5
		self.enemyvelocity = Vector(enemyvelocity)
		self.enemyorigin = Vector(origin)
	end
	if aim_skill < 0.9 then
		if (origin - self.enemyorigin):LengthSqr() > sq(48 * S) and self.enemyvelocity:Dot(enemyvelocity) < 0 then
			aim_accuracy = aim_accuracy * 0.7
		end
	end

	local my = entOrigin(self)
	local eye = self:EyePosQ3()
	local visible = self:EntityVisible(enemy, 360) > 0
	local best
	local speed = (w.botSpeed or 0) * S -- Q3 units per second -> scaled units, like the missiles
	if visible then
		best = origin + AIM_UP8
		local start = eye
		aimHullTr.start, aimHullTr.endpos, aimHullTr.filter = start, best, self
		local tr = util.TraceHull(aimHullTr)
		if tr.Fraction < 1 and tr.Entity ~= enemy then best.z = best.z + 16 * S end
		if speed > 0 then
			local dist = (best - my):Length()
			local moved = origin - self.enemyorigin
			if not (dist > 100 * S and moved:LengthSqr() < sq(32 * S)) then
				dist = (origin - my):Length()
				local t = dist / speed
				if aim_skill > 0.8 and self.weaponState == "ready" then
					-- "exact" prediction: follow the enemy's motion, including gravity
					-- (whole 0.1 s frames only, so none at close range; on the ground the prediction's friction
					-- slows the enemy from the second frame on: a runner a second away is led by 2/3 of its run)
					local frames = math.floor(dist / S * 10 / w.botSpeed)
					local grounded = (enemy.IsOnGround and enemy:IsOnGround()) or (Q3NPC.IsBot(enemy) and enemy.loco:IsOnGround())
					local p = Vector(origin)
					local vx, vy, vz = enemyvelocity.x, enemyvelocity.y, enemyvelocity.z
					for f = 1, frames do
						if grounded then
							if f > 1 then
								local sp = math.sqrt(vx * vx + vy * vy)
								if sp > 0 then
									local k = math.max(0, 1 - 0.1 * math.max(sp, 100 * S) / sp)
									vx, vy = vx * k, vy * k
								end
							end
							p.x, p.y = p.x + vx * 0.1, p.y + vy * 0.1
						else
							vz = vz - 800 * S * 0.1
							p.x, p.y, p.z = p.x + vx * 0.1, p.y + vy * 0.1, p.z + vz * 0.1
						end
					end
					-- (WorldTr may change the mask and filter: both set again every time)
					aimPredTr.start, aimPredTr.endpos, aimPredTr.filter, aimPredTr.mask = origin, p, enemy, MASK_SOLID_BRUSHONLY
					local g = util.TraceLine(Q3NPC.WorldTr(aimPredTr))
					best = g.HitPos
				elseif aim_skill > 0.4 then
					local d2 = Vector(enemyvelocity.x, enemyvelocity.y, 0)
					local s2 = d2:Length()
					if s2 > 0 then d2:Normalize() end
					best = origin + d2 * (t * s2)
				end
			end
		end
		-- aim at the ground in front of the enemy with splash weapons
		if aim_skill > 0.6 and w.botRadial then
			if origin.z < my.z + 16 * S then
				aimDownTr.start, aimDownTr.endpos, aimDownTr.filter = origin, origin - AIM_DOWN64, enemy
				local down = util.TraceLine(aimDownTr)
				local ground = Vector(best)
				if down.StartSolid then ground.z = origin.z - 16 * S else ground.z = down.HitPos.z - 8 * S end
				aimGroundTr.start, aimGroundTr.endpos, aimGroundTr.filter = eye, ground, self
				local t2 = util.TraceLine(aimGroundTr)
				if math.abs(t2.HitPos.z - ground.z) < 50 * S and t2.HitPos:DistToSqr(ground) < sq(60 * S) and t2.HitPos:DistToSqr(eye) > sq(100 * S) then
					aimBackTr.start, aimBackTr.endpos, aimBackTr.filter = t2.HitPos + AIM_UP1, origin, enemy
					local t3 = util.TraceLine(aimBackTr)
					if not t3.Hit then best = ground end
				end
			end
		end
		best = best + Vector(20 * crandom() * (1 - aim_accuracy), 20 * crandom() * (1 - aim_accuracy), 10 * crandom() * (1 - aim_accuracy)) * S
		aimAtTr.start, aimAtTr.endpos, aimAtTr.filter = eye, best, self
		local at = util.TraceLine(aimAtTr)
		self.aimtarget = at.HitPos
	else
		best = (self.lastenemyorigin or origin) + AIM_UP8
		-- prediction shots around corners (rocket launcher, grenade launcher, BFG): at the first spot on
		-- the enemy's way to the bot that the bot can see (BotPredictVisiblePosition)
		if aim_skill > 0.5 and (self.weapon == 4 or self.weapon == 5 or self.weapon == 9) then
			local target = self.lastenemyorigin and self:PredictVisiblePosition(self.lastenemyorigin, eye)
			if target and target:DistToSqr(eye) > sq(80 * S) then
				best = target - AIM_DOWN20
			end
			aim_accuracy = 1
		end
		self.aimtarget = best
	end

	local dir = best - eye
	if w.hitscan or w.beam then
		local dist = math.min(dir:Length() / S, 150)
		aim_accuracy = aim_accuracy * (0.6 + dist / 150 * 0.4)
	end
	if aim_accuracy < 0.8 then
		dir:Normalize()
		dir = dir + Vector(crandom(), crandom(), crandom()) * 0.3 * (1 - aim_accuracy)
	end
	local ang = dir:Angle()
	self.ideal = Angle(ang.p, ang.y, 0)
	self.idealViewSet = true
end

---------------------------------------------------------------------------
-- BotCheckAttack
---------------------------------------------------------------------------
function ENT:BotCheckAttack()
	local enemy = self.enemy
	if not IsValid(enemy) then return end
	local now = CurTime()
	local char = self.char
	local reactiontime = C(char, "reactiontime", 0, 1)
	if self.enemysight_time > now - reactiontime then self.atkStage = "reaction" return end
	if (self.teleport_time or 0) > now - reactiontime then self.atkStage = "teleported" return end
	if self.weaponchange_time > now - 0.1 then self.atkStage = "weapon change" return end
	if self.firethrottlewait_time > now then self.atkStage = "throttle" return end
	local firethrottle = C(char, "firethrottle", 0, 1)
	if self.firethrottleshoot_time < now then
		if random() > firethrottle then
			self.firethrottlewait_time = now + firethrottle
			self.firethrottleshoot_time = 0
		else
			self.firethrottleshoot_time = now + 1 - firethrottle
			self.firethrottlewait_time = 0
		end
	end

	local eye = self:EyePosQ3()
	local dir = self.aimtarget - eye
	if self.weapon == Q3NPC.WP_GAUNTLET and dir:LengthSqr() > sq(60 * S) then return end
	local fov = dir:LengthSqr() < sq(100 * S) and 120 or 50
	if not InFieldOfVision(self.view, fov, dir:Angle()) then self.atkStage = "fov" return end
	local bsp = util.TraceLine(Q3NPC.WorldTr({ start = eye, endpos = self.aimtarget, filter = self, mask = MASK_SOLID_BRUSHONLY }))
	if bsp.Fraction < 1 and bsp.Entity ~= enemy then self.atkStage = "wall" self.atkWall = bsp.Entity return end
	self.atkStage = "fire"

	local w = W[self.weapon]
	if not w then return end
	local forward = self.view:Forward()
	local start = eye - forward * 12 * S
	local tr = util.TraceHull({ start = start, endpos = eye + forward * 1000 * S, mins = Vector(-8, -8, -8), maxs = Vector(8, 8, 8),
		filter = self, mask = MASK_SHOT })
	if tr.Entity ~= enemy and Q3NPC.IsAlly(self, tr.Entity) then return end
	if tr.Entity ~= enemy and w.botRadial then
		local d = tr.Fraction * 1000
		if d < w.botRadius then
			local points = (w.botDamage - 0.5 * d) * 0.5
			if points > 0 then return end
		end
	end
	self.attackButton = true
end

---------------------------------------------------------------------------
-- BotAttackMove
---------------------------------------------------------------------------
function ENT:BotAttackMove()
	local now = CurTime()
	local enemy = self.enemy
	-- gauntlet only: straight at them, no strafing at a distance
	if berserk(self) and IsValid(enemy) then
		self:MoveToGoal(entOrigin(enemy))
		return
	end
	if self.attackchase_time > now then
		self:MoveToGoal(self.lastenemyorigin)
		return
	end
	local char = self.char
	local attack_skill = C(char, "attack_skill", 0, 1)
	local jumper = C(char, "jumper", 0, 1)
	local croucher = C(char, "croucher", 0, 1)
	if attack_skill < 0.2 then return end

	local forward = entOrigin(enemy) - entOrigin(self)
	local dist = forward:Length() / S
	forward:Normalize()
	local backward = -forward

	local movetype = "walk"
	if self.attackcrouch_time < now - 1 then
		if random() < jumper then
			movetype = "jump"
		elseif random() < croucher then
			self.attackcrouch_time = now + croucher * 5
		end
	end
	if self.attackcrouch_time > now then
		movetype = "crouch"
		self.duckT = now + 0.25 -- (held until the next think)
	end
	if movetype == "jump" then
		if self.attackjump_time > now then
			movetype = "walk"
		else
			self.attackjump_time = now + 1
		end
	end

	local attack_dist, attack_range = IDEAL_ATTACKDIST, 40
	if self.weapon == Q3NPC.WP_GAUNTLET then attack_dist, attack_range = 0, 0 end

	if attack_skill <= 0.4 then
		if dist > attack_dist + attack_range then
			if self:MoveInDirection(forward, movetype == "jump") then return end
		end
		if dist < attack_dist - attack_range then
			if self:MoveInDirection(backward, movetype == "jump") then return end
		end
		return
	end

	self.attackstrafe_time = self.attackstrafe_time + self.thinktime
	local strafechange_time = 0.4 + (1 - attack_skill) * 0.2
	if attack_skill > 0.7 then strafechange_time = strafechange_time + crandom() * 0.2 end
	if self.attackstrafe_time > strafechange_time then
		if random() > 0.935 then
			self.strafeRight = not self.strafeRight
			self.attackstrafe_time = 0
		end
	end

	for _ = 1, 2 do
		local hordir = Vector(forward.x, forward.y, 0)
		hordir:Normalize()
		local sideward = hordir:Cross(vec_up)
		if self.strafeRight then sideward = -sideward end
		if random() > 0.9 then
			sideward = sideward + backward
		else
			if dist > attack_dist + attack_range then
				sideward = sideward + forward
			elseif dist < attack_dist - attack_range then
				sideward = sideward + backward
			end
		end
		if self:MoveInDirection(sideward, movetype == "jump") then return end
		self.strafeRight = not self.strafeRight
		self.attackstrafe_time = 0
	end
end

---------------------------------------------------------------------------
-- common battle bookkeeping
---------------------------------------------------------------------------
-- BotPredictVisiblePosition: along the route from `origin` to the bot, the first reachability start or
-- end the bot's eye can see (20 steps at most); nil without route data or a route
local pvTr = { mask = MASK_SOLID_BRUSHONLY }
function ENT:PredictVisiblePosition(origin, eye)
	if not (Q3NPC.AASActive and Q3NPC.AASActive()) then return nil end
	local goalArea = self.aasArea or 0
	local area = Q3NPC.AASGoalArea(origin)
	if goalArea == 0 or area == 0 then return nil end
	local function sees(p)
		pvTr.start, pvTr.endpos, pvTr.mask, pvTr.filter = eye, p, MASK_SOLID_BRUSHONLY, nil
		return not util.TraceLine(Q3NPC.WorldTr(pvTr)).Hit
	end
	for _ = 1, 20 do
		if area == goalArea then break end
		local _, r = Q3NPC.AASNext(area, goalArea, false, false)
		if not r then return nil end
		if sees(r.from) then return r.from end
		if sees(r.to) then return r.to end
		if r.toArea == goalArea then return r.to end
		if not r.toArea or r.toArea == area then return nil end
		area = r.toArea
	end
	return nil
end

function ENT:UpdateLastEnemyOrigin()
	if not IsValid(self.enemy) then return end
	local o = entOrigin(self.enemy)
	local a = Q3NPC.AASActive and Q3NPC.AASActive()
	if a then
		-- (AINode_Battle_Fight: origin and area only where the enemy is in an area with reachabilities)
		local n = Q3MAP.AreaAt(a.world, o, false) or 0
		local ar = n ~= 0 and a.areas[n]
		if ar and ar.reach and #ar.reach > 0 then self.lastenemyorigin, self.lastenemyareanum = o, n end
		return
	end
	self.lastenemyorigin = o
end

local function tauntChance(self)
	if not Q3NPC.cv.chat:GetBool() then return false end
	local team = self:GetQ3Team()
	if team == Q3NPC.TEAM_RED or team == Q3NPC.TEAM_BLUE then return false end
	local now = CurTime()
	local mem = self.Lineage or self
	if (mem.lastchat_time or -100) > now - (Q3NPC.ChatInterval and Q3NPC.ChatInterval() or 25) then return false end
	if not self:OnGroundQ3() or (self.q3WaterLevel or 0) >= 2 then return false end
	for _, p in ipairs({ "quad", "haste", "invis", "regen", "flight" }) do
		if self:HasPowerup(p) then return false end
	end
	for _, ent in ipairs(Q3NPC.GetTargets()) do
		if ent ~= self and IsValid(ent) and not entDead(ent) and Q3NPC.IsEnemy(self, ent) and self:EntityVisible(ent, 360) > 0 then return false end
	end
	-- BotChat_Kill: random() > chat_kill means no chat (Q3 uses the characteristic directly)
	if not (Q3NPC.ChatFast and Q3NPC.ChatFast()) and random() >= C(self.char, "chat_kill", 0, 1) then return false end
	-- (the rest of BotChat_Kill and the line it will say: sv_q3chat.lua)
	if Q3NPC.BotChat_Kill then return Q3NPC.BotChat_Kill(self) end
	mem.lastchat_time = now
	return true
end
function ENT:TauntRoll() return tauntChance(self) end

-- BotGoForPowerups: a powerup is back (the respawn sound everyone hears): the powerups come off every
-- bot's avoid list and its item goal is chosen anew
local puAvail, puNext = setmetatable({}, { __mode = "k" }), 0
hook.Add("Think", "Q3NPC_PowerupRespawn", function()
	local now = CurTime()
	if now < puNext then return end
	puNext = now + 0.25
	local back = false
	for _, item in ipairs(itemList()) do
		local it = item.GetDef and item:GetDef()
		if it and it.kind == "powerup" and item.GetAvailable then
			local av = item:GetAvailable()
			if av and puAvail[item] == false then back = true end
			puAvail[item] = av
		end
	end
	if not back then return end
	for _, bot in ipairs(ents.FindByClass("q3npc_bot*")) do
		if bot.avoid then
			for item in pairs(bot.avoid) do
				local it = IsValid(item) and item.GetDef and item:GetDef()
				if it and it.kind == "powerup" and it.powerup ~= "flight" then bot.avoid[item] = nil end
			end
		end
		if bot.ltg and bot.ltg.item then bot.ltg.timeout = 0 end
	end
end)

---------------------------------------------------------------------------
-- AI nodes
---------------------------------------------------------------------------
function ENT:AINode_stand()
	local now = CurTime()
	-- BotChat_HitTalking: hurt while it types: a new line, BotChatTime more of standing
	if (self.lastframe_health or 0) > self:Health() and Q3NPC.BotChat_HitTalking and Q3NPC.BotChat_HitTalking(self) then
		self.standfindenemy_time = now + Q3NPC.CHAT_TIME + 0.1
		self.stand_time = now + Q3NPC.CHAT_TIME + 0.1
	end
	if now > (self.standfindenemy_time or 0) then
		if self:BotFindEnemy(nil) then return self:Enter("battle_fight") end
		self.standfindenemy_time = now + 1
	end
	if now > (self.stand_time or 0) then
		if Q3NPC.BotEnterChat then Q3NPC.BotEnterChat(self) end -- (done typing: it says the line)
		return self:Enter("seek_ltg")
	end
	local target = not self.chatNoLook and (IsValid(self.lastKilled) and entOrigin(self.lastKilled) or self.lastKilledPos)
	if target then
		local dir = target - self:EyePosQ3()
		self.ideal = Angle(dir:Angle().p, dir:Angle().y, 0)
	end
	return true
end

function ENT:EnterStand(t)
	self.stand_time = CurTime() + t
	self.standfindenemy_time = CurTime() + 1
	self:SetTorso(A.TORSO_GESTURE, true)
	self:PlayVoice("taunt")
	return self:Enter("stand")
end

function ENT:AINode_seek_ltg()
	local now = CurTime()
	self.enemy = nil -- (bs->enemy = -1: no enemy while seeking)
	if Q3NPC.BotChat_Random and Q3NPC.BotChat_Random(self) then return false end -- (it stands to chat)
	if self:BotFindEnemy(nil) then
		if self:WantsToRetreat() then
			return self:Enter("battle_retreat")
		end
		self.ltg = nil
		return self:Enter("battle_fight")
	end
	-- HL2 NPC mode: no item runs or roaming, it stays where it is until an enemy shows up (still
	-- going where a commander order sends it)
	if self.HL2Mode and not (self.order and self.order.type == "move") then
		self.ltg, self.nbg = nil, nil
		return true
	end
	if self.ltg and self.ltg.item and not goalValid(self, self.ltg) then self:ChooseWeapon() end -- (BotGetItemLongTermGoal: at the item)
	local g = self:LongTermGoal(false)
	-- (BotLongTermGoal said "stay": in formation by the flag carrier, at its camp spot)
	if g.hold then return true end
	if self.check_time < now and not (self.order and self.order.type == "move") then -- (a move order: no detours)
		self.check_time = now + 0.5
		self:WantsToCamp()
		local range = self:NearbyRange(false)
		local nbg = self:NearbyGoal(range)
		if nbg and (not self.ltg or nbg.item == nil or nbg.item ~= self.ltg.item) then
			self.nbg = nbg
			self.nbg.timeout = now + 4 + range
			return self:Enter("seek_nbg")
		end
	end
	-- (for 2 s after a kill: the gesture, on the move)
	if (self.killedenemy_time or 0) > now - 2 and random() < self.thinktime then self:Gesture() end
	-- (a door ahead that something has to open)
	if self:CheckActivate() then return self:Enter("seek_activate") end
	-- stuck on the way to a goal: avoid that item for a while and pick another
	if self:Stalled() then
		if IsValid(g.item) then self.avoid[g.item] = now + 10 end
		self.ltg, self.stallPos = nil, nil
		g = self:LongTermGoal(false)
	end
	self:MoveToGoal(g.pos)
	if self:SwimView() then
		-- (swimming: it looks where it swims)
	elseif self.platWaitT and now - self.platWaitT < 0.3 then
		-- (waiting for a platform: a look around now and then)
		if random() < self.thinktime * 0.8 then self:RoamView() end
	else
		self:MovementView(g.pos)
	end
	return true
end

---------------------------------------------------------------------------
-- activate goals (BotAIPredictObstacles, BotGetActivateGoal, AINode_Seek_ActivateEntity): a door on
-- the route that only opens when something fires it. The bot looks for what does: a button to walk
-- into, a button to shoot, a trigger to walk through (also through target_relay / target_delay
-- chains), goes there or shoots, and is back on its way when the door moves or 10 s are over.
---------------------------------------------------------------------------
local AREACONTENTS_MOVER = 1024
local function activateGoalFor(self, door)
	local w = Q3MAP.World
	local name = door.targetname
	if not (w and name) then return nil end
	local names = { [name] = true }
	for _ = 1, 3 do
		for _, e in ipairs(w.bsp and w.bsp.entities or {}) do
			if (e.classname == "target_relay" or e.classname == "target_delay") and e.target and names[e.target] and e.targetname then
				names[e.targetname] = true
			end
		end
	end
	local now = CurTime()
	for _, m in pairs(w.moverByModel or {}) do
		if IsValid(m) and m.class == "func_button" and m.target and names[m.target] and m.boxMins and m.boxMaxs then
			local c = (m.boxMins + m.boxMaxs) * 0.5
			return { door = door, button = m, shoot = m.shoot == true, target = c, pos = c, untilT = now + 10 }
		end
	end
	for _, t in ipairs(w.triggers or {}) do
		if t.class == "trigger_multiple" and t.ent and t.ent.target and names[t.ent.target] and t.center then
			return { door = door, pos = t.center, untilT = now + 10 }
		end
	end
	return nil
end
-- the areas the next steps of the route lead into: one inside a closed door that waits to be fired?
function ENT:CheckActivate()
	local now = CurTime()
	if self.activate or (self.activateNext or 0) > now then return false end
	self.activateNext = now + 1
	-- BotAIPredictObstacles (ai_dmq3.c 4538-4593): when the goal's area changes or every 6 s, the route from
	-- the bot's area predicted (AAS_PredictRoute: at most 100 areas or 10 s ahead) up to the first area
	-- inside a mover; a closed door there that something has to open: go for that, and the door's areas
	-- are out of routing meanwhile (BotGetActivateGoal 4282-4290, AAS_EnableRoutingArea)
	local aa = Q3NPC.AASActive and Q3NPC.AASActive()
	local w = Q3MAP and Q3MAP.World
	local goal, from = self.aasGoal, self.aasArea
	if not (aa and w and w.moverByModel and goal and goal ~= 0 and from and from ~= 0 and Q3NPC.AASPredictRoute) then return false end
	if self.predictGoal == goal and now - (self.predictT or 0) < 6 then return false end
	self.predictGoal, self.predictT = goal, now
	local canRJ = self.CanRocketJump and self:CanRocketJump() or false
	local inLiquid = bit.band(self.q3WaterType or 0, 8 + 16) ~= 0
	local stop, area = Q3NPC.AASPredictRoute(from, self:GetPos() + Q3_ORIGIN_UP, goal, canRJ, inLiquid, 100, 1000, AREACONTENTS_MOVER)
	local ar = stop == "contents" and aa.areas[area]
	if not ar then return false end
	local model = bit.band(bit.rshift(ar.contents, 24), 0xFF)
	local door = w.moverByModel[model]
	if not (IsValid(door) and door.class == "func_door" and door.targeted and (door.frac or 0) == 0) then return false end
	local g = activateGoalFor(self, door)
	if not g then return false end
	self.activate = g
	self.activateNext = now + 6
	local fa = aa.areas[from]
	if fa and fa.reach and #fa.reach > 0 and Q3NPC.AASDisableAreas then
		Q3NPC.AASDisableAreas(Q3NPC.AASMoverAreas(model), function()
			return IsValid(self) and self.activate == g and not self:GetDead() and IsValid(door) and (door.frac or 0) == 0
		end)
	end
	return true
end
local ACTIVATE_WEAPONS = { 2, 3, 8, 6, 7, 5, 9 } -- (BotSelectActivateWeapon's order)
function ENT:AINode_seek_activate()
	local now = CurTime()
	local act = self.activate
	if not act or not IsValid(act.door) or (act.door.frac or 0) > 0 or now > act.untilT then
		self.activate = nil
		return self:Enter("seek_ltg")
	end
	self.enemy = nil
	if self:BotFindEnemy(nil) then
		self.activate = nil
		if self:WantsToRetreat() then return self:Enter("battle_retreat") end
		self.ltg = nil
		return self:Enter("battle_fight")
	end
	if act.shoot then
		local eye = self:EyePosQ3()
		local tr = util.TraceLine({ start = eye, endpos = act.target, filter = self, mask = MASK_SHOT })
		if not tr.Hit or tr.Entity == act.button or tr.HitPos:DistToSqr(act.target) < sq(24 * S) then
			-- in sight: the first weapon of the list it has ammo for, the view on the button, fire
			for _, i in ipairs(ACTIVATE_WEAPONS) do
				if self:HasWeapon(i) and (self.inv.ammo[i] or 0) > 0 then
					if self.weapon ~= i then self:Q3SelectWeapon(i) end
					break
				end
			end
			local ang = (act.target - eye):Angle()
			local ideal = Angle(AngleDifference(ang.p, 0), ang.y, 0)
			self.ideal = ideal
			self.idealViewSet = true
			if InFieldOfVision(self.view, 20, ideal) then self.attackButton = true end
			return true
		end
	end
	self:MoveToGoal(act.pos)
	if not self:SwimView() then self:MovementView(act.pos) end
	return true
end

function ENT:AINode_seek_nbg()
	self.enemy = nil -- (bs->enemy = -1)
	if self:BotFindEnemy(nil) then
		if self:WantsToRetreat() then return self:Enter("battle_nbg") end
		return self:Enter("battle_fight")
	end
	if not goalValid(self, self.nbg) then
		self:ChooseWeapon()
		self.check_time = CurTime() + 0.05
		self.nbg = nil
		return self:Enter("seek_ltg")
	end
	self:MoveToGoal(self.nbg.pos)
	if not self:SwimView() then self:MovementView(self.nbg.pos) end
	return true
end

function ENT:AINode_battle_fight()
	local now = CurTime()
	local forced = self:AttackOrder()
	if not forced then self:BotFindEnemy(self.enemy) end
	local enemy = self.enemy
	if not IsValid(enemy) then
		self.enemy = nil
		return self:Enter("seek_ltg")
	end
	if self.enemydeath_time > 0 then
		if self.enemydeath_time < now - 1 then
			self.enemydeath_time = 0
			-- the kill taunt itself is handled in AIFrame (it must survive the victim being gibbed)
			self.enemy = nil
			self.ltg = nil
			return self:Enter("seek_ltg")
		end
	elseif entDead(enemy) then
		self.enemydeath_time = now
	end
	if enemy ~= forced and not Q3NPC.IsEnemy(self, enemy) and self.enemydeath_time == 0 then
		self.enemy = nil
		return self:Enter("seek_ltg")
	end
	-- an invisible enemy that isn't shooting: the bot loses track of it easily (AINode_Battle_Fight)
	if not forced and Q3NPC.IsInvisible and Q3NPC.IsInvisible(enemy) and not entShooting(enemy) and random() < 0.2 then
		self.enemy = nil
		return self:Enter("seek_ltg")
	end

	self:UpdateLastEnemyOrigin()
	self:UpdateBattleInventory(enemy)
	-- BotChat_HitNoDeath / BotChat_HitNoKill: hurt, or it hit someone: it may stop to chat
	if not forced and Q3NPC.BotChatFight and Q3NPC.BotChatFight(self) then return false end

	if self:EntityVisible(enemy, 360) <= 0 then
		if forced or self:WantsToChase() then return self:Enter("battle_chase") end
		return self:Enter("seek_ltg")
	end
	self.enemyvisible_time = now

	self:BattleUseItems()
	self:ChooseWeapon()
	-- holding a spot it was ordered to: stand and fight there instead of strafing away
	if not (self.order and self.order.type == "move") then self:BotAttackMove() end
	self:BotAimAtEnemy()
	self:BotCheckAttack()
	if not forced and self:WantsToRetreat() then
		self:Enter("battle_retreat")
	end
	return true
end

function ENT:AINode_battle_chase()
	local now = CurTime()
	local enemy = self.enemy
	if not IsValid(enemy) or entDead(enemy) then
		self.enemy = nil
		return self:Enter("seek_ltg")
	end
	if self:EntityVisible(enemy, 360) > 0 then return self:Enter("battle_fight") end
	if self:BotFindEnemy(nil) then return self:Enter("battle_fight") end
	if not self.lastenemyorigin then return self:Enter("seek_ltg") end
	-- (a Quake III map: no area where the enemy was last seen, no chase)
	local aasOn = Q3NPC.AASActive and Q3NPC.AASActive()
	if aasOn and (self.lastenemyareanum or 0) == 0 then return self:Enter("seek_ltg") end

	local goal = self.lastenemyorigin
	-- the chase goal: an 8 unit box at the spot, in the enemy's last area; touched: the enemy isn't there
	local cg = self.chaseGoal
	if not cg then cg = {} self.chaseGoal = cg end
	cg.pos, cg.origin, cg.area, cg.bx, cg.bz = goal, goal, aasOn and self.lastenemyareanum or nil, 8, 8
	if self:BotTouchingGoal(cg) then self.chase_time = 0 end
	-- last seen spot unreachable, or no progress towards it: give up the chase (Q3 has no area there)
	if (self.pathFailed or 0) > now - 0.3 or self:Stalled() then self.chase_time = 0 end
	if not self.chase_time or self.chase_time == 0 or self.chase_time < now - 10 then
		return self:Enter("seek_ltg")
	end
	if self.check_time < now then
		self.check_time = now + 1
		local nbg = self:NearbyGoal(1.5, cg) -- (the chase goal as the long-term goal)
		if nbg then
			self.nbg = nbg
			self.nbg.timeout = now + 0.1 * 150 + 1
			return self:Enter("battle_nbg")
		end
	end
	self:UpdateBattleInventory(enemy)
	self:MoveToGoal(goal)
	-- (in the area the enemy was last seen in: the chase is over)
	if aasOn and (self.aasArea or 0) ~= 0 and self.aasArea == self.lastenemyareanum then self.chase_time = 0 end
	if self:SwimView() then
		-- (swimming: it looks where it swims)
	elseif self.chase_time > now - 2 then
		self:BotAimAtEnemy()
	else
		self:MovementView(goal)
	end
	if self:WantsToRetreat() then
		self:Enter("battle_retreat")
	end
	return true
end

function ENT:AINode_battle_retreat()
	local now = CurTime()
	local enemy = self.enemy
	if not IsValid(enemy) or entDead(enemy) then
		self.enemy = nil
		return self:Enter("seek_ltg")
	end
	self:BotFindEnemy(enemy)
	enemy = self.enemy
	self:UpdateBattleInventory(enemy)
	if self:WantsToChase() then
		self.ltg = nil
		return self:Enter("battle_chase")
	end
	if self:EntityVisible(enemy, 360) > 0 then
		self.enemyvisible_time = now
		self:UpdateLastEnemyOrigin()
	end
	if self.enemyvisible_time < now - 4 then
		self.enemy = nil
		return self:Enter("seek_ltg")
	elseif self.enemyvisible_time < now then
		if self:BotFindEnemy(nil) then return self:Enter("battle_fight") end
	end
	local goal = self:LongTermGoal(true)
	if self.check_time < now and not (self.order and self.order.type == "move") then
		self.check_time = now + 1
		local range = self:NearbyRange(true)
		local nbg = self:NearbyGoal(range)
		if nbg then
			self.nbg = nbg
			self.nbg.timeout = now + range + 1
			return self:Enter("battle_nbg")
		end
	end
	self:BattleUseItems()
	self:MoveToGoal(goal.pos)
	self:ChooseWeapon()
	if self:SwimView() then
		-- (swimming: it looks where it swims)
	elseif C(self.char, "attack_skill", 0, 1) > 0.3 then
		self:BotAimAtEnemy()
	else
		self:MovementView(goal.pos)
	end
	self:BotCheckAttack()
	return true
end

function ENT:AINode_battle_nbg()
	local now = CurTime()
	local enemy = self.enemy
	if not IsValid(enemy) or entDead(enemy) then
		self.enemy = nil
		return self:Enter("seek_nbg")
	end
	if self:EntityVisible(enemy, 360) > 0 then
		self.enemyvisible_time = now
		self:UpdateLastEnemyOrigin()
	end
	if not goalValid(self, self.nbg) then
		self.nbg = nil
		if self.ltg and CurTime() <= self.ltg.timeout then return self:Enter("battle_retreat") end
		return self:Enter("battle_fight")
	end
	self:UpdateBattleInventory(enemy)
	self:MoveToGoal(self.nbg.pos)
	self:ChooseWeapon()
	if self:SwimView() then
		-- (swimming: it looks where it swims)
	elseif C(self.char, "attack_skill", 0, 1) > 0.3 then
		self:BotAimAtEnemy()
	else
		self:MovementView(self.nbg.pos)
	end
	self:BotCheckAttack()
	return true
end
