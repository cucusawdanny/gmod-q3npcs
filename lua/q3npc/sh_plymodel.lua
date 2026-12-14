-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III player models for players. The choice lives in the addon's own setting (Quake 3 Settings >
-- Player, convar q3npc_cl_model, a userinfo value: a character name such as "biker", or "" for your normal
-- Garry's Mod player model). The characters are NOT in GMod's Player Model window: your GMod model stays
-- what you picked there (it is hidden while a Quake III body is drawn, cl_plymodel.lua, and it is your
-- ragdoll and your hands for non-Quake III weapons). The server copies the choice into an NW2 string so
-- everyone sees the same model. The skin is the character's default (free for all) skin; joining red or
-- blue switches it to the team skin, like Quake III.
Q3NPC.PlyModelList = {} -- { id, model, label, icon } one per character, in menu order
local byId = {}

local function cap(s) return string.upper(string.sub(s, 1, 1)) .. string.sub(s, 2) end

-- every character of the game (the 32 bot characters: their model and skin), sorted by name. The setting holds the
-- character's id (the bot profile key, which for the base characters is the model name).
local chars = {}
for key, prof in pairs(Q3NPC.BotProfiles) do
	local info = Q3NPC.PlayerModels[prof.model]
	if info and info.skins and info.skins.default then
		local skin = (prof.skin and info.skins[prof.skin]) and prof.skin or "default"
		local icon = "entities/q3npc_" .. key .. ".png"
		chars[#chars + 1] = { id = key, model = prof.model, skin = skin, label = prof.name or key, icon = icon }
	end
end
table.sort(chars, function(a, b) return string.lower(a.label) < string.lower(b.label) end)
for _, e in ipairs(chars) do
	Q3NPC.PlyModelList[#Q3NPC.PlyModelList + 1] = e
	byId[e.id] = e
end

-- a player drawn as a Quake III character: its voice and footsteps follow the character, like a bot's
function Q3NPC.PlyChosen(ply)
	return ply:GetNW2String("Q3PlyModel", "") ~= ""
end

local voiceDirs, stepNames = {}, {}
local stepByType = { normal = "step", boot = "boot", flesh = "flesh", mech = "mech", energy = "energy" }

-- the character's sound folder (sound/q3npc/player/<model>/): Major's or Sarge's for a character without
-- its own, like the bots' SoundDir
function Q3NPC.PlyVoiceDir(model)
	local d = voiceDirs[model]
	if not d then
		local info = Q3NPC.PlayerModels[model]
		d = "player/" .. model .. "/"
		if not file.Exists("sound/q3npc/" .. d .. "death1.wav", "GAME") then
			d = info and info.sex == "f" and "player/major/" or "player/sarge/"
		end
		voiceDirs[model] = d
	end
	return d
end

-- the footstep sounds of the character (step / boot / flesh / mech / energy + 1..4)
function Q3NPC.PlyFootstep(ply)
	local m = ply:GetNW2String("Q3PlyModel", "")
	if m == "" then return "step" end
	local n = stepNames[m]
	if not n then
		local info = Q3NPC.PlayerModels[m]
		n = stepByType[info and info.footsteps or "normal"] or "step"
		if not file.Exists("sound/q3npc/player/footsteps/" .. n .. "1.wav", "GAME") then n = "step" end
		stepNames[m] = n
	end
	return n
end

-- "biker" -> "biker" (nil when it isn't one of ours)
function Q3NPC.ParsePlyModel(id)
	local e = byId[id]
	if e then return e.model end
end
-- the character's own skin ("angel" for Angel, "default" for most)
function Q3NPC.ParsePlySkin(id)
	local e = byId[id]
	return e and e.skin or "default"
end

if SERVER then
	-- the choice (q3npc_cl_model is userinfo) into an NW2 string, checked twice a second
	local nextCheck = 0
	hook.Add("Think", "Q3NPC_PlyModel", function()
		local now = CurTime()
		if now < nextCheck then return end
		nextCheck = now + 0.5
		for _, ply in ipairs(player.GetHumans()) do
			-- FULL QUAKE (userinfo): Quake III movement for this player too (sh_movement.lua)
			local full = ply:GetInfoNum("q3npc_cl_movement", 0) ~= 0
			if ply:GetNW2Bool("Q3Full", false) ~= full then ply:SetNW2Bool("Q3Full", full) end
			local v = ply:GetInfo("q3npc_cl_model")
			if v ~= ply.q3PlyInfo then
				ply.q3PlyInfo = v
				ply:SetNW2String("Q3PlyModel", Q3NPC.ParsePlyModel(v) or "")
				ply:SetNW2String("Q3PlySkin", Q3NPC.ParsePlySkin(v))
			end
		end
	end)
end
