-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Shared constants and convars

-- Quake 3 players are 56 units tall; Source humans are ~72. Models, hulls and
-- effect sizes are scaled by this so the bots stand next to HL2 characters
-- naturally. Movement speeds stay in Quake units (320 run speed).
Q3NPC.SCALE = 1.2

-- "world geometry only" traces (the *_BRUSHONLY masks) on a Quake III map loaded by the map pack: its
-- floors and walls are q3map_* entities, which those masks skip, so there such a trace hits the world
-- and the map's entities only (and nothing else: no players, bots, props). Pass the trace table, get
-- it back. Off a Q3 map it is left as it is.
local BRUSHONLY_TO_SOLID = {
	[MASK_SOLID_BRUSHONLY] = MASK_SOLID, [MASK_PLAYERSOLID_BRUSHONLY] = MASK_PLAYERSOLID, [MASK_NPCSOLID_BRUSHONLY] = MASK_NPCSOLID,
}
local function q3mapWorldOnly(e) return e:IsWorld() or string.find(e:GetClass(), "^q3map_") ~= nil end
function Q3NPC.WorldTr(t)
	if Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and BRUSHONLY_TO_SOLID[t.mask] then
		t.mask = BRUSHONLY_TO_SOLID[t.mask]
		t.filter = q3mapWorldOnly
	end
	return t
end

Q3NPC.TEAM_FFA = 0      -- hostile to everything
Q3NPC.TEAM_FRIENDLY = 1 -- allied with players, fights hostiles
Q3NPC.TEAM_RED = 2
Q3NPC.TEAM_BLUE = 3

Q3NPC.TeamNames = {
	[0] = "Hostile (free for all)",
	[1] = "Friendly",
	[2] = "Red team",
	[3] = "Blue team",
}

Q3NPC.TeamColors = {
	[0] = Color(255, 220, 60),
	[1] = Color(80, 255, 80),
	[2] = Color(255, 60, 60),
	[3] = Color(70, 120, 255),
}

