-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III route planning on a map loaded by the map pack, like the game's bots (be_aas_route.c):
-- the map's AAS areas and reachabilities (world.aas.areas, world.reach) form a graph whose edge costs
-- are Quake III's own travel times (1/100 s). For a goal area one backwards Dijkstra gives every area
-- its quickest next reachability towards it (AAS_AreaRouteToGoalArea); the result is cached per goal,
-- so twenty bots heading for the same item share one search. Travel types follow Q3's bot defaults
-- (TFL_DEFAULT): rocket jumps only for a bot that can make one, no BFG jumps, no lava / slime / do-not-
-- enter areas.
local S = Q3NPC.SCALE

local RUN_SPEED = 320 * S            -- walking inside an area, in this world's units per second
-- AAS_AreaTravelTime: the time (1/100 s) per Quake III unit inside an area: walking 0.33, an area only a
-- crouched bot fits in 1.3, swimming 1.0
local function areaFactor(ar)
	if not ar then return 0.33 end
	if bit.band(ar.presence or 2, 2) == 0 then return 1.3 end
	if bit.band(ar.contents or 0, 1 + 2 + 4) ~= 0 then return 1.0 end
	return 0.33
end
function Q3NPC.AASAreaFactor(area)
	local a = Q3NPC.AASActive()
	return areaFactor(a and a.areas[area])
end
local CONTENTS_LAVA, CONTENTS_SLIME, CONTENTS_DONOTENTER = 2, 4, 256
local ALLOWED = { walk = true, crouch = true, barrierjump = true, jump = true, ladder = true, walkoffledge = true,
	swim = true, waterjump = true, teleport = true, elevator = true, jumppad = true, rocketjump = true, funcbob = true }

local aas -- { world, areas, reach, incoming[area] = { reach indices }, cache = { [key] = route } }

