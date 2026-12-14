-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- The dead body of a player with a Quake III character (sv_plyvoice.lua): it behaves exactly like a bot's dead
-- body (q3npc_bot): it lies in the character's death animation where the player fell, rides movers and
-- falls when the floor leaves it (CorpseSupport), stays q3npc_corpse_time seconds and then sinks into the
-- floor and is removed (DeadThink), takes hits and bursts into gibs at -40 health (CorpseDamage / Gib).
-- It is drawn by the bot body code (Q3NPC.DrawPlayer) from the same networked slots as a bot's, so the
-- NetworkVars below must stay in step with q3npc_bot/shared.lua. It stays after the player respawns.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Quake III player corpse"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH

function ENT:SetupDataTables()
	self:NetworkVar("String", 0, "Q3Model")
	self:NetworkVar("String", 1, "Q3Skin")
	self:NetworkVar("String", 2, "BotName")

	self:NetworkVar("Int", 0, "WeaponNum")
	self:NetworkVar("Int", 1, "LegsAnim")
	self:NetworkVar("Int", 2, "TorsoAnim")
	self:NetworkVar("Int", 3, "Q3Team")
	self:NetworkVar("Int", 4, "Q3Armor")

	self:NetworkVar("Float", 0, "LegsAnimTime")
	self:NetworkVar("Float", 1, "TorsoAnimTime")
	self:NetworkVar("Float", 2, "AimPitch")
	self:NetworkVar("Float", 3, "FlashTime")
	self:NetworkVar("Float", 4, "PainTime")
	self:NetworkVar("Float", 5, "Skill")
	self:NetworkVar("Float", 6, "ViewYaw")

	self:NetworkVar("Bool", 0, "Firing")
	self:NetworkVar("Bool", 1, "Dead")
	self:NetworkVar("Bool", 2, "PainDir")
	self:NetworkVar("Bool", 3, "Quad")
	self:NetworkVar("Bool", 4, "Gibbed")
	self:NetworkVar("Bool", 5, "Regen")
	self:NetworkVar("Bool", 6, "Haste")
	self:NetworkVar("Bool", 7, "Battle")
	self:NetworkVar("Bool", 8, "Invis")
	self:NetworkVar("Bool", 9, "Flight")
	self:NetworkVar("String", 3, "Holdable")

	self:NetworkVar("Vector", 0, "RailColor")
end

if CLIENT then
	local EM = FindMetaTable("Entity")
	local GetDTBool = EM.GetDTBool
	local DTB_GIBBED = 4

	function ENT:Initialize()
		local s = Q3NPC.SCALE
		self:SetRenderBounds(Vector(-48, -48, -8) * s, Vector(48, 48, 80) * s)
	end
	-- the dead player does not see their own body from the dead view (Quake III draws it in a mirror only): the
	-- view sits inside it. From the next life on it is drawn like any other.
	local GetNW2Entity = EM.GetNW2Entity
	local function ownDeadView(self)
		local o = GetNW2Entity(self, "Q3Owner")
		return IsValid(o) and o == LocalPlayer() and not o:Alive() and not o:ShouldDrawLocalPlayer() and not Q3NPC.DeadCamFree()
	end
	function ENT:Draw()
		if GetDTBool(self, DTB_GIBBED) or not Q3NPC.Loaded or ownDeadView(self) then return end
		Q3NPC.DrawPlayer(self, false)
	end
	function ENT:DrawTranslucent()
		if GetDTBool(self, DTB_GIBBED) or not Q3NPC.Loaded or ownDeadView(self) then return end
		Q3NPC.DrawPlayer(self, true)
	end
	function ENT:Think()
		if Q3NPC.Loaded then Q3NPC.PlayerLights(self) end
		self:SetNextClientThink(CurTime())
		return true
	end
	return
end

local S = Q3NPC.SCALE

function ENT:Initialize()
	self:SetModel("models/props_junk/PopCan01a.mdl")
	self:SetNoDraw(false) -- (the model is a stand-in: the client draws the body, and not this)
	self:SetMoveType(MOVETYPE_NONE)
	self:SetSolid(SOLID_BBOX)
	-- a body lying down: the player's width, low (shots hit it, nobody is stopped by it)
	self:SetCollisionBounds(Vector(-16 * S, -16 * S, 0), Vector(16 * S, 16 * S, 20 * S))
	self:SetCollisionGroup(COLLISION_GROUP_DEBRIS)
	self:AddFlags(FL_OBJECT)
	self.deathTime = CurTime()
	self.corpseHealth = self.corpseHealth or 0
	self:NextThink(CurTime())
