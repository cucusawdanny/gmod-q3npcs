-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Random Quake III pickups for maps that have none (Half-Life 2 campaign, any GMod map): while q3npc_random_items is on,
-- weapons, ammo, health, armor, powerups and holdable items turn up around each player, out of sight, a few at a time,
-- up to q3npc_random_items_max in the world. Items left far behind are taken away again to make room. Not on a loaded
-- Quake III map, which has its own items. (FULL QUAKE turns the setting on.)
local S = Q3NPC.SCALE

local cvOn = CreateConVar("q3npc_random_items", "0", FCVAR_ARCHIVE + FCVAR_NOTIFY, "Quake III weapons, ammo, health, armor and powerups appear around the players on maps that have none", 0, 1)
local cvMax = CreateConVar("q3npc_random_items_max", "24", FCVAR_ARCHIVE, "The most random Quake III items in the world at once", 1, 200)

-- relative chances (weapons and ammo are added for every Quake III weapon but the gauntlet and the machine gun's own)
local weights = {
	health_small = 3, health = 5, health_large = 3, health_mega = 0.4,
	armor_shard = 3, armor_combat = 2, armor_body = 0.8,
	quad = 0.3, regen = 0.3, haste = 0.4, enviro = 0.3, invis = 0.3, flight = 0.15,
	holdable_teleporter = 0.4, holdable_medkit = 0.4,
}
local pool, total
local function buildPool()
	pool, total = {}, 0
	local function add(key, w)
		if Q3NPC.Items[key] and w > 0 then
			total = total + w
			pool[#pool + 1] = { key, total }
		end
	end
	for key, w in pairs(weights) do add(key, w) end
	for i = 2, 9 do
		local w = Q3NPC.Weapons[i]
		if w then
			local rare = (i == 9) and 0.4 or 1 -- (the BFG)
			add("weapon_" .. w.key, 2 * rare)
			add("ammo_" .. w.key, 2 * rare)
		end
	end
end
local function pickKey()
	if not pool then buildPool() end
	local r = math.Rand(0, total)
	for _, e in ipairs(pool) do
		if r <= e[2] then return e[1] end
	end
	return pool[#pool][1]
end

local spawned = {}
local function alivePlayers()
	local t = {}
	for _, p in ipairs(player.GetAll()) do
		if p:Alive() and p:GetMoveType() ~= MOVETYPE_NOCLIP and p:GetMoveType() ~= MOVETYPE_OBSERVER then t[#t + 1] = p end
	end
	return t
end

local tr, trOut = { mask = MASK_SOLID_BRUSHONLY }, {}
tr.output = trOut
local hull = { mask = MASK_SOLID, mins = Vector(-14, -14, 0) * S, maxs = Vector(14, 14, 30) * S, output = {} }

-- a floor spot 450-1800 units from the player, free of solids, dry, and (nearer than 1100) out of the player's sight
local function findSpot(ply)
	local eye = ply:EyePos()
	local a = math.rad(math.Rand(0, 360))
	local dir = Vector(math.cos(a), math.sin(a), 0)
	local want = math.Rand(450, 1800)
	tr.start, tr.endpos, tr.filter = eye, eye + dir * want, nil
	util.TraceLine(tr)
	local d = want * trOut.Fraction - 60
	if d < 120 then return nil end
	local top = eye + dir * d
	tr.start, tr.endpos = top, top - Vector(0, 0, 400)
	util.TraceLine(tr)
	if not trOut.Hit or trOut.StartSolid or trOut.HitNormal.z < 0.7 or trOut.HitSky then return nil end
	local spot = trOut.HitPos + Vector(0, 0, 4)
	if bit.band(util.PointContents(spot + Vector(0, 0, 20)), bit.bor(CONTENTS_WATER, CONTENTS_SLIME)) ~= 0 then return nil end
	hull.start, hull.endpos, hull.output = spot, spot, hull.output
	local h = util.TraceHull(hull)
	if h.StartSolid or h.Hit then return nil end
	if d < 1100 then
		tr.start, tr.endpos = eye, spot + Vector(0, 0, 20)
		util.TraceLine(tr)
		if trOut.Fraction > 0.97 then return nil end -- (in plain view: not here, so nothing pops in in front of the player)
	end
	return spot
end

local nextTry = 0
local function tooFar(ent, players, dist)
	local p = ent:GetPos()
	for _, ply in ipairs(players) do
		if ply:GetPos():DistToSqr(p) < dist * dist then return false end
	end
	return true
end

local function clearAll()
	for i = #spawned, 1, -1 do
		if IsValid(spawned[i]) then spawned[i]:Remove() end
		spawned[i] = nil
	end
end

hook.Add("Think", "Q3NPC_RandomItems", function()
	local now = CurTime()
	if now < nextTry then return end
	nextTry = now + 1.5
	if not Q3NPC.Loaded then return end
	if not cvOn:GetBool() or (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then
		if #spawned > 0 then clearAll() end
		return
	end
	for i = #spawned, 1, -1 do
		if not IsValid(spawned[i]) then table.remove(spawned, i) end
	end
	local players = alivePlayers()
	if #players == 0 then return end
	local cap = cvMax:GetInt()
	-- full: take one far behind every player away to make room
	if #spawned >= cap then
		for i, ent in ipairs(spawned) do
			if tooFar(ent, players, 3500) then ent:Remove() table.remove(spawned, i) break end
		end
		if #spawned >= cap then return end
	end
	-- a few at a time, quicker while the world is empty of them
	local burst = #spawned < cap / 2 and 4 or 1
	for _ = 1, burst do
		if #spawned >= cap then break end
		local ply = players[math.random(#players)]
		local spot
		for _ = 1, 6 do
			spot = findSpot(ply)
			if spot then break end
		end
		if spot then
			local ent = ents.Create("q3npc_item_" .. pickKey())
			if IsValid(ent) then
				ent:SetPos(spot)
				ent:Spawn()
				ent:Activate()
				spawned[#spawned + 1] = ent
			end
		end
	end
end)

cvars.AddChangeCallback("q3npc_random_items", function(_, _, new)
	if tonumber(new) == 0 then clearAll() end
end, "Q3NPC_RandomItems")
