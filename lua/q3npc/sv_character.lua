-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Bot characters: botlib/be_ai_char.c semantics.
-- Each bot file has skill blocks (usually 1, 4 and 5). Missing values come
-- from botfiles/bots/default_c.c (BotDefaultCharacteristics, block of the
-- same skill). Fractional skills interpolate between 1-4 and 4-5 like
-- BotLoadCharacter / BotInterpolateCharacters.

-- BotInterpolateCharacters blends two FLOAT characteristics only; an integer one keeps the lower block's
-- value (written as a whole number in every bot file: view_maxchange and chat_cpm), and so do the strings.
-- (The porter does not keep the file's int / float type; these two are the only integer ones in
-- default_c.c and every bot file.)
local INTEGER_KEYS = { view_maxchange = true, chat_cpm = true }

local function block(profile, n)
	local t = {}
	local def = Q3NPC.DefaultCharacter
	local d = def[n] or def[4] or def[1] or {}
	for k, v in pairs(d) do t[k] = v end
	local p = profile.skills[n]
	if not p then
		-- (the engine only loads a block the bot file has; 1 / 4 / 5 are in every file of the game)
		p = profile.skills[4] or profile.skills[1] or profile.skills[5] or {}
	end
	for k, v in pairs(p) do t[k] = v end
	return t
end

local function interpolate(a, b, f)
	local t = {}
	for k, v in pairs(a) do
		local w = b[k]
		if not INTEGER_KEYS[k] and isnumber(v) and isnumber(w) then
			t[k] = v + (w - v) * f
		else
			t[k] = v
		end
	end
	-- (a characteristic only the upper block has is not set at all in the engine, but both blocks were
	-- filled from default_c.c first, so that cannot happen with the game's files)
	for k, v in pairs(b) do
		if t[k] == nil then t[k] = v end
	end
	return t
end

-- (built once per character and skill and shared, read only: every respawn rebuilt the same tables)
local built = {}
local buildCharacter
function Q3NPC.BuildCharacter(profileKey, skill)
	local profile = Q3NPC.BotProfiles[profileKey]
	if not profile then return {} end
	-- (the skill reaches the bot as the userinfo string "%5.2f", g_bot.c G_AddBot)
	skill = math.Clamp(math.floor((tonumber(skill) or 3) * 100 + 0.5) / 100, 1, 5)
	local key = profileKey .. "@" .. skill
	local c = built[key]
	if c and c.profile == profile then return c.char end
	c = { profile = profile, char = buildCharacter(profile, skill) }
	built[key] = c
	return c.char
end
buildCharacter = function(profile, skill)
	if skill == 1 or skill == 4 or skill == 5 then
		return block(profile, skill)
	elseif skill < 4 then
		if not profile.skills[4] then return block(profile, 1) end
		return interpolate(block(profile, 1), block(profile, 4), (skill - 1) / 3)
	end
	-- above 4: no skill 5 block, the engine takes the skill 4 one
	if not profile.skills[5] then return block(profile, 4) end
	return interpolate(block(profile, 4), block(profile, 5), skill - 4)
end

-- trap_Characteristic_BFloat
function Q3NPC.CharFloat(char, name, lo, hi)
	local v = tonumber(char[name]) or 0
	if v < lo then v = lo elseif v > hi then v = hi end
	return v
end

function Q3NPC.RandomProfile()
	local keys = table.GetKeys(Q3NPC.BotProfiles)
	return keys[math.random(#keys)]
end
