-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III Teleporter tool: places teleporters as pairs, entrance and exit, in a choice of looks.
--   Left click   place the entrance (on a teleporter: give it the chosen look)
--   Right click  place the exit of your last entrance (again: move it), facing the way you look;
--                right click a teleporter to pick it
--   Reload       remove the teleporter (or exit) you aim at
TOOL.Category = "Quake III Arena"
TOOL.Name = "#tool.q3npc_teleporter.name"
TOOL.ClientConVar = { style = "energy", flat = "0" }
TOOL.Information = {
	{ name = "left" },
	{ name = "right" },
	{ name = "reload" },
}

if CLIENT then
	language.Add("tool.q3npc_teleporter.name", "Teleporter")
	language.Add("tool.q3npc_teleporter.desc", "Place Quake III teleporters and their exits")
	language.Add("tool.q3npc_teleporter.left", "Place the entrance (on a teleporter: change its look)")
	language.Add("tool.q3npc_teleporter.right", "Place the exit of your last entrance (facing the way you look)")
	language.Add("tool.q3npc_teleporter.reload", "Remove the teleporter you aim at")
	language.Add("Undone_q3npc_teleporter", "Undone Teleporter")
end
cleanup.Register("q3npc_pads")

local function teleporterOf(ent)
	if not IsValid(ent) then return nil end
	if ent:GetClass() == "q3npc_teleporter" then return ent end
	if ent:GetClass() == "q3npc_teleporter_dest" and IsValid(ent:GetPad()) then return ent:GetPad() end
	return nil
end

function TOOL:LeftClick(tr)
	if not tr.Hit then return false end
	if CLIENT then return true end
	local ply = self:GetOwner()
	local style = self:GetClientInfo("style")
	local tp = teleporterOf(tr.Entity)
	if tp then
		tp:ApplyStyle(style, self:GetClientNumber("flat") ~= 0)
		return true
	end
	if tr.HitNormal.z < 0.7 then return false end
	local pad = Q3NPC.CreateTeleporter(tr.HitPos, ply:EyeAngles().y, style, nil, nil, true, self:GetClientNumber("flat") ~= 0)
	if not IsValid(pad) then return false end
	self.lastPad = pad
	ply:ChatPrint("[Q3 NPCs] Teleporter entrance placed. Right click where its exit should be.")
	undo.Create("q3npc_teleporter")
		undo.AddEntity(pad)
		undo.SetPlayer(ply)
	undo.Finish()
	ply:AddCleanup("q3npc_pads", pad)
	return true
end

function TOOL:RightClick(tr)
	if not tr.Hit then return false end
	if CLIENT then return true end
	local tp = teleporterOf(tr.Entity)
	if tp then
		self.lastPad = tp
		return true
	end
	local pad = self.lastPad
	if not IsValid(pad) then
		self:GetOwner():ChatPrint("[Q3 NPCs] Place a teleporter entrance first (left click).")
		return false
	end
	if tr.HitNormal.z < 0.7 then return false end
	Q3NPC.SetTeleporterExit(pad, tr.HitPos + Vector(0, 0, 4), self:GetOwner():EyeAngles().y)
	return true
end

function TOOL:Reload(tr)
	local tp = teleporterOf(tr.Entity)
	if not tp then return false end
	if CLIENT then return true end
	tp:Remove()
	return true
end

if CLIENT then
	function TOOL.BuildCPanel(p)
		p:Help("Left click a floor to place a teleporter entrance, then right click where its exit should be: you come out there facing the way you looked. Right click again to move the exit.")
		p:Help("Right click a teleporter to pick it (its exit is placed next). Reload removes the teleporter you aim at.")
		p:CheckBox("Flat (the pad's texture on the floor with its effects, no raised block)", "q3npc_teleporter_flat")
		p:Help("Look:")
		local list = vgui.Create("DListView", p)
		list:SetTall(160)
		list:SetMultiSelect(false)
		list:AddColumn("Quake III teleporter")
		local cur = GetConVar("q3npc_teleporter_style"):GetString()
		for _, st in ipairs(Q3NPC.PadStyles.tele) do
			local line = list:AddLine(st.name)
			line.styleKey = st.key
			if st.key == cur then list:SelectItem(line) end
		end
		list.OnRowSelected = function(_, _, line) RunConsoleCommand("q3npc_teleporter_style", line.styleKey) end
		p:AddItem(list)
	end
end
