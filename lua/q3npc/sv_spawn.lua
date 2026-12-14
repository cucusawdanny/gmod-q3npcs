-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Spawning, settings from the spawning player, respawning, admin commands

local generation = 0

local function applyPlayerSettings(ply, ent)
	ent:Setup({
		team = math.Clamp(math.floor(ply:GetInfoNum("q3npc_cl_team", 0)), 0, 3),
		skill = math.Clamp(ply:GetInfoNum("q3npc_cl_skill", 3), 1, 5),
		weapon = ply:GetInfo("q3npc_cl_weapon"),
		behavior = ply:GetInfo("q3npc_cl_behavior"),
		movemode = ply:GetInfo("q3npc_cl_movemode"),
		hl2mode = ply:GetInfoNum("q3npc_cl_hl2mode", 0) ~= 0,
	})
	ent.SpawnOwner = ply
end

-- no navmesh on this map: bots can't path. Tell the spawning player once per map with a pop-up.
util.AddNetworkString("q3npc_nonavmesh")
local function navWarning(ply)
	if navmesh.GetNavAreaCount() > 0 then return end
	local msg = "[Q3 NPCs] This map has no navigation mesh: bots can't find their way. Run nav_generate (with sv_cheats 1) first."
	print(msg)
	if not IsValid(ply) or ply.q3navWarned then return end
	ply.q3navWarned = true
	ply:ChatPrint(msg)
	net.Start("q3npc_nonavmesh")
	net.Send(ply)
end
Q3NPC.NavWarning = navWarning

-- the pop-up's "Generate it now" button (admins): nav_generate needs cheats; the map reloads when done
concommand.Add("q3npc_navgenerate", function(ply)
	if IsValid(ply) and not ply:IsAdmin() then return end
	if navmesh.GetNavAreaCount() > 0 then return end
	PrintMessage(HUD_PRINTTALK, "[Q3 NPCs] Generating the navigation mesh... the map will reload when it's done.")
	RunConsoleCommand("sv_cheats", "1")
	timer.Simple(0.2, function() RunConsoleCommand("nav_generate") end)
end)

hook.Add("PlayerSpawnedNPC", "Q3NPC_Settings", function(ply, ent)
	if not Q3NPC.IsBot(ent) then return end
	applyPlayerSettings(ply, ent)
	navWarning(ply)
end)

local spawnClasses = { "info_player_deathmatch", "info_player_start", "info_player_combine", "info_player_rebel",
	"info_player_counterterrorist", "info_player_terrorist", "gmod_player_start" }

-- spots bots were just put on: two bots spawned on one spot at the same moment are stuck in each
-- other, and the first one isn't always in the way of the box search yet
local recentSpots = {}
local function reserved(pos)
	local now = CurTime()
	for i = #recentSpots, 1, -1 do
		local r = recentSpots[i]
		if now - r.t > 1.5 then table.remove(recentSpots, i)
		elseif r.pos:DistToSqr(pos) < 40 * 40 then return true end
	end
	return false
end

local function clearAt(pos)
	if reserved(pos) then return false end
	local mins, maxs = Q3NPC.HULL_MINS, Q3NPC.HULL_MAXS
	for _, e in ipairs(ents.FindInBox(pos + mins, pos + maxs)) do
		if e:IsPlayer() or e:IsNPC() or e:IsNextBot() then return false end
	end
	return true
end

-- the spot itself when nobody is on it, else the nearest free spot around it with floor under it
-- (walls and floors only: the bot already on the spot isn't a wall between it and the spot next to it,
-- which is what kept a second bot on top of the first)
local function notBody(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) end
local function freeSpotNear(pos)
	if clearAt(pos) then return pos end
	local mins, maxs = Q3NPC.HULL_MINS, Q3NPC.HULL_MAXS
	for _, r in ipairs({ 48, 80, 120, 160 }) do
		for a = 0, 315, 45 do
			local q = pos + Vector(math.cos(math.rad(a)) * r, math.sin(math.rad(a)) * r, 0)
			local hull = util.TraceHull({ start = q + Vector(0, 0, 2), endpos = q + Vector(0, 0, 2), mins = mins, maxs = maxs, mask = MASK_PLAYERSOLID, filter = notBody })
			-- (open, nobody there, in sight of the spot, and floor within a step or two below)
			if not hull.StartSolid and clearAt(q) and not util.TraceLine({ start = pos + Vector(0, 0, 32), endpos = q + Vector(0, 0, 32), mask = MASK_PLAYERSOLID, filter = notBody }).Hit then
				local down = util.TraceLine({ start = q + Vector(0, 0, 2), endpos = q - Vector(0, 0, 48), mask = MASK_PLAYERSOLID, filter = notBody })
				if down.Hit then return down.HitPos + Vector(0, 0, 2) end
			end
		end
	end
	return pos