-- Q3 player box: mins (-15,-15,-24) maxs (15,15,32), viewheight 26
-- (collision width 32 like a GMod player rather than Q3's 30 x scale = 36: maps, doorways and the navmesh
-- are built around 32; wider bots snagged on door frames. The height stays Q3's.)
Q3NPC.HULL_MINS = Vector(-16, -16, 0)
Q3NPC.HULL_MAXS = Vector(16, 16, 56 * Q3NPC.SCALE)
Q3NPC.ORIGIN_Z = 24 * Q3NPC.SCALE          -- Q3 origin above the feet
Q3NPC.VIEW_Z = (24 + 26) * Q3NPC.SCALE     -- eye height above the feet

local flags = {FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY}
Q3NPC.cv = {
	respawn = CreateConVar("q3npc_respawn", "1", flags, "Bots respawn after dying: 0 = off, 1 = where they were spawned, 2 = random map spawn point", 0, 2),
	respawn_delay = CreateConVar("q3npc_respawn_delay", "1.7", flags, "Seconds before a dead bot respawns", 0, 60),
	respawn_q3 = CreateConVar("q3npc_respawn_q3timing", "1", flags, "Bots press respawn 1 - 2 s after dying, like Quake III's bots (never sooner than the respawn delay)", 0, 1),
	skill_handicap = CreateConVar("q3npc_skill_handicap", "1", flags, "Quake III's handicap for bots of skill 1 / 2 / 3: 50 / 70 / 90 maximum health and 50 / 70 / 90 % damage", 0, 1),
	infinite_ammo = CreateConVar("q3npc_infinite_ammo", "0", flags, "Bots never run out of ammo", 0, 1),
	all_weapons = CreateConVar("q3npc_all_weapons", "0", flags, "Bots spawn with every weapon (like a weapons-stay arena)", 0, 1),
	friendlyfire = CreateConVar("q3npc_friendlyfire", "1", flags, "Team mates can hurt each other", 0, 1),
	team_vs_npcs = CreateConVar("q3npc_team_attack_npcs", "1", flags, "Red/blue bots fight NPCs (off: only NPCs that attack them)", 0, 1),
	team_vs_players = CreateConVar("q3npc_team_attack_neutral_players", "0", flags, "Red/blue bots attack players who haven't joined a team", 0, 1),
	damage_scale = CreateConVar("q3npc_damage_scale", "1", flags, "Multiplier for damage dealt by bots", 0, 10),
	corpse_time = CreateConVar("q3npc_corpse_time", "5", flags, "Seconds a corpse stays before sinking", 0, 120),
	chat = CreateConVar("q3npc_taunts", "1", flags, "Bots taunt after kills (the gesture and taunt voice)", 0, 1),
	-- Quake III's bot chat (lines from its chat files, the typing balloon): bot_nochat / bot_fastchat
	bot_chat = CreateConVar("q3npc_bot_chat", "1", flags, "Bots chat like Quake III's bots (bot_nochat 0)", 0, 1),
	bot_fastchat = CreateConVar("q3npc_bot_fastchat", "0", flags, "Quake III bot_fastchat: bots skip the chat chance rolls (still at most one chat every 25 s)", 0, 1),
	-- how chat shows up and how often (Quake III: CG_ServerCommand "chat" prints the line and plays sound/player/talk.wav;
	-- TIME_BETWEENCHATTING 25 in ai_chat.c; BotChatTime 2.0; the chat_reply characteristic and BotCheckConsoleMessages for replies;
	-- BotMatchMessage for the team commands)
	bot_chat_show = CreateConVar("q3npc_bot_chat_show", "1", flags, "Bot chat lines appear in the chat box", 0, 1),
	bot_chat_sound = CreateConVar("q3npc_bot_chat_sound", "1", flags, "Bot chat lines play Quake III's chat sound (sound/player/talk.wav)", 0, 1),
	bot_chat_interval = CreateConVar("q3npc_bot_chat_interval", "25", flags, "Quake III's TIME_BETWEENCHATTING: the least seconds between two chats of one bot", 0, 300),
	bot_chat_time = CreateConVar("q3npc_bot_chat_time", "2", flags, "Quake III's BotChatTime: seconds a bot stands still typing (the balloon) before it says its line", 0, 20),
	bot_chat_reply = CreateConVar("q3npc_bot_chat_reply", "1", flags, "Bots answer what players and other bots say in the chat (BotReplyChat), as often as their character's chat_reply allows", 0, 1),
	bot_chat_commands = CreateConVar("q3npc_bot_chat_commands", "1", flags, "Red/blue team bots obey team chat commands (follow me, get the flag, defend the base ...) and tell what they are doing", 0, 1),
	bot_chat_team = CreateConVar("q3npc_bot_chat_team", "0", flags, "Bots say team chat lines (task announcements like I'm going to get the enemy flag, who is the team leader) in team play. Off: no team lines; a bot's direct answer to an order you gave it still shows", 0, 1),
	-- pickups
	item_respawn = CreateConVar("q3npc_item_respawn", "1", flags, "Picked up items come back", 0, 1),
	item_respawn_time = CreateConVar("q3npc_item_respawn_time", "0", flags, "Item respawn time in seconds; 0 = Quake III times (health 35, armor 25, weapons 5, ammo 40, powerups 120)", 0, 600),
	drop_powerups = CreateConVar("q3npc_drop_powerups", "1", flags, "Bots and players drop powerups they still have time on when they die", 0, 1),
	-- Quake III maps loaded by the map pack: bots use the map's own route data (its .aas reachabilities)
	far_think = CreateConVar("q3npc_bot_far_think", "1", flags, "Bots far from every player think every 200 ms instead of 100 ms (Quake III's bot_thinktime range is 0-200): much less server work in big battles", 0, 1),
	far_dist = CreateConVar("q3npc_bot_far_dist", "2000", flags, "Distance from the nearest player beyond which a bot thinks at the slower rate (q3npc_bot_far_think)", 0, 20000),
	q3routes = CreateConVar("q3npc_q3routes", "1", flags, "On a loaded Quake III map, bots use the map's route data (jumps, barrier jumps, ledge drops, rocket jumps)", 0, 1),
	-- Capture the Flag: the team that reaches this many captures wins (Quake III capturelimit 8); 0 = no limit
	capturelimit = CreateConVar("q3npc_ctf_capturelimit", "8", flags, "CTF: captures needed to win the match (0 = no limit)", 0, 100),
	-- railgun colours of bots without a red/blue team (g_bot.c gives every bot color1 "4", color2 "5")
	-- bots as engine NPCs (entities/q3npc_bot_npc): the same AI and settings with lighter legs
	bot_npc = CreateConVar("q3npc_bot_npc", "0", flags, "Bots spawn as engine NPCs instead of NextBots (experimental): the same AI and settings with lighter movement and pathfinding. Applies to bots spawned from then on", 0, 1),
	bot_color1 = CreateConVar("q3npc_bot_color1", "4", flags, "Railgun glow/core colour of non-team bots: Quake III index 1-7, \"r g b\", #RRGGBB, or random"),
	bot_color2 = CreateConVar("q3npc_bot_color2", "5", flags, "Rail ring colour of non-team bots: Quake III index 1-7, \"r g b\", #RRGGBB, or random"),
}

-- when a picked up item comes back (nil = respawn switched off)
function Q3NPC.ItemRespawnAt(it)
	if not Q3NPC.cv.item_respawn:GetBool() then return nil end
	local t = Q3NPC.cv.item_respawn_time:GetFloat()
	if t <= 0 then t = it and it.respawn or 30 end
	return CurTime() + t
end

-- Quake III's color1/color2 (CG_ColorFromString: bit 1 blue, 2 green, 4 red, anything else white; so the default
-- color1 4 is red and color2 5 magenta),
-- plus Quake Live style free colours: "r g b" (0-255) or #RRGGBB / 0xRRGGBB. Returns a Color or nil.
function Q3NPC.ParseRailColor(s)
	s = string.Trim(tostring(s or ""))
	local hex = s:match("^#(%x%x%x%x%x%x)") or s:match("^0[xX](%x%x%x%x%x%x)")
	if hex then
		return Color(tonumber(hex:sub(1, 2), 16), tonumber(hex:sub(3, 4), 16), tonumber(hex:sub(5, 6), 16))
	end
	local r, g, b = s:match("^(%d+)%s+(%d+)%s+(%d+)$")
	if r then return Color(math.min(255, tonumber(r)), math.min(255, tonumber(g)), math.min(255, tonumber(b))) end
	local v = tonumber(s)
	if not v then return nil end
	v = math.floor(v)
	if v < 1 or v > 7 then return Color(255, 255, 255) end
	return Color(bit.band(v, 4) ~= 0 and 255 or 0, bit.band(v, 2) ~= 0 and 255 or 0, bit.band(v, 1) ~= 0 and 255 or 0)