end

-- body_die: a corpse keeps taking damage and bursts at GIB_HEALTH (-40)
function ENT:OnTakeDamage(dmg)
	if self:GetGibbed() or self.sinking then return 0 end
	self.corpseHealth = (self.corpseHealth or 0) - dmg:GetDamage()
	if self.corpseHealth <= -40 then self:Gib(dmg) end
	return 0
end

function ENT:Gib(dmg)
	if self:GetGibbed() then return end
	self:SetGibbed(true)
	self:SetNotSolid(true)
	local force = dmg and dmg:GetDamageForce() or Vector()
	Q3NPC.FXGibs(self:GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z), force:GetNormalized() * math.min(force:Length() / 300, 400))
	timer.Simple(0.5, function() if IsValid(self) then self:Remove() end end)
end

-- a corpse keeps obeying the floor: it rides a moving platform (q3map_mover) and falls when nothing is under
-- it. (The bot's CorpseSupport: support re-tested 5 times a second on plain floor, every tick on a mover.)
local cSt, cEn, cTr = Vector(), Vector(), {}
local cQ = { start = cSt, endpos = cEn, output = cTr, mask = MASK_SOLID_BRUSHONLY }
function ENT:CorpseSupport(now)
	local p = self:GetPos()
	local vz = self.corpseVz
	if vz then
		-- falling
		local dt = math.Clamp(now - (self.corpseFallT or now - 0.015), 0.005, 0.1)
		self.corpseFallT = now
		vz = vz - 800 * S * dt
		local nz = p.z + vz * dt
		cSt:SetUnpacked(p.x, p.y, p.z + 2 * S)
		cEn:SetUnpacked(p.x, p.y, nz)
		cQ.mask, cQ.filter = MASK_SOLID_BRUSHONLY, nil
		util.TraceLine(Q3NPC.WorldTr(cQ))
		if cTr.Hit then
			nz = cTr.HitPos.z
			self.corpseVz, self.corpseFallT = nil, nil
			self.corpseNext = now + 0.2
		else
			self.corpseVz = vz
		end
		p.z = nz
		self:SetPos(p)
		return
	end
	local ride = self.corpseRide
	if not ride and now < (self.corpseNext or 0) then return end
	self.corpseNext = now + 0.2
	cSt:SetUnpacked(p.x, p.y, p.z + 4 * S)
	cEn:SetUnpacked(p.x, p.y, p.z - 6 * S)
	cQ.mask, cQ.filter = MASK_SOLID_BRUSHONLY, nil
	util.TraceLine(Q3NPC.WorldTr(cQ))
	if cTr.Hit then
		local e = cTr.Entity
		if IsValid(e) and e:GetClass() == "q3map_mover" then
			local mp = e:GetPos()
			if ride == e and self.corpseRideAt then
				local d = mp - self.corpseRideAt
				if d.x ~= 0 or d.y ~= 0 or d.z ~= 0 then self:SetPos(p + d) end
			end
			self.corpseRide, self.corpseRideAt = e, mp
		else
			self.corpseRide, self.corpseRideAt = nil, nil
		end
		return
	end
	self.corpseRide, self.corpseRideAt = nil, nil
	self.corpseVz, self.corpseFallT = 0, nil
end

-- the bot's DeadThink: q3npc_corpse_time seconds on the floor, then it sinks (16 units a second, not solid)
-- and goes
function ENT:Think()
	local now = CurTime()
	local corpse = Q3NPC.cv.corpse_time:GetFloat()
	local t = now - (self.deathTime or now)
	if t <= corpse and not self:GetGibbed() then self:CorpseSupport(now) end
	if t > corpse and not self:GetGibbed() then
		if not self.sinking then
			self.sinking = true
			self:SetNW2Bool("Q3Sink", true) -- (the dead view stays where it is: Quake III's camera does not sink with the body)
			self.sinkStart = self:GetPos()
			self:SetNotSolid(true)
		end
		local d = (t - corpse) * 16 * S
		self:SetPos(self.sinkStart - Vector(0, 0, d))
		if d > 48 * S then self:Remove() return end
	end
	self:NextThink(now)
	return true
end
