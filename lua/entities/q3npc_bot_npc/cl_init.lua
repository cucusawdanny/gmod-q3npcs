-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

include("shared.lua")

local function bot() return scripted_ents.GetStored("q3npc_bot").t end

function ENT:Initialize()
	bot().Initialize(self)
end

function ENT:Draw() bot().Draw(self) end
function ENT:DrawTranslucent() bot().DrawTranslucent(self) end
function ENT:Think() return bot().Think(self) end

language.Add("q3npc_bot_npc", "Quake III Bot")
