-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- The Quake III bot as an engine NPC (base_ai) instead of a NextBot. It is the same bot: every function is taken from
-- entities/q3npc_bot, so its AI, weapons, damage, chat and settings are that code. Only the legs and the route differ
-- (q3npc/sv_npcloco.lua). The setting q3npc_bot_npc picks which form bots spawn as.
ENT.Base = "base_ai"
ENT.Type = "ai"
ENT.PrintName = "Quake III Bot"
ENT.Author = "q3npcs"
ENT.Spawnable = false
ENT.AdminOnly = false
ENT.IsQ3NPC = true
ENT.IsQ3SNPC = true
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.AutomaticFrameAdvance = true

function ENT:SetupDataTables()
	scripted_ents.GetStored("q3npc_bot").t.SetupDataTables(self)
end

-- gives this entity the NextBot's own functions and values (except what the NPC form defines itself)
local SKIP = {
	Base = true, BaseClass = true, Type = true, ClassName = true, Folder = true, PrintName = true, SetupDataTables = true,
	Initialize = true, KeyValue = true, Think = true, Draw = true, DrawTranslucent = true, OnTakeDamage = true,
}
function ENT:BorrowBot()
	local bot = scripted_ents.GetStored("q3npc_bot").t
	for k, v in pairs(bot) do
		if not SKIP[k] then self[k] = v end
	end
	return bot
end
