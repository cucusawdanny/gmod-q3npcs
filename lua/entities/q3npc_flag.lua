-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

if CLIENT and jit and jit.off then jit.off(true, true) end -- no JIT for this file (client only): on 64-bit GMod (LuaJIT 2.1) its trace churn made the draw code allocate far more
-- Quake III CTF flag (g_team.c), base class of q3npc_flag_red / q3npc_flag_blue.
-- At its base the flag spins and bobs like a Q3 item. Touched by the other colour it is taken (the
-- carrier wears it behind them, CG_TrailItem, with a team-coloured glow); a carrier who dies or leaves
-- drops it, and it returns home after 30 s or when a team mate touches it. Bringing the enemy flag to
-- your own flag while that is at its base captures: +1 for your team, the enemy flag goes home.
-- Red / blue bots and players who joined red / blue play it; hostile and friendly bots ignore flags.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "CTF Flag"
ENT.Author = "q3npcs"
ENT.Category = "Quake III Arena Map Objects"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.FlagTeam = 2 -- Q3NPC.TEAM_RED / TEAM_BLUE (subclasses)
ENT.FlagModel = "models/flags/r_flag.md3"

local S = Q3NPC and Q3NPC.SCALE or 1.2
local STATE_BASE, STATE_TAKEN, STATE_DROPPED = 0, 1, 2
local RETURN_TIME = 30 -- Team_DroppedFlagThink
local TOUCH_RADIUS = 36

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "State")
	self:NetworkVar("Entity", 0, "Carrier")
	self:NetworkVar("Vector", 0, "Home")
	self:NetworkVar("Float", 0, "SpawnTime")
end

-- the HUD reads each team's flag from globals (0 = no flag, else state + 1): it knows about flags
-- anywhere on the map, not only ones in view
local function publish(self, state)
	SetGlobal2Int("Q3CTFFlag" .. self.FlagTeam, state and (state + 1) or 0)
end

-- the team (2 red / 3 blue) of a player or bot, 0 for anyone not in red/blue play
function Q3NPC.EntTeam(ent)
	if not IsValid(ent) then return 0 end
	local t = 0
	if Q3NPC.IsBot(ent) then t = ent:GetQ3Team() elseif ent:IsPlayer() then t = Q3NPC.PlayerTeam(ent) end
	return (t == Q3NPC.TEAM_RED or t == Q3NPC.TEAM_BLUE) and t or 0
end

local function otherTeam(t) return t == Q3NPC.TEAM_RED and Q3NPC.TEAM_BLUE or Q3NPC.TEAM_RED end

-- the flag of a team (the newest one spawned), and the flag an entity is carrying
function Q3NPC.CTFFlag(team)
	local f = Q3NPC.CTFFlags and Q3NPC.CTFFlags[team]
	return IsValid(f) and f or nil
end
-- (called ~30 times a tick with 50 bots: no table made per call, the two teams unrolled)
function Q3NPC.CarriedFlag(ent)
	local flags = Q3NPC.CTFFlags
	if not flags then return nil end
	local f = flags[Q3NPC.TEAM_RED]
	if IsValid(f) and f:GetState() == STATE_TAKEN and f:GetCarrier() == ent then return f end
	f = flags[Q3NPC.TEAM_BLUE]
	if IsValid(f) and f:GetState() == STATE_TAKEN and f:GetCarrier() == ent then return f end
	return nil
end
-- both flags on the map: bots play CTF
function Q3NPC.CTFActive()
	return Q3NPC.CTFFlag(Q3NPC.TEAM_RED) ~= nil and Q3NPC.CTFFlag(Q3NPC.TEAM_BLUE) ~= nil
end
Q3NPC.FLAG_BASE, Q3NPC.FLAG_TAKEN, Q3NPC.FLAG_DROPPED = STATE_BASE, STATE_TAKEN, STATE_DROPPED

