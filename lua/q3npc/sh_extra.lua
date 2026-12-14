-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Characters Quake III ships a skin for but no bot: loaded after the generated sh_assets.lua.
-- White Bones: Bones in his original "bones" skin (models/players/bones/stiff.tga, the bone coloured one; the
-- game's default skin of Bones is the green xray). A bot and a player model like the rest.
do
	local info = Q3NPC.PlayerModels.bones
	local prof = Q3NPC.BotProfiles.bones
	if info and info.skins and info.skins.bones and prof and not Q3NPC.BotProfiles.bonesw then
		local p = table.Copy(prof)
		p.name = "White Bones"
		p.skin = "bones"
		Q3NPC.BotProfiles.bonesw = p
	end
end
