-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- target_position for a q3npc_jumppad: the apex of the jump. Spawned with the pad; move it with
-- the physgun to aim. Only visible while holding the physgun or toolgun.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Jump Pad Target"
ENT.Author = "q3npcs"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_OPAQUE

function ENT:SetupDataTables()
	self:NetworkVar("Entity", 0, "Pad")
end

if SERVER then
	function ENT:Initialize()
		self:SetModel("models/hunter/blocks/cube025x025x025.mdl")
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetCollisionGroup(COLLISION_GROUP_WEAPON) -- physgun can grab it, nothing bumps into it
		self:DrawShadow(false)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
	end

	-- the pad goes with its target (undo / remover on either one)
	function ENT:OnRemove()
		local pad = self:GetPad()
		if IsValid(pad) then pad:Remove() end
	end
else
	local col = Color(255, 200, 40)
	function ENT:Draw()
		if not (Q3NPC and Q3NPC.JumpPadEditing and Q3NPC.JumpPadEditing(self)) then return end
		render.SetColorModulation(1, 0.8, 0.2)
		self:DrawModel()
		render.SetColorModulation(1, 1, 1)
		local pad = self:GetPad()
		if IsValid(pad) then
			render.SetColorMaterial()
			render.DrawLine(pad:GetPos(), self:GetPos(), Color(255, 200, 40, 80), true)
		end
	end
end
