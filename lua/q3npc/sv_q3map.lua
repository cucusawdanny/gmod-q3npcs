-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III maps loaded by the map pack (addon "quake 3 map", global Q3MAP): its route data and spawn
-- points for the bots. On hook "Q3MapLoaded"(world) the map pack provides:
--   world.reach      every reachability of the map's .aas file, in this map's coordinates:
--                    { type, from, to, time (Q3 travel time, 1/100 s) }
--   world.spawns     deathmatch spawn points { pos, ang }
--   world.teamSpawns [2] red / [3] blue: { pos, ang, initial } (CTF maps)
-- Bots walk the navmesh the map pack builds; the reachabilities it can't express (jumps over gaps,
-- barrier jumps onto ledges, deliberate drops off ledges, rocket jumps) become route links that bots
-- take when they're the quicker way, like Quake III bots do (ai.lua JumpPadVia / TraverseLink).
local S = Q3NPC.SCALE
local LINK_TYPES = { jump = true, barrierjump = true, walkoffledge = true, rocketjump = true }

Q3NPC.RouteLinks = nil
Q3NPC.Q3MapWorld = nil

local function build(world)
	Q3NPC.Q3MapWorld = world
	local links = {}
	for _, r in ipairs(world and world.reach or {}) do
		if LINK_TYPES[r.type] and isvector(r.from) and isvector(r.to) then
			links[#links + 1] = { type = r.type, from = r.from, to = r.to, time = tonumber(r.time) or 100 }
		end
	end
	Q3NPC.RouteLinks = links
	return #links
end

-- the route links bots may use now (nil without a loaded Quake III map or with the setting off)
function Q3NPC.ActiveRouteLinks()
	if not Q3NPC.cv.q3routes:GetBool() then return nil end
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return nil end
	return Q3NPC.RouteLinks
end

local function announceText()
	local n = Q3NPC.RouteLinks and #Q3NPC.RouteLinks or 0
	if Q3NPC.cv.q3routes:GetBool() then
		return string.format("[Q3 NPCs] Quake III map loaded: bots use the route data from the map (%d jump, ledge and rocket jump routes).", n)
	end
	return "[Q3 NPCs] Quake III map loaded: route data is off in Bot Settings, bots use GMod's navigation only."
end
local function announceTo(ply)
	if not (IsValid(ply) and Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) or ply.q3npcMapAnnounced == Q3MAP.World then return end
	ply.q3npcMapAnnounced = Q3MAP.World
	local msg = announceText()
	Q3NPC.Q3MapLastMessage = msg
	ply:ChatPrint(msg)
end

hook.Add("Q3MapLoaded", "Q3NPC_Routes", function(world)
	build(world)
	-- (a moment later: the player may still be joining when the map pack finishes loading)
	timer.Simple(2, function() for _, p in ipairs(player.GetAll()) do announceTo(p) end end)
end)
-- a Quake III map loaded as its own level: it's ready before anyone has joined, so everyone hears
-- about it once they're in
hook.Add("PlayerInitialSpawn", "Q3NPC_RoutesAnnounce", function(ply)
	timer.Simple(3, function() announceTo(ply) end)
end)
-- this file reloaded while a map is loaded
if Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and Q3MAP.World then build(Q3MAP.World) end

cvars.AddChangeCallback("q3npc_q3routes", function()
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return end
	-- (the setting changed: everyone hears the new state)
	for _, p in ipairs(player.GetAll()) do p.q3npcMapAnnounced = nil announceTo(p) end
end, "Q3NPC_Routes")

-- spawn points of the loaded Quake III map: red / blue bots on a CTF map use their team's spawns,
-- everyone else the deathmatch spawns (or, on a map that only has team spawns, any of them)
function Q3NPC.Q3MapSpawnPoints(team)
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return nil end
	local world = Q3NPC.Q3MapWorld or Q3MAP.World
	if not world then return nil end
	local ts = world.teamSpawns
	if ts and (team == Q3NPC.TEAM_RED or team == Q3NPC.TEAM_BLUE) and ts[team] and #ts[team] > 0 then
		local list = {}
		for _, sp in ipairs(ts[team]) do if not sp.initial then list[#list + 1] = sp end end -- respawns (team_CTF_*spawn)
		if #list == 0 then list = ts[team] end
		return list
	end
	if world.spawns and #world.spawns > 0 then return world.spawns end
	if ts then
		local list = {}
		for _, t in pairs(ts) do for _, sp in ipairs(t) do list[#list + 1] = sp end end
		if #list > 0 then return list end
	end
	return nil
end
