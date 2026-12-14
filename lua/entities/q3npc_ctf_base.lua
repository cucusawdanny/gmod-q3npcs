-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- CTF base pad, base class of q3npc_ctf_base_red / _blue: its team's flag home, drawn as Q3's red / blue
-- CTF swirl. Spawning one moves that team's flag home onto it (and spawns the flag if there is none);
-- captured flags go back here and bots bring the enemy flag here to capture. Movable with the physgun:
-- the flag's home follows it.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "CTF Base"
ENT.Author = "q3npcs"
ENT.Category = "Quake III Arena Map Objects"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.BaseTeam = 2
ENT.FlagClass = "q3npc_flag_red"
ENT.PadShader = "textures/ctf/red_telep"
ENT.PadHalf = 40

local S = Q3NPC and Q3NPC.SCALE or 1.2

function ENT:PadTop()
	return self:LocalToWorld(Vector(0, 0, self:OBBMaxs().z))
end

-- the flag's spot, just above the pad (the flag item bobs above it)
function ENT:FlagSpot()
	return self:PadTop() + Vector(0, 0, 1)
end

if SERVER then
	function ENT:SpawnFunction(ply, tr, class)
		if not tr.Hit then return end
		local b = ents.Create(class)
		b:SetPos(tr.HitPos + tr.HitNormal * 2)
		b:SetAngles(Angle(0, IsValid(ply) and ply:EyeAngles().y + 180 or 0, 0))
		b:Spawn()
		b:Activate()
		return b
	end

	function ENT:Initialize()
		self:SetModel("models/hunter/plates/plate1x1.mdl")
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetCollisionGroup(COLLISION_GROUP_WEAPON)
		self:DrawShadow(false)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
		-- one base per team
		for _, o in ipairs(ents.FindByClass(self:GetClass())) do if o ~= self then o:Remove() end end
		timer.Simple(0, function() if IsValid(self) then self:LinkFlag() end end)
		self:NextThink(CurTime())
	end

	-- the team's flag lives here from now on
	function ENT:LinkFlag()
		local home = self:FlagSpot()
		local f = Q3NPC.CTFFlag and Q3NPC.CTFFlag(self.BaseTeam)
		if not f then
			f = ents.Create(self.FlagClass)
			if not IsValid(f) then return end
			f:SetPos(home)
			f.BasePos, f.BaseAng = home, self:GetAngles()
			f:Spawn()
			f:Activate()
			self.spawnedFlag = f
		else
			f:SetBase(home)
		end
		self.home = home
	end

	function ENT:Think()
		-- moved with the physgun: the flag's home moves along
		local home = self:FlagSpot()
		if self.home and home:DistToSqr(self.home) > 1 then self:LinkFlag() end
		self:NextThink(CurTime() + 0.2)
		return true
	end

	function ENT:OnRemove()
		if IsValid(self.spawnedFlag) then self.spawnedFlag:Remove() end
	end
else
	function ENT:Draw()
		if not Q3NPC or not Q3NPC.Loaded then return end
		local top = self:PadTop() + Vector(0, 0, 0.3)
		local fwd = self:GetAngles():Forward()
		local right = fwd:Cross(Vector(0, 0, 1))
		local f, r = fwd * self.PadHalf * S, right * self.PadHalf * S
		Q3NPC.DrawPoly(self.PadShader, {
			{ top + f - r, 0, 0, 255, 255, 255, 255 },
			{ top + f + r, 1, 0, 255, 255, 255, 255 },
			{ top - f + r, 1, 1, 255, 255, 255, 255 },
			{ top - f - r, 0, 1, 255, 255, 255, 255 },
		}, { time = CurTime() })
	end
	function ENT:DrawTranslucent() self:Draw() end
end
