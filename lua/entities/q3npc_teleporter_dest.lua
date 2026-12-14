-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- misc_teleporter_dest for a q3npc_teleporter: where you come out, facing the way it points. Spawned with
-- the pad; move / turn it with the physgun. Only shown while the physgun or toolgun is aimed at it or
-- its pad (or q3npc_cl_padaim is on).
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Teleporter Destination"
ENT.Author = "q3npcs"
ENT.Spawnable = false
ENT.RenderGroup = RENDERGROUP_BOTH

function ENT:SetupDataTables()
	self:NetworkVar("Entity", 0, "Pad")
end

if SERVER then
	function ENT:Initialize()
		self:SetModel("models/hunter/blocks/cube025x025x025.mdl")
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetCollisionGroup(COLLISION_GROUP_WEAPON)
		self:DrawShadow(false)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
	end

	-- keep it upright (only its yaw matters) when dropped by the physgun
	function ENT:PhysicsUpdate()
		local a = self:GetAngles()
		if a.p ~= 0 or a.r ~= 0 then self:SetAngles(Angle(0, a.y, 0)) end
	end

	function ENT:OnRemove()
		local pad = self:GetPad()
		if IsValid(pad) then pad:Remove() end
	end
else
	-- the exit is drawn as a flat pad in its teleporter's look (the pair reads as two teleporters);
	-- with the Teleporter tool out an arrow shows the way you come out
	local flatCache = {}
	local function flat(st)
		local f = flatCache[st]
		if not f then
			f = table.Copy(st)
			f.h, f.column, f.ring, f.side = 0.6, nil, nil, nil
			flatCache[st] = f
		end
		return f
	end
	local function drawDest(self, pass)
		if not (Q3NPC and Q3NPC.Loaded) then return end
		local pad = self:GetPad()
		if IsValid(pad) and pad.Style then
			Q3NPC.DrawPadModel(flat(pad:Style()), self:GetPos() - Vector(0, 0, 3.5), self:GetAngles():Forward(), pass)
		end
		if pass == "translucent" and Q3NPC.JumpPadEditing and Q3NPC.JumpPadEditing(self) then
			local p = self:GetPos() + Vector(0, 0, 2)
			render.SetColorMaterial()
			render.DrawLine(p, p + self:GetAngles():Forward() * 64, Color(120, 200, 255), true)
		end
	end
	function ENT:Draw() drawDest(self, "opaque") end
	function ENT:DrawTranslucent() drawDest(self, "translucent") end
end