function ENT:Initialize()
	Q3NPC.CTFFlags = Q3NPC.CTFFlags or {}
	if SERVER then
		local old = Q3NPC.CTFFlags[self.FlagTeam]
		if IsValid(old) and old ~= self then old:Remove() end -- one flag per team, like a Q3 map
		self:SetModel("models/hunter/blocks/cube025x025x025.mdl")
		-- a frozen physics box the size of the drawn flag: something for the physgun to grab (it moves
		-- the flag's base); it blocks nothing (players, bots and shots go through)
		self:PhysicsInitBox(Vector(-10, -10, 0) * S, Vector(10, 10, 60) * S)
		self:SetCollisionBounds(Vector(-10, -10, 0) * S, Vector(10, 10, 60) * S) -- (traces check these first)
		self:EnableCustomCollisions(true) -- traces (the physgun's) hit the box, not the placeholder model
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetCollisionGroup(COLLISION_GROUP_WEAPON)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
		self:DrawShadow(false)
		self.BasePos = self.BasePos or self:GetPos()
		self.BaseAng = self.BaseAng or self:GetAngles()
		self:SetHome(self.BasePos)
		self:SetSpawnTime(CurTime())
		self:SetState(STATE_BASE)
		publish(self, STATE_BASE)
		self:NextThink(CurTime())
	end
	Q3NPC.CTFFlags[self.FlagTeam] = self
	if CLIENT then self:SetRenderBounds(Vector(-64, -64, -16) * S, Vector(64, 64, 96) * S) end
end

function ENT:OnRemove()
	if Q3NPC.CTFFlags and Q3NPC.CTFFlags[self.FlagTeam] == self then
		Q3NPC.CTFFlags[self.FlagTeam] = nil
		if SERVER then publish(self, nil) end
	end
end

if SERVER then
	function ENT:SpawnFunction(ply, tr, cls)
		if not tr.Hit then return end
		local ent = ents.Create(cls)
		ent:SetPos(tr.HitPos + tr.HitNormal * 2)
		ent:SetAngles(Angle(0, ply:EyeAngles().y + 180, 0))
		ent.BasePos = ent:GetPos()
		ent.BaseAng = ent:GetAngles()
		ent:Spawn()
		ent:Activate()
		return ent
	end

	-- Team_ReturnFlag / Team_ResetFlag: the flag disappears and respawns at home, growing from small to
	-- full size like a respawning Q3 item (ITEM_SCALEUP_TIME); it never travels across the map
	function ENT:ResetToBase()
		self.placed, self.fallTo, self.rideEnt, self.rideLast = nil, nil, nil, nil
		self:SetHome(self.BasePos)
		self:SetSpawnTime(CurTime())
		self:SetState(STATE_BASE)
		self:SetCarrier(NULL)
		self:SetPos(self.BasePos)
		publish(self, STATE_BASE)
	end
	function ENT:ReturnHome(byEnt)
		self:ResetToBase()
		Q3NPC.CTFEvent("return", self.FlagTeam, byEnt)
	end
	-- the base pad moved (physgun): the flag goes along at once if it's home
	function ENT:SetBase(pos)
		self.BasePos = pos
		self:SetHome(pos)
		if self:GetState() == STATE_BASE then self:SetPos(pos) end
	end

	-- a dropped flag in the void: out of the world, or inside a trigger_hurt / trigger_kill (a Source
	-- map's entity, or a Quake III map's brush trigger_hurt from the map pack). In Quake III such a flag
	-- returns at once (trigger_hurt on an item: G_FreeEntity / Team_ReturnFlag; CONTENTS_NODROP).
	local function inVoid(p)
		if not util.IsInWorld(p) then return true end
		if Q3NPC.InHazard and Q3NPC.InHazard(p) then return true end
		local world = Q3MAP and Q3MAP.World
		if world and world.ready and world.triggers and world.bsp and Q3MAP.ToQ3 and Q3MAP.PointInBrush then
			local x, y, z = Q3MAP.ToQ3(world, p)
			local bsp = world.bsp
			for _, t in ipairs(world.triggers) do
				local m = t.model
				if t.class == "trigger_hurt" and m and x >= m.mins[1] and x <= m.maxs[1] and y >= m.mins[2] and y <= m.maxs[2] and z >= m.mins[3] and z <= m.maxs[3] then
					for i = m.brush, m.brush + m.numBrushes - 1 do
						local b = bsp.brushes[i]
						if b and Q3MAP.PointInBrush(bsp, b, x, y, z, 0) then return true end
					end
				end
			end
		end
		return false
	end
	Q3NPC.CTFInVoid = inVoid

	-- Team_DropFlag
	function ENT:Drop(pos)
		self.placed = nil
		self:SetState(STATE_DROPPED)
		publish(self, STATE_DROPPED)
		self:SetCarrier(NULL)
		self.voidSince = nil
		self.rideEnt, self.rideLast, self.supAt = nil, nil, nil
		self.dropTime = CurTime()
		local tr = util.TraceLine(Q3NPC.WorldTr({ start = pos + Vector(0, 0, 32 * S), endpos = pos - Vector(0, 0, 4096), mask = MASK_SOLID_BRUSHONLY }))
		-- over the void (nothing under it), or dropped inside a hurt volume: home at once
		if not tr.Hit or inVoid(pos + Vector(0, 0, 8)) then self:ReturnHome(nil) return end
		-- G_RunItem: it falls (gravity) from where it was dropped onto the floor below, not hanging in
		-- the air and not snapping there
		local start = tr.HitPos.z < pos.z and pos or tr.HitPos
		self:SetPos(start)
		self.fallTo, self.fallVz, self.lastFall = tr.HitPos, 0, nil
		if start == tr.HitPos then self:Landed() end
	end
	function ENT:Landed()
		self.fallTo = nil
		-- landed in a pit or a hurt volume: home (trigger_hurt on dropped items)
		if Q3NPC.InHazard and Q3NPC.InHazard(self:GetPos() + Vector(0, 0, 8)) then self:ReturnHome(nil) end
	end

	local function alive(ent)
		if not IsValid(ent) then return false end
		if ent:IsPlayer() then return ent:Alive() end
		if Q3NPC.IsBot(ent) then return not ent:GetDead() end
		return false
	end

	-- the physgun moves a flag that's at its base (its base goes with it); a carried or dropped flag
	-- can't be grabbed, and the gravity gun never takes one
	-- the physgun picks a flag up (not while someone carries it) and puts it down anywhere: away from
	-- its base it lies there like a dropped flag, without the 30 s return, until a team mate touches it
	-- (back home, with Quake III's return sound and announcer) or an enemy takes it
	hook.Add("PhysgunPickup", "Q3NPC_FlagGrab", function(ply, ent)
		if ent.FlagTeam and ent.GetState and ent:GetState() == STATE_TAKEN then return false end
	end)
	hook.Add("OnPhysgunPickup", "Q3NPC_FlagGrab", function(ply, ent)
		if not (ent.FlagTeam and ent.GetState) then return end
		ent.q3held = true
		if ent:GetState() == STATE_BASE then
			ent:SetState(STATE_DROPPED)
			publish(ent, STATE_DROPPED)
		end
		ent.placed = true
	end)
	hook.Add("PhysgunDrop", "Q3NPC_FlagGrab", function(ply, ent)
		if not (ent.FlagTeam and ent.GetState) then return end
		ent.q3held = nil
		local a = ent:GetAngles()
		ent:SetAngles(Angle(0, a.y, 0))
		local phys = ent:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
		-- put back on its own base: home again
		if ent:GetState() == STATE_DROPPED and ent.BasePos and ent:GetPos():Distance(ent.BasePos) < 24 * S then
			ent.placed = nil
			ent:ResetToBase()
		end
	end)
	hook.Add("GravGunPickupAllowed", "Q3NPC_FlagGrab", function(ply, ent)
		if ent.FlagTeam and ent.GetState then return false end
	end)
	hook.Add("GravGunPunt", "Q3NPC_FlagGrab", function(ply, ent)
		if ent.FlagTeam and ent.GetState then return false end
	end)

	-- a resting dropped flag on a moving platform (q3map_mover) rides it; with nothing under it, it falls
	-- again. Support is re-tested 20 times a second on a mover, 5 times a second on plain floor.
	local sVec, eVec, supTr = Vector(), Vector(), {}
	local supQ = { start = sVec, endpos = eVec, output = supTr, mask = MASK_SOLID_BRUSHONLY }
	function ENT:SupportThink(now)
		local ride = self.rideEnt
		if not ride and now < (self.supAt or 0) then return end
		self.supAt = now + 0.2
		local p = self:GetPos()
		sVec:SetUnpacked(p.x, p.y, p.z + 6 * S)
		eVec:SetUnpacked(p.x, p.y, p.z - 6 * S)
		supQ.mask, supQ.filter = MASK_SOLID_BRUSHONLY, nil
		util.TraceLine(Q3NPC.WorldTr(supQ))
		if supTr.Hit then
			local e = supTr.Entity
			if IsValid(e) and e:GetClass() == "q3map_mover" then
				local mp = e:GetPos()
				if ride == e and self.rideLast then
					local d = mp - self.rideLast
					if d.x ~= 0 or d.y ~= 0 or d.z ~= 0 then self:SetPos(p + d) end
				end
				self.rideEnt, self.rideLast = e, mp
			else
				self.rideEnt, self.rideLast = nil, nil
			end
			return
		end
		self.rideEnt, self.rideLast = nil, nil
		-- nothing under it: fall (or home if there is no floor at all)
		local tr = util.TraceLine(Q3NPC.WorldTr({ start = p, endpos = p - Vector(0, 0, 4096), mask = MASK_SOLID_BRUSHONLY }))
		if not tr.Hit then self:ReturnHome(nil) return end
		self.fallTo, self.fallVz, self.lastFall = tr.HitPos, 0, nil
	end

	function ENT:Think()
		local now = CurTime()
		local state = self:GetState()
		-- solid (grabbable) only at its base: a carried flag rides on its carrier and mustn't catch the
		-- shots meant for them
		local solid = state ~= STATE_TAKEN
		if self.q3solid ~= solid then
			self.q3solid = solid
			self:SetNotSolid(not solid)
		end
		-- in the physgun: the flag's home (where it's drawn and returns to) follows it

		-- a dropped flag that fell out of the world or into a hurt volume goes home at once (while falling,
		-- every think; lying there, four times a second); the 30 s return below is for ordinary drops
		if state == STATE_DROPPED and not self.q3held and now >= (self.voidAt or 0) then
			self.voidAt = now + (self.fallTo and 0 or 0.25)
			if inVoid(self:GetPos() + Vector(0, 0, 8)) then
				self:ReturnHome(nil)
				self:NextThink(now + 0.05)
				return true
			end
		end

		if state == STATE_TAKEN then
			local c = self:GetCarrier()
			if not alive(c) or Q3NPC.EntTeam(c) ~= otherTeam(self.FlagTeam) then
				self:Drop(self.lastCarrierPos or self.BasePos)
			else
				self.lastCarrierPos = c:GetPos()
				self:SetPos(c:GetPos()) -- keeps the flag in the carrier's PVS
				-- the carrier falling into the void: in Quake III the trigger_hurt at the bottom kills them and
				-- the flag goes home; with no floor under a falling carrier for 1.5 s, the flag goes home now
				if now >= (self.voidCheck or 0) then
					self.voidCheck = now + 0.25
					local p = c:GetPos()
					local onGround = c:IsOnGround() or (Q3NPC.IsBot(c) and c.loco:IsOnGround())
					local tr = not onGround and util.TraceLine(Q3NPC.WorldTr({ start = p + Vector(0, 0, 8), endpos = p - Vector(0, 0, 4096), filter = c, mask = MASK_SOLID_BRUSHONLY }))
					if tr and not tr.Hit then
						self.voidSince = self.voidSince or now
						if now - self.voidSince > 1.5 then
							self.voidSince = nil
							self:ReturnHome(nil)
						end
					else
						self.voidSince = nil
					end
				end
			end
		elseif state == STATE_DROPPED and not self.placed and now - (self.dropTime or now) > RETURN_TIME then
			self:ReturnHome(nil)
		elseif state == STATE_DROPPED and self.fallTo then
			-- falling to where it lands (gravity 800)
			local dt = math.Clamp(now - (self.lastFall or now - 0.05), 0.01, 0.1)
			self.lastFall = now
			self.fallVz = (self.fallVz or 0) - 800 * S * dt
			local p = self:GetPos()
			local z = p.z + self.fallVz * dt
			if z <= self.fallTo.z then
				self:SetPos(self.fallTo)
				self:Landed()
			else
				self:SetPos(Vector(p.x, p.y, z))
			end
		elseif GetGlobal2Bool("Q3CTFOver", false) then
			-- the match was won: nothing is taken or captured until the next one starts
		else
			if state == STATE_DROPPED and not self.q3held and not self.placed then self:SupportThink(now) end
			-- Team_TouchOurFlag / Team_TouchEnemyFlag
			local here = self:GetPos()
			for _, e in ipairs(ents.FindInSphere(here + Vector(0, 0, 24 * S), TOUCH_RADIUS * S)) do
				local t = Q3NPC.EntTeam(e)
				if t ~= 0 and alive(e) then
					if t == self.FlagTeam then
						if state == STATE_DROPPED then
							self:ReturnHome(e)
							break
						end
						-- at base: a team mate bringing the enemy flag captures it
						local carried = Q3NPC.CarriedFlag(e)
						if carried then
							carried:ResetToBase()
							Q3NPC.CTFScore(t, e)
							break
						end
					else
						self:SetState(STATE_TAKEN)
						publish(self, STATE_TAKEN)
						self:SetCarrier(e)
						self.lastCarrierPos = e:GetPos()
						Q3NPC.CTFEvent("taken", self.FlagTeam, e)
						break
					end
				end
			end
		end
		self:NextThink(now + 0.05)
		return true
	end
else
	local function drawFlag(self, translucent)
		if not Q3NPC.Loaded then return end
		local md3 = Q3NPC.LoadMD3(self.FlagModel)
		if not md3 then return end
		local state = self:GetState()
		local pos, ang, grow
		if state == STATE_TAKEN then
			-- CG_TrailItem: 16 behind and 16 above the carrier's origin, turned 90 degrees
			local c = self:GetCarrier()
			if not IsValid(c) or (c == LocalPlayer() and not c:ShouldDrawLocalPlayer()) then return end
			local yaw = c:IsPlayer() and c:EyeAngles().y or (Q3NPC.BotYaw and Q3NPC.BotYaw(c) or c:GetAngles().y)
			local fwd = Angle(0, yaw, 0):Forward()
			pos = c:GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z + 16 * S) - fwd * 16 * S
			ang = Angle(0, yaw + 90, 0)
		else
			-- an item: spins (cg.autoAngles, 2.048 s a turn) and bobs (4 + cos * 4); at home it's drawn
			-- at the home spot (not the entity's interpolated position) and grows in after a respawn
			local t = CurTime() * 1000
			ang = Angle(0, (t % 2048) * 360 / 2048, 0)
			local bob = 0.005 + self:EntIndex() * 0.00001
			local base = state == STATE_BASE and self:GetHome() or self:GetPos()
			if state == STATE_BASE and base == vector_origin then base = self:GetPos() end
			pos = base + Vector(0, 0, (4 + math.cos((t + 1000) * bob) * 4) * S)
			if state == STATE_BASE then
				grow = (CurTime() - self:GetSpawnTime()) / 1.0 -- ITEM_SCALEUP_TIME 1000 ms
				if grow <= 0.01 then return end
				if grow >= 1 then grow = nil end
			end
		end
		local m = Q3NPC.AngleMatrix(ang, pos)
		if grow then m:Scale(Vector(grow, grow, grow)) end
		Q3NPC.DrawMD3(md3, 0, 0, 0, nil, m, { pass = translucent and "translucent" or "opaque", lightPos = pos + Vector(0, 0, 16 * S) })
	end
	function ENT:Draw() drawFlag(self, false) end
	function ENT:DrawTranslucent() drawFlag(self, true) end

	-- CG_PlayerPowerups: a flag carrier glows in the flag's colour
	function ENT:Think()
		if self:GetState() == STATE_TAKEN and IsValid(self:GetCarrier()) then
			local red = self.FlagTeam == Q3NPC.TEAM_RED
			Q3NPC.AddLight(self:GetCarrier():GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z), 200 + math.random(0, 31),
				red and 1 or 0.2, 0.2, red and 0.2 or 1)
		end
		self:SetNextClientThink(CurTime())
		return true
	end
end
