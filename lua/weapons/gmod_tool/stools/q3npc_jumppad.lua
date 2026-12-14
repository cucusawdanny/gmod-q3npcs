-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III Jump Pad tool: places jump pads (an arc to a target), vertical pads and forward launch pads,
-- each in a choice of Quake III pad looks.
--   Left click   place a pad (on an existing pad: give it the chosen look)
--   Right click  aim your last pad (or the pad you point at): its target goes where you aim
--   Reload       remove the pad you aim at
TOOL.Category = "Quake III Arena"
TOOL.Name = "#tool.q3npc_jumppad.name"
TOOL.ClientConVar = { type = "arc", style = "bounce", flat = "0" }
TOOL.Information = {
	{ name = "left" },
	{ name = "right" },
	{ name = "reload" },
}

local CLASSES = { arc = "q3npc_jumppad", vertical = "q3npc_jumppad_vertical", launch = "q3npc_jumppad_launch" }

if CLIENT then
	language.Add("tool.q3npc_jumppad.name", "Jump Pad")
	language.Add("tool.q3npc_jumppad.desc", "Place Quake III jump pads and launch pads")
	language.Add("tool.q3npc_jumppad.left", "Place a pad (on a pad: change its look)")
	language.Add("tool.q3npc_jumppad.right", "Aim your last pad at the spot you point to (right click a pad to pick it)")
	language.Add("tool.q3npc_jumppad.reload", "Remove the pad you aim at")
	language.Add("Undone_q3npc_jumppad", "Undone Jump Pad")
	language.Add("Cleanup_q3npc_pads", "Quake III Pads")
	language.Add("Cleaned_q3npc_pads", "Cleaned up all Quake III pads")
end
cleanup.Register("q3npc_pads")

local S = Q3NPC.SCALE

local function isJumpPad(ent)
	return IsValid(ent) and ent.PadStyleKind == "jump"
end

function TOOL:LeftClick(tr)
	if not tr.Hit then return false end
	if CLIENT then return true end
	local ply = self:GetOwner()
	local style = self:GetClientInfo("style")
	local ent = tr.Entity
	if isJumpPad(ent) then
		ent:ApplyStyle(style, self:GetClientNumber("flat") ~= 0)
		return true
	end
	if tr.HitNormal.z < 0.7 then return false end -- floors only
	local class = CLASSES[self:GetClientInfo("type")] or CLASSES.arc
	local pad = Q3NPC.CreateJumpPad(class, tr.HitPos, ply:EyeAngles().y, style, self:GetClientNumber("flat") ~= 0)
	if not IsValid(pad) then return false end
	self.lastPad = pad
	undo.Create("q3npc_jumppad")
		undo.AddEntity(pad)
		undo.SetPlayer(ply)
	undo.Finish()
	ply:AddCleanup("q3npc_pads", pad)
	return true
end

function TOOL:RightClick(tr)
	if not tr.Hit then return false end
	if CLIENT then return true end
	local pad = isJumpPad(tr.Entity) and tr.Entity or self.lastPad
	if not isJumpPad(pad) then return false end
	if pad == tr.Entity then
		-- pointing at a pad: it becomes the one the next right click aims
		self.lastPad = pad
		return true
	end
	local t = pad:GetTarget()
	if not IsValid(t) then return false end
	-- jump pads: the target is the top of the arc, so it goes a little above the spot; launch pads
	-- push straight towards it; vertical pads keep it right above themselves, at the aimed height
	local pos
	if pad.PadKind == "push" then
		pos = tr.HitPos + Vector(0, 0, 32 * S)
	elseif pad:GetClass() == CLASSES.vertical then
		local top = pad:PadTop()
		pos = Vector(top.x, top.y, math.max(top.z + 64 * S, tr.HitPos.z + 64 * S))
	else
		pos = tr.HitPos + Vector(0, 0, 96 * S)
	end
	t:SetPos(pos)
	return true
end

function TOOL:Reload(tr)
	if not isJumpPad(tr.Entity) then return false end
	if CLIENT then return true end
	tr.Entity:Remove()
	return true
end

if CLIENT then
	function TOOL.BuildCPanel(p)
		p:Help("Left click a floor to place a pad. Step on it to be thrown.")
		p:Help("Right click to aim your last pad: its target goes where you aim (with the physgun or this tool out you also see the arc and can drag the target).")
		local tc = vgui.Create("DComboBox", p)
		tc:SetTall(22)
		for _, o in ipairs({ { "Jump pad (arc to the target)", "arc" }, { "Vertical jump pad (straight up)", "vertical" },
			{ "Launch pad (pushes towards the target)", "launch" } }) do
			tc:AddChoice(o[1], o[2], GetConVar("q3npc_jumppad_type"):GetString() == o[2])
		end
		tc.OnSelect = function(_, _, _, data) RunConsoleCommand("q3npc_jumppad_type", data) end
		p:Help("Pad type:")
		p:AddItem(tc)
		p:CheckBox("Flat (the pad's texture on the floor, no raised block)", "q3npc_jumppad_flat")
		p:Help("Look:")
		local list = vgui.Create("DListView", p)
		list:SetTall(220)
		list:SetMultiSelect(false)
		list:AddColumn("Quake III pad")
		local cur = GetConVar("q3npc_jumppad_style"):GetString()
		for _, st in ipairs(Q3NPC.PadStyles.jump) do
			local line = list:AddLine(st.name)
			line.styleKey = st.key
			if st.key == cur then list:SelectItem(line) end
		end
		list.OnRowSelected = function(_, _, line) RunConsoleCommand("q3npc_jumppad_style", line.styleKey) end
		p:AddItem(list)
	end
end
