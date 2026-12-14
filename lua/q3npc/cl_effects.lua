-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Client effects ported from cgame: cg_localents.c (local entity types), cg_effects.c
-- (smoke puffs, explosions, bleeding, gibs, teleport), cg_weapons.c (impacts, trails, brass,
-- tracers, rail, lightning) and cg_marks.c (impact marks). Sizes are Quake units * SCALE,
-- times are milliseconds like the original.

-- No JIT for this file's functions (jit.off on this chunk and the functions in it; nothing global).
-- On the 64-bit build's LuaJIT 2.1 the draw code, which calls into the engine every few lines, kept
-- compiling traces: ~150 KB of trace memory a frame in a 20-bot fight and frames at ~95 fps, 1% low
-- ~50. Interpreted it allocates almost nothing: 157 fps, 1% low 83 (autotest "perf 20 bots").
if jit and jit.off then jit.off(true, true) end

local S = Q3NPC.SCALE
local W = Q3NPC.Weapons
local floor, random, rand = math.floor, math.random, function() return math.random(0, 32767) end
local function crandom() return math.Rand(-1, 1) end
local function ms() return CurTime() * 1000 end

local cvOldRail = CreateClientConVar("q3npc_cl_oldrail", "1", true, false, "1 = Quake III 1.32 default rail (core beam), 0 = rail with spiral rings")
local cvBrass = CreateClientConVar("q3npc_cl_brasstime", "2500", true, false, "How long ejected shells stay (ms), 0 = off")
local cvRailTime = CreateClientConVar("q3npc_cl_railtrailtime", "400", true, false, "How long the rail trail stays, ms (cg_railTrailTime, Quake III default 400)")
local cvMarks = CreateClientConVar("q3npc_cl_marks", "1", true, false, "Impact marks")
local cvShadows = CreateClientConVar("q3npc_cl_shadows", "1", true, false, "Blob shadows under bots")

local LE_MARK, LE_EXPLOSION, LE_SPRITE_EXPLOSION, LE_FRAGMENT, LE_MOVE_SCALE_FADE, LE_FALL_SCALE_FADE,
	LE_FADE_RGB, LE_SCALE_FADE = 0, 1, 2, 3, 4, 5, 6, 7

local LEF_PUFF_DONT_SCALE, LEF_TUMBLE = 1, 2
local MARK_TOTAL_TIME, MARK_FADE_TIME, MAX_MARKS = 10000, 1000, 256
local SINK_TIME = 1000
local GRAVITY = 800 * S

local WHITE = { 255, 255, 255, 255 }
local localEnts = {}
local marks = {}

local function snd(path, pos, level)
	sound.Play(Q3NPC.Sound(path), pos, level or 80, 100, 1)
end

