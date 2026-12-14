-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III bot chat, client side (sv_q3chat.lua says the lines).
-- The line: G_Say's "name: text", the text green (cyan "(name): text" for the team, magenta "[name]: text" for
-- a tell: a bot telling you something), Quake III ^n colour codes in it, and the talk sound (CG_ServerCommand
-- "chat"). q3npc_bot_chat_show / q3npc_bot_chat_sound say what is done with it. The chat balloon over a typing
-- bot: CG_PlayerSprites, EF_TALK -> sprites/balloon3 (balloon4.tga), a radius 10 sprite 48 units
-- above the origin.

local COLORS = {
	[0] = Color(0, 0, 0), Color(255, 0, 0), Color(0, 255, 0), Color(255, 255, 0),
	Color(0, 0, 255), Color(0, 255, 255), Color(255, 0, 255), Color(255, 255, 255),
}
local cvShow, cvSound = GetConVar("q3npc_bot_chat_show"), GetConVar("q3npc_bot_chat_sound")

net.Receive("q3npc_chat", function()
	local name, text, mode = net.ReadString(), net.ReadString(), net.ReadUInt(2)
	if not cvShow or cvShow:GetBool() then
		-- (G_Say: all "name: ", team "(name): " in cyan, tell "[name]: " in magenta)
		local head, color = name, COLORS[2]
		if mode == 1 then head, color = "(" .. name .. ")", COLORS[5]
		elseif mode == 2 then head, color = "[" .. name .. "]", COLORS[6] end
		local out = { COLORS[7], head, COLORS[7], ": ", color }
		local pos = 1
		while true do
			local s = string.find(text, "%^[^%^]", pos)
			if not s then break end
			if s > pos then out[#out + 1] = string.sub(text, pos, s - 1) end
			out[#out + 1] = COLORS[bit.band(string.byte(text, s + 1) - 48, 7)]
			pos = s + 2
		end
		if pos <= #text then out[#out + 1] = string.sub(text, pos) end
		if Q3NPC.ChatFeedOn and Q3NPC.ChatFeedOn() then Q3NPC.NotifyAdd(out) else chat.AddText(unpack(out)) end
	end
	if not cvSound or cvSound:GetBool() then surface.PlaySound(Q3NPC.Sound("player/talk.wav")) end
end)

local mat
local spritePos = Vector()
local WHITE = Color(255, 255, 255, 255)
function Q3NPC.DrawTalkBalloon(ent)
	if not mat then
		mat = CreateMaterial("q3npc_balloon3", "UnlitGeneric", { ["$vertexcolor"] = 1, ["$vertexalpha"] = 1, ["$translucent"] = 1 })
		local png = Material("q3npc/sprites/balloon4.png", "smooth")
		if not png:IsError() then mat:SetTexture("$basetexture", png:GetTexture("$basetexture")) end
	end
	local S = Q3NPC.SCALE
	local x, y, z = ent:GetPos():Unpack()
	spritePos:SetUnpacked(x, y, z + Q3NPC.ORIGIN_Z + 48 * S)
	render.SetMaterial(mat)
	render.DrawSprite(spritePos, 20 * S, 20 * S, WHITE)
end
