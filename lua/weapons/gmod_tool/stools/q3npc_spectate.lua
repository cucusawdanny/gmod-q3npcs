-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III bot spectate tool.
--   Left click   select the bot you point at (it gets a halo while this tool is out)
--   Right click  spectate the selected bot (or the bot you point at) in follow cam
TOOL.Category = "Quake III Arena"
TOOL.Name = "#tool.q3npc_spectate.name"
TOOL.Information = {
	{ name = "left" },
	{ name = "right" },
}

if CLIENT then
	language.Add("tool.q3npc_spectate.name", "Bot Spectate")
	language.Add("tool.q3npc_spectate.desc", "Select a Quake III bot and watch it")
	language.Add("tool.q3npc_spectate.left", "Select the bot you point at")
	language.Add("tool.q3npc_spectate.right", "Spectate the selected bot (or the one you point at) in follow cam")
end

local function isBot(e)
	return IsValid(e) and (e:GetClass() == "q3npc_bot" or e:GetClass() == "q3npc_bot_npc")
end

function TOOL:LeftClick(tr)
	if not isBot(tr.Entity) then return false end
	if CLIENT then return true end
	local ply = self:GetOwner()
	ply:SetNW2Entity("Q3SpecSel", tr.Entity)
	local n = tr.Entity:GetBotName()
	ply:PrintMessage(HUD_PRINTTALK, "Selected bot: " .. (n ~= "" and n or "bot"))
	return true
end

function TOOL:RightClick(tr)
	if CLIENT then return true end
	local ply = self:GetOwner()
	local t = ply:GetNW2Entity("Q3SpecSel")
	if not isBot(t) then t = isBot(tr.Entity) and tr.Entity or nil end
	if not t then
		ply:PrintMessage(HUD_PRINTTALK, "Select a bot first (left click one) or point at a bot.")
		return false
	end
	-- (next tick, and no toolgun shoot effect: StartSpectate strips the weapons, and the toolgun's
	-- DoShootEffect runs on the removed weapon / owner after we return true: "Tried to use a NULL entity")
	timer.Simple(0, function()
		if IsValid(ply) and Q3NPC.StartSpectate and isBot(t) then Q3NPC.StartSpectate(ply, t, 2) end
	end)
	return false
end

if CLIENT then
	local haloCol = Color(255, 220, 120)
	local list = {}
	hook.Add("PreDrawHalos", "Q3NPC_SpecToolHalo", function()
		local ply = LocalPlayer()
		if not IsValid(ply) then return end
		local w = ply:GetActiveWeapon()
		if not IsValid(w) or w:GetClass() ~= "gmod_tool" or w:GetMode() ~= "q3npc_spectate" then return end
		local e = ply:GetNW2Entity("Q3SpecSel")
		if not IsValid(e) then return end
		list[1] = e
		halo.Add(list, haloCol, 2, 2, 2, true, true)
	end)

	function TOOL.BuildCPanel(p)
		p:Help("Left click a Quake III bot to select it (it is outlined while this tool is out). Right click to spectate it in follow cam; with no bot selected, right click the bot you point at.")
		p:Help("While spectating: Attack / Attack 2 next / previous bot, Jump changes view, Reload hides the HUD, Use stops.")
		p:Button("Spectate (cycle bots)", "q3npc_spectate")
	end
end