-- Over the cap, the oldest smoke / blood puff makes room; gibs and other fragments only go when
-- there are no puffs left. (Evicting the oldest entry of any kind dropped the gibs, which live 5-8 s,
-- the moment a busy fight filled the list: you heard the splat and saw nothing.)
-- 512 is Quake 3's own limit (MAX_LOCAL_ENTITIES): at 768 a 20-bot fight kept ~500 blood trail puffs
-- alive and the effects alone cost ~5 ms a frame
local MAX_LOCAL_ENTS = 512
-- finished entries are kept for reuse (with their colour table and the puff's own vectors): a big
-- fight makes hundreds of blood trail puffs a second, and each new one was 3 tables and 6 vectors of
-- garbage, the main source of the collection hitches left in a 20-bot fight
local lePool, lePoolN = {}, 0
local function freeAt(i)
	local le = table.remove(localEnts, i)
	if le and lePoolN < MAX_LOCAL_ENTS then
		lePoolN = lePoolN + 1
		lePool[lePoolN] = le
	end
end
local function evictOne()
	for i = 1, #localEnts do
		local t = localEnts[i].leType
		if t ~= LE_FRAGMENT then freeAt(i) return end
	end
	freeAt(1)
end
local function alloc(leType)
	local le
	if lePoolN > 0 then
		le = lePool[lePoolN]
		lePool[lePoolN] = nil
		lePoolN = lePoolN - 1
		-- (only the owned pieces stay: every other field of the old entry goes)
		local c, tb, o, td, rgba = le.ownColor, le.ownTrBase, le.ownOrigin, le.ownTrDelta, le.ownRgba
		for k in pairs(le) do le[k] = nil end
		le.ownColor, le.ownTrBase, le.ownOrigin, le.ownTrDelta, le.ownRgba = c, tb, o, td, rgba
		c[1], c[2], c[3], c[4] = 1, 1, 1, 1
		le.color = c
		le.leType, le.startTime, le.endTime, le.leFlags, le.rotation = leType, ms(), ms(), 0, 0
	else
		local c = { 1, 1, 1, 1 }
		le = { leType = leType, startTime = ms(), endTime = ms(), leFlags = 0, color = c, ownColor = c, rotation = 0 }
	end
	if #localEnts >= MAX_LOCAL_ENTS then evictOne() end
	localEnts[#localEnts + 1] = le
	return le
end

-- BG_EvaluateTrajectory for TR_LINEAR / TR_GRAVITY / TR_STATIONARY
local function evalPos(le, t)
	if le.trType == "stationary" then return Vector(le.trBase) end
	local dt = (t - le.trTime) * 0.001
	local p = le.trBase + le.trDelta * dt
	if le.trType == "gravity" then p.z = p.z - 0.5 * GRAVITY * dt * dt end
	return p
end
-- the same, written into out (no new vector)
local function evalPosInto(le, t, out)
	local bx, by, bz = le.trBase:Unpack()
	if le.trType == "stationary" then out:SetUnpacked(bx, by, bz) return out end
	local dt = (t - le.trTime) * 0.001
	local dx, dy, dz = le.trDelta:Unpack()
	local z = bz + dz * dt
	if le.trType == "gravity" then z = z - 0.5 * GRAVITY * dt * dt end
	out:SetUnpacked(bx + dx * dt, by + dy * dt, z)
	return out
end

---------------------------------------------------------------------------
-- cg_marks.c
---------------------------------------------------------------------------
function Q3NPC.ImpactMark(shader, origin, dir, orientation, r, g, b, a, alphaFade, radius, temporary)
	if not cvMarks:GetBool() then return end
	local m = { shader = shader, origin = origin, dir = dir, orientation = orientation, color = { r, g, b, a },
		alphaFade = alphaFade, radius = radius * S, time = ms() }
	if temporary then
		m.temporary = true
		Q3NPC.DrawPoly(shader, Q3NPC.MarkVerts(origin, dir, orientation, m.radius, r * 255, g * 255, b * 255, a * 255), { time = 0 })
		return
	end
	if #marks >= MAX_MARKS then table.remove(marks, 1) end
	marks[#marks + 1] = m
end

local markCtx = { time = 0 }
local function drawMarks(now)
	local eye = EyePos()
	for i = #marks, 1, -1 do
		local mp = marks[i]
		if now > mp.time + MARK_TOTAL_TIME then
			table.remove(marks, i)
		elseif mp.origin:DistToSqr(eye) > 3000 * 3000 then
			-- too far to see: kept, not drawn
		else
			local r, g, b, a = mp.color[1] * 255, mp.color[2] * 255, mp.color[3] * 255, mp.color[4] * 255
			-- fade out the energy bursts
			if mp.shader == "gfx/damage/plasma_mrk" then
				local fade = 450 - 450 * ((now - mp.time) / 3000)
				if fade < 255 then
					if fade < 0 then fade = 0 end
					r, g, b = mp.color[1] * fade, mp.color[2] * fade, mp.color[3] * fade
				end
			end
			-- fade all marks out with time
			local t = mp.time + MARK_TOTAL_TIME - now
			if t < MARK_FADE_TIME then
				local fade = 255 * t / MARK_FADE_TIME
				if mp.alphaFade then a = fade else r, g, b = mp.color[1] * fade, mp.color[2] * fade, mp.color[3] * fade end
			end
			-- geometry is built once; only the fade colour changes
			local v = mp.verts
			if not v then
				v = Q3NPC.MarkVerts(mp.origin, mp.dir, mp.orientation, mp.radius, r, g, b, a)
				mp.verts = v
			end
			for k = 1, 4 do
				local vk = v[k]
				vk[4], vk[5], vk[6], vk[7] = r, g, b, a
			end
			Q3NPC.BatchQuad(mp.shader, v, markCtx)
		end
	end
	Q3NPC.FlushBatches()
end

---------------------------------------------------------------------------
-- cg_effects.c
---------------------------------------------------------------------------
-- CG_SmokePuff. Smoke is capped: past MAX_PUFFS live puffs a new one isn't drawn at all (the
-- returned table is a throwaway), so a rocket barrage can't fill the screen or eat the frame.
local MAX_PUFFS = 160
local puffCount, puffCountAt = 0, -1
local function livePuffs()
	local fn = FrameNumber()
	if fn ~= puffCountAt then
		puffCountAt = fn
		puffCount = 0
		for i = 1, #localEnts do
			local t = localEnts[i].leType
			if t == LE_MOVE_SCALE_FADE or t == LE_SCALE_FADE then puffCount = puffCount + 1 end
		end
		local dbg = Q3NPC.Debug
		if dbg and puffCount > (dbg.puffPeak or 0) then dbg.puffPeak = puffCount end
	end
	return puffCount
end
function Q3NPC.SmokePuff(p, vel, radius, r, g, b, a, duration, startTime, fadeInTime, leFlags, shader)
	local le
	if shader ~= "bloodtrail" and livePuffs() >= MAX_PUFFS then
		le = { leType = LE_MOVE_SCALE_FADE }
	else
		le = alloc(LE_MOVE_SCALE_FADE)
		puffCount = puffCount + 1
	end
	le.leFlags = leFlags or 0
	le.radius = radius * S
	le.rotation = random() * 360
	le.shaderTime = startTime
	le.startTime = startTime
	le.fadeInTime = fadeInTime or 0
	le.endTime = startTime + duration
	if le.fadeInTime > startTime then
		le.lifeRate = 1 / (le.endTime - le.fadeInTime)
	else
		le.lifeRate = 1 / (le.endTime - le.startTime)
	end
	-- (a pooled entry reuses its own colour tables and vectors; the throwaway one over the cap makes new ones)
	local c = le.ownColor or {}
	c[1], c[2], c[3], c[4] = r, g, b, a
	le.color = c
	local tb, o, td = le.ownTrBase or Vector(), le.ownOrigin or Vector(), le.ownTrDelta or Vector()
	tb:Set(p)
	o:Set(p)
	td:Set(vel)
	td:Mul(S)
	if le.ownColor then le.ownTrBase, le.ownOrigin, le.ownTrDelta = tb, o, td end
	le.trType, le.trTime, le.trBase, le.trDelta = "linear", startTime, tb, td
	le.origin = o
	le.shader = shader
	local rgba = le.ownRgba or {}
	rgba[1], rgba[2], rgba[3], rgba[4] = r * 255, g * 255, b * 255, 255
	if le.ownColor then le.ownRgba = rgba end
	le.rgba = rgba
	return le
end

-- CG_MakeExplosion
function Q3NPC.MakeExplosion(origin, dir, model, shader, msec, isSprite)
	local offset = rand() % 64
	local ex = alloc(isSprite and LE_SPRITE_EXPLOSION or LE_EXPLOSION)
	if isSprite then
		ex.rotation = rand() % 360
		ex.origin = origin + dir * 16 * S
	else
		ex.origin = Vector(origin)
		local ang = dir:Angle()
		ang:RotateAroundAxis(dir, rand() % 360)
		ex.angles = ang
	end
	ex.startTime = ms() - offset
	ex.endTime = ex.startTime + msec
	ex.shaderTime = ex.startTime
	ex.model = model
	ex.shader = shader
	ex.color = { 1, 1, 1, 1 }
	return ex
end

-- CG_Bleed
function Q3NPC.Bleed(origin)
	local ex = alloc(LE_EXPLOSION)
	ex.startTime = ms()
	ex.endTime = ex.startTime + 500
	ex.shaderTime = ex.startTime
	ex.origin = Vector(origin)
	ex.sprite = true
	ex.rotation = rand() % 360
	ex.radius = 24 * S
	ex.shader = "bloodexplosion"
end

-- CG_LaunchGib
local function launchGib(origin, velocity, model)
	local le = alloc(LE_FRAGMENT)
	le.startTime = ms()
	le.endTime = le.startTime + 5000 + random() * 3000
	le.origin = Vector(origin)
	le.angles = Angle()
	le.model = model
	le.trType, le.trBase, le.trDelta, le.trTime = "gravity", Vector(origin), velocity * S, ms()
	le.bounceFactor = 0.6
	le.bounceSound = "blood"
	le.markType = "blood"
end

-- (the autotest counts the gib pieces on screen)
function Q3NPC.CountGibs()
	local n = 0
	for _, le in ipairs(localEnts) do if le.model and string.find(le.model, "models/gibs/", 1, true) then n = n + 1 end end
	return n
end

-- CG_GibPlayer
function Q3NPC.GibPlayer(origin)
	local dbg = Q3NPC.Debug
	if dbg then dbg.gibs = (dbg.gibs or 0) + 1 end -- (autotest: gibbed deaths in a perf window)
	local function v() return Vector(crandom() * 250, crandom() * 250, 250 + crandom() * 250) end
	launchGib(origin, v(), (rand() % 2 == 0) and "models/gibs/skull.md3" or "models/gibs/brain.md3")
	for _, g in ipairs({ "abdomen", "arm", "chest", "fist", "foot", "forearm", "intestine", "leg", "leg" }) do
		launchGib(origin, v(), "models/gibs/" .. g .. ".md3")
	end
end

-- CG_SpawnEffect
function Q3NPC.SpawnEffect(org)
	local le = alloc(LE_FADE_RGB)
	le.startTime = ms()
	le.endTime = le.startTime + 500
	le.lifeRate = 1 / (le.endTime - le.startTime)
	le.color = { 1, 1, 1, 1 }
	le.shaderTime = le.startTime
	le.model = "models/misc/telep.md3"
	le.shader = "teleporteffect"
	le.origin = Vector(org)   -- Q3 subtracts 24 from the player origin: that is our feet
	le.angles = Angle()
end

---------------------------------------------------------------------------
-- cg_weapons.c
---------------------------------------------------------------------------
-- CG_MachineGunEjectBrass / CG_ShotgunEjectBrass. org = Q3 player origin, ang = player angles
local BRASS_SPIN_SG, BRASS_SPIN_MG = Angle(1, 0.5, 0), Angle(2, 1, 0) -- (read only, shared)
function Q3NPC.EjectBrass(weapon, org, ang)
	local brassTime = cvBrass:GetInt()
	if brassTime <= 0 then return end
	-- (the axes in numbers, AngleVectors: a shell was ~15 new vectors, angles and a closure, and the
	-- machine gun ejects one every shot)
	local p, y, r = ang:Unpack()
	p, y, r = math.rad(p), math.rad(y), math.rad(r)
	local sp, cp, sy, cy, sr, cr = math.sin(p), math.cos(p), math.sin(y), math.cos(y), math.sin(r), math.cos(r)
	local fx, fy, fz = cp * cy, cp * sy, -sp
	local lx, ly, lz = sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, sr * cp -- (left = -right)
	local ux, uy, uz = cr * sp * cy + sr * sy, cr * sp * sy - sr * cy, cr * cp
	local ox, oy, oz = org:Unpack()
	local count = weapon == 3 and 2 or 1
	for i = 1, count do
		local le = alloc(LE_FRAGMENT)
		local vx, vy, vz
		if weapon == 3 then
			vx, vy, vz = 60 + 60 * crandom(), i == 1 and 40 + 10 * crandom() or -40 + 10 * crandom(), 100 + 50 * crandom()
			le.endTime = ms() + brassTime * 3 + brassTime * random()
			le.bounceFactor = 0.3
			le.model = "models/weapons2/shells/s_shell.md3"
		else
			vx, vy, vz = 0, -50 + 40 * crandom(), 100 + 50 * crandom()
			le.endTime = ms() + brassTime + (brassTime / 4) * random()
			le.bounceFactor = 0.4
			le.model = "models/weapons2/shells/m_shell.md3"
		end
		local ax, ay, az = 8, weapon == 3 and 0 or -4, 24
		-- (the entry's own vectors, kept across reuse)
		local o, tb, td = le.ownOrigin or Vector(), le.ownTrBase or Vector(), le.ownTrDelta or Vector()
		le.ownOrigin, le.ownTrBase, le.ownTrDelta = o, tb, td
		o:SetUnpacked(ox + (fx * ax + lx * ay + ux * az) * S, oy + (fy * ax + ly * ay + uy * az) * S, oz + (fz * ax + lz * ay + uz * az) * S)
		tb:Set(o)
		td:SetUnpacked((fx * vx + lx * vy + ux * vz) * S, (fy * vx + ly * vy + uy * vz) * S, (fz * vx + lz * vy + uz * vz) * S)
		le.origin = o
		le.trType, le.trBase, le.trTime = "gravity", tb, ms() - (weapon == 3 and 0 or rand() % 16)
		le.trDelta = td
		le.angBase = Angle(rand() % 32, rand() % 32, rand() % 32)
		le.angDelta = weapon == 3 and BRASS_SPIN_SG or BRASS_SPIN_MG
		le.angTime = ms()
		le.leFlags = LEF_TUMBLE
		le.bounceSound = "brass"
	end
end

-- CG_RailTrail. start = flash origin, color1/color2 = 0-1 tables
function Q3NPC.RailTrail(startPos, endPos, color1, color2)
	local start = startPos - Vector(0, 0, 4 * S)
	local le = alloc(LE_FADE_RGB)
	le.startTime = ms()
	le.endTime = le.startTime + math.max(50, cvRailTime:GetFloat())
	le.lifeRate = 1 / (le.endTime - le.startTime)
	le.shaderTime = le.startTime
	le.rail = true
	le.origin = Vector(start)
	le.oldorigin = Vector(endPos)
	le.color = { color1[1] * 0.75, color1[2] * 0.75, color1[3] * 0.75, 1 }
	if cvOldRail:GetBool() then
		le.origin.z = le.origin.z - 8 * S
		le.oldorigin.z = le.oldorigin.z - 8 * S
		return
	end
	local vec = endPos - start
	local len = vec:Length() / S
	vec:Normalize()
	local temp = vec:Angle():Up()
	local axis = {}
	for i = 0, 35 do
		local rad = math.rad(i * 10)
		axis[i] = temp * math.cos(rad) + vec:Cross(temp) * math.sin(rad)
	end
	local move = start + vec * 20 * S
	local j = 18
	local skip = -1
	for i = 0, len, 5 do
		if i ~= skip then
			skip = i + 5
			local r = alloc(LE_MOVE_SCALE_FADE)
			r.leFlags = LEF_PUFF_DONT_SCALE
			r.startTime = ms()
			r.endTime = r.startTime + floor(i / 2) + 600
			r.lifeRate = 1 / (r.endTime - r.startTime)
			r.shaderTime = r.startTime
			r.radius = 1.1 * S
			r.shader = "raildisc"
			r.rgba = { color2[1] * 255, color2[2] * 255, color2[3] * 255, 255 }
			r.color = { color2[1] * 0.75, color2[2] * 0.75, color2[3] * 0.75, 1 }
			r.trType, r.trTime = "linear", ms()
			r.trBase = move + axis[j] * 4 * S
			r.trDelta = axis[j] * 6 * S
			r.origin = Vector(r.trBase)
		end
		move = move + vec * 5 * S
		j = (j + 1) % 36
	end
end

-- CG_Tracer (cg_tracerwidth 1, cg_tracerlength 100)
local function tracer(source, dest)
	local forward = dest - source
	local len = forward:Length()
	if len < 100 * S then return end
	forward:Normalize()
	local b = 50 * S + random() * (len - 60 * S)
	local e = math.min(b + 100 * S, len)
	local start, finish = source + forward * b, source + forward * e
	local view = EyeAngles()
	local vl, vu = -view:Right(), view:Up()
	local line0, line1 = forward:Dot(vl), forward:Dot(vu)
	local right = vl * line1 - vu * line0
	right:Normalize()
	local w = 1 * S
	local le = alloc(LE_EXPLOSION)
	le.startTime = ms()
	le.endTime = le.startTime + 33 -- Q3 adds the tracer poly for a single frame
	le.poly = {
		{ finish + right * w, 0, 1, 255, 255, 255, 255 },
		{ finish - right * w, 1, 0, 255, 255, 255, 255 },
		{ start - right * w, 1, 1, 255, 255, 255, 255 },
		{ start + right * w, 0, 0, 255, 255, 255, 255 },
	}
	le.shader = "gfx/misc/tracer"
	snd("weapons/machinegun/buletby1.wav", (start + finish) * 0.5, 70)
end

-- CG_MissileHitWall
function Q3NPC.MissileHitWall(weapon, origin, dir, color1, color2, world)
	local mark, radius, sfx, mod, shader, light = nil, 32, nil, nil, nil, 0
	local lightColor = { 1, 1, 0 }
	local isSprite, duration = false, 600
	if weapon == 6 then
		local r = rand() % 4
		sfx = r < 2 and "weapons/lightning/lg_hit2.wav" or (r == 2 and "weapons/lightning/lg_hit.wav" or "weapons/lightning/lg_hit3.wav")
		mark, radius = "gfx/damage/hole_lg_mrk", 12
	elseif weapon == 4 then
		mod, shader, sfx, mark, radius, light, isSprite = "models/weaphits/boom01.md3", "grenadeexplosion", "weapons/rocket/rocklx1a.wav", "gfx/damage/burn_med_mrk", 64, 300, true
	elseif weapon == 5 then
		mod, shader, sfx, mark, radius, light, isSprite, duration = "models/weaphits/boom01.md3", "rocketexplosion", "weapons/rocket/rocklx1a.wav", "gfx/damage/burn_med_mrk", 64, 300, true, 1000
		lightColor = { 1, 0.75, 0 }
	elseif weapon == 7 then
		mod, shader, sfx, mark, radius = "models/weaphits/ring02.md3", "railexplosion", "weapons/plasma/plasmx1a.wav", "gfx/damage/plasma_mrk", 24
	elseif weapon == 8 then
		mod, shader, sfx, mark, radius = "models/weaphits/ring02.md3", "plasmaexplosion", "weapons/plasma/plasmx1a.wav", "gfx/damage/plasma_mrk", 16
	elseif weapon == 9 then
		mod, shader, sfx, mark, radius, isSprite = "models/weaphits/boom01.md3", "bfgexplosion", "weapons/rocket/rocklx1a.wav", "gfx/damage/burn_med_mrk", 32, true
	elseif weapon == 3 then
		mod, shader, mark, radius = "models/weaphits/bullet.md3", "bulletexplosion", "gfx/damage/bullet_mrk", 4
	else -- machinegun
		mod, shader, mark, radius = "models/weaphits/bullet.md3", "bulletexplosion", "gfx/damage/bullet_mrk", 8
		local r = rand() % 4
		sfx = r == 0 and "weapons/machinegun/ric1.wav" or (r == 1 and "weapons/machinegun/ric2.wav" or "weapons/machinegun/ric3.wav")
	end
	if sfx then snd(sfx, origin, 80) end
	if mod then
		local le = Q3NPC.MakeExplosion(origin, dir, mod, shader, duration, isSprite)
		le.light = light
		le.lightColor = lightColor
		if weapon == 7 and color1 then le.color = { color1[1], color1[2], color1[3], 1 } end
	end
	if world and mark then
		local alphaFade = mark == "gfx/damage/plasma_mrk"
		local c = (weapon == 7 and color2) or { 1, 1, 1 }
		Q3NPC.ImpactMark(mark, origin, dir, random() * 360, c[1], c[2], c[3], 1, alphaFade, radius, false)
	end
end

-- CG_MissileHitPlayer
function Q3NPC.MissileHitPlayer(weapon, origin, dir)
	Q3NPC.Bleed(origin)
	if weapon == 4 or weapon == 5 then
		Q3NPC.MissileHitWall(weapon, origin, dir, nil, nil, false)
	end
end

-- CG_Bullet
function Q3NPC.Bullet(shooterMuzzle, endPos, normal, flesh, world)
	if shooterMuzzle and random() < 0.4 then tracer(shooterMuzzle, endPos) end
	if flesh then
		Q3NPC.Bleed(endPos)
	else
		Q3NPC.MissileHitWall(2, endPos, normal, nil, nil, world)
	end
end

-- CG_RocketTrail (also used for grenades). Q3 puts a puff every 50 ms; here every 100 ms (with the
-- callers' shorter trail times that's about a quarter of the smoke), and none for far-off missiles.
local TRAIL_STEP, TRAIL_FAR = 100, 3000 * S
function Q3NPC.MissileTrail(ent, radius, trailTime, drawPos)
	local now = ms()
	local pos = drawPos or ent:GetPos()
	local last = ent.q3trailTime or now
	local lastPos = ent.q3trailPos or pos
	ent.q3trailTime, ent.q3trailPos = now, pos
	if pos == lastPos or pos:DistToSqr(EyePos()) > TRAIL_FAR * TRAIL_FAR then return end
	local step = TRAIL_STEP
	local t = step * floor((last + step) / step)
	for tt = t, now, step do
		local f = now > last and (tt - last) / (now - last) or 1
		local le = Q3NPC.SmokePuff(LerpVector(f, lastPos, pos), Vector(), radius, 1, 1, 1, 0.33, trailTime, tt, 0, 0, "smokepuff")
		le.leType = LE_SCALE_FADE
	end
end

---------------------------------------------------------------------------
-- cg_localents.c: per-frame update + draw
---------------------------------------------------------------------------
local function fragmentBounce(le, tr)
	if le.markType == "blood" then
		Q3NPC.ImpactMark("bloodmark", tr.HitPos, tr.HitNormal, random() * 360, 1, 1, 1, 1, true, 16 + rand() % 32, false)
	end
	le.markType = nil
	if le.bounceSound == "blood" and rand() % 2 == 0 then
		snd("player/gibimp" .. (rand() % 3 + 1) .. ".wav", tr.HitPos, 70)
	end
	le.bounceSound = nil
	-- CG_ReflectVelocity (in numbers, into the piece's own trajectory vectors: a bounce made five new ones)
	local hitTime = ms()
	local vx, vy, vz = le.trDelta:Unpack()
	if le.trType == "gravity" then vz = vz - GRAVITY * (hitTime - le.trTime) * 0.001 end
	local nx, ny, nz = tr.HitNormal:Unpack()
	local dot2 = (vx * nx + vy * ny + vz * nz) * 2
	local bf = le.bounceFactor
	local td, tb = le.ownFragDelta, le.ownFragBase
	if not td then td, tb = Vector(), Vector(); le.ownFragDelta, le.ownFragBase = td, tb end
	td:SetUnpacked((vx - nx * dot2) * bf, (vy - ny * dot2) * bf, (vz - nz * dot2) * bf)
	local hx, hy, hz = tr.HitPos:Unpack()
	tb:SetUnpacked(hx + nx * 0.5, hy + ny * 0.5, hz + nz * 0.5)
	le.trDelta, le.trBase = td, tb
	le.trTime = hitTime
	if tr.AllSolid or (nz > 0 and td.z < 40 * S) then
		le.trType = "stationary"
	end
end

local fragTrOut = {}
-- (100 ms: the straight look-ahead strays at most ~1 unit from the arc; each trace is four new vectors)
local LOOK_AHEAD = 100 -- ms
local NO_HIT = { Hit = false }
local lookPos = Vector()
local fragTrIn = { mask = MASK_SOLID_BRUSHONLY, output = fragTrOut } -- (one trace input / output for every moving gib / shell)
local bloodStep = 150
local bloodPos = Vector() -- (a blood trail puff's spawn position, copied by SmokePuff)
local function updateFragment(le, now, prevNow)
	if le.trType == "stationary" then
		-- (at rest: no new vector a frame, only while sinking away at the end)
		local t = le.endTime - now
		if t < SINK_TIME then
			local o = le.sinkOrigin
			if not o then o = Vector(); le.sinkOrigin = o end
			local x, y, z = le.trBase:Unpack()
			o:SetUnpacked(x, y, z - 16 * S * (1 - t / SINK_TIME))
			le.drawOrigin = o
		else
			le.drawOrigin = le.trBase
		end
		return
	end
	-- (two position vectors per gib, used in turn: the new position never overwrites the old one)
	if not le.posA then le.posA, le.posB = Vector(), Vector() end
	local newOrigin = le.origin == le.posA and le.posB or le.posA
	evalPosInto(le, now, newOrigin)
	-- Every trace result is four new vectors, and ~100 gibs in flight traced every frame were most of the
	-- garbage of a gib fight. One trace along the next LOOK_AHEAD ms of the flight clears the frames in
	-- between (the path is the same, up to a fraction of a unit of the parabola's bend); when it shows
	-- a surface ahead, the gib is traced every frame as before until it has bounced.
	-- When the look-ahead trace shows a surface, the piece hits it at that point when the flight gets
	-- there (the time along the trace): kept from that one trace (its hit vectors are the piece's own:
	-- each trace makes new ones) instead of a trace every frame until it bounces, which was most of the
	-- garbage of a gib fight
	local tr
	local lh = le.lookHit
	if lh then
		if now >= lh.t then
			tr = lh
			le.lookHit = nil
		else
			tr = NO_HIT
		end
	elseif le.clearUntil and now < le.clearUntil then
		tr = NO_HIT
	else
		le.clearUntil = nil
		evalPosInto(le, now + LOOK_AHEAD, lookPos)
		fragTrIn.start, fragTrIn.endpos = le.origin, lookPos
		tr = util.TraceLine(fragTrIn)
		if not tr.Hit and not tr.StartSolid then
			le.clearUntil = now + LOOK_AHEAD
			tr = NO_HIT
		elseif tr.StartSolid or tr.Fraction <= 0 then
			-- (already at the surface: bounce now, as the trace every frame did)
			fragTrIn.start, fragTrIn.endpos = le.origin, newOrigin
			tr = util.TraceLine(fragTrIn)
		else
			local h = le.ownHit
			if not h then h = {}; le.ownHit = h end
			h.Hit, h.AllSolid, h.HitPos, h.HitNormal = true, tr.AllSolid, tr.HitPos, tr.HitNormal
			-- (the time the flight reaches the hit: the trace ran from the last drawn position to the one
			-- LOOK_AHEAD from now)
			local t0 = math.max(prevNow, le.trTime)
			h.t = t0 + (now + LOOK_AHEAD - t0) * tr.Fraction
			if now >= h.t then tr = h else le.lookHit = h tr = NO_HIT end
		end
	end
	if not tr.Hit then
		le.origin = newOrigin
		if bit.band(le.leFlags, LEF_TUMBLE) ~= 0 and le.angBase then
			local dt = (now - le.angTime) * 0.001
			if not le.angOwn then le.angles, le.angOwn = Angle(), true end
			le.angles:SetUnpacked(le.angBase.p + le.angDelta.p * dt, le.angBase.y + le.angDelta.y * dt, le.angBase.r + le.angDelta.r * dt)
		end
		if le.bounceSound == "blood" then
			-- CG_BloodTrail
			local t = bloodStep * floor((prevNow + bloodStep) / bloodStep)
			local t2 = bloodStep * floor(now / bloodStep)
			local la = Q3NPC.Debug and Q3NPC.Debug.leAlloc -- (the autotest's allocation split)
			while t <= t2 do
				local m0 = la and collectgarbage("count")
				-- (SmokePuff copies the position: one scratch vector will do)
				local blood = Q3NPC.SmokePuff(evalPosInto(le, t, bloodPos), vector_origin, 20, 1, 1, 1, 1, 2000, t, 0, 0, "bloodtrail")
				if la then la.puffs = (la.puffs or 0) + 1 la.puffKB = (la.puffKB or 0) + collectgarbage("count") - m0 end
				blood.leType = LE_FALL_SCALE_FADE
				blood.trDelta:SetUnpacked(0, 0, 40 * S) -- (its own vector, set in place)
				t = t + bloodStep
			end
		end
	else
		local la = Q3NPC.Debug and Q3NPC.Debug.leAlloc
		local m0 = la and collectgarbage("count")
		fragmentBounce(le, tr)
		le.clearUntil = nil
		-- (into the piece's position vector not in use: the new position never overwrites the old one)
		local o = le.origin == le.posA and le.posB or le.posA
		o:Set(le.trBase)
		le.origin = o
		if la then la.bounces = (la.bounces or 0) + 1 la.bounceKB = (la.bounceKB or 0) + collectgarbage("count") - m0 end
	end
	le.drawOrigin = le.origin
end

local lastNow = 0
local fragOpts = { pass = "opaque" }
-- (one shader context for the batched puffs: BatchQuad only reads it when it draws a timed shader at once)
local puffCtxT = { time = 0 }
local puffPos = Vector() -- (a puff's drawn position: used at once, so one vector will do)
local function puffCtx(le, now)
	puffCtxT.time = (now - (le.shaderTime or le.startTime)) / 1000
	return puffCtxT
end
-- a small thing at o is worth drawing: in front of the camera, inside the view cone (with a margin),
-- and not so far that it's under a pixel (gibs and shells keep moving either way)
local viewFwd, viewCos, coneAt = Vector(1, 0, 0), 0, 0
local FRAG_FAR2 = (5000 * S) ^ 2
-- (the eye and the view direction as numbers, set once a frame by the opaque pass)
local vEx, vEy, vEz, vFx, vFy, vFz = 0, 0, 0, 1, 0, 0
local function fragVisible(o)
	local ox, oy, oz = o:Unpack()
	local dx, dy, dz = ox - vEx, oy - vEy, oz - vEz
	local len2 = dx * dx + dy * dy + dz * dz
	if len2 < 4096 then return true end
	if len2 > FRAG_FAR2 then return false end
	return dx * vFx + dy * vFy + dz * vFz > viewCos * math.sqrt(len2)
end
local drawLocalEntsInner
local function drawLocalEnts(translucentPass)
	-- the opaque pass (gibs, shells) draws in one render state batch
	if translucentPass then return drawLocalEntsInner(true) end
	Q3NPC.BeginShaderBatch()
	local ok, err = pcall(drawLocalEntsInner, false)
	Q3NPC.EndShaderBatch()
	if not ok then error(err) end
end
drawLocalEntsInner = function(translucentPass)
	local now = ms()
	local eye = EyePos()
	if not translucentPass then
		-- (on a Quake III map the floors are the map pack's brush entities, which a world-only trace
		-- doesn't see: gibs and shells fell straight through them. Q3NPC.WorldTr picks the trace for the map)
		fragTrIn.mask, fragTrIn.filter = MASK_SOLID_BRUSHONLY, nil
		Q3NPC.WorldTr(fragTrIn)
		-- the view cone: half the diagonal field of view, plus some margin for the chunk's size
		viewFwd = EyeAngles():Forward()
		vEx, vEy, vEz = eye:Unpack()
		vFx, vFy, vFz = viewFwd:Unpack()
		-- (render.GetViewSetup builds a table of vectors and angles every call: the field of view is
		-- read twice a second, which follows zooming well enough for a culling cone with a margin)
		if now > coneAt then
			coneAt = now + 500
			local vs = render.GetViewSetup and render.GetViewSetup()
			local fov = vs and vs.fov or 90
			local aspect = ScrW() / math.max(1, ScrH())
			local half = math.atan(math.tan(math.rad(fov) * 0.5) * math.sqrt(1 + aspect * aspect) / aspect)
			viewCos = math.cos(math.min(math.pi * 0.5, half + math.rad(8)))
		end
	end
	-- (the autotest's per-type timing: off unless Q3NPC.Debug.leProf is set)
	local dbg = Q3NPC.Debug
	local prof = dbg and dbg.leProf
	local t0, tlast
	for i = #localEnts, 1, -1 do
		local le = localEnts[i]
		if prof then
			local nowT = SysTime()
			if tlast then prof[tlast] = (prof[tlast] or 0) + nowT - t0 end
			t0, tlast = nowT, (translucentPass and "T" or "O") .. tostring(le.leType) .. (le.model and le.leType == LE_FRAGMENT and (le.bounceSound == "brass" and "brass" or "gib") or "")
			prof["n" .. tlast] = (prof["n" .. tlast] or 0) + 1
		end
		if now >= le.endTime then
			freeAt(i)
		else
			local t = le.leType
			if t == LE_FRAGMENT then
				if not translucentPass then
					-- (the autotest's allocation split: off unless Q3NPC.Debug.leAlloc is set)
					local la = dbg and dbg.leAlloc
					local m0 = la and collectgarbage("count")
					updateFragment(le, now, lastNow)
					if la then local m1 = collectgarbage("count"); la.fragUpdate = (la.fragUpdate or 0) + m1 - m0; m0 = m1 end
					local md3 = false
					if fragVisible(le.drawOrigin or le.origin) then
						-- (the model looked up once per piece)
						md3 = le.md3
						if md3 == nil then md3 = Q3NPC.LoadMD3(le.model) or false; le.md3 = md3 end
					end
					if md3 then
						-- light sampling is costly with many gibs and shells: refresh it every 100 ms
						local o = le.drawOrigin or le.origin
						if not le.lightAt or now > le.lightAt then
							le.lightAt = now + 100
							local lc = le.lightColor
							if not lc then lc = {}; le.lightColor = lc end
							-- (in 1/255 steps, what the screen shows, and one sample shared by the pieces in
							-- one small cell: Q3NPC.AmbientCell)
							local ox, oy, oz = o:Unpack()
							lc[1], lc[2], lc[3] = Q3NPC.AmbientCell(o, ox, oy, oz, now)
						end
						fragOpts.lightColor = le.lightColor
						-- a gib or shell at rest keeps one matrix (only its height changes while it sinks)
						local m
						if le.trType == "stationary" then
							-- (at rest and not sinking yet, the matrix stays as it is: no update a frame)
							m = le.restMat
							if not m then m = Q3NPC.AngleMatrix(le.angles or angle_zero, o); le.restMat = m
							elseif o ~= le.restAt then m:SetTranslation(o) end
							le.restAt = o == le.trBase and o or nil
						else
							m = le.moveMat
							if not m then m = Matrix(); le.moveMat = m end
							Q3NPC.AngleMatrixInto(m, le.angles or angle_zero, o)
						end
						-- (a gib or shell is one still frame with simple shaders: the lean draw)
						Q3NPC.DrawMD3Static(md3, m, le.lightColor)
					end
					if la then la.fragDraw = (la.fragDraw or 0) + collectgarbage("count") - m0 end
				end
			elseif translucentPass then
				if t == LE_FADE_RGB then
					-- (this effect's own context, options and matrix, refilled every frame: no new ones)
					local c = (le.endTime - now) * le.lifeRate
					local cr, cg, cb = le.color[1] * c, le.color[2] * c, le.color[3] * c
					local ctx = le.ctx
					if not ctx then ctx = {}; le.ctx = ctx end
					ctx.time = (now - le.shaderTime) / 1000
					if le.rail then
						Q3NPC.DrawRailCore(le.origin, le.oldorigin, cr * 255, cg * 255, cb * 255, ctx)
					elseif le.model then
						local md3 = Q3NPC.LoadMD3(le.model)
						if md3 then
							local o = le.dopts
							if not o then o = { override = le.shader, light = false }; le.dopts = o end
							o.time, o.r, o.g, o.b, o.a = ctx.time, cr, cg, cb, c
							local m = le.mat
							if not m then m = Matrix(); le.mat = m end
							Q3NPC.DrawMD3(md3, 0, 0, 0, nil, Q3NPC.AngleMatrixInto(m, le.angles, le.origin), o)
						end
					end
				elseif t == LE_MOVE_SCALE_FADE or t == LE_SCALE_FADE or t == LE_FALL_SCALE_FADE then
					local c
					if t == LE_MOVE_SCALE_FADE and le.fadeInTime > le.startTime and now < le.fadeInTime then
						c = 1 - (le.fadeInTime - now) / (le.fadeInTime - le.startTime)
					else
						c = (le.endTime - now) * le.lifeRate
					end
					local radius = le.radius
					local origin = le.origin
					if t == LE_MOVE_SCALE_FADE then
						if bit.band(le.leFlags, LEF_PUFF_DONT_SCALE) == 0 then radius = le.radius * (1 - c) + 8 * S end
						origin = evalPosInto(le, now, puffPos)
					elseif t == LE_SCALE_FADE then
						radius = le.radius * (1 - c) + 8 * S
					else
						local bx, by, bz = le.trBase:Unpack()
						puffPos:SetUnpacked(bx, by, bz - (1 - c) * le.trDelta.z)
						origin = puffPos
						radius = le.radius * (1 - c) + 16 * S
					end
					if origin:Distance(eye) < le.radius then
						freeAt(i)
					else
						local rgba = le.rgba or WHITE
						Q3NPC.BatchQuad(le.shader, Q3NPC.SpriteVertsPooled(origin, radius, le.rotation, rgba[1], rgba[2], rgba[3], 255 * c * le.color[4]),
							puffCtx(le, now))
					end
				elseif t == LE_SPRITE_EXPLOSION then
					local c = math.min(1, (le.endTime - now) / (le.endTime - le.startTime))
					local ctx = le.ctx
					if not ctx then ctx = {}; le.ctx = ctx end
					ctx.time = (now - le.shaderTime) / 1000
					Q3NPC.DrawSprite(le.shader, le.origin, (42 * (1 - c) + 30) * S, le.rotation, 255, 255, 255, 255 * c * 0.33, ctx)
				elseif t == LE_EXPLOSION then
					local tm = le.ctx
					if not tm then tm = {}; le.ctx = tm end
					tm.time = (now - (le.shaderTime or le.startTime)) / 1000
					if le.poly then
						Q3NPC.DrawPoly(le.shader, le.poly, tm)
					elseif le.sprite then
						Q3NPC.DrawSprite(le.shader, le.origin, le.radius, le.rotation, 255, 255, 255, 255, tm)
					elseif le.model then
						local md3 = Q3NPC.LoadMD3(le.model)
						if md3 then
							local o = le.dopts
							if not o then o = { override = le.shader, r = le.color[1], g = le.color[2], b = le.color[3], a = 1, light = false }; le.dopts = o end
							o.time = tm.time
							local m = le.mat
							if not m then m = Matrix(); le.mat = m end
							Q3NPC.DrawMD3(md3, 0, 0, 0, nil, Q3NPC.AngleMatrixInto(m, le.angles, le.origin), o)
						end
					end
				end
				-- explosion dlights (CG_AddExplosion / CG_AddSpriteExplosion)
				if (t == LE_EXPLOSION or t == LE_SPRITE_EXPLOSION) and le.light and le.light > 0 then
					local l = (now - le.startTime) / (le.endTime - le.startTime)
					l = l < 0.5 and 1 or 1 - (l - 0.5) * 2
					Q3NPC.AddLight(le.origin, le.light * l, le.lightColor[1], le.lightColor[2], le.lightColor[3])
				end
			end
		end
	end
	if prof and tlast then prof[tlast] = (prof[tlast] or 0) + SysTime() - t0 end
	if translucentPass then
		local f0 = prof and SysTime()
		Q3NPC.FlushBatches()
		if prof then prof.Tflush = (prof.Tflush or 0) + SysTime() - f0 end
	else lastNow = now end
end

hook.Add("PostDrawOpaqueRenderables", "Q3NPC_LocalEnts", function(depth, sky)
	if sky then return end
	drawLocalEnts(false)
end)

hook.Add("PostDrawTranslucentRenderables", "Q3NPC_LocalEnts", function(depth, sky)
	if sky then return end
	drawMarks(ms())
	drawLocalEnts(true)
end)

-- CG_PlayerShadow: temporary mark under a player-like entity
-- (one trace input / output table and one quad, reused: a shadow under every bot every frame made
-- a trace table, a mark table and a quad of tables and vectors each time)
local shOut = {}
local shIn = { start = Vector(), endpos = Vector(), mins = Vector(-15, -15, 0) * S, maxs = Vector(15, 15, 2) * S,
	mask = MASK_PLAYERSOLID_BRUSHONLY, output = shOut }
local shCorners = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }
local shCtx = { time = 0 }
-- the shadows of a frame are gathered while the bots' bodies are drawn and drawn together, in one mesh,
-- right after the opaque world and bodies and before anything translucent (Quake III's markShadow is a
-- polygonOffset decal: decals sort before translucent surfaces). A draw call per bot was a large part
-- of drawing 50 bots. (Quads are kept from frame to frame: no new tables.)
local shQuads, shN = {}, 0
local function shadowQuad()
	shN = shN + 1
	local q = shQuads[shN]
	if not q then
		q = { { Vector(), 0, 0, 0, 0, 0, 255 }, { Vector(), 1, 0, 0, 0, 0, 255 }, { Vector(), 1, 1, 0, 0, 0, 255 }, { Vector(), 0, 1, 0, 0, 0, 255 } }
		shQuads[shN] = q
	end
	return q
end
hook.Add("PreDrawTranslucentRenderables", "Q3NPC_Shadows", function(depth, sky)
	if shN == 0 or depth then return end
	if not sky then
		Q3NPC.DrawQuads("markshadow", shQuads, shCtx, shN)
		local dbg = Q3NPC.Debug
		if dbg and dbg.shadowQuads then dbg.shadowQuads = dbg.shadowQuads + shN end -- (autotest)
	end
	shN = 0
end)
-- cache (optional, the bot's own table): the floor under it is traced again only every 50 ms while
-- it's far from the camera (beyond 800: the shadow follows the bot every frame either way, only the
-- floor's height and slope are that old); close by, every frame
local SHADOW_TRACE_FAR2 = 800 * 800
function Q3NPC.PlayerShadow(feet, yaw, cache, dist2)
	if not cvShadows:GetBool() or not cvMarks:GetBool() then return end
	local fx, fy, fz = feet:Unpack()
	local frac, nx, ny, nz, hz
	local now = CurTime()
	if cache and dist2 and dist2 > SHADOW_TRACE_FAR2 and cache.t and now - cache.t < 0.05 and math.abs(cache.z - fz) < 0.5 then
		frac, nx, ny, nz, hz = cache.frac, cache.nx, cache.ny, cache.nz, cache.hz
		if not frac then return end
	else
		local oz = fz + 24 * S
		shIn.start:SetUnpacked(fx, fy, oz)
		shIn.endpos:SetUnpacked(fx, fy, oz - 128 * S)
		shIn.mask, shIn.filter = MASK_PLAYERSOLID_BRUSHONLY, nil
		Q3NPC.WorldTr(shIn) -- (a Quake III map's floors: the map pack's brush entities)
		util.TraceHull(shIn)
		local tr = shOut
		if tr.Fraction == 1 or tr.StartSolid or tr.AllSolid then
			if cache then cache.t, cache.z, cache.frac = now, fz, nil end
			return
		end
		frac = tr.Fraction
		nx, ny, nz = tr.HitNormal:Unpack()
		local _, _, z = tr.HitPos:Unpack()
		hz = z
		if cache then cache.t, cache.z, cache.frac, cache.nx, cache.ny, cache.nz, cache.hz = now, fz, frac, nx, ny, nz, hz end
	end
	local c = (1 - frac) * 255
	-- the mark's axes (CG_ImpactMark): the surface normal, and two axes across it turned by yaw
	local px, py, pz
	if math.abs(nz) < 0.99 then px, py, pz = ny, -nx, 0 else px, py, pz = 1, 0, 0 end
	local pl = math.sqrt(px * px + py * py + pz * pz)
	px, py, pz = px / pl, py / pl, pz / pl
	local qx, qy, qz = ny * pz - nz * py, nz * px - nx * pz, nx * py - ny * px
	local rad = math.rad(yaw or 0)
	local cs, sn = math.cos(rad), math.sin(rad)
	local ax, ay, az = px * cs + qx * sn, py * cs + qy * sn, pz * cs + qz * sn -- axis2
	local bx, by, bz = ny * az - nz * ay, nz * ax - nx * az, nx * ay - ny * ax  -- axis1 = n x axis2
	-- (a straight down trace: the hit is under the feet)
	local hx, hy = fx + nx * 0.5, fy + ny * 0.5
	hz = hz + nz * 0.5
	local r = 24 * S
	local shVerts = shadowQuad()
	for i = 1, 4 do
		local cr, v = shCorners[i], shVerts[i]
		local u, w = cr[1] * r, cr[2] * r
		v[1]:SetUnpacked(hx + bx * u + ax * w, hy + by * u + ay * w, hz + bz * u + az * w)
		v[2], v[3], v[4], v[5], v[6] = 0.5 + cr[1] * 0.5, 0.5 + cr[2] * 0.5, c, c, c
	end
end

-- CG_HasteTrail
function Q3NPC.HasteTrail(ent, feet)
	local now = ms()
	if (ent.q3hasteTime or 0) > now then return end
	ent.q3hasteTime = math.max((ent.q3hasteTime or now) + 100, now)
	local le = Q3NPC.SmokePuff(feet + Vector(0, 0, 8 * S), Vector(), 8, 1, 1, 1, 1, 500, now, 0, 0, "hastesmokepuff")
	le.leType = LE_SCALE_FADE
end

---------------------------------------------------------------------------
-- network events from the server (sv_combat.lua)
---------------------------------------------------------------------------
-- where a shooter's shots visually start (the flash tag)
function Q3NPC.ShooterMuzzle(ent)
	if not IsValid(ent) then return nil end
	if Q3NPC.IsBot(ent) then
		return ent.q3state and ent.q3state.muzzle or (ent:GetPos() + Vector(0, 0, Q3NPC.VIEW_Z))
	end
	if ent:IsPlayer() then
		local w = ent:GetActiveWeapon()
		if IsValid(w) then
			if ent == LocalPlayer() and not ent:ShouldDrawLocalPlayer() and w.q3ViewMuzzle and FrameNumber() - (w.q3ViewMuzzleFrame or 0) < 5 then
				return w.q3ViewMuzzleWorld or w.q3ViewMuzzle
			end
			if w.q3WorldMuzzle and FrameNumber() - (w.q3WorldMuzzleFrame or 0) < 5 then return w.q3WorldMuzzle end
		end
		return ent:GetShootPos() + ent:GetAimVector() * 14 * S - Vector(0, 0, 4 * S)
	end
	return ent:WorldSpaceCenter()
end

local function readColor()
	local c = net.ReadColor(false)
	return { c.r / 255, c.g / 255, c.b / 255 }
end

net.Receive("q3npc_fx", function()
	local t = net.ReadUInt(4)
	if t == Q3NPC.FX_BULLET then
		local shooter = net.ReadEntity()
		local n = net.ReadUInt(5)
		local muzzle = Q3NPC.ShooterMuzzle(shooter)
		local weapon = net.ReadUInt(4)
		if weapon == 3 and muzzle then
			-- CG_ShotgunFire smoke puff 32 units ahead of the muzzle
			local dir = IsValid(shooter) and (shooter.GetAimVector and shooter:GetAimVector() or shooter:GetForward()) or Vector(1, 0, 0)
			-- (smaller, fainter and shorter than Q3's 32 radius / 0.33 alpha / 900 ms: GMod's bright
			-- scenes made the puffs read as thick smoke)
			Q3NPC.SmokePuff(muzzle + dir * 32 * S, Vector(0, 0, 8), 20, 1, 1, 1, 0.2, 500, ms(), 0, LEF_PUFF_DONT_SCALE, "shotgunsmokepuff")
		end
		for _ = 1, n do
			local pos, normal = net.ReadVector(), net.ReadNormal()
			local flesh, world = net.ReadBool(), net.ReadBool()
			if weapon == 3 then
				if flesh then Q3NPC.MissileHitPlayer(3, pos, normal) else Q3NPC.MissileHitWall(3, pos, normal, nil, nil, world) end
			else
				Q3NPC.Bullet(muzzle, pos, normal, flesh, world)
			end
		end
	elseif t == Q3NPC.FX_RAIL then
		local shooter = net.ReadEntity()
		local s, e, n = net.ReadVector(), net.ReadVector(), net.ReadNormal()
		local c1, c2 = readColor(), readColor()
		local world, impact = net.ReadBool(), net.ReadBool()
		local start = Q3NPC.ShooterMuzzle(shooter) or s
		Q3NPC.RailTrail(start, e, c1, c2)
		if impact then Q3NPC.MissileHitWall(7, e, n, c1, c2, world) end
	elseif t == Q3NPC.FX_EXPLOSION then
		local pos, n = net.ReadVector(), net.ReadNormal()
		local weapon = net.ReadUInt(4)
		local flesh, world = net.ReadBool(), net.ReadBool()
		if flesh then Q3NPC.MissileHitPlayer(weapon, pos, n) else Q3NPC.MissileHitWall(weapon, pos, n, nil, nil, world) end
	elseif t == Q3NPC.FX_GIBS then
		local pos = net.ReadVector()
		net.ReadVector()
		snd("player/gibsplt1.wav", pos, 85)
		Q3NPC.GibPlayer(pos)
	elseif t == Q3NPC.FX_TELEPORT then
		Q3NPC.SpawnEffect(net.ReadVector())
	elseif t == Q3NPC.FX_BLOOD then
		Q3NPC.Bleed(net.ReadVector())
	end
end)

hook.Add("PostCleanupMap", "Q3NPC_FX", function()
	localEnts, marks = {}, {}
end)