-- the planner for the loaded map (nil without one, without area data, or with the setting off)
function Q3NPC.AASActive()
	if not Q3NPC.cv.q3routes:GetBool() then return nil end
	if not (Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return nil end
	local world = Q3NPC.Q3MapWorld or Q3MAP.World
	if not (world and world.aas and world.aas.areas and world.reach) then return nil end
	if not aas or aas.world ~= world then
		local incoming = {}
		for i, r in ipairs(world.reach) do
			if r.toArea and r.fromArea then
				local t = incoming[r.toArea]
				if not t then t = {}; incoming[r.toArea] = t end
				t[#t + 1] = i
			end
		end
		aas = { world = world, areas = world.aas.areas, reach = world.reach, incoming = incoming, cache = {}, cacheN = 0,
			-- (BotMapScripts: on q3tourney6 the bots never ride the func_bobbing)
			noBob = world.name == "q3tourney6" or world.name == "mpq3tourney6", off = {} }
	end
	return aas
end
hook.Add("Q3MapLoaded", "Q3NPC_AASReset", function() aas = nil end)

-- the area of a position (feet of a bot / player), 0 if none
function Q3NPC.AASArea(pos)
	local a = Q3NPC.AASActive()
	if not (a and Q3MAP.AreaAt) then return 0 end
	return Q3MAP.AreaAt(a.world, pos) or 0
end

local AREA_GROUNDED = 1
local function grounded(a, n) local ar = a.areas[n] return ar and bit.band(ar.flags or 0, AREA_GROUNDED) ~= 0 end
-- the area to route to for a goal point (AAS_BestReachableArea): the floor under it, so an item's or a
-- landing spot's origin above the floor (Q3 origins sit 24 units up) finds the ground area, not the air
local goalTr = { mask = MASK_PLAYERSOLID, output = {} }
local goalStart, goalEnd = Vector(), Vector()
-- (remembered per spot for 2 s: the flags' bases, items and goals are asked for by every bot every think,
-- and the trace and area lookups give the same answer for the same point)
local goalMemo, goalMemoN, goalMemoWorld = {}, 0, nil
function Q3NPC.AASGoalArea(pos)
	local a = Q3NPC.AASActive()
	if not (a and Q3MAP.AreaAt) then return 0 end
	local now = CurTime()
	if goalMemoWorld ~= a.world or goalMemoN > 512 then goalMemo, goalMemoN, goalMemoWorld = {}, 0, a.world end
	local x, y, z = pos.x, pos.y, pos.z
	local key = x * 7919 + y * 104729 + z * 1299709
	local m = goalMemo[key]
	if m and m[1] == x and m[2] == y and m[3] == z and m[5] > now then return m[4] end
	goalStart:SetUnpacked(x, y, z + 4)
	goalEnd:SetUnpacked(x, y, z - 160 * S)
	goalTr.start, goalTr.endpos = goalStart, goalEnd
	local tr = util.TraceLine(goalTr)
	local floor = tr.Hit and tr.HitPos or pos
	local n = Q3MAP.AreaAt(a.world, floor) or 0
	if not (n ~= 0 and grounded(a, n)) then
		local k = Q3MAP.AreaAt(a.world, pos) or 0
		if k ~= 0 and grounded(a, k) then n = k elseif n == 0 then n = k end
	end
	local exp = now + 2 + (key % 1000) * 0.001
	if m then m[1], m[2], m[3], m[4], m[5] = x, y, z, n, exp
	else
		goalMemo[key] = { x, y, z, n, exp }
		goalMemoN = goalMemoN + 1
	end
	return n
end

-- (a bot already in lava or slime may route through it to get out: TFL_LAVA | TFL_SLIME)
local function areaUsable(area, inLiquid)
	if not area then return false end
	local c = area.contents or 0
	if bit.band(c, CONTENTS_DONOTENTER) ~= 0 then return false end
	return inLiquid or bit.band(c, CONTENTS_LAVA + CONTENTS_SLIME) == 0
end

-- binary heap of { cost, area }
local function push(h, cost, area)
	local n = #h + 1
	h[n] = { cost, area }
	while n > 1 do
		local p = math.floor(n / 2)
		if h[p][1] <= h[n][1] then break end
		h[p], h[n] = h[n], h[p]
		n = p
	end
end
local function pop(h)
	local top = h[1]
	local last = table.remove(h)
	if #h > 0 then
		h[1] = last
		local n, size = 1, #h
		while true do
			local l, r, m = n * 2, n * 2 + 1, n
			if l <= size and h[l][1] < h[m][1] then m = l end
			if r <= size and h[r][1] < h[m][1] then m = r end
			if m == n then break end
			h[m], h[n] = h[n], h[m]
			n = m
		end
	end
	return top
end

-- a reachability that ends in a drop or a jump needs something to land on. The route data is built
-- from Quake III's bot view of the map, where bot-clip brushes are solid; the loaded map has no such
-- floor, so a ledge drop "onto" one (q3ctf4's sides) was a walk into the void. Checked once per
-- reachability: floor (or a liquid to land in) within 96 units under where it ends.
local LANDING = { walkoffledge = true, jump = true, barrierjump = true, rocketjump = true }
local function notBody(e) return not (e:IsPlayer() or e:IsNPC() or e:IsNextBot()) end
-- (a bot-wide box: a jump's end point lies right at the far edge, where a line straight down can miss)
local landTr = { mask = MASK_NPCSOLID, filter = notBody, mins = Vector(-16, -16, 0), maxs = Vector(16, 16, 4), output = {} }
local function lands(a, r)
	local ok = r.q3npcLands
	if ok == nil then
		landTr.start = r.to + Vector(0, 0, 8)
		landTr.endpos = r.to - Vector(0, 0, (24 + 96) * S)
		ok = util.TraceHull(landTr).Hit
		if not ok and Q3MAP.LiquidAt then ok = Q3MAP.LiquidAt(a.world, r.to) ~= 0 or Q3MAP.LiquidAt(a.world, r.to - Vector(0, 0, 48 * S)) ~= 0 end
		r.q3npcLands = ok
	end
	return ok
end

-- backwards Dijkstra from the goal area: next[area] = the reachability to take there, time[area] = the
-- travel time from that area to the goal. The walk inside an area, from where one reachability lands to
-- where the next one starts, is added like Q3's area travel times.
local function search(a, goal, rocketJump, inLiquid)
	local nextR, time = {}, {}
	time[goal] = 0
	local heap = { { 0, goal } }
	local reach, areas, incoming = a.reach, a.areas, a.incoming
	while #heap > 0 do
		local item = pop(heap)
		local cost, u = item[1], item[2]
		if cost <= (time[u] or math.huge) then
			local nr = nextR[u] and reach[nextR[u]]
			for _, ri in ipairs(incoming[u] or {}) do
				local r = reach[ri]
				local v = r.fromArea
				if ALLOWED[r.type] and (rocketJump or r.type ~= "rocketjump") and not (a.noBob and r.type == "funcbob")
					and not a.off[u] and (u == goal or areaUsable(areas[u], inLiquid)) and (not LANDING[r.type] or lands(a, r)) then
					local walk = nr and r.to:Distance(nr.from) / S * areaFactor(areas[u]) or 0
					local nd = cost + (r.time or 100) + walk
					if nd < (time[v] or math.huge) then
						time[v] = nd
						nextR[v] = ri
						push(heap, nd, v)
					end
				end
			end
		end
	end
	return { next = nextR, time = time }
end

---------------------------------------------------------------------------
-- Quake III's cluster / portal routing (be_aas_route.c AAS_AreaRouteToGoalArea 1585-1760,
-- AAS_UpdateAreaRoutingCache 1288-1400, AAS_UpdatePortalRoutingCache 1445-1530, AAS_PortalMaxTravelTime 566).
-- The areas are grouped in clusters joined by portal areas. Inside the goal's own cluster the travel time is
-- the quickest way that stays in it (and its portal areas), even where a way out through another cluster
-- and back is quicker ("there might be a shorter route via another cluster!!! but we don't care"). From
-- another cluster: the quickest way to a portal of the bot's cluster, plus that portal's time to the goal,
-- plus the LONGEST walk across the portal area (Quake III can't tell which way it is crossed). The walk
-- inside an area is whole hundredths of a second, at least 1 (AAS_AreaTravelTime). Measured on the stock AAS
-- files against one global shortest-path search: the first step differs for 5-10% of area / goal pairs on
-- maps of several clusters (q3dm7 5%, q3dm11 7%, q3ctf2 10%), now and then for a much longer way (q3dm11:
-- up to 12 x the shortest), so the planner routes the way Quake III does.
---------------------------------------------------------------------------
local function walkTime(ar, p, q)
	local t = math.floor(p:Distance(q) / S * areaFactor(ar))
	return t < 1 and 1 or t
end
-- may a route enter area u by reachability r (the planner's travel flags; not a disabled area)
local function entryOk(a, r, u, goal, rocketJump, inLiquid)
	return ALLOWED[r.type] and (rocketJump or r.type ~= "rocketjump") and not (a.noBob and r.type == "funcbob")
		and not a.off[u] and (u == goal or areaUsable(a.areas[u], inLiquid)) and (not LANDING[r.type] or lands(a, r))
end
-- the AAS file's portals (lump 11: the area, the front and the back cluster) and each cluster's portals
-- (lumps 12 and 13), read next to the map pack's own reader, which keeps only the areas and reachabilities:
-- many portal areas have no reachability of their own, so the clusters they join can't be told otherwise
local function parsePortals(data)
	local i32 = Q3MAP.i32
	if not i32 or #data < 124 or string.sub(data, 1, 4) ~= "EAAS" then return nil end
	local ver = i32(data, 5)
	local function hb(i)
		local b = string.byte(data, 9 + i)
		if ver == 5 then b = bit.bxor(b, (i * 119) % 256) end
		return b
	end
	local function hint(o)
		local v = hb(o) + hb(o + 1) * 256 + hb(o + 2) * 65536 + hb(o + 3) * 16777216
		if v >= 2147483648 then v = v - 4294967296 end
		return v
	end
	local function lump(n, size)
		local o, l = hint(4 + n * 8), hint(8 + n * 8)
		if o < 0 or l < 0 or o + l > #data then return nil end
		return o + 1, math.floor(l / size)
	end
	local po, pn = lump(11, 20)
	local xo, xn = lump(12, 4)
	local co, cn = lump(13, 16)
	if not (po and xo and co) then return nil end
	local portals, clusters = {}, {}
	for i = 1, pn - 1 do
		local o = po + i * 20
		portals[i] = { area = i32(data, o), front = i32(data, o + 4), back = i32(data, o + 8) }
	end
	for c = 1, cn - 1 do
		local o = co + c * 16
		local np, first = i32(data, o + 8), i32(data, o + 12)
		local list = {}
		for k = 0, np - 1 do
			if first + k < xn then list[#list + 1] = i32(data, xo + (first + k) * 4) end
		end
		clusters[c] = list
	end
	return { portals = portals, clusters = clusters }
end
local function wrapParse()
	local f = Q3MAP and Q3MAP.ParseAAS
	if not f or Q3MAP.q3npcParseAAS == f then return end
	local w = function(data, ...)
		local aas, err = f(data, ...)
		if aas and type(data) == "string" then
			local ok, p = pcall(parsePortals, data)
			if ok then aas.q3npcPortals = p end
		end
		return aas, err
	end
	Q3MAP.ParseAAS, Q3MAP.q3npcParseAAS = w, w
end
wrapParse()
hook.Add("Initialize", "Q3NPC_AASPortals", wrapParse)
hook.Add("InitPostEntity", "Q3NPC_AASPortals", wrapParse)
-- the portals and the clusters each joins; without the file's portal lump (a map loaded before this file),
-- from the clusters of the areas its reachabilities come from and lead to (the front is the lower number:
-- bspc floods the clusters in order), which misses the sides of portals without reachabilities
local function clusterInfo(a)
	local ci = a.clusters
	if ci ~= nil then return ci or nil end
	local areas = a.areas
	local portals, top = {}, 0
	for i = 1, #areas do
		local c = areas[i].cluster or 0
		if c < 0 then portals[-c] = { area = i, sides = {} } elseif c > top then top = c end
	end
	if top == 0 then a.clusters = false return nil end
	local cp = {}
	for c = 1, top do cp[c] = {} end
	local lp = a.world.aas and a.world.aas.q3npcPortals
	local fromFile = lp and lp.portals and lp.clusters and #lp.clusters >= top
	if fromFile then
		for p, po in pairs(portals) do
			local fp = lp.portals[p]
			if not (fp and fp.area == po.area) then fromFile = false break end
			po.front, po.back, po.sides = fp.front, fp.back, nil
		end
	end
	if fromFile then
		for c = 1, top do
			for _, p in ipairs(lp.clusters[c] or {}) do
				if portals[p] then cp[c][#cp[c] + 1] = p end
			end
		end
	else
		for _, r in ipairs(a.reach) do
			local f, t = r.fromArea, r.toArea
			local af, at = f and areas[f], t and areas[t]
			if af and at then
				local cf, ct = af.cluster or 0, at.cluster or 0
				if cf < 0 and ct > 0 and portals[-cf] then portals[-cf].sides[ct] = true end
				if ct < 0 and cf > 0 and portals[-ct] then portals[-ct].sides[cf] = true end
			end
		end
		for p, po in pairs(portals) do
			local lo, hi
			for c in pairs(po.sides or {}) do
				if not lo or c < lo then lo = c end
				if not hi or c > hi then hi = c end
			end
			po.front, po.back, po.sides = lo or 0, (hi and hi ~= lo) and hi or 0, nil
			if po.front > 0 then table.insert(cp[po.front], p) end
			if po.back > 0 then table.insert(cp[po.back], p) end
		end
		for c = 1, top do table.sort(cp[c]) end
	end
	ci = { portals = portals, clusterPortals = cp, top = top, fromFile = fromFile, maxT = {}, pac = {}, gac = {}, gacN = 0 }
	a.clusters = ci
	return ci
end
-- AAS_PortalMaxTravelTime: the longest walk across a portal area, from where any reachability into it ends
-- to where any out of it starts
local function portalMax(a, ci, p)
	local m = ci.maxT[p]
	if m then return m end
	m = 0
	local n = ci.portals[p].area
	local ar = a.areas[n]
	for _, lo in ipairs(ar.reach) do
		local out = a.reach[lo]
		if out and out.from then
			for _, ri in ipairs(a.incoming[n] or {}) do
				local t = walkTime(ar, a.reach[ri].to, out.from)
				if t > m then m = t end
			end
		end
	end
	ci.maxT[p] = m
	return m
end
-- AAS_UpdateAreaRoutingCache: backwards from area `goal` through cluster `cl` (and its portal areas, not
-- beyond them): t[area] the travel time to the goal (1 at the goal), r[area] the reachability to take
local function areaCache(a, ci, cl, goal, fk, rocketJump, inLiquid)
	local isPortal = (a.areas[goal].cluster or 0) < 0
	local key = (goal * 1024 + cl) * 4 + fk
	local c = (isPortal and ci.pac or ci.gac)[key]
	if c then return c end
	if not isPortal then
		if ci.gacN >= 1024 then ci.gac, ci.gacN = {}, 0 end
		ci.gacN = ci.gacN + 1
	end
	local store = isPortal and ci.pac or ci.gac
	-- (Quake III's own order: a first-in first-out list of updates, an area queued once at a time, and the
	-- links into an area newest first. The walk inside an area depends on the way on chosen there, so the
	-- order decides some times; a shortest-first search differed from Quake III for 1 pair in 100.)
	local tt, rr = { [goal] = 1 }, {}
	local queue, inq, head, tail = { goal }, { [goal] = true }, 1, 1
	local reach, areas, incoming = a.reach, a.areas, a.incoming
	while head <= tail do
		local u = queue[head]
		head = head + 1
		inq[u] = nil
		local cost = tt[u]
		local nr = rr[u] and reach[rr[u]]
		local inc = incoming[u]
		if inc then
			for k = #inc, 1, -1 do
				local ri = inc[k]
				local r = reach[ri]
				local v = r.fromArea
				local vc = areas[v] and areas[v].cluster or 0
				if (vc <= 0 or vc == cl) and entryOk(a, r, u, goal, rocketJump, inLiquid) then
					local nd = cost + (nr and walkTime(areas[u], r.to, nr.from) or 0) + (r.time or 100)
					if not tt[v] or tt[v] > nd then
						tt[v], rr[v] = nd, ri
						if not inq[v] then
							inq[v] = true
							tail = tail + 1
							queue[tail] = v
						end
					end
				end
			end
		end
	end
	c = { t = tt, r = rr }
	store[key] = c
	return c
end
-- AAS_UpdatePortalRoutingCache: each portal's travel time to the goal, cluster by cluster outwards from the
-- goal's (a goal in a portal area counts as in the portal's front cluster); going on into the next cluster
-- through a portal adds the longest walk across that portal area
local function portalCache(a, ci, goal, fk, rocketJump, inLiquid)
	local pt = {}
	local gcl = a.areas[goal].cluster or 0
	if gcl < 0 then
		pt[-gcl] = 1
		gcl = ci.portals[-gcl] and ci.portals[-gcl].front or 0
	end
	if gcl <= 0 then return pt end
	-- (one pending update per portal, changed in place while it waits, as Quake III's portalupdate list)
	local upd, inl = { [0] = { gcl, goal, 1 } }, { [0] = true }
	local list, head, tail = { 0 }, 1, 1
	while head <= tail do
		local id = list[head]
		head = head + 1
		inl[id] = nil
		local cur = upd[id]
		local cl, area, tmp = cur[1], cur[2], cur[3]
		local ac = areaCache(a, ci, cl, area, fk, rocketJump, inLiquid).t
		for _, p in ipairs(ci.clusterPortals[cl] or {}) do
			local po = ci.portals[p]
			if po.area ~= area then
				local t = ac[po.area]
				if t then
					t = t + tmp
					if not pt[p] or pt[p] > t then
						pt[p] = t
						local ncl = po.front == cl and po.back or po.front
						if ncl > 0 then
							local nu = upd[p]
							if not nu then nu = {} upd[p] = nu end
							nu[1], nu[2], nu[3] = ncl, po.area, t + portalMax(a, ci, p)
							if not inl[p] then
								inl[p] = true
								tail = tail + 1
								list[tail] = p
							end
						end
					end
				end
			end
		end
	end
	return pt
end
-- AAS_AreaRouteToGoalArea: the travel time from `area` to the goal and the reachability to take there; with
-- `origin` (where in the area it sets out) the walk from there to that reachability is added
local function q3Route(a, ci, route, area, origin, goal, fk, rocketJump, inLiquid)
	if area == goal then return 1, nil end
	local areas = a.areas
	local ar, gar = areas[area], areas[goal]
	if not (ar and gar) then return nil end
	local cl, gcl = ar.cluster or 0, gar.cluster or 0
	if cl < 0 and gcl > 0 then
		local po = ci.portals[-cl]
		if po and (po.front == gcl or po.back == gcl) then cl = gcl end
	elseif cl > 0 and gcl < 0 then
		local po = ci.portals[-gcl]
		if po and (po.front == cl or po.back == cl) then gcl = cl end
	end
	if cl > 0 and cl == gcl then
		local ac = areaCache(a, ci, cl, goal, fk, rocketJump, inLiquid)
		local t = ac.t[area]
		if t then
			local ri = ac.r[area]
			if origin and ri then t = t + walkTime(ar, origin, a.reach[ri].from) end
			return t, ri
		end
	end
	cl = ar.cluster or 0
	local pt = route.pt
	if not pt then
		pt = portalCache(a, ci, goal, fk, rocketJump, inLiquid)
		route.pt = pt
	end
	if cl < 0 then
		-- (a portal area: its time straight from the portal cache. Quake III hands back the area's first
		-- reachability here, a field it never fills in; the planner takes the one that leads on)
		local t = pt[-cl]
		if not t then return nil end
		return t, (not origin) and route.portalNext(area) or nil
	end
	if cl == 0 then return nil end
	local best, bestRi
	for _, p in ipairs(ci.clusterPortals[cl] or {}) do
		local tp = pt[p]
		if tp then
			local ac = areaCache(a, ci, cl, ci.portals[p].area, fk, rocketJump, inLiquid)
			local ta = ac.t[area]
			if ta then
				local t = tp + ta + portalMax(a, ci, p)
				local ri = ac.r[area]
				if origin and ri then t = t + walkTime(ar, origin, a.reach[ri].from) end
				if not best or t < best then best, bestRi = t, ri end
			end
		end
	end
	return best, bestRi
end
-- a route to `goal` the hierarchical way: time[area] / next[area] filled in as asked for, and
-- from(area, origin) = AAS_AreaRouteToGoalArea with an origin (what BotGetReachabilityToGoal adds up)
local function hierRoute(a, ci, goal, rocketJump, inLiquid)
	local fk = (rocketJump and 1 or 0) + (inLiquid and 2 or 0)
	local route = { hier = true }
	local time, nxt, done = {}, {}, {}
	route.from = function(area, origin) return q3Route(a, ci, route, area, origin, goal, fk, rocketJump, inLiquid) end
	route.portalNext = function(area)
		local ar = a.areas[area]
		local best, bestT
		for _, ri in ipairs(ar and ar.reach or {}) do
			local r = a.reach[ri]
			if r and r.toArea and r.from and r.to and entryOk(a, r, r.toArea, goal, rocketJump, inLiquid) then
				local t = r.toArea == goal and 1 or route.from(r.toArea, r.to)
				if t then
					t = t + (r.time or 100)
					if not bestT or t < bestT then best, bestT = ri, t end
				end
			end
		end
		return best
	end
	local function fill(area)
		done[area] = true
		local t, ri = route.from(area, nil)
		rawset(time, area, t)
		rawset(nxt, area, ri)
	end
	setmetatable(time, { __index = function(_, area)
		if done[area] or not a.areas[area] then return nil end
		fill(area)
		return rawget(time, area)
	end })
	setmetatable(nxt, { __index = function(_, area)
		if done[area] or not a.areas[area] then return nil end
		fill(area)
		return rawget(nxt, area)
	end })
	route.time, route.next = time, nxt
	return route
end
-- Quake III's routing where the map's areas have their clusters, else one search over the whole map
local function routeSearch(a, goal, rocketJump, inLiquid)
	local ci = clusterInfo(a)
	local g = a.areas[goal]
	if ci and g and (g.cluster or 0) ~= 0 then return hierRoute(a, ci, goal, rocketJump, inLiquid) end
	return search(a, goal, rocketJump, inLiquid)
end

-- AAS_EnableRoutingArea: areas taken out of routing (a closed door's while a bot goes for what opens it:
-- BotGetActivateGoal / BotEnableActivateGoalAreas) as long as `still()` says so; every route is planned again
local function clearRoutes(a)
	a.cache, a.cacheN = {}, 0
	if a.clusters then a.clusters.pac, a.clusters.gac, a.clusters.gacN = {}, {}, 0 end
end
function Q3NPC.AASDisableAreas(list, still)
	local a = Q3NPC.AASActive()
	if not a then return end
	local changed = false
	for _, n in ipairs(list) do
		if not a.off[n] then changed = true end
		a.off[n] = still
	end
	if changed then clearRoutes(a) end
end
local function refreshOff(a)
	local now = CurTime()
	if now < (a.offT or 0) then return end
	a.offT = now + 0.2
	local changed = false
	for n, still in pairs(a.off) do
		local ok, on = pcall(still)
		if not (ok and on) then
			a.off[n] = nil
			changed = true
		end
	end
	if changed then clearRoutes(a) end
end
function Q3NPC.AASAreaOff(n)
	local a = Q3NPC.AASActive()
	if not a then return false end
	if next(a.off) then refreshOff(a) end
	return a.off[n] ~= nil
end
-- the areas inside brush model `model` (AREACONTENTS_MOVER with that model number), those with
-- reachabilities first, at most 32 (MAX_ACTIVATEAREAS)
function Q3NPC.AASMoverAreas(model)
	local a = Q3NPC.AASActive()
	if not a then return {} end
	a.moverAreas = a.moverAreas or {}
	local list = a.moverAreas[model]
	if list then return list end
	local withR, without = {}, {}
	for i, ar in ipairs(a.areas) do
		local c = ar.contents or 0
		if bit.band(c, 1024) ~= 0 and bit.band(bit.rshift(c, 24), 0xFF) == model then
			if #ar.reach > 0 then withR[#withR + 1] = i else without[#without + 1] = i end
		end
	end
	list = {}
	for _, i in ipairs(withR) do if #list < 32 then list[#list + 1] = i end end
	for _, i in ipairs(without) do if #list < 32 then list[#list + 1] = i end end
	a.moverAreas[model] = list
	return list
end
-- AAS_PredictRoute (be_aas_route.c 1800-1925) with RSE_ENTERCONTENTS: the route from `area` (the bot at
-- `origin`) towards the goal step by step, until a step leads into an area with any of `contents`, the
-- goal, no route, `maxAreas` steps or over `maxTime` hundredths (each step adds its travel time and, as in
-- Quake III, the walk to it measured from the start). Returns how it ended ("contents", "goal",
-- "noroute", "limit"), the area, the time, the number of steps and the reachability into that area.
function Q3NPC.AASPredictRoute(area, origin, goal, rocketJump, inLiquid, maxAreas, maxTime, contents)
	local a = Q3NPC.AASActive()
	if not a or area == 0 or goal == 0 then return "noroute", area, 0, 0 end
	local cur, cpos, t = area, origin, 0
	local sar = a.areas[area]
	for i = 0, math.min(maxAreas, #a.areas) - 1 do
		if cur == goal then return "goal", cur, t, i end
		local _, r = Q3NPC.AASNext(cur, goal, rocketJump, inLiquid, cpos)
		if not (r and r.toArea and r.from) then return "noroute", cur, t, i end
		t = t + walkTime(sar, origin, r.from) + (r.time or 100)
		local ta = a.areas[r.toArea]
		if ta and bit.band(ta.contents or 0, contents) ~= 0 then return "contents", r.toArea, t, i + 1, r end
		cur, cpos = r.toArea, r.to
		if maxTime and t > maxTime then break end
	end
	return cur == goal and "goal" or "limit", cur, t, 0
end
-- (autotest) `n` random area / goal pairs: how often the first step differs from one search over the whole
-- map, and whether the routes inside the goal's cluster stay in it
function Q3NPC.AASRoutingCompare(n)
	local a = Q3NPC.AASActive()
	local ci = a and clusterInfo(a)
	if not ci then return nil end
	local cand = {}
	for i, ar in ipairs(a.areas) do
		if #ar.reach > 0 and bit.band(ar.flags or 0, 1) ~= 0 and (ar.cluster or 0) > 0 then cand[#cand + 1] = i end
	end
	if #cand < 2 then return nil end
	local portals = 0
	for _ in pairs(ci.portals) do portals = portals + 1 end
	local res = { pairs = 0, differ = 0, inside = 0, left = 0, clusters = ci.top, portals = portals, ms = 0 }
	for _ = 1, n do
		local g, s = cand[math.random(#cand)], cand[math.random(#cand)]
		if s ~= g then
			local old = search(a, g, false, false)
			local t0 = SysTime()
			local h = hierRoute(a, ci, g, false, false)
			local rh = h.next[s]
			res.ms = res.ms + (SysTime() - t0) * 1000
			local ro = old.next[s]
			if ro and rh then
				res.pairs = res.pairs + 1
				if a.reach[ro].toArea ~= a.reach[rh].toArea then res.differ = res.differ + 1 end
				local cl = a.areas[g].cluster
				if a.areas[s].cluster == cl and areaCache(a, ci, cl, g, 0, false, false).t[s] then
					local cur, ok = s, true
					for _ = 1, 1000 do
						if cur == g then break end
						local ri = h.next[cur]
						if not ri then ok = false break end
						cur = a.reach[ri].toArea
						local c = a.areas[cur] and a.areas[cur].cluster or 0
						if c > 0 and c ~= cl then ok = false break end
					end
					if cur ~= g then ok = false end
					if ok then res.inside = res.inside + 1 else res.left = res.left + 1 end
				end
			end
		end
	end
	return res
end

-- AAS_NextModelReachability(0, model): the first platform reachability (func_bobbing, func_plat) of the
-- brush model with this number, or nil
function Q3NPC.AASModelReach(model)
	local a = Q3NPC.AASActive()
	if not a then return nil end
	local t = a.modelReach
	if not t then
		t = {}
		for i, r in ipairs(a.reach) do
			if (r.type == "funcbob" or r.type == "elevator") and r.face and r.from and r.to then
				local m = bit.band(r.face, 0xFFFF)
				if not t[m] then t[m] = i end
			end
		end
		a.modelReach = t
	end
	return t[model]
end

-- the jump pad reachability of the pad at `pos` (a bot thrown by a pad "without knowing": be_ai_move.c
-- BotMoveToGoal looks up the pad's reachability and finishes that travel): the one that leads on towards
-- area `goal` if there are several, else the nearest; nil if the route data has none there
function Q3NPC.AASPadReach(pos, goal)
	local a = Q3NPC.AASActive()
	if not a then return nil end
	local pads = a.pads
	if not pads then
		pads = {}
		for _, r in ipairs(a.reach) do
			if r.type == "jumppad" and r.from and r.to then pads[#pads + 1] = r end
		end
		a.pads = pads
	end
	local route = goal and goal ~= 0 and a.cache[goal * 4]
	local best, bestScore
	for _, r in ipairs(pads) do
		local d = r.from - pos
		local d2 = d.x * d.x + d.y * d.y
		if d2 < (128 * S) ^ 2 and math.abs(d.z) < 120 * S then
			local score = d2
			local t = route and r.toArea and route.time[r.toArea]
			if t then score = score - 1e9 + t end -- (one that leads to the goal first, the quickest of them)
			if not bestScore or score < bestScore then best, bestScore = r, score end
		end
	end
	return best
end

-- BotGetReachabilityToGoal: of the reachabilities that leave area `from`, the one with the least travel
-- time to the goal (its own time + the time on from where it lands). Not
-- the one on the avoid list (`skip`), and none back into the area the bot just came from while the goal
-- is the same (`lastArea`) unless nothing else leads there. Returns its index and the reachability.
local function routeFor(a, goal, rocketJump, inLiquid)
	local key = goal * 4 + (rocketJump and 1 or 0) + (inLiquid and 2 or 0)
	local route = a.cache[key]
	if not route then
		if a.cacheN >= 1024 then a.cache, a.cacheN = {}, 0 end
		route = routeSearch(a, goal, rocketJump, inLiquid)
		a.cache[key] = route
		a.cacheN = a.cacheN + 1
	end
	return route
end
-- DistanceFromLineSquared: from point p to the stretch a - b
local function distSegSq(p, a, b)
	local abx, aby, abz = b.x - a.x, b.y - a.y, b.z - a.z
	local l2 = abx * abx + aby * aby + abz * abz
	local t = l2 > 0 and ((p.x - a.x) * abx + (p.y - a.y) * aby + (p.z - a.z) * abz) / l2 or 0
	t = t < 0 and 0 or (t > 1 and 1 or t)
	local dx, dy, dz = p.x - (a.x + abx * t), p.y - (a.y + aby * t), p.z - (a.z + abz * t)
	return dx * dx + dy * dy + dz * dz
end
-- BotAvoidSpots: the way to a reachability's start, or (walking, crouching, swimming, barrier and water
-- jumps) the reachability itself, passes within `radius` of a spot to avoid, nearer than where it sets out
local BETWEEN = { walk = true, crouch = true, barrierjump = true, ladder = true, swim = true, waterjump = true }
local function avoidSpot(origin, r, spots, radius)
	local r2 = radius * radius
	for _, sp in ipairs(spots) do
		local d = distSegSq(sp, origin, r.from)
		if d < r2 and sp:DistToSqr(origin) > d then return true end
		if BETWEEN[r.type] then
			d = distSegSq(sp, r.from, r.to)
			if d < r2 and sp:DistToSqr(r.from) > d then return true end
		end
	end
	return false
end
function Q3NPC.AASChoose(from, goal, pos, lastArea, skip, rocketJump, inLiquid, spots)
	local a = Q3NPC.AASActive()
	if not a or from == 0 or goal == 0 then return nil end
	if next(a.off) then refreshOff(a) end
	local ar = a.areas[from]
	if not (ar and ar.reach) then return nil end
	local route = routeFor(a, goal, rocketJump, inLiquid)
	local reach, areas = a.reach, a.areas
	local origin = spots and #spots > 0 and Vector(pos.x, pos.y, pos.z + 24 * S) or nil
	local best, bestT, back, backT
	for _, ri in ipairs(ar.reach) do
		local r = reach[ri]
		if r and ri ~= skip and r.toArea and r.from and r.to and ALLOWED[r.type] and (rocketJump or r.type ~= "rocketjump")
			and not (a.noBob and r.type == "funcbob")
			and not a.off[r.toArea] and (r.toArea == goal or areaUsable(areas[r.toArea], inLiquid)) and (not LANDING[r.type] or lands(a, r))
			and not (origin and avoidSpot(origin, r, spots, 160 * S)) then
			local t
			if r.toArea == goal then
				t = 1
			elseif route.from then
				t = route.from(r.toArea, r.to) -- (AAS_AreaTravelTimeToGoalArea from where it lands)
			else
				t = route.time[r.toArea]
				local nr = t and route.next[r.toArea] and reach[route.next[r.toArea]]
				if t and nr then t = t + r.to:Distance(nr.from) / S * areaFactor(areas[r.toArea]) end
			end
			if t then
				t = t + (r.time or 100)
				if r.toArea == lastArea then
					if not backT or t < backT then back, backT = ri, t end
				elseif not bestT or t < bestT then
					best, bestT = ri, t
				end
			end
		end
	end
	best = best or back
	if not best then return nil end
	return best, reach[best]
end

-- the reachability to take from area `from` towards area `goal` (and the remaining travel time), or nil
-- (origin: where in the area the bot sets out, AAS_AreaReachabilityToGoalArea's)
function Q3NPC.AASNext(from, goal, rocketJump, inLiquid, origin)
	local a = Q3NPC.AASActive()
	if not a or from == 0 or goal == 0 then return nil end
	if next(a.off) then refreshOff(a) end
	local key = goal * 4 + (rocketJump and 1 or 0) + (inLiquid and 2 or 0)
	local route = a.cache[key]
	if not route then
		if a.cacheN >= 1024 then a.cache, a.cacheN = {}, 0 end -- (plenty for a map: start over when full)
		route = routeSearch(a, goal, rocketJump, inLiquid)
		a.cache[key] = route
		a.cacheN = a.cacheN + 1
	end
	if origin and route.from then
		local t, ri = route.from(from, origin)
		if ri then return ri, a.reach[ri], t end
	end
	local ri = route.next[from]
	if not ri then return nil end
	return ri, a.reach[ri], route.time[from]
end
