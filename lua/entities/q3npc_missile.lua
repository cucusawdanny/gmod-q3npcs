-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

if CLIENT and jit and jit.off then jit.off(true, true) end -- no JIT for this file (client only): on 64-bit GMod (LuaJIT 2.1) its trace churn made the draw code allocate far more
-- Rockets, grenades, plasma and BFG balls (g_missile.c)
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Quake III Projectile"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH

local S = Q3NPC and Q3NPC.SCALE or 1.2

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "Kind")
end

function ENT:Def()
	return Q3NPC.MissileById[self:GetKind()]
end

if SERVER then
	function ENT:Initialize()
		self:SetModel("models/hunter/blocks/cube025x025x025.mdl")
		self:DrawShadow(false)
		self:SetMoveType(MOVETYPE_NONE)
		self:SetSolid(SOLID_NONE)
		self.born = CurTime()
		local m = self:Def()
		-- MISSILE_PRESTEP_TIME right away: the missile is never seen at the muzzle point (a plasma ball's
		-- glow there filled the shooter's screen for a frame or two). Something in the way: the first
		-- Think takes the step instead and hits it.
		if self.Velocity and m then
			local p = self:GetPos()
			local np = p + self.Velocity * 0.05
			local size = m.gravity and 3 * S or 1
			local tr = util.TraceHull({ start = p, endpos = np, mins = Vector(-size, -size, -size), maxs = Vector(size, size, size),
				filter = { self, self.Attacker }, mask = MASK_SHOT })
			if not tr.Hit then
				self:SetPos(np)
				self.prestepped = true
			end
		end
		if m and m.flySound then
			self.fly = CreateSound(self, Q3NPC.Sound(m.flySound))
			self.fly:PlayEx(0.7, 100)
		end
		self:NextThink(CurTime())
	end

	function ENT:OnRemove()
		if self.fly then self.fly:Stop() end
	end

	-- (made once: the per-step trace's boxes, and the effect's weapon numbers)
	local EXPLODE_WEAPON = { rocket = 5, grenade = 4, plasma = 8, bfg = 9 }
	local stepBox = {}
	local function stepBounds(size)
		local b = stepBox[size]
		if not b then b = { Vector(-size, -size, -size), Vector(size, size, size) } stepBox[size] = b end
		return b[1], b[2]
	end

	function ENT:Explode(tr)
		if self.exploded then return end
		self.exploded = true
		local m = self:Def()
		local pos = tr and tr.HitPos or self:GetPos()
		local normal = tr and tr.Hit and tr.HitNormal or Vector(0, 0, 1)
		local attacker = IsValid(self.Attacker) and self.Attacker or self
		local direct = tr and tr.Entity
		if IsValid(direct) and (Q3NPC.IsFlesh(direct) or direct:Health() > 0 or direct:GetMoveType() == MOVETYPE_VPHYSICS) then
			local dir = self.Velocity:GetNormalized()
			Q3NPC.Damage(direct, attacker, self, self.Damage, DMG_BLAST, dir, pos)
		else
			direct = nil
		end
		-- explode slightly off the surface so radius damage isn't blocked
		local origin = pos + normal * 2
		Q3NPC.RadiusDamage(origin, attacker, self, self.SplashDamage, self.SplashRadius, direct)
		Q3NPC.FXExplosion(pos, normal, EXPLODE_WEAPON[m.key] or 5, direct ~= nil and Q3NPC.IsFlesh(direct), tr and tr.HitWorld or false)
		self:Remove()
	end

	function ENT:Think()
		local now = CurTime()
		local m = self:Def()
		if not m then self:Remove() return end
		local dt = engine.TickInterval()
		-- MISSILE_PRESTEP_TIME: a Quake III missile starts 50 ms along its path (a plasma ball or BFG
		-- shot appears ~100 units out instead of right in the shooter's face); the first step covers it
		if not self.prestepped then
			self.prestepped = true
			dt = dt + 0.05
		end
		if m.fuse and now - self.born > m.fuse then
			self:Explode(nil)
			return
		end
		if now - self.born > 15 then self:Remove() return end
		if self.resting then
			self:NextThink(now)
			return true
		end
		if m.gravity then self.Velocity.z = self.Velocity.z - 800 * S * dt end -- g_gravity 800, in scaled units
		local p = self:GetPos()
		local np = p + self.Velocity * dt
		-- (the missile's own filter and trace input, refilled every step)
		local filter = self.q3stepFilter
		if not filter then filter = { self } self.q3stepFilter = filter end
		-- the owner can't be hit by his own missile while it leaves the barrel
		if IsValid(self.Attacker) and now - self.born < 0.25 then filter[2] = self.Attacker else filter[2] = nil end
		local size = m.gravity and 3 * S or 1
		local st = self.q3stepTr
		if not st then st = { filter = filter, mask = MASK_SHOT } self.q3stepTr = st end
		st.start, st.endpos = p, np
		st.mins, st.maxs = stepBounds(size)
		local tr = util.TraceHull(st)
		if tr.Hit then
			if tr.HitSky then self:Remove() return end
			if m.gravity and not (IsValid(tr.Entity) and Q3NPC.IsFlesh(tr.Entity)) then
				-- G_BounceMissile: reflect, keep 65%
				local v = self.Velocity
				v = (v - 2 * v:Dot(tr.HitNormal) * tr.HitNormal) * 0.65
				self.Velocity = v
				self:SetPos(tr.HitPos + tr.HitNormal * size)
				if tr.HitNormal.z > 0.2 and v:Length() < 40 * S then
					self.resting = true
				end
				if now > (self.nextBounce or 0) then
					self.nextBounce = now + 0.1
					local s = m.bounceSounds
					self:EmitSound(Q3NPC.Sound(s[math.random(#s)]), 70)
				end
			else
				self:Explode(tr)
				return
			end
		else
			self:SetPos(np)
		end
		self:SetAngles(self.Velocity:Angle())
		self:NextThink(now)
		return true
	end
else
	function ENT:Initialize()
		self:SetRenderBounds(Vector(-16, -16, -16), Vector(16, 16, 16))
		self.nextTrail = 0
		self.spin = math.random(0, 360)
	end

	-- CG_Missile: trails (CG_RocketTrail / CG_GrenadeTrail), missileDlight, model spinning around
	-- its direction of travel by cg.time / 4 degrees, plasma as a 16 radius sprite
	-- radius, trail time (Q3: rocket 64 / 2000 ms, grenade 32 / 700 ms; shorter here, see MissileTrail)
	local trail = { rocket = { 48, 1000 }, grenade = { 28, 500 } }
	local dlight = { rocket = { 200, 1, 0.75, 0 } }

	function ENT:Think()
		local m = self:Def()
		if not m then return end
		local tr = trail[m.key]
		if tr then
			local moving = self.q3trailPos == nil or self:GetPos():DistToSqr(self.q3trailPos) > 0.01
			if moving then Q3NPC.MissileTrail(self, tr[1], tr[2], self:VisualPos()) else self.q3trailTime = CurTime() * 1000 end
		end
		local dl = dlight[m.key]
		if dl then Q3NPC.AddLight(self:VisualPos(), dl[1], dl[2], dl[3], dl[4]) end
		self:SetNextClientThink(CurTime())
		return true
	end

	-- Q3 spawns missiles at the muzzle point, 14 units in front of the eyes (CalcMuzzlePoint), which
	-- put a BFG ball or rocket right in your face and behind a bot's leaning head. The server keeps that
	-- point for the hit logic; here a fresh missile is drawn from the shooter's drawn gun (tag_flash /
	-- the view model) and eases onto its true path within VIS_BLEND seconds.
	local VIS_BLEND, VIS_MAX = 0.2, 96 * S
	function ENT:VisualPos()
		local pos = self:GetPos()
		if self.q3visT == nil then
			self.q3visT = false
			-- (your own missiles in first person: on their true path like Quake III, never eased out of
			-- the view weapon right in front of your eyes)
			local owner = self:GetOwner()
			local firstPerson = owner == LocalPlayer() and not owner:ShouldDrawLocalPlayer()
			if not firstPerson and CurTime() - self:GetCreationTime() < 0.15 then
				local mz = Q3NPC.ShooterMuzzle(owner)
				if mz and mz:DistToSqr(pos) < VIS_MAX * VIS_MAX then
					self.q3visOff, self.q3visT = mz - pos, CurTime()
				end
			end
		end
		if self.q3visT then
			local f = 1 - (CurTime() - self.q3visT) / VIS_BLEND
			if f > 0 then return pos + self.q3visOff * (f * f) end
			self.q3visT = false
		end
		return pos
	end

	local function missileMatrix(self)
		local dir = self:GetAngles()
		local ang = Angle(dir)
		local moving = self.q3lastPos == nil or self:GetPos():DistToSqr(self.q3lastPos) > 0.01
		self.q3lastPos = self:GetPos()
		local spin = moving and (CurTime() * 1000 / 4) or (self.q3restSpin or 0)
		if moving then self.q3restSpin = spin end
		ang:RotateAroundAxis(dir:Forward(), spin % 360)
		return Q3NPC.AngleMatrix(ang, self:VisualPos())
	end

	function ENT:Draw()
		local m = self:Def()
		if not m or not m.model then return end
		local md3 = Q3NPC.LoadMD3(m.model)
		if md3 then Q3NPC.DrawMD3(md3, 0, 0, 0, nil, missileMatrix(self), { pass = "opaque" }) end
	end

	function ENT:DrawTranslucent()
		local m = self:Def()
		if not m then return end
		if m.sprite then
			Q3NPC.DrawSprite(m.sprite, self:VisualPos(), 16 * S, 0, 255, 255, 255, 255, {})
		elseif m.model then
			local md3 = Q3NPC.LoadMD3(m.model)
			if md3 then Q3NPC.DrawMD3(md3, 0, 0, 0, nil, missileMatrix(self), { pass = "translucent" }) end
		end
	end
end