end
Q3NPC.FreeSpawnSpot = freeSpotNear

local function randomSpawnPoint(team)
	-- a loaded Quake III map: its own spawn points (team spawns for red / blue bots on a CTF map)
	local q3 = Q3NPC.Q3MapSpawnPoints and Q3NPC.Q3MapSpawnPoints(team)
	if q3 then
		for _, sp in RandomPairs(q3) do
			if clearAt(sp.pos) then return sp.pos, sp.ang or Angle() end
		end
		-- (all taken: next to one)
		local sp = q3[math.random(#q3)]
		return freeSpotNear(sp.pos), sp.ang or Angle()
	end
	local pts = {}
	for _, c in ipairs(spawnClasses) do
		for _, e in ipairs(ents.FindByClass(c)) do pts[#pts + 1] = e end
	end
	for _, e in RandomPairs(pts) do
		if clearAt(e:GetPos()) then return e:GetPos(), e:GetAngles() end
	end
	if navmesh.GetNavAreaCount() > 0 then
		local areas = navmesh.GetAllNavAreas()
		for _ = 1, 20 do
			local a = areas[math.random(#areas)]
			if a and a:GetSizeX() > 32 and a:GetSizeY() > 32 and not a:IsUnderwater() then
				local p = a:GetCenter()
				if clearAt(p) then return p, Angle(0, math.random(0, 359), 0) end
			end
		end
	end
	return nil
end

Q3NPC.RandomSpawnPoint = randomSpawnPoint

-- a red / blue bot on a loaded Quake III map with team spawn points (CTF): Quake III always respawns a team
-- player at one of its own team's spawns (SelectCTFSpawnPoint), never where it happened to be placed
local function hasTeamSpawns(team)
	if team ~= Q3NPC.TEAM_RED and team ~= Q3NPC.TEAM_BLUE then return false end
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return false end
	local world = Q3NPC.Q3MapWorld or Q3MAP.World
	local ts = world and world.teamSpawns
	return ts and ts[team] and #ts[team] > 0 or false
end

-- G_KillBox for a teleporter exit or a player's spawn: whoever stands there (player, bot, NPC) is telefragged by
-- `ent` arriving. A team mate is telefragged too.
function Q3NPC.KillBox(ent, pos)
	for _, e in ipairs(ents.FindInBox(pos + Q3NPC.HULL_MINS, pos + Q3NPC.HULL_MAXS)) do
		if e ~= ent and IsValid(e) then
			local ok
			if e:IsPlayer() then ok = e:Alive() and e:GetMoveType() ~= MOVETYPE_NOCLIP and e:GetMoveType() ~= MOVETYPE_OBSERVER
			elseif Q3NPC.IsBot(e) then ok = not e:GetDead()
			else ok = e:IsNPC() or e:IsNextBot() end
			if ok then
				local d = DamageInfo()
				d:SetDamage(100000) -- (MOD_TELEFRAG: always a gib)
				d:SetDamageType(DMG_CRUSH)
				d:SetAttacker(ent)
				d:SetInflictor(ent)
				d:SetDamagePosition(e:WorldSpaceCenter())
				Q3NPC.InKillBox = true -- (a telefrag kills team mates too: friendly fire does not apply)
				e:TakeDamageInfo(d)
				Q3NPC.InKillBox = nil
			end
		end
	end
end

-- a player spawning on an occupied spot telefrags whoever stands there (Quake III's ClientSpawn)
hook.Add("PlayerSpawn", "Q3NPC_KillBox", function(ply)
	if ply:GetMoveType() == MOVETYPE_NOCLIP or ply:GetMoveType() == MOVETYPE_OBSERVER then return end
	Q3NPC.KillBox(ply, ply:GetPos())
end)

function Q3NPC.SpawnBot(data, pos, ang)
	local ent = ents.Create(Q3NPC.BotClass())
	if not IsValid(ent) then return nil end
	ent:SetKeyValue("q3bot", data.profile or "random")
	-- G_KillBox: whoever stands on the spot is telefragged by the bot spawning there, like in Quake III
	-- (a bot that itself spawned in the last 1.5 s isn't: the newcomer goes next to it instead, so a
	-- group spawned together doesn't kill itself)
	local victims = {}
	local now = CurTime()
	for _, e in ipairs(ents.FindInBox(pos + Q3NPC.HULL_MINS, pos + Q3NPC.HULL_MAXS)) do
		if e:IsPlayer() then
			if e:Alive() and e:GetMoveType() ~= MOVETYPE_NOCLIP and e:GetMoveType() ~= MOVETYPE_OBSERVER then victims[#victims + 1] = e end
		elseif Q3NPC.IsBot(e) then
			if not e:GetDead() and now - (e.q3SpawnTime or 0) > 1.5 then victims[#victims + 1] = e end
		elseif e:IsNPC() or e:IsNextBot() then
			victims[#victims + 1] = e
		end
	end
	-- never on a spot another bot was just put on
	if #victims == 0 then pos = freeSpotNear(pos) end
	recentSpots[#recentSpots + 1] = { pos = pos, t = CurTime() }
	ent:SetPos(pos)
	ent:SetAngles(Angle(0, ang and ang.y or 0, 0))
	ent:Spawn()
	ent:Activate()
	ent:Setup({ team = data.team, skill = data.skill, weapon = data.weapon, crazy = data.crazy, behavior = data.behavior, movemode = data.movemode, hl2mode = data.hl2mode })
	ent.SpawnOwner = data.owner
	ent.HomePos, ent.HomeAng = data.homePos or pos, data.homeAng or ang
	-- one lineage per spawned bot, shared by its respawns: removing it (undo, cleanup) stops them
	ent.Lineage = data.lineage or {}
	ent.Lineage.current = ent
	if IsValid(data.owner) then
		cleanup.Add(data.owner, "npcs", ent)
	end
	ent.q3SpawnTime = now
	for _, e in ipairs(victims) do
		if IsValid(e) then
			local d = DamageInfo()
			d:SetDamage(100000) -- (MOD_TELEFRAG: always a gib)
			d:SetDamageType(DMG_CRUSH)
			d:SetAttacker(ent)
			d:SetInflictor(ent)
			d:SetDamagePosition(e:WorldSpaceCenter())
			Q3NPC.InKillBox = true -- (a team mate is telefragged too: friendly fire does not apply)
			e:TakeDamageInfo(d)
			Q3NPC.InKillBox = nil
		end
	end
	return ent
end

-- one undo entry per spawned bot for all its respawns: the entry's function removes whichever bot of the
-- lineage is alive now and stops further respawns (a new entry per respawn filled the player's undo list,
-- so Z never reached the player's own props, jump pads and teleporters)
local function undoLineage(_, lin)
	lin.cancelled = true
	if IsValid(lin.current) then lin.current:Remove() end
end
function Q3NPC.AddBotUndo(ply, ent, text)
	if not (IsValid(ply) and IsValid(ent) and ent.Lineage) then return end
	undo.Create("Quake III Bot")
	undo.AddEntity(ent)
	undo.AddFunction(undoLineage, ent.Lineage)
	undo.SetPlayer(ply)
	if text then undo.SetCustomUndoText(text) end
	undo.Finish()
	ent.Lineage.undoEntry = true
end

function Q3NPC.ScheduleRespawn(bot)
	local mode = Q3NPC.cv.respawn:GetInt()
	if mode == 0 then return end
	local data = {
		profile = bot.ProfileKey, team = bot:GetQ3Team(), skill = bot.Skill, weapon = bot.ExtraWeapon, crazy = bot.CrazyGauntlet,
		movemode = bot.MoveMode or "default", hl2mode = bot.HL2Mode, behavior = bot.Behavior, mindOff = bot.mindOff,
		owner = bot.SpawnOwner, homePos = bot.HomePos, homeAng = bot.HomeAng,
		lineage = bot.Lineage or {},
	}
	bot.Lineage = data.lineage
	data.lineage.pending = true -- (the leaderboard keeps listing it while it waits)
	if Q3NPC.BoardChanged then Q3NPC.BoardChanged() end
	local gen = generation
	-- (the respawn delay is the earliest a bot is back, 1.7 s in Quake III; with Quake III's timing on,
	-- the bot presses respawn 1 - 2 s after it died, so it is back 1.7 - 2 s after)
	local delay = Q3NPC.cv.respawn_delay:GetFloat()
	if Q3NPC.cv.respawn_q3:GetBool() then delay = math.max(delay, 1 + math.random()) end
	-- (AIEnter_Respawn: after a death chat, BotChatTime instead of 1 - 2 s)
	if Q3NPC.cv.respawn_q3:GetBool() and bot.q3respawnchat then delay = math.max(Q3NPC.cv.respawn_delay:GetFloat(), Q3NPC.CHAT_TIME or 2) end
	timer.Simple(delay, function()
		-- undone / cleaned up while waiting to respawn
		if gen ~= generation or Q3NPC.cv.respawn:GetInt() == 0 or data.lineage.cancelled then data.lineage.pending = nil return end
		data.lineage.pending = nil
		local pos, ang
		if Q3NPC.cv.respawn:GetInt() == 2 or hasTeamSpawns(data.team) then pos, ang = randomSpawnPoint(data.team) end
		if not pos then pos, ang = data.homePos, data.homeAng end
		if not pos then return end
		local ent = Q3NPC.SpawnBot(data, pos, ang)
		if IsValid(ent) then
			-- a bot whose AI was switched off with the Bot Commander comes back the same way
			if data.mindOff and Q3NPC.SetBotMind then Q3NPC.SetBotMind(ent, false) end
			Q3NPC.FXTeleport(ent:GetPos())
			-- the old corpse no longer speaks for the lineage
			if IsValid(bot) then bot.Lineage = nil end
			-- the bot's first undo entry already covers its respawns (undoLineage); a bot spawned another way
			-- (e.g. the spawn menu, whose undo only holds the first body) gets one entry, once
			if IsValid(data.owner) and not data.lineage.undoEntry then
				Q3NPC.AddBotUndo(data.owner, ent, "Undone " .. ent:GetBotName())
			end
			sound.Play(Q3NPC.Sound("world/telein.wav"), ent:GetPos(), 80, 100)
		end
	end)
end

hook.Add("PostCleanupMap", "Q3NPC_Respawns", function() generation = generation + 1 end)

---------------------------------------------------------------------------
-- console commands
---------------------------------------------------------------------------
local teamArgs = { ffa = 0, hostile = 0, friendly = 1, red = 2, blue = 3 }

-- q3npc_add <bot name|random> [ffa|friendly|red|blue] [skill 1-5]
concommand.Add("q3npc_add", function(ply, _, args)
	if IsValid(ply) and not ply:IsAdmin() then return end
	local key = string.lower(args[1] or "random")
	if key ~= "random" and not Q3NPC.BotProfiles[key] then
		local msg = "Unknown bot. Choices: random, " .. table.concat(table.GetKeys(Q3NPC.BotProfiles), ", ")
		if IsValid(ply) then ply:ChatPrint(msg) else print(msg) end
		return
	end
	local team = teamArgs[string.lower(args[2] or "")]
	if team == nil and IsValid(ply) then team = math.floor(ply:GetInfoNum("q3npc_cl_team", 0)) end
	local skill = tonumber(args[3]) or (IsValid(ply) and ply:GetInfoNum("q3npc_cl_skill", 3)) or 3
	local pos, ang
	if IsValid(ply) then
		local tr = ply:GetEyeTrace()
		pos, ang = tr.HitPos + tr.HitNormal * 8, Angle(0, ply:EyeAngles().y + 180, 0)
	else
		pos, ang = randomSpawnPoint(team) -- (a red / blue bot: its team's spawns on a CTF map)
	end
	if not pos then return end
	local ent = Q3NPC.SpawnBot({ profile = key, team = team or 0, skill = skill, owner = ply }, pos, ang)
	if IsValid(ent) and IsValid(ply) then
		Q3NPC.AddBotUndo(ply, ent)
		navWarning(ply)
	end
end, function(cmd, argStr)
	local out = {}
	for k in pairs(Q3NPC.BotProfiles) do out[#out + 1] = cmd .. " " .. k end
	table.sort(out)
	return out
end)

concommand.Add("q3npc_removeall", function(ply)
	if IsValid(ply) and not ply:IsAdmin() then return end
	generation = generation + 1
	for _, e in ipairs(ents.FindByClass("q3npc_bot*")) do e:Remove() end
end)

-- q3npc_setskill_all <1-5>: like changing the skirmish difficulty, for every bot on the map
concommand.Add("q3npc_setskill_all", function(ply, _, args)
	if IsValid(ply) and not ply:IsAdmin() then return end
	local skill = math.Clamp(tonumber(args[1]) or 3, 1, 5)
	local n = 0
	for _, e in ipairs(ents.FindByClass("q3npc_bot*")) do
		if not e:GetDead() then
			e:Setup({ skill = skill })
			n = n + 1
		end
	end
	local msg = string.format("[Q3 NPCs] %d bots set to %s", n, Q3NPC.SkillName(skill))
	if IsValid(ply) then ply:ChatPrint(msg) else print(msg) end
end)

-- change the team of the bot you're looking at
concommand.Add("q3npc_setteam", function(ply, _, args)
	if not IsValid(ply) or not ply:IsAdmin() then return end
	local team = teamArgs[string.lower(args[1] or "")]
	local ent = ply:GetEyeTrace().Entity
	if team and Q3NPC.IsBot(ent) then ent:Setup({ team = team }) end
end)

-- recolour living bots when the bot railgun colour settings change
for _, name in ipairs({ "q3npc_bot_color1", "q3npc_bot_color2" }) do
	cvars.AddChangeCallback(name, function()
		for _, e in ipairs(ents.FindByClass("q3npc_bot*")) do
			if e.UpdateRailColors then e:UpdateRailColors() end
		end
	end, "Q3NPC_RailColor")
end

-- a player's railgun colours (q3npc_cl_color1 / color2), networked for the glow on their gun
function Q3NPC.PlayerRailColors(ply)
	local pt = Q3NPC.PlayerTeam(ply)
	if pt == Q3NPC.TEAM_RED then return Color(255, 0, 0), Color(255, 0, 0) end
	if pt == Q3NPC.TEAM_BLUE then return Color(0, 0, 255), Color(0, 0, 255) end
	local c1 = Q3NPC.ParseRailColor(ply:GetInfo("q3npc_cl_color1")) or Q3NPC.ParseRailColor(Q3NPC.DEFAULT_COLOR1)
	local c2 = Q3NPC.ParseRailColor(ply:GetInfo("q3npc_cl_color2")) or Q3NPC.ParseRailColor(Q3NPC.DEFAULT_COLOR2)
	return c1, c2
end
---------------------------------------------------------------------------
-- Quake III spawn (Player page "Quake III spawn", or FULL QUAKE): the player starts with the gauntlet only, like the
-- "Gauntlet only" bots, instead of GMod's physgun, tool gun and the rest. (Weapons picked up later stay.)
---------------------------------------------------------------------------
hook.Add("PlayerLoadout", "Q3NPC_Q3Spawn", function(ply)
	if ply:GetInfoNum("q3npc_cl_q3spawn", 0) == 0 then return end
	ply:StripWeapons()
	ply:StripAmmo()
	-- ClientSpawn: the gauntlet, the machine gun with 100 bullets, 125 health (counting down to 100)
	ply:Give("weapon_q3a_gauntlet")
	local mg = Q3NPC.Weapons[2]
	if mg then
		local g = ply:Give(mg.class)
		ply:SetAmmo(100, mg.ammoName)
		if IsValid(g) then ply:SelectWeapon(mg.class) end
	end
	ply:SetHealth((ply:GetMaxHealth() > 0 and ply:GetMaxHealth() or 100) + 25)
	return true
end)

-- settings that changed their default: a one-time reset of the old saved value (server side: Quake III movement)
hook.Add("InitPostEntity", "Q3NPC_DefaultsV2", function()
	local ver = CreateConVar("q3cfgver", "0", FCVAR_ARCHIVE, "Addon settings version (one-time default changes)")
	if ver and ver:GetInt() < 2 then
		RunConsoleCommand("q3npc_movement", "0")
		RunConsoleCommand("q3cfgver", "2")
	end
end)

---------------------------------------------------------------------------
-- "Only pick up Quake III weapons" (Player page): other weapons on the ground (Half-Life 2's, other addons') stay
-- there. The tool gun, physgun, camera and gravity gun are not weapons in this sense and still come (the campaign
-- needs the gravity gun).
---------------------------------------------------------------------------
local keepWeapons = { gmod_tool = true, weapon_physgun = true, gmod_camera = true, weapon_physcannon = true }
hook.Add("PlayerCanPickupWeapon", "Q3NPC_OnlyQ3Weapons", function(ply, wep)
	if ply:GetInfoNum("q3npc_cl_onlyq3weapons", 0) == 0 then return end
	if wep.Q3Weapon or keepWeapons[wep:GetClass()] then return end
	return false
end)
