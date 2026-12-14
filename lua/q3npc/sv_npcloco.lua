-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Legs and route for the engine-NPC form of the Quake III bot (entities/q3npc_bot_npc): stand-ins for the NextBot's
-- locomotion (self.loco) and Path("Follow") with the calls the bot's code makes, so both bot forms run the same AI.
local S = Q3NPC.SCALE
local abs, min, max, sqrt = math.abs, math.min, math.max, math.sqrt

---------------------------------------------------------------------------
-- locomotion
---------------------------------------------------------------------------
local Loco = {}
Loco.__index = Loco

function Q3NPC.NewLoco(ent)
	return setmetatable({
		ent = ent, vel = Vector(), goal = Vector(), hasGoal = false, onGround = true,
		desired = 320 * S, accel = 3200 * S, decel = 3200 * S, step = 18 * S, jumpH = 45.6 * S,
		gravity = 800 * S, drop = 250 * S, nextFloor = 0, stuckPos = Vector(), stuckT = 0,
		-- (kept for the traces: nothing new per tick)
		tr = {}, q = { mask = MASK_NPCSOLID }, a = Vector(), b = Vector(),
	}, Loco)
end

function Loco:SetDesiredSpeed(v) self.desired = v end
function Loco:GetDesiredSpeed() return self.desired end
function Loco:SetAcceleration(v) self.accel = v end
function Loco:SetDeceleration(v) self.decel = v end
function Loco:SetStepHeight(v) self.step = v end
function Loco:GetStepHeight() return self.step end
function Loco:SetJumpHeight(v) self.jumpH = v end
function Loco:GetMaxJumpHeight() return self.jumpH end
function Loco:SetGravity(v) self.gravity = v end
function Loco:GetGravity() return self.gravity end
function Loco:SetDeathDropHeight(v) self.drop = v end
function Loco:GetDeathDropHeight() return self.drop end
function Loco:SetMaxYawRate() end
function Loco:IsAreaTraversable(area) return not area:IsBlocked() end
function Loco:IsOnGround() return self.onGround end
function Loco:IsClimbing() return self.climb ~= nil end
function Loco:IsStuck() return self.stuck == true end
function Loco:GetVelocity() return Vector(self.vel) end
function Loco:SetVelocity(v) self.vel:Set(v) end
-- walk toward a spot this tick (called again every tick it should go on)
function Loco:Approach(goal) self.goal:Set(goal) self.hasGoal = true end
function Loco:ClearStuck() self.stuck, self.stuckT = nil, CurTime() end

function Loco:LeaveGround()
	self.onGround = false
	self.groundEnt = nil
	self.ent:SetGroundEntity(NULL)
end

-- up or down a nav ladder: straight along it to its end, then over onto the area there
function Loco:Climb(top, exit)
	if self.climb then return end
	self.climb = { Vector(top), Vector(exit) }
	self:LeaveGround()
end

function Loco:ClimbStep(pos, dt)
	local c, v = self.climb, self.vel
	local to = c[1]
	local d = to - pos
	local len = d:Length()
	local most = 200 * S * dt
	if len <= most then
		pos:Set(to)
		table.remove(c, 1)
		if #c == 0 then
			self.climb = nil
			v:Zero()
			self.onGround, self.nextFloor = true, 0 -- (the floor check that follows settles it)
		end
	else
		d:Mul(1 / len)
		v:Set(d) v:Mul(200 * S)
		pos:Add(d * most)
	end
	return true
end

function Loco:Jump()
	if not self.onGround then return end
	self.vel.z = sqrt(2 * max(self.gravity, 800 * S) * self.jumpH)
	self:LeaveGround()
end

function Loco:Trace(from, to)
	local q = self.q
	q.start, q.endpos, q.output = from, to, self.tr
	util.TraceHull(q)
	return self.tr
end