end
Q3NPC.DEFAULT_COLOR1, Q3NPC.DEFAULT_COLOR2 = "4", "5"

if CLIENT then
	-- spawn settings, read by the server when you spawn a bot from the NPC tab
	CreateClientConVar("q3npc_cl_team", "0", true, true, "Team for bots you spawn (0 hostile, 1 friendly, 2 red, 3 blue)")
	CreateClientConVar("q3npc_cl_skill", "3", true, true, "Skill for bots you spawn (1-5)")
	CreateClientConVar("q3npc_cl_weapon", "", true, true, "Extra starting weapon for bots you spawn (empty = Q3 default)")
	CreateClientConVar("q3npc_cl_behavior", "default", true, true, "Behavior of bots you spawn: default (Quake III AI), crazy (crazy gauntlet: gauntlet only, charges without fear), warrior (never retreats, fights every enemy it sees)")
	CreateClientConVar("q3npc_cl_movemode", "default", true, true, "Movement of bots you spawn: default, run, walk, crouch, walkcrouch")
	CreateClientConVar("q3npc_cl_hl2mode", "0", true, true, "HL2 NPC mode for bots you spawn: they stand where they are unless fighting an enemy")
	CreateClientConVar("q3npc_cl_lerpdist", "1500", true, false, "Bots closer than this get smooth vertex animation")
	CreateClientConVar("q3npc_cl_names", "1", true, false, "Show bot names when you look at them")
	CreateClientConVar("q3npc_cl_namestyle", "0", true, false, "0 = Quake III crosshair name (fades out), 1 = detailed (team, skill, health, armor)")
	-- your railgun colours (Quake III color1 / color2; Quake Live style "r g b" or #RRGGBB also work)
	CreateClientConVar("q3npc_cl_color1", "4", true, true, "Your railgun glow and rail core colour: Quake III index 1-7, \"r g b\" or #RRGGBB")
	CreateClientConVar("q3npc_cl_color2", "5", true, true, "Your rail ring colour: Quake III index 1-7, \"r g b\" or #RRGGBB")
end

-- Quake III skirmish difficulty (bot skill 1-5), names as in the Q3 menu
Q3NPC.SkillNames = { "I Can Win", "Bring It On", "Hurt Me Plenty", "Hardcore", "Nightmare!" }

function Q3NPC.SkillName(skill)
	local i = math.Clamp(math.Round(tonumber(skill) or 3), 1, 5)
	local name = Q3NPC.SkillNames[i]
	if math.abs((tonumber(skill) or i) - i) > 0.05 then name = string.format("%s (%.1f)", name, skill) end
	return name
end

-- effect message ids (server -> client)
Q3NPC.FX_BULLET, Q3NPC.FX_RAIL, Q3NPC.FX_EXPLOSION, Q3NPC.FX_GIBS, Q3NPC.FX_TELEPORT, Q3NPC.FX_BLOOD = 1, 2, 3, 4, 5, 6

-- animation indices (1-based, animation.cfg order)
Q3NPC.ANIM = {}
for i, n in ipairs(Q3NPC.AnimNames) do Q3NPC.ANIM[n] = i end

-- the entity class new bots spawn as: the NextBot, or its engine-NPC form (q3npc_bot_npc 1)
function Q3NPC.BotClass()
	return Q3NPC.cv.bot_npc:GetBool() and "q3npc_bot_npc" or "q3npc_bot"
end

function Q3NPC.IsBot(ent)
	return IsValid(ent) and ent.IsQ3NPC == true
end

-- the team a player has joined (0 = none)
function Q3NPC.PlayerTeam(ply)
	return ply:GetNW2Int("Q3NPCTeam", 0)
end

function Q3NPC.Sound(path)
	return "q3npc/" .. path
end

-- Quake III EV_FOOTSTEP: S_StartSound on CHAN_BODY, one per 128 bobCycle units (0.4/ms running = every 320 ms),
-- never when walking, ducked or in water. The footstep wavs are quiet by themselves (rms ~1000-1400 against
-- ~4000-10000 for gunfire / pain), so they get no extra boost: a modest level keeps them a nearby sound
-- (gunfire plays at 90 dB, pain / voices 85), at Q3's own full volume relative to the wav.
Q3NPC.FOOTSTEP = { level = 60, volume = 0.45, interval = 0.32 }

