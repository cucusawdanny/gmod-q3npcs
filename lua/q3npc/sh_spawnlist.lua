-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- NPC tab entries: every Quake III bot personality, plus a random one.
-- Team / skill / weapon come from your settings in Utilities > Quake III NPCs
-- (or the q3npc_cl_* convars) at the moment you spawn.

local cat = "Quake III Arena"

-- the Quake III logo next to our categories in the NPC, Weapons and Entities tabs
list.Set("ContentCategoryIcons", cat, "q3npc/icon16/q3.png")
list.Set("ContentCategoryIcons", "Quake III Arena Items", "q3npc/icon16/q3.png")
list.Set("ContentCategoryIcons", "Quake III Arena Map Objects", "q3npc/icon16/q3.png")

list.Set("NPC", "q3npc_random", {
	Name = "Random Bot",
	Class = "q3npc_bot",
	Category = cat,
	IconOverride = "entities/q3npc_random.png",
	KeyValues = { q3bot = "random" },
})

for key, bot in pairs(Q3NPC.BotProfiles) do
	list.Set("NPC", "q3npc_" .. key, {
		Name = bot.name,
		Class = "q3npc_bot",
		Category = cat,
		IconOverride = "entities/q3npc_" .. key .. ".png",
		KeyValues = { q3bot = key },
	})
end

-- the NPC tab spawns the form q3npc_bot_npc picks (the server reads the list's class at every spawn)
local function useBotClass()
	local class = Q3NPC.BotClass()
	for _, v in pairs(list.GetForEdit("NPC")) do
		if v.Class == "q3npc_bot" or v.Class == "q3npc_bot_npc" then v.Class = class end
	end
end
hook.Add("InitPostEntity", "Q3NPC_BotClass", useBotClass)
if SERVER then cvars.AddChangeCallback("q3npc_bot_npc", useBotClass, "Q3NPC_BotClass") end
useBotClass()

-- right click a bot: change its team
properties.Add("q3npc_team", {
	MenuLabel = "Quake III Team",
	Order = 900,
	MenuIcon = "icon16/group.png",
	Filter = function(self, ent, ply)
		return Q3NPC.IsBot(ent) and ply:IsAdmin()
	end,
	MenuOpen = function(self, option, ent, tr)
		local sub = option:AddSubMenu()
		for i, key in ipairs({ "ffa", "friendly", "red", "blue" }) do
			sub:AddOption(Q3NPC.TeamNames[i - 1], function()
				self:MsgStart()
				net.WriteEntity(ent)
				net.WriteUInt(i - 1, 2)
				self:MsgEnd()
			end)
		end
	end,
	Action = function() end,
	Receive = function(self, length, ply)
		local ent = net.ReadEntity()
		local team = net.ReadUInt(2)
		if not (IsValid(ply) and ply:IsAdmin() and Q3NPC.IsBot(ent)) then return end
		ent:Setup({ team = team })
	end,
})
