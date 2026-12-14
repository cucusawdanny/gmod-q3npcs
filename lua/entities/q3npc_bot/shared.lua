-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

ENT.Base = "base_nextbot"
ENT.Type = "nextbot"
ENT.PrintName = "Quake III Bot"
ENT.Author = "q3npcs"
ENT.Spawnable = false
ENT.AdminOnly = false
ENT.IsQ3NPC = true
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.AutomaticFrameAdvance = true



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
	self:NetworkVar("Float", 6, "ViewYaw") -- (where it looks: the drawn body faces this, see ENT:FaceYaw)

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

	-- rgbGen entity colour for weapon glow / rail (0-1): team colour, else the bot's rail colour
	self:NetworkVar("Vector", 0, "RailColor")
end