function Loco:Land(ground)
	self.onGround = true
	self.vel.z = 0
	-- (the engine's own ground entity and FL_ONGROUND: what Entity:IsOnGround answers)
	if not IsValid(ground) then ground = game.GetWorld() end
	if self.groundEnt ~= ground then
		self.groundEnt = ground
		self.ent:SetGroundEntity(ground)
	end
end

-- along the floor: lifted by the step height, forward (sliding along what is in the way), then down onto the ground
function Loco:Walk(pos, dt)
	local v, a, b = self.vel, self.a, self.b
	local mx, my = v.x * dt, v.y * dt
	local x, y, z = pos.x, pos.y, pos.z
	local lift = self.step
	a:SetUnpacked(x, y, z) b:SetUnpacked(x, y, z + lift)
	local tr = self:Trace(a, b)
	local top = tr.HitPos.z
	if tr.StartSolid then
		-- (a lift or platform that rose into the feet: from a step up, if there is room; else wedged, and the bot's
		-- own Unembed gets it out)
		if self:Trace(b, b).StartSolid then return false end
		top = z + lift
	end
	x, y = pos.x, pos.y
	for _ = 1, 3 do
		if mx * mx + my * my < 0.0001 then break end
		a:SetUnpacked(x, y, top) b:SetUnpacked(x + mx, y + my, top)
		tr = self:Trace(a, b)
		if tr.StartSolid then break end
		local hx, hy = tr.HitPos.x, tr.HitPos.y
		x, y = hx, hy
		if not tr.Hit then break end
		local nx, ny = tr.HitNormal.x, tr.HitNormal.y
		local len = sqrt(nx * nx + ny * ny)
		if len < 0.01 then break end
		nx, ny = nx / len, ny / len
		local left = 1 - tr.Fraction
		mx, my = mx * left, my * left
		local into = mx * nx + my * ny
		mx, my = mx - nx * into, my - ny * into
		into = v.x * nx + v.y * ny
		if into < 0 then v.x, v.y = v.x - nx * into, v.y - ny * into end
	end
	-- down: the lift back, and a step further for stairs going down
	a:SetUnpacked(x, y, top) b:SetUnpacked(x, y, z - self.step - 1)
	tr = self:Trace(a, b)
	if tr.Hit and not tr.StartSolid and tr.HitNormal.z >= 0.7 then
		pos:SetUnpacked(x, y, tr.HitPos.z)
		self:Land(tr.Entity)
	elseif tr.Hit then
		pos:SetUnpacked(x, y, z) -- (too steep to stand on)
		if tr.HitNormal.z < 0.7 then self:LeaveGround() end
	else
		pos:SetUnpacked(x, y, z)
		self:LeaveGround()
	end
	return true
end

-- off the ground: no steering, gravity, sliding along what it hits
function Loco:Fly(pos, dt)
	local v, a, b = self.vel, self.a, self.b
	local vz = v.z
	v.z = vz - self.gravity * dt
	local mx, my, mz = v.x * dt, v.y * dt, (vz + v.z) * 0.5 * dt
	for _ = 1, 3 do
		if mx * mx + my * my + mz * mz < 0.0001 then break end
		a:Set(pos) b:SetUnpacked(pos.x + mx, pos.y + my, pos.z + mz)
		local tr = self:Trace(a, b)
		if tr.StartSolid then
			b:SetUnpacked(pos.x, pos.y, pos.z + self.step)
			if self:Trace(b, b).StartSolid then return false end
			pos:Set(b) -- (a platform that came up into a falling bot)
			return true
		end
		pos:Set(tr.HitPos)
		if not tr.Hit then break end
		local n = tr.HitNormal
		if n.z >= 0.7 and v.z <= 0 then self:Land(tr.Entity) break end
		local left = 1 - tr.Fraction
		mx, my, mz = mx * left, my * left, mz * left
		local into = mx * n.x + my * n.y + mz * n.z
		mx, my, mz = mx - n.x * into, my - n.y * into, mz - n.z * into
		into = v.x * n.x + v.y * n.y + v.z * n.z
		if into < 0 then v.x, v.y, v.z = v.x - n.x * into, v.y - n.y * into, v.z - n.z * into end
		pos:Add(n * 0.05)
	end
	return true
end

function Loco:Update(now, dt)
	local ent, v = self.ent, self.vel
	local pos = ent:GetPos()
	local q = self.q
	q.mins, q.maxs = ent:GetCollisionBounds()
	q.filter, q.collisiongroup = ent, ent:GetCollisionGroup()
	local going = self.hasGoal
	self.hasGoal = false
	local moved = false
	-- carried by what it stands on (Half-Life 2 lifts, trains, moving brushes; a Quake III map's movers are carried by
	-- the bot's own RideMover)
	local g = self.onGround and self.groundEnt or nil
	local rides = g and IsValid(g) and not g:IsWorld() and not g:IsPlayer() and not g:IsNPC() and g:GetClass() ~= "q3map_mover"
	if rides then
		local gp = g:GetPos()
		if self.carryEnt == g then
			local d = gp - self.carryPos
			if not d:IsZero() and d:LengthSqr() < 64 * 64 then pos:Add(d) moved = true end
		end
		self.carryEnt, self.carryPos = g, gp
	else
		self.carryEnt = nil
	end
	if self.climb then
		moved = self:ClimbStep(pos, dt)
		going = false
	elseif self.onGround then
		local wx, wy = 0, 0
		if going then
			local dx, dy = self.goal.x - pos.x, self.goal.y - pos.y
			local len = sqrt(dx * dx + dy * dy)
			if len > 1 then wx, wy = dx / len * self.desired, dy / len * self.desired end
		end
		local dx, dy = wx - v.x, wy - v.y
		local len = sqrt(dx * dx + dy * dy)
		local most = (going and self.accel or self.decel) * dt
		if len > most then dx, dy = dx / len * most, dy / len * most end
		v.x, v.y, v.z = v.x + dx, v.y + dy, 0
		-- (standing still: the floor is only looked for 5 times a second)
		-- (on anything but the world: every tick, it may move away)
		if rides or (g and IsValid(g) and not g:IsWorld()) or v.x * v.x + v.y * v.y > 1 or now >= self.nextFloor then
			self.nextFloor = now + 0.2
			moved = self:Walk(pos, dt) or moved
		end
	else
		moved = self:Fly(pos, dt)
	end
	if moved then ent:SetPos(pos) end
	-- (Entity:GetVelocity is the engine's: kept in step with the legs)
	ent:SetAbsVelocity(v)
	-- the NextBot's OnStuck / OnUnStuck: asked to walk but hardly any way made for a second
	if not going then
		self.stuckT = now
		self.stuckPos:Set(pos)
	elseif now - self.stuckT >= 1 then
		if pos:DistToSqr(self.stuckPos) < (16 * S) ^ 2 then
			self.stuck = true
			if ent.OnStuck then ent:OnStuck() end
		elseif self.stuck then
			self.stuck = nil
			if ent.OnUnStuck then ent:OnUnStuck() end
		end
		self.stuckT = now
		self.stuckPos:Set(pos)
	end
end

---------------------------------------------------------------------------
-- route: A* over the nav areas, asking the bot's own path cost
---------------------------------------------------------------------------
local Route = {}
Route.__index = Route

function Q3NPC.NewPath()
	return setmetatable({ tolerance = 16 * S, index = 1 }, Route)
end

function Route:SetMinLookAheadDistance() end
function Route:SetGoalTolerance(v) self.tolerance = v end
function Route:IsValid() return self.pts ~= nil and self.index <= #self.pts end
function Route:GetLength() return self.length or 0 end
function Route:GetEnd() return self.pts and self.pts[#self.pts] end
function Route:GetCurrentGoal() return self.pts and self.segs[self.index] end
function Route:Invalidate() self.pts = nil end

local function push(heap, f, a)
	local i = #heap + 1
	while i > 1 do
		local p = math.floor(i / 2)
		if heap[p].f <= f then break end
		heap[i] = heap[p]
		i = p
	end
	heap[i] = { f = f, a = a }
end
local function pop(heap)
	local top, last = heap[1], table.remove(heap)
	local n = #heap
	if n > 0 then
		local i = 1
		while true do
			local c = i * 2
			if c > n then break end
			if c < n and heap[c + 1].f < heap[c].f then c = c + 1 end
			if heap[c].f >= last.f then break end
			heap[i] = heap[c]
			i = c
		end
		heap[i] = last
	end
	return top.a
end

local function areaAt(pos)
	return navmesh.GetNavArea(pos, 120) or navmesh.GetNearestNavArea(pos)
end

-- true when the goal's area was reached; else the route ends at the closest area found, like PathFollower's partial path
function Route:Compute(bot, goal, cost)
	self.pts = nil
	local pos = bot:GetPos()
	local from, to = areaAt(pos), areaAt(goal)
	if not (IsValid(from) and IsValid(to)) then return false end
	local target = to:GetCenter()
	local g, parent, done, heap = { [from] = 0 }, {}, {}, {}
	local best, bestD = from, from:GetCenter():DistToSqr(target)
	push(heap, 0, from)
	local via = {} -- (areas reached over a ladder)
	local n, found = 0, false
	while #heap > 0 and n < 4000 do
		local a = pop(heap)
		if a == to then best, found = a, true break end
		if not done[a] then
			done[a] = true
			n = n + 1
			local d = a:GetCenter():DistToSqr(target)
			if d < bestD then best, bestD = a, d end
			for _, b in ipairs(a:GetAdjacentAreas()) do
				if not done[b] then
					a:SetCostSoFar(g[a])
					local c = cost(b, a, nil, nil, -1)
					if c >= 0 and (not g[b] or c < g[b]) then
						g[b], parent[b], via[b] = c, a, nil
						push(heap, c + b:GetCenter():Distance(target), b)
					end
				end
			end
				for _, l in ipairs(a:GetLadders()) do
					local up = l:GetBottomArea() == a
					local ends = up and { l:GetTopForwardArea(), l:GetTopLeftArea(), l:GetTopRightArea(), l:GetTopBehindArea() } or { l:GetBottomArea() }
					for _, b in pairs(ends) do
						if IsValid(b) and b ~= a and not done[b] and not b:IsBlocked() then
							local c = g[a] + a:GetCenter():Distance(b:GetCenter()) + l:GetLength()
							if not g[b] or c < g[b] then
								g[b], parent[b], via[b] = c, a, { ladder = l, up = up }
								push(heap, c + b:GetCenter():Distance(target), b)
							end
						end
					end
				end
		end
	end
	local chain = { best }
	while parent[chain[#chain]] do chain[#chain + 1] = parent[chain[#chain]] end
	local pts, climbs = {}, {}
	for i = #chain - 1, 1, -1 do
		-- across the shared edge: the spot on this area nearest the next, then the spot on the next nearest that
		local p, q = chain[i + 1], chain[i]
		local lv = via[q]
		if lv then
			-- to the ladder's near end, then the climb: along it (held off its face) and over onto the next area
			local l = lv.ladder
			local off = l:GetNormal() * 17
			local foot, head = l:GetBottom() + off, l:GetTop() + off
			if not lv.up then foot, head = head, foot end
			local exit = q:GetClosestPointOnArea(head)
			pts[#pts + 1] = foot
			climbs[#pts] = { top = head, exit = exit }
			pts[#pts + 1] = exit
		else
			local out = p:GetClosestPointOnArea(q:GetCenter())
			local into = q:GetClosestPointOnArea(out)
			pts[#pts + 1] = into
			if i > 1 then pts[#pts + 1] = q:GetClosestPointOnArea((into + q:GetCenter()) * 0.5) end
		end
	end
	pts[#pts + 1] = found and Vector(goal) or best:GetClosestPointOnArea(goal)
	local segs, length, last = {}, 0, pos
	for i, p in ipairs(pts) do
		segs[i] = { pos = p, climb = climbs[i] }
		length = length + last:Distance(p)
		last = p
	end
	self.pts, self.segs, self.length, self.index = pts, segs, length, 1
	return found
end

function Route:Update(bot)
	local pts = self.pts
	if not pts or bot.loco:IsClimbing() then return end
	local pos = bot:GetPos()
	local near = max(self.tolerance, 12 * S) ^ 2
	local p = pts[self.index]
	while p do
		local dx, dy = p.x - pos.x, p.y - pos.y
		local c = self.segs[self.index].climb
		if c then
			if dx * dx + dy * dy > (32 * S) ^ 2 or abs(p.z - pos.z) > 64 * S then break end
			self.index = self.index + 1
			bot.loco:Climb(c.top, c.exit)
			return
		end
		if dx * dx + dy * dy > near or abs(p.z - pos.z) > 64 * S then break end
		self.index = self.index + 1
		p = pts[self.index]
	end
	if not p then self.pts = nil return end
	local loco = bot.loco
	loco:Approach(p)
	-- a ledge up to the next point: jump when close to it
	local dx, dy = p.x - pos.x, p.y - pos.y
	if loco:IsOnGround() and not self.segs[self.index].climb and p.z - pos.z > loco:GetStepHeight() and dx * dx + dy * dy < min(48 * S, 64) ^ 2 then loco:Jump() end
end
