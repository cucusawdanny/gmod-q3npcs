-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

if CLIENT and jit and jit.off then jit.off(true, true) end -- no JIT for this file (client only): on 64-bit GMod (LuaJIT 2.1) its trace churn made the draw code allocate far more
include("shared.lua")

function ENT:Initialize()
	local s = Q3NPC.SCALE
	self:SetRenderBounds(Vector(-48, -48, -8) * s, Vector(48, 48, 80) * s)
end

-- (the networked flags read straight from their data table slots, see shared.lua: Bool 1 Dead, 4 Gibbed.
-- self:GetGibbed() is the entity's Lua __index, the NetworkVar closure and then this same call, for
-- every bot in both passes and its think every frame)
local EM = FindMetaTable("Entity")
local GetDTBool, GetNW2Bool = EM.GetDTBool, EM.GetNW2Bool
local DTB_DEAD, DTB_GIBBED = 1, 4

function ENT:Draw()
	if GetDTBool(self, DTB_GIBBED) or not Q3NPC.Loaded or self == Q3NPC.SpecHide then return end -- (SpecHide: first-person spectating, cl_spectate.lua)
	Q3NPC.DrawPlayer(self, false)
end

function ENT:DrawTranslucent()
	if GetDTBool(self, DTB_GIBBED) or not Q3NPC.Loaded or self == Q3NPC.SpecHide then return end -- (SpecHide: first-person spectating, cl_spectate.lua)
	Q3NPC.DrawPlayer(self, true)
	if GetNW2Bool(self, "Q3Talk", false) and Q3NPC.DrawTalkBalloon then Q3NPC.DrawTalkBalloon(self) end -- (EF_TALK)
end

function ENT:Think()
	if Q3NPC.Loaded then Q3NPC.PlayerLights(self) end
	-- the server swaps to a small corpse model at death; keep the Q3 model's render bounds so the
	-- body isn't culled (popping) at the edges of the screen
	if not self.q3deadBounds and GetDTBool(self, DTB_DEAD) then
		self.q3deadBounds = true
		local s = Q3NPC.SCALE
		self:SetRenderBounds(Vector(-48, -48, -8) * s, Vector(48, 48, 80) * s)
	end
	self:SetNextClientThink(CurTime())
	return true
end

language.Add("q3npc_bot", "Quake III Bot")
language.Add("q3npc_missile", "Quake III Projectile")
