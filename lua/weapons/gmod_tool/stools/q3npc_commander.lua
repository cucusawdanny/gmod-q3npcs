-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III Bot Commander: select bots, then order them to move somewhere or attack something, or
-- switch their mind (AI) off and on.
--   Left click   select / deselect the bot you aim at
--   Right click  selected bots: attack what you aim at (a player, NPC or bot), else move to that spot
--   Reload       selected bots: mind off / on
-- The panel also sets how the selected bots move (default / run / walk / crouch / walk + crouch).
TOOL.Category = "Quake III Arena"
TOOL.Name = "#tool.q3npc_commander.name"
TOOL.Information = {
	{ name = "left" },
	{ name = "right" },
	{ name = "reload" },
}

if CLIENT then
	language.Add("tool.q3npc_commander.name", "Bot Commander")
	language.Add("tool.q3npc_commander.desc", "Select Quake III bots and give them orders")
	language.Add("tool.q3npc_commander.left", "Select or deselect a bot")
	language.Add("tool.q3npc_commander.right", "Selected bots: attack the target you aim at, or move to the spot")
	language.Add("tool.q3npc_commander.reload", "Selected bots: turn their AI off or on")
end

local function selected(ply)
	local list = {}
	for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do
		if b:GetNW2Entity("Q3SelectedBy") == ply and not b:GetDead() then list[#list + 1] = b end
	end
	return list
end

local function isTarget(ent)
	return IsValid(ent) and (ent:IsPlayer() or ent:IsNPC() or ent:IsNextBot())
end

function TOOL:LeftClick(tr)
	local ent = tr.Entity
	if not (IsValid(ent) and Q3NPC.IsBot(ent)) then return false end
	if CLIENT then return true end
	local ply = self:GetOwner()
	ent:SetNW2Entity("Q3SelectedBy", ent:GetNW2Entity("Q3SelectedBy") == ply and NULL or ply)
	return true
end

function TOOL:RightClick(tr)
	if CLIENT then return true end
	local ply = self:GetOwner()
	local list = selected(ply)
	if #list == 0 then
		ply:ChatPrint("[Q3 NPCs] Select bots first (left click).")
		return false
	end
	local target = tr.Entity
	-- an order to a team mate claims the team's lead (ai_cmd.c BotMatch_StartTeamLeaderShip)
	local pt = Q3NPC.PlayerTeam(ply)
	if pt ~= 0 and Q3NPC.TeamLeaderClaim then
		for _, b in ipairs(list) do if b:GetQ3Team() == pt then Q3NPC.TeamLeaderClaim(ply) break end end
	end
	if isTarget(target) then
		local n = 0
		for _, b in ipairs(list) do
			if b ~= target then b.order = { type = "attack", ent = target } n = n + 1 end
		end
		return n > 0
	end
	-- spread a group around the spot so they don't stand inside each other
	local center = tr.HitPos
	for i, b in ipairs(list) do
		local off = Vector()
		if i > 1 then
			local a = (i - 2) * (math.pi * 2 / math.max(1, #list - 1))
			off = Vector(math.cos(a), math.sin(a), 0) * 60 * Q3NPC.SCALE
		end
		b.order = { type = "move", pos = center + off }
		b.ltg = nil
	end
	return true
end

function TOOL:Reload()
	if CLIENT then return true end
	local list = selected(self:GetOwner())
	if #list == 0 then return false end
	-- any of them still thinking: all off; else all on
	local anyOn = false
	for _, b in ipairs(list) do if not b.mindOff then anyOn = true end end
	for _, b in ipairs(list) do Q3NPC.SetBotMind(b, not anyOn) end
	return true
end

if SERVER then
	function Q3NPC.SetBotMind(b, on)
		b.mindOff = not on or nil
		b:SetNW2Bool("Q3MindOff", not on)
		if not on then
			b.enemy = nil
			b.attackButton = false
			b.moveCmd = nil
			if b.StopFiringSounds then b:StopFiringSounds() end
		else
			b.ainode = "seek_ltg"
		end
	end

	local function adminOrOwn(ply) return IsValid(ply) end
	concommand.Add("q3npc_cmd_selectall", function(ply)
		if not adminOrOwn(ply) then return end
		for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do
			if not b:GetDead() and (b.SpawnOwner == ply or ply:IsAdmin()) then b:SetNW2Entity("Q3SelectedBy", ply) end
		end
	end)
	concommand.Add("q3npc_cmd_deselect", function(ply)
		for _, b in ipairs(selected(ply)) do b:SetNW2Entity("Q3SelectedBy", NULL) end
	end)
	concommand.Add("q3npc_cmd_clear", function(ply)
		for _, b in ipairs(selected(ply)) do b.order = nil b.ltg = nil end
	end)
	-- how the selected bots move: default (their own choice), run, walk, crouch, walkcrouch
	local modes = { default = true, run = true, walk = true, crouch = true, walkcrouch = true }
	concommand.Add("q3npc_cmd_movemode", function(ply, _, args)
		local m = string.lower(args[1] or "")
		if not modes[m] then return end
		for _, b in ipairs(selected(ply)) do if b.SetMoveMode then b:SetMoveMode(m) end end
	end)
	concommand.Add("q3npc_cmd_mind", function(ply, _, args)
		local on = args[1] ~= "0"
		for _, b in ipairs(selected(ply)) do Q3NPC.SetBotMind(b, on) end
	end)
else
	-- selected bots get a ring at their feet while the tool is out: yellow, grey with their mind off
	-- (a halo can't outline them: the drawn Q3 model isn't the entity's own model)
	local cvMode = GetConVar("gmod_toolmode")
	local YELLOW, GREY = Color(255, 220, 40), Color(160, 160, 160)
	hook.Add("PostDrawTranslucentRenderables", "Q3NPC_Commander", function(depth, sky)
		if sky then return end
		local ply = LocalPlayer()
		local w = IsValid(ply) and ply:GetActiveWeapon()
		if not (IsValid(w) and w:GetClass() == "gmod_tool" and cvMode and cvMode:GetString() == "q3npc_commander") then return end
		local r = 26 * Q3NPC.SCALE
		for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do
			if b:GetNW2Entity("Q3SelectedBy") == ply and not b:GetDead() then
				cam.Start3D2D(b:GetPos() + Vector(0, 0, 2), Angle(0, 0, 0), 1)
					local c = b:GetNW2Bool("Q3MindOff") and GREY or YELLOW
					surface.DrawCircle(0, 0, r, c.r, c.g, c.b, 255)
					surface.DrawCircle(0, 0, r - 2, c.r, c.g, c.b, 200)
				cam.End3D2D()
			end
		end
	end)

	function TOOL.BuildCPanel(p)
		p:Help("Left click a bot to select it. A yellow ring marks it (grey while its AI is off).")
		p:Help("Right click: the selected bots attack what you aim at, or walk to the spot and hold it.")
		p:Help("Reload: turn the selected bots' AI off or on. With their AI off they only follow your orders.")
		p:Button("Select all my bots", "q3npc_cmd_selectall")
		p:Button("Deselect all", "q3npc_cmd_deselect")
		p:Button("Clear orders (back to normal play)", "q3npc_cmd_clear")
		p:Button("Turn AI on", "q3npc_cmd_mind", "1")
		p:Button("Turn AI off", "q3npc_cmd_mind", "0")
		p:Help("Movement of the selected bots:")
		local c = vgui.Create("DComboBox", p)
		c:SetTall(22)
		c:SetValue("Choose...")
		for _, o in ipairs({ { "Default (their own choice)", "default" }, { "Run only", "run" }, { "Slow walk only", "walk" },
			{ "Crouch only", "crouch" }, { "Slow walk and crouch", "walkcrouch" } }) do
			c:AddChoice(o[1], o[2])
		end
		c.OnSelect = function(_, _, _, data) RunConsoleCommand("q3npc_cmd_movemode", data) end
		p:AddItem(c)
		p:ControlHelp("Walking and crouching use Quake III's speeds. Crouching bots can't jump.")
	end
end
