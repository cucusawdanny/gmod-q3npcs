-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- MD3 loading and drawing.
-- Models are the original Quake III .md3 files (ported by the tool into
-- data_static/q3npc/<path>.dat). They are vertex animated, so they're drawn
-- with Lua meshes: interpolated every frame when close, cached per frame when far.

-- No JIT for this file's functions (jit.off on this chunk and the functions in it; nothing global).
-- On the 64-bit build's LuaJIT 2.1 the draw code, which calls into the engine every few lines, kept
-- compiling traces: ~150 KB of trace memory a frame in a 20-bot fight and frames at ~95 fps, 1% low
-- ~50. Interpreted it allocates almost nothing: 157 fps, 1% low 83 (autotest "perf 20 bots").
if jit and jit.off then jit.off(true, true) end

local S = Q3NPC.SCALE
local byte, sub, find = string.byte, string.sub, string.find
local sin, cos, pi, floor, max, min = math.sin, math.cos, math.pi, math.floor, math.max, math.min

Q3NPC.Debug = Q3NPC.Debug or {}

---------------------------------------------------------------------------
-- binary helpers (1-based string offsets)
---------------------------------------------------------------------------
-- decoded vertex frames (Lua tables of numbers) are only needed while a pose's mesh is built or a
-- deforming surface is drawn; keeping every frame of every model ever seen made a 150+ MB Lua heap,
-- and each garbage collection cycle walking it was a visible hitch. The most recently decoded frames
-- stay (a ring of FRAME_CACHE); older ones are dropped and decoded again from the file if needed.
local FRAME_CACHE = 400 -- (each frame is a big number array the garbage collector must walk)
local fcTables, fcFrames, fcHead = {}, {}, 0
function Q3NPC.FrameCacheAdd(t, fr)
	fcHead = fcHead % FRAME_CACHE + 1
	local ot, of = fcTables[fcHead], fcFrames[fcHead]
	if ot then rawset(ot, of, nil) end
	fcTables[fcHead], fcFrames[fcHead] = t, fr
end

local function s16(s, o)
	local a, b = byte(s, o, o + 1)
	local v = a + b * 256
	return v >= 32768 and v - 65536 or v
end

local function s32(s, o)
	local a, b, c, d = byte(s, o, o + 3)
	local v = a + b * 256 + c * 65536 + d * 16777216
	return v >= 2147483648 and v - 4294967296 or v
end

local function f32(s, o)
	local b1, b2, b3, b4 = byte(s, o, o + 3)
	local sign = b4 >= 128 and -1 or 1
	local e = (b4 % 128) * 2 + floor(b3 / 128)
	local m = ((b3 % 128) * 256 + b2) * 256 + b1
	if e == 0 then
		if m == 0 then return 0 end
		return sign * m * 2 ^ -149
	elseif e == 255 then
		return 0
	end
	return sign * (1 + m / 8388608) * 2 ^ (e - 127)
end

local function cstr(s, o, len)
	local z = find(s, "\0", o, true)
	if not z or z > o + len then z = o + len end
	return string.lower(sub(s, o, z - 1))
end

local normalCache = {}
local function decodeNormal(lng, lat)
	local key = lat * 256 + lng
	local n = normalCache[key]
	if n then return n[1], n[2], n[3] end
	local la, ln = lat * (2 * pi / 256), lng * (2 * pi / 256)
	local x, y, z = cos(la) * sin(ln), sin(la) * sin(ln), cos(ln)
	normalCache[key] = { x, y, z }
	return x, y, z
end

---------------------------------------------------------------------------
-- loading
---------------------------------------------------------------------------
Q3NPC.MD3Cache = Q3NPC.MD3Cache or {}

local function readFile(path)
	local f = file.Open("data_static/q3npc/" .. path .. ".dat", "rb", "GAME")
		or file.Open("q3npc/" .. path .. ".dat", "rb", "DATA")
	if not f then return nil end
	local data = f:Read(f:Size())
	f:Close()
	return data
end

local function parseMD3(s, noTags)
	if sub(s, 1, 4) ~= "IDP3" then return nil end
	local m = {}
	m.numFrames = s32(s, 77)
	-- (the level of detail models' tags are never read: the full model's place the parts. Their ~800
	-- tables a model were only work for the garbage collector)
	local numTags = noTags and 0 or s32(s, 81)
	local numSurfaces = s32(s, 85)
	local ofsTags = s32(s, 97)
	local ofsSurfaces = s32(s, 101)

	-- each frame's radius from its bounds (RadiusFromBounds), for Quake III's level of detail choice
	local ofsFrames = s32(s, 93)
	m.radius = {}
	for fr = 0, m.numFrames - 1 do
		local o = ofsFrames + fr * 56 + 1
		local r2 = 0
		for i = 0, 2 do
			local a, b = math.abs(f32(s, o + i * 4)), math.abs(f32(s, o + 12 + i * 4))
			local c = a > b and a or b
			r2 = r2 + c * c
		end
		m.radius[fr] = math.sqrt(r2) * S
	end
	-- frame 0's bounds (scaled), for placing a model in a HUD view (CG_DrawHead / CG_Draw3DModel)
	m.bounds = {
		f32(s, ofsFrames + 1) * S, f32(s, ofsFrames + 5) * S, f32(s, ofsFrames + 9) * S,
		f32(s, ofsFrames + 13) * S, f32(s, ofsFrames + 17) * S, f32(s, ofsFrames + 21) * S,
	}

	-- tags: frame-major list of numTags entries (112 bytes each)
	m.tags = {}
	for fr = 0, m.numFrames - 1 do
		for t = 0, numTags - 1 do
			local o = ofsTags + (fr * numTags + t) * 112 + 1
			local name = cstr(s, o, 64)
			local tag = m.tags[name]
			if not tag then tag = {}; m.tags[name] = tag end
			o = o + 64
			tag[fr] = {
				f32(s, o) * S, f32(s, o + 4) * S, f32(s, o + 8) * S,
				f32(s, o + 12), f32(s, o + 16), f32(s, o + 20),
				f32(s, o + 24), f32(s, o + 28), f32(s, o + 32),
				f32(s, o + 36), f32(s, o + 40), f32(s, o + 44),
			}
		end
	end

	m.surfaces = {}
	local so = ofsSurfaces
	for _ = 1, numSurfaces do
		local b = so + 1
		local surf = { name = cstr(s, b + 4, 64) }
		-- R_LoadMD3: "strip off a trailing _1 or _2" (the level of detail models' surfaces), so the
		-- skins name them like the full model's
		local sn = surf.name
		if #sn > 2 and sub(sn, -2, -2) == "_" then surf.name = sub(sn, 1, -3) end
		local nFrames = s32(s, b + 72)
		local nShaders = s32(s, b + 76)
		local nVerts = s32(s, b + 80)
		local nTris = s32(s, b + 84)
		local ofsTris = s32(s, b + 88)
		local ofsShaders = s32(s, b + 92)
		local ofsSt = s32(s, b + 96)
		local ofsXyz = s32(s, b + 100)
		local ofsEnd = s32(s, b + 104)
		surf.shader = nShaders > 0 and cstr(s, b + ofsShaders, 64):lower():gsub("%.tga$", ""):gsub("%.jpg$", "") -- (lower first: "shotgun_laser.TGA") or ""
		surf.numVerts = nVerts
		local tris = {}
		for t = 0, nTris - 1 do
			local o = b + ofsTris + t * 12
			local i0, i1, i2 = s32(s, o), s32(s, o + 4), s32(s, o + 8)
			tris[#tris + 1] = i0
			tris[#tris + 1] = i1
			tris[#tris + 1] = i2
		end
		surf.tris = tris
		local st = {}
		for v = 0, nVerts - 1 do
			local o = b + ofsSt + v * 8
			st[v * 2 + 1] = f32(s, o)
			st[v * 2 + 2] = f32(s, o + 4)
		end
		surf.st = st
		-- vertex frames are decoded the first time they're used: a player model has ~190 frames and
		-- decoding all of them at load was a long hitch whenever a new bot model showed up
		local scale = S / 64
		local xyzBase = b + ofsXyz
		-- writes frame fr's vertices into out from offset off (x y z nx ny nz per vertex), allocating
		-- nothing: mesh builds read their two frames this way instead of decoding new tables
		-- (two ~20 KB tables per build were most of the garbage while new bots warmed up)
		surf.poseFrames = {} -- (frames made by Q3NPC.AddSitFrame: kept for good, past the file's own frames)
		surf.decodeInto = function(fr, out, off)
			local pf = surf.poseFrames[fr]
			if pf then
				for i = 1, nVerts * 6 do out[off + i] = pf[i] end
				return true
			end
			if type(fr) ~= "number" or fr < 0 or fr >= nFrames then return false end
			local cached = rawget(surf.frames, fr)
			if cached then
				for i = 1, nVerts * 6 do out[off + i] = cached[i] end
				return true
			end
			local base = xyzBase + fr * nVerts * 8
			for v = 0, nVerts - 1 do
				local o = base + v * 8
				local k = off + v * 6
				out[k + 1] = s16(s, o) * scale
				out[k + 2] = s16(s, o + 2) * scale
				out[k + 3] = s16(s, o + 4) * scale
				out[k + 4], out[k + 5], out[k + 6] = decodeNormal(byte(s, o + 6), byte(s, o + 7))
			end
			return true
		end
		surf.frames = setmetatable({}, { __index = function(t, fr)
			local pf = surf.poseFrames[fr]
			if pf then return pf end
			if type(fr) ~= "number" or fr < 0 or fr >= nFrames then return nil end
			local verts = {}
			local base = xyzBase + fr * nVerts * 8
			for v = 0, nVerts - 1 do
				local o = base + v * 8
				local k = v * 6
				verts[k + 1] = s16(s, o) * scale
				verts[k + 2] = s16(s, o + 2) * scale
				verts[k + 3] = s16(s, o + 4) * scale
				local nx, ny, nz = decodeNormal(byte(s, o + 6), byte(s, o + 7))
				verts[k + 4], verts[k + 5], verts[k + 6] = nx, ny, nz
			end
			rawset(t, fr, verts)
			Q3NPC.FrameCacheAdd(t, fr)
			return verts
		end })
		surf.meshes = {}
		m.surfaces[#m.surfaces + 1] = surf
		so = so + ofsEnd
	end
	return m
end

function Q3NPC.LoadMD3(path)
	if not path then return nil end
	local c = Q3NPC.MD3Cache[path]
	if c ~= nil then return c or nil end
	local data = readFile(path)
	local m = data and parseMD3(data, find(path, "_[12]%.md3$") ~= nil)
	if not m then
		print("[Q3 NPCs] missing or bad model: " .. path)
	end
	Q3NPC.MD3Cache[path] = m or false
	return m
end

---------------------------------------------------------------------------
-- A seated pose for a player model's legs (Quake III has none): one more frame made from the standing idle frame by
-- bending the mesh, the thighs 90 degrees forward at the hips and the shins 90 degrees back at the knees. The numbers
-- are the Quake III player models' (hip joint about 5 up from the origin, knee about 9 down, in model units).
-- Returns the new frame's number (the same for every call); nil when the model can't make it.
---------------------------------------------------------------------------
local SIT_HIP_Z, SIT_HIP_TOP, SIT_HIP_BOT, SIT_KNEE_Z = 5, 9, 3, -9
function Q3NPC.AddSitFrame(md3, base)
	if not md3 then return nil end
	if md3.sitFrame then return md3.sitFrame end
	local idx = md3.numFrames
	local cos, sin, rad = math.cos, math.sin, math.rad
	local hz, hzt, hzb, kz = SIT_HIP_Z * S, SIT_HIP_TOP * S, SIT_HIP_BOT * S, SIT_KNEE_Z * S
	-- the knee after the hips' full turn (a point straight below the hip goes straight forward of it)
	local kx1, kz1 = -(kz - hz) * 1, hz
	for _, surf in ipairs(md3.surfaces) do
		local src = surf.frames[base]
		if not src then return nil end
		local out = {}
		for i = 0, surf.numVerts - 1 do
			local k = i * 6
			local x, y, z = src[k + 1], src[k + 2], src[k + 3]
			local nx, ny, nz = src[k + 4], src[k + 5], src[k + 6]
			local wh = (hzt - z) / (hzt - hzb)
			wh = wh < 0 and 0 or (wh > 1 and 1 or wh)
			local t = rad(90 * wh)
			local c, sn = cos(t), sin(t)
			local dx, dz = x, z - hz
			x, z = dx * c - dz * sn, hz + dx * sn + dz * c
			nx, nz = nx * c - nz * sn, nx * sn + nz * c
			-- (the knee's own weight is from the vertex's standing height)
			local wk = (kz + 4 * S - src[k + 3]) / (8 * S)
			wk = wk < 0 and 0 or (wk > 1 and 1 or wk)
			if wk > 0 then
				local t2 = rad(-90 * wk)
				local c2, s2 = cos(t2), sin(t2)
				local ex, ez = x - kx1, z - kz1
				x, z = kx1 + ex * c2 - ez * s2, kz1 + ex * s2 + ez * c2
				nx, nz = nx * c2 - nz * s2, nx * s2 + nz * c2
			end
			out[k + 1], out[k + 2], out[k + 3] = x, y, z
			out[k + 4], out[k + 5], out[k + 6] = nx, ny, nz
		end
		surf.poseFrames[idx] = out
	end
	if md3.tags then
		for _, tag in pairs(md3.tags) do tag[idx] = tag[base] or tag[0] end
	end
	md3.radius[idx] = md3.radius[base] or md3.radius[0]
	md3.sitFrame = idx
	return idx
end

---------------------------------------------------------------------------
-- tags and matrices
---------------------------------------------------------------------------
local function norm3(x, y, z)
	local l = math.sqrt(x * x + y * y + z * z)
	if l < 1e-6 then return x, y, z end
	return x / l, y / l, z / l
end

-- lerped tag as a local VMatrix
-- TagMatrix written into an existing matrix (per-bot matrices reused every frame: no garbage)
function Q3NPC.TagMatrixInto(m, md3, name, a, b, frac)
	local tag = md3 and md3.tags[name]
	if not tag then m:Identity() return m end
	local ta = tag[a] or tag[0]
	local tb = tag[b] or ta
	local f = frac or 0
	local fx, fy, fz = norm3(ta[4] + (tb[4] - ta[4]) * f, ta[5] + (tb[5] - ta[5]) * f, ta[6] + (tb[6] - ta[6]) * f)
	local lx, ly, lz = norm3(ta[7] + (tb[7] - ta[7]) * f, ta[8] + (tb[8] - ta[8]) * f, ta[9] + (tb[9] - ta[9]) * f)
	local ux, uy, uz = norm3(ta[10] + (tb[10] - ta[10]) * f, ta[11] + (tb[11] - ta[11]) * f, ta[12] + (tb[12] - ta[12]) * f)
	m:SetUnpacked(fx, lx, ux, ta[1] + (tb[1] - ta[1]) * f,
		fy, ly, uy, ta[2] + (tb[2] - ta[2]) * f,
		fz, lz, uz, ta[3] + (tb[3] - ta[3]) * f,
		0, 0, 0, 1)
	return m
end

-- AngleMatrix written into an existing matrix
function Q3NPC.AngleMatrixInto(m, ang, origin)
	m:SetAngles(ang)
	m:SetTranslation(origin or vector_origin)
	return m
end

function Q3NPC.TagMatrix(md3, name, a, b, frac)
	local tag = md3 and md3.tags[name]
	if not tag then return Matrix() end
	local ta = tag[a] or tag[0]
	local tb = tag[b] or ta
	local f = frac or 0
	-- (straight into one Matrix: no temporary tables, they were thousands of garbage objects a frame)
	local fx, fy, fz = norm3(ta[4] + (tb[4] - ta[4]) * f, ta[5] + (tb[5] - ta[5]) * f, ta[6] + (tb[6] - ta[6]) * f)
	local lx, ly, lz = norm3(ta[7] + (tb[7] - ta[7]) * f, ta[8] + (tb[8] - ta[8]) * f, ta[9] + (tb[9] - ta[9]) * f)
	local ux, uy, uz = norm3(ta[10] + (tb[10] - ta[10]) * f, ta[11] + (tb[11] - ta[11]) * f, ta[12] + (tb[12] - ta[12]) * f)
	local m = Matrix()
	m:SetUnpacked(fx, lx, ux, ta[1] + (tb[1] - ta[1]) * f,
		fy, ly, uy, ta[2] + (tb[2] - ta[2]) * f,
		fz, lz, uz, ta[3] + (tb[3] - ta[3]) * f,
		0, 0, 0, 1)
	return m
end

-- Q3 AnglesToAxis as a VMatrix (forward, left, up)
function Q3NPC.AngleMatrix(ang, origin)
	-- (VMatrix:SetAngles gives the same columns: forward, left, up)
	local m = Matrix()
	m:SetAngles(ang)
	if origin then m:SetTranslation(origin) end
	return m
end

---------------------------------------------------------------------------
-- drawing through the Q3 shader stages
---------------------------------------------------------------------------
local LIGHT = Vector(0.35, 0.25, 0.9):GetNormalized()
local P, N = Vector(), Vector()

-- Q3 lightingDiffuse is ambient + directed * (n . lightDir); the ambient/directed colour
-- comes from Q3NPC.AmbientAt via the stage colour, the per-vertex term is baked here
local function shade(nx, ny, nz, lx, ly, lz)
	local d = nx * lx + ny * ly + nz * lz
	if d < 0 then d = 0 end
	return floor((0.55 + 0.45 * d) * 255)
end

-- builds a static mesh of the pose lerped frac of the way from frame a to frame b. Written straight
-- into the IMesh with one reused position and normal vector: building a vertex table (a table, two
-- vectors and a colour per vertex) made thousands of garbage objects per pose
local bmPos, bmNormal = Vector(), Vector()
local buildMeshInner
local function buildMesh(surf, a, b, frac, lit)
	local dbg = Q3NPC.Debug
	if not (dbg and dbg.buildTime) then return buildMeshInner(surf, a, b, frac, lit) end
	local t = SysTime()
	local m = buildMeshInner(surf, a, b, frac, lit)
	dbg.buildTime = dbg.buildTime + SysTime() - t
	dbg.buildCount = (dbg.buildCount or 0) + 1
	return m
end
-- the two frames of a build, decoded into reused arrays unless they're cached already
local scratchA, scratchB = {}, {}
local function buildFrame(surf, fr, scratch)
	local cached = rawget(surf.frames, fr)
	if cached then return cached end
	if surf.decodeInto and surf.decodeInto(fr, scratch, 0) then return scratch end
	return surf.frames[fr]
end
buildMeshInner = function(surf, a, b, frac, lit)
	local va = buildFrame(surf, a, scratchA) or buildFrame(surf, 0, scratchA)
	local vb = a == b and va or buildFrame(surf, b, scratchB) or va
	local tris, st = surf.tris, surf.st
	local lx, ly, lz = LIGHT.x, LIGHT.y, LIGHT.z
	local m = Mesh()
	local nTris = #tris / 3
	if nTris < 1 then return m end
	mesh.Begin(m, MATERIAL_TRIANGLES, nTris)
	for t = 1, #tris, 3 do
		for j = 0, 2 do
			local jj = j
			local vi = tris[t + jj]
			local k = vi * 6
			local nx = va[k + 4] + (vb[k + 4] - va[k + 4]) * frac
			local ny = va[k + 5] + (vb[k + 5] - va[k + 5]) * frac
			local nz = va[k + 6] + (vb[k + 6] - va[k + 6]) * frac
			bmPos:SetUnpacked(va[k + 1] + (vb[k + 1] - va[k + 1]) * frac, va[k + 2] + (vb[k + 2] - va[k + 2]) * frac, va[k + 3] + (vb[k + 3] - va[k + 3]) * frac)
			local sh = lit and shade(nx, ny, nz, lx, ly, lz) or 255
			mesh.Position(bmPos) -- (no normal: the materials are UnlitGeneric, lighting is in the vertex colour)
			mesh.TexCoord(0, st[vi * 2 + 1], st[vi * 2 + 2])
			mesh.Color(sh, sh, sh, 255)
			mesh.AdvanceVertex()
		end
	end
	mesh.End()
	return m
end

-- All the optional pose work of a frame (building cached meshes, drawing a surface exactly in Lua while
-- its cached pose isn't built) shares one time budget. Counting builds instead let a crowd of new
-- bots stack 4 frame builds, a pose build and 24 exact Lua draws into one frame, plus a forced build
-- for every part still missing: frames dropped for the first seconds after spawning many bots.
local WORK_MS = 2.0 -- (a 60 fps frame is 16.7 ms; a big fight already draws in about 10)
local workFrame, workUsed, workJobs = -1, 0, 0
local function workReset()
	local fn = FrameNumber()
	if fn ~= workFrame then workFrame, workUsed, workJobs = fn, 0, 0 end
end
-- may one more piece of optional work run this frame? (the first one always may: no starving)
local function workAllowed()
	workReset()
	return workJobs == 0 or workUsed < WORK_MS * 0.001
end
local function workSpent(t0)
	workUsed = workUsed + SysTime() - t0
	workJobs = workJobs + 1
end
local function buildBudget()
	local dbg = Q3NPC.Debug
	if dbg and dbg.starve then return false end -- autotest: act like a big fight spent the budget
	return workAllowed()
end

-- cached static meshes, keyed by frame and vertex colour mode ("lit" or "white"); nil when the
-- frame isn't built and the build budget is spent. Never another frame in its place: a part drawn
-- in some old pose (idle, run) while the rest of the body dies twisted corpses all over the place.
-- static frames have their own, larger allowance: they're built once and kept for good (a gib or a
-- dead body's last frame), and must never starve behind the interpolated poses' budget
-- (a whole frame gets twice the shared budget: a pose can stand in for a pose, nothing for a frame)
local function frameBudget()
	workReset()
	return workJobs == 0 or workUsed < WORK_MS * 0.002
end
local function frameMesh(surf, fr, lit, force)
	local key = fr * 2 + (lit and 1 or 0)
	local m = surf.meshes[key]
	if m then return m end
	if not force and not frameBudget() then return nil end
	local t0 = SysTime()
	m = buildMesh(surf, fr, fr, 0, lit)
	surf.meshes[key] = m
	workReset()
	workSpent(t0)
	return m
end
-- the nearest frame of this surface that's already built, a few frames either side (the same
-- animation, so the body stays in one piece: never an idle pose on a dying body), or nil
local NEAR_FRAMES = 3
local function nearestFrameMesh(surf, fr, lit)
	local meshes, l = surf.meshes, lit and 1 or 0
	for d = 1, NEAR_FRAMES do
		local m = meshes[(fr - d) * 2 + l] or meshes[(fr + d) * 2 + l]
		if m then return m end
	end
end

-- interpolated poses, cached in quarter frame steps (FIFO-limited). Rebuilding every vertex
-- in Lua each frame for every nearby bot was the main cost of big fights.
local lerpNeighbour
local LERP_STEPS = 4
local LERP_MAX = 10000
local lerpFifo, lerpHead, lerpTail = {}, 1, 0
-- poses drawn since they were last looked at by the eviction (second chance, a cheap LRU): with 50
-- bots the poses wanted outnumber the cache, and plain FIFO order threw out the run and idle cycles
-- every bot keeps using along with the rare ones, so they were built again and again (~6 builds,
-- 2.4 ms a frame, for good). A pose drawn since it was queued goes back to the end of the queue instead.
local lerpUsed = {}
local SECOND_CHANCES = 64 -- (at most this many kept per eviction: the eviction never walks the whole queue)

local function lerpMesh(surf, a, b, q, lit, force)
	local cache = surf.lerp
	if not cache then cache = {}; surf.lerp = cache end
	local key = ((a * 1024 + b) * LERP_STEPS + q) * 2 + (lit and 1 or 0)
	local m = cache[key]
	if m then
		if force then lerpUsed[m] = true end -- (drawn)
		return m
	end
	if not force and not buildBudget() then return nil end -- the nearest frame stands in until it's built
	local dbg = Q3NPC.Debug
	if dbg then dbg.lerpBuilds = (dbg.lerpBuilds or 0) + 1 end
	local t0 = SysTime()
	m = buildMesh(surf, a, b, q / LERP_STEPS, lit)
	workReset()
	workSpent(t0)
	cache[key] = m
	lerpTail = lerpTail + 1
	lerpFifo[lerpTail] = { surf, key, m }
	local kept = 0
	while lerpTail - lerpHead + 1 > LERP_MAX do
		local old = lerpFifo[lerpHead]
		lerpFifo[lerpHead] = nil
		lerpHead = lerpHead + 1
		local om = old[3]
		if lerpUsed[om] and kept < SECOND_CHANCES then
			lerpUsed[om] = nil
			kept = kept + 1
			lerpTail = lerpTail + 1
			lerpFifo[lerpTail] = old
		else
			lerpUsed[om] = nil
			if old[1].lerp and old[1].lerp[old[2]] == om then old[1].lerp[old[2]] = nil end
			om:Destroy()
		end
	end
	return m
end

-- the nearest already built pose of the a -> b step (q - 1, q + 1, ...), or nil
lerpNeighbour = function(surf, a, b, q, lit)
	local cache = surf.lerp
	if not cache then return nil end
	-- (q - d, then q + d: two numbers, not a new table for every step looked at)
	local base, l = (a * 1024 + b) * LERP_STEPS, lit and 1 or 0
	for d = 1, LERP_STEPS - 1 do
		local qq = q - d
		if qq > 0 and qq < LERP_STEPS and cache[(base + qq) * 2 + l] then return qq end
		qq = q + d
		if qq > 0 and qq < LERP_STEPS and cache[(base + qq) * 2 + l] then return qq end
	end
	return nil
end

local function localVector(matrix, worldPos)
	local inv = matrix:GetInverseTR()
	return inv * worldPos
end

-- RB_DeformTessGeometry "wave": push vertices along their normals
local function deformOffset(deforms, x, y, z, t)
	local off = 0
	for _, d in ipairs(deforms) do
		if d[1] == "wave" then
			local spread = tonumber(d[2]) or 0
			local w = (x + y + z) * spread
			off = off + Q3NPC.EvalWave(d[3], d[4], d[5], (d[6] or 0) + w, d[7] or 0, t) * S
		end
	end
	return off
end

-- the eye position as numbers, set by DrawMD3 once a frame (drawDynamic's environment maps)
local dEx, dEy, dEz = 0, 0, 0
local LIGHTX, LIGHTY, LIGHTZ = LIGHT:Unpack()
local function drawDynamic(surf, a, b, frac, matrix, s, shader, t)
	local va, vb = surf.frames[a] or surf.frames[0], surf.frames[b] or surf.frames[0]
	local tris, st = surf.tris, surf.st
	-- the eye and the light in the model's space (the rotation + translation inverse, R^T (p - t)) in
	-- numbers: the inverse matrix and the vectors it made were new objects for every surface drawn
	local r11, r12, r13, tx = matrix:GetField(1, 1), matrix:GetField(1, 2), matrix:GetField(1, 3), matrix:GetField(1, 4)
	local r21, r22, r23, ty = matrix:GetField(2, 1), matrix:GetField(2, 2), matrix:GetField(2, 3), matrix:GetField(2, 4)
	local r31, r32, r33, tz = matrix:GetField(3, 1), matrix:GetField(3, 2), matrix:GetField(3, 3), matrix:GetField(3, 4)
	local px, py, pz = dEx - tx, dEy - ty, dEz - tz
	local eyeX, eyeY, eyeZ = r11 * px + r21 * py + r31 * pz, r12 * px + r22 * py + r32 * pz, r13 * px + r23 * py + r33 * pz
	local lx = r11 * LIGHTX + r21 * LIGHTY + r31 * LIGHTZ
	local ly = r12 * LIGHTX + r22 * LIGHTY + r32 * LIGHTZ
	local lz = r13 * LIGHTX + r23 * LIGHTY + r33 * LIGHTZ
	local ll = math.sqrt(lx * lx + ly * ly + lz * lz)
	if ll > 0 then lx, ly, lz = lx / ll, ly / ll, lz / ll end
	local env, lit = s.env, s.lit
	local deforms = shader.deforms
	mesh.Begin(MATERIAL_TRIANGLES, #tris / 3)
	for t3 = 1, #tris, 3 do
		for j = 0, 2 do
			local jj = j
			local vi = tris[t3 + jj]
			local k = vi * 6
			local x = va[k + 1] + (vb[k + 1] - va[k + 1]) * frac
			local y = va[k + 2] + (vb[k + 2] - va[k + 2]) * frac
			local z = va[k + 3] + (vb[k + 3] - va[k + 3]) * frac
			local nx = va[k + 4] + (vb[k + 4] - va[k + 4]) * frac
			local ny = va[k + 5] + (vb[k + 5] - va[k + 5]) * frac
			local nz = va[k + 6] + (vb[k + 6] - va[k + 6]) * frac
			if deforms then
				local off = deformOffset(deforms, x, y, z, t)
				x, y, z = x + nx * off, y + ny * off, z + nz * off
			end
			P:SetUnpacked(x, y, z)
			mesh.Position(P) -- UnlitGeneric ignores normals; lighting is baked into the colour
			if env then
				-- RB_CalcEnvironmentTexCoords
				local vx, vy, vz = eyeX - x, eyeY - y, eyeZ - z
				local len = math.sqrt(vx * vx + vy * vy + vz * vz)
				if len > 0 then vx, vy, vz = vx / len, vy / len, vz / len end
				local d = nx * vx + ny * vy + nz * vz
				local ry, rz = ny * 2 * d - vy, nz * 2 * d - vz
				mesh.TexCoord(0, 0.5 + ry * 0.5, 0.5 - rz * 0.5)
			else
				mesh.TexCoord(0, st[vi * 2 + 1], st[vi * 2 + 2])
			end
			local sh = lit and shade(nx, ny, nz, lx, ly, lz) or 255
			mesh.Color(sh, sh, sh, 255)
			mesh.AdvanceVertex()
		end
	end
	mesh.End()
end

local dFar = false -- set per DrawMD3: the model is far from the eye
-- environment maps static beyond 450; animation blended in quarter frames up to 500, in half frames
-- (half the cached poses) up to 1500, and only beyond that shown as the nearest frame
local ENV_FAR2, LERP_HALF2, LERP_FAR2 = 450 * 450, 500 * 500, 1500 * 1500
local dHalf = false
-- The geometry is chosen ONCE per surface and shared by all of its shader stages. Multi-stage skins
-- (Xaero, TankJr, Crash, Mynx...) blend later stages onto the first with depth-equal geometry; when
-- one stage used the exact pose, another the cached quarter-step pose and another the nearest frame
-- (build budget), the stages didn't line up: flickering legs, white patches, a garbled Xaero.
local MODE_DYN, MODE_LERP, MODE_FRAME = 1, 2, 3
-- exact (per-vertex Lua) interpolation for surfaces whose cached pose isn't built yet: optional work
-- from the shared budget (timed where it's drawn: dFallback)
local function dynBudget()
	if not workAllowed() then return false end
	local dbg = Q3NPC.Debug
	if dbg then dbg.dynFallback = (dbg.dynFallback or 0) + 1 end
	return true
end
local dMode, dQ, dFr, dDynFrac -- reset by DrawMD3 for every surface
local dFallback = false -- this surface is drawn exactly only because its cached pose isn't built yet
local dNear -- a nearby built frame standing in for one that isn't built yet
local dMesh -- the pose / frame mesh found while choosing (not looked up a second time to draw it)
local function drawSurface(surf, a, b, frac, matrix, s, shader, interp, t)
	if not dMode then
		dFallback, dNear, dMesh = false, nil, nil
		if shader.hasEnv == nil then
			shader.hasEnv = false
			for _, st in ipairs(shader.stages) do if st.env then shader.hasEnv = true end end
		end
		-- environment mapping needs per-vertex view vectors every frame; far away the static mesh will do
		if shader.deforms or (shader.hasEnv and not dFar) then
			dMode, dDynFrac = MODE_DYN, interp and frac or (frac >= 0.5 and 1 or 0)
		elseif interp and a ~= b then
			local q = floor(frac * LERP_STEPS + 0.5)
			if dHalf then q = floor(frac * 2 + 0.5) * (LERP_STEPS / 2) end -- mid range: half-frame steps
			local lm = q > 0 and q < LERP_STEPS and lerpMesh(surf, a, b, q, s.lit)
			if lm then
				dMode, dQ, dMesh = MODE_LERP, q, lm
			elseif q > 0 and q < LERP_STEPS and lerpNeighbour(surf, a, b, q, s.lit) then
				-- not built yet (one build a frame): the nearest built quarter-frame pose of the same step
				dMode, dQ = MODE_LERP, lerpNeighbour(surf, a, b, q, s.lit)
			elseif q > 0 and q < LERP_STEPS and dynBudget() then
				-- pose not cached yet (rare animations like deaths): interpolate exactly this frame
				-- instead of snapping to the nearest whole frame, which made them stutter
				dMode, dDynFrac, dFallback = MODE_DYN, frac, true
			else
				dMode, dFr = MODE_FRAME, q >= LERP_STEPS * 0.5 and b or a
				local dbg = Q3NPC.Debug
				if dbg and q > 0 and q < LERP_STEPS then dbg.frameSnap = (dbg.frameSnap or 0) + 1 end
			end
		else
			dMode, dFr = MODE_FRAME, frac >= 0.5 and b or a
		end
		-- the whole frame isn't built yet: build it now, or draw exactly that frame dynamically
		local fm = dMode == MODE_FRAME and frameMesh(surf, dFr, s.lit)
		if fm then
			dMesh = fm
		elseif dMode == MODE_FRAME then
			local dbg = Q3NPC.Debug
			if dbg then dbg.frameMissing = (dbg.frameMissing or 0) + 1 end
			if dynBudget() then
				dMode, dDynFrac, dFallback = MODE_DYN, dFr == b and 1 or 0, true
			else
				-- budget spent: a nearby built frame of the same animation stands in; only a part with
				-- nothing built near it is built now (drawing nothing would make it vanish)
				dNear = nearestFrameMesh(surf, dFr, s.lit)
				if not dNear then
					if dbg then dbg.forcedBuilds = (dbg.forcedBuilds or 0) + 1 end
					frameMesh(surf, dFr, s.lit, true)
				elseif dbg then dbg.nearFrames = (dbg.nearFrames or 0) + 1 end
			end
		end
	end
	-- (the autotest's draw counters: only while its profile step has set them up, drawDyn first)
	local dbg = Q3NPC.Debug
	if dbg and dbg.drawDyn then
		local k = dMode == MODE_DYN and "drawDyn" or dMode == MODE_LERP and "drawLerp" or "drawFrame"
		dbg[k] = (dbg[k] or 0) + 1
		if dMode == MODE_DYN then
			dbg.dynVerts = (dbg.dynVerts or 0) + #surf.tris
			local why = shader.deforms and "deform" or shader.hasEnv and "env" or "anim"
			dbg["dyn_" .. why] = (dbg["dyn_" .. why] or 0) + 1
			dbg.dynShaders = dbg.dynShaders or {}
			dbg.dynShaders[shader.name] = (dbg.dynShaders[shader.name] or 0) + 1
		end
	end
	if dMode == MODE_DYN then
		if dFallback then
			local t0 = SysTime()
			drawDynamic(surf, a, b, dDynFrac, matrix, s, shader, t)
			workReset()
			workSpent(t0)
		else
			drawDynamic(surf, a, b, dDynFrac, matrix, s, shader, t)
		end
	elseif dMode == MODE_LERP then
		local m = dMesh
		if m then lerpUsed[m] = true else m = lerpMesh(surf, a, b, dQ, s.lit, true) end
		m:Draw()
	elseif dNear then
		dNear:Draw()
	else
		(dMesh or frameMesh(surf, dFr, s.lit, true)):Draw()
	end
end

-- the surface being drawn by DrawMD3 (one shared callback instead of a closure per surface)
local dSurf, dShader, dA, dB, dFrac, dMatrix, dInterp, dTime
local function drawCurrent(s)
	drawSurface(dSurf, dA, dB, dFrac, dMatrix, s, dShader, dInterp, dTime)
end

-- skin: table surfaceName -> shader name (or nil to use the md3's shaders)
-- opts: interp, pass ("opaque"/"translucent"/nil), override (custom shader for every surface),
--       time (shader time), r g b a (shaderRGBA 0-1, used by rgbGen entity), lightPos
local drawCtx = {}
local eyeFrame, eyeCache = -1, Vector() -- the eye position, read once per frame (distance LOD only)
local frameTime = 0 -- (CurTime, read with the eye once per frame)

-- surfaces of one model that end up with the same shader (a skin often maps several parts - arms,
-- torso, belt - to one) are drawn as one merged surface: one mesh draw instead of several, with the
-- same triangles, texture coordinates and animation. Built once per model, skin and override.
local function mergeSurfaces(group)
	local m = { name = group[1].name, shader = group[1].shader, meshes = {}, numVerts = 0, tris = {}, st = {} }
	local tris, st = m.tris, m.st
	for _, surf in ipairs(group) do
		local off = m.numVerts
		local t = surf.tris
		for i = 1, #t do tris[#tris + 1] = t[i] + off end
		local sst = surf.st
		for i = 1, #sst do st[#st + 1] = sst[i] end
		m.numVerts = off + surf.numVerts
	end
	m.decodeInto = function(fr, out, off)
		local cached = rawget(m.frames, fr)
		if cached then
			for i = 1, m.numVerts * 6 do out[off + i] = cached[i] end
			return true
		end
		local n = off
		for _, surf in ipairs(group) do
			if not surf.decodeInto(fr, out, n) then return false end
			n = n + surf.numVerts * 6
		end
		return true
	end
	m.frames = setmetatable({}, { __index = function(t, fr)
		if type(fr) ~= "number" then return nil end
		local out, n = {}, 0
		for _, surf in ipairs(group) do
			local v = surf.frames[fr]
			if not v then return nil end
			for i = 1, #v do out[n + i] = v[i] end
			n = n + #v
		end
		rawset(t, fr, out)
		Q3NPC.FrameCacheAdd(t, fr)
		return out
	end })
	return m
end

local function drawList(md3, skin, override)
	local bySkin = md3.drawLists
	if not bySkin then bySkin = setmetatable({}, { __mode = "k" }); md3.drawLists = bySkin end
	local k1 = skin or md3
	local t = bySkin[k1]
	if not t then t = {}; bySkin[k1] = t end
	local k2 = override or ""
	local list = t[k2]
	if list then return list end
	local groups, order = {}, {}
	for _, surf in ipairs(md3.surfaces) do
		local name = override or (skin and skin[surf.name]) or surf.shader
		if name and name ~= "" then
			local g = groups[name]
			if not g then g = {}; groups[name] = g; order[#order + 1] = name end
			g[#g + 1] = surf
		end
	end
	list = {}
	for _, name in ipairs(order) do
		local g = groups[name]
		list[#list + 1] = { surf = #g == 1 and g[1] or mergeSurfaces(g), name = name }
	end
	t[k2] = list
	return list
end

local NO_OPTS = {} -- (read only)
local dmLightPos = Vector() -- (the model's position for the light sample, refilled)
local dmFogPos = Vector() -- (the model's position for the fog lookup, refilled)

-- Quake III fogs every model inside a fog volume (R_ComputeFogNum, RB_FogPass); the map loader
-- (Q3MAP.ModelFog) gives the factors for a point. Only opaque surfaces with a solid first stage:
-- blended and alpha-tested ones (and polygon-offset decals) stay unfogged for now.
local function fogOk(shader)
	local v = shader.fogOk
	if v == nil then
		local st = shader.stages[1]
		v = not shader.translucent and not shader.polygonOffset and st ~= nil and not st.def.alphaFunc
			and st.depthWrite and true or false
		shader.fogOk = v
	end
	return v
end
-- the model's fog factors, or nil (no map loader, no fog volume here, fog off)
local fmr, fmg, fmb, far, fag, fab
local function modelFog(x, y, z)
	local q = Q3MAP
	local f = q and q.ModelFog
	if not f then return false end
	dmFogPos:SetUnpacked(x, y, z)
	fmr, fmg, fmb, far, fag, fab = f(dmFogPos)
	return fmr ~= nil
end
function Q3NPC.DrawMD3(md3, a, b, frac, skin, matrix, opts)
	if not md3 then return end
	opts = opts or NO_OPTS
	local lr, lg, lb = 1, 1, 1
	-- (the model's position as numbers: a new vector for every draw was garbage)
	local ox, oy, oz = matrix:GetField(1, 4), matrix:GetField(2, 4), matrix:GetField(3, 4)
	if opts.lightColor then
		lr, lg, lb = opts.lightColor[1], opts.lightColor[2], opts.lightColor[3]
	elseif opts.light ~= false then
		local lp = opts.lightPos
		if not lp then dmLightPos:SetUnpacked(ox, oy, oz); lp = dmLightPos end
		lr, lg, lb = Q3NPC.AmbientAt(lp)
	end
	local pass = opts.pass
	-- distance LOD: beyond ENV_FAR environment-mapped stages use the static mesh, beyond LERP_FAR the
	-- animation shows its nearest frame instead of a blend (no pose builds, no per-vertex Lua)
	-- (the eye and the time once a frame: CurTime doesn't change within a frame)
	local fn = FrameNumber()
	if fn ~= eyeFrame then eyeFrame, eyeCache, frameTime = fn, EyePos(), CurTime() end
	-- (one context table reused for every draw: RenderShader only reads it during this call)
	-- (filled just before the first multi-stage shader needs it: most bot parts have one-stage shaders)
	local ctx = drawCtx
	local ctxTime = opts.time or frameTime
	local ctxReady = false
	local ex, ey, ez = eyeCache:Unpack()
	dEx, dEy, dEz = ex, ey, ez
	local d2 = (ox - ex) ^ 2 + (oy - ey) ^ 2 + (oz - ez) ^ 2
	dFar = d2 > ENV_FAR2
	dHalf = d2 > LERP_HALF2
	dA, dB, dFrac, dMatrix, dInterp, dTime = a, b, frac, matrix, opts.interp and d2 < LERP_FAR2, ctxTime
	local pushed = false
	local list = drawList(md3, skin, opts.override)
	local ApplyStage = Q3NPC.ApplyStage
	local fog = pass ~= "translucent" and modelFog(ox, oy, oz)
	Q3NPC.BeginShaderBatch()
	for i = 1, #list do
		local e = list[i]
		-- compiled shader per entry (GetShader lower-cases every call)
		local shader = e.shader
		if shader == nil then shader = Q3NPC.GetShader(e.name) or false; e.shader = shader end
		if shader and not (pass == "opaque" and shader.translucent) and not (pass == "translucent" and not shader.translucent) then
			if not pushed then cam.PushModelMatrix(matrix) pushed = true end
			dSurf, dShader = e.surf, shader
			dMode = nil -- choose this surface's geometry on its first stage
			-- (a one-stage shader: its state set straight, without RenderShader's stage loop)
			local ss = e.simple
			if ss == nil then ss = Q3NPC.SimpleStage(shader); e.simple = ss end
			if ss then
				ApplyStage(ss, lr, lg, lb)
				drawSurface(dSurf, a, b, frac, matrix, ss, shader, dInterp, dTime)
			else
				if not ctxReady then
					ctxReady = true
					ctx.time, ctx.r, ctx.g, ctx.b, ctx.a = ctxTime, opts.r, opts.g, opts.b, opts.a
					ctx.lr, ctx.lg, ctx.lb, ctx.pass = lr, lg, lb, pass
				end
				Q3NPC.RenderShader(shader, ctx, drawCurrent)
			end
			-- fogged: the same geometry twice more (dMode is kept, so it matches the stages)
			if fog and fogOk(shader) then
				local s1 = ss or shader.stages[1]
				Q3NPC.ApplyFogPass(1, fmr, fmg, fmb)
				drawSurface(dSurf, a, b, frac, matrix, s1, shader, dInterp, dTime)
				Q3NPC.ApplyFogPass(2, far, fag, fab)
				drawSurface(dSurf, a, b, frac, matrix, s1, shader, dInterp, dTime)
			end
		end
	end
	Q3NPC.EndShaderBatch()
	if pushed then cam.PopModelMatrix() end
end

-- a model at rest in its first frame with the light given (gibs, shells: hundreds a frame in a big
-- fight): when every surface has a one-stage opaque shader, one model matrix and one cached mesh draw
-- per surface, without DrawMD3's per-draw work; else DrawMD3 (lc: { r, g, b } light colour)
local staticOpts = { pass = "opaque" }
function Q3NPC.DrawMD3Static(md3, matrix, lc)
	if not md3 then return end
	local list = md3.staticList -- (the model's own surface list, kept on it: no lookups a draw)
	if not list then list = drawList(md3, nil, nil); md3.staticList = list end
	local plan = list.static
	if plan == nil then
		plan = true
		for i = 1, #list do
			local e = list[i]
			local shader = e.shader
			if shader == nil then shader = Q3NPC.GetShader(e.name) or false; e.shader = shader end
			local ss = shader and Q3NPC.SimpleStage(shader)
			if ss and not shader.translucent then e.simple = ss else plan = false end
		end
		list.static = plan
	end
	if not plan then
		staticOpts.lightColor = lc
		return Q3NPC.DrawMD3(md3, 0, 0, 0, nil, matrix, staticOpts)
	end
	local lr, lg, lb = lc[1], lc[2], lc[3]
	local ApplyStage = Q3NPC.ApplyStage
	Q3NPC.BeginShaderBatch()
	cam.PushModelMatrix(matrix)
	for i = 1, #list do
		local e = list[i]
		local ss = e.simple
		ApplyStage(ss, lr, lg, lb)
		-- (the still frame's mesh, kept on the entry: frame meshes are built once and never dropped)
		local m0 = e.mesh0
		if not m0 then m0 = frameMesh(e.surf, 0, ss.lit, true); e.mesh0 = m0 end
		m0:Draw()
	end
	-- fogged (see DrawMD3): every surface again, multiplied, then added
	if modelFog(matrix:GetField(1, 4), matrix:GetField(2, 4), matrix:GetField(3, 4)) then
		for p = 1, 2 do
			if p == 1 then Q3NPC.ApplyFogPass(1, fmr, fmg, fmb) else Q3NPC.ApplyFogPass(2, far, fag, fab) end
			for i = 1, #list do
				local e = list[i]
				if fogOk(e.shader) then frameMesh(e.surf, 0, e.simple.lit, true):Draw() end
			end
		end
	end
	cam.PopModelMatrix()
	Q3NPC.EndShaderBatch()
end

-- the shader names an md3/skin combination uses (for translucent-pass checks)
function Q3NPC.HasTranslucent(md3, skin, override)
	if not md3 then return false end
	for _, surf in ipairs(md3.surfaces) do
		local sh = Q3NPC.GetShader(override or (skin and skin[surf.name]) or surf.shader)
		if sh and sh.translucent then return true end
	end
	return false
end

-- light colour at a point (Q3 lightgrid stand-in), boosted to match Quake 3's bright models
function Q3NPC.AmbientAt(pos)
	local c = render.GetLightColor(pos)
	local r = min(1, c.x * 1.7 + 0.12)
	local g = min(1, c.y * 1.7 + 0.12)
	local b = min(1, c.z * 1.7 + 0.12)
	return r, g, b
end

-- The light for small pieces (gibs, shells), shared by every piece in one 8 unit cell for 100 ms and
-- in 1/255 steps (what the screen shows). Sampled at the position of the piece that asks first (a cell
-- centre could lie inside a floor or wall); the pieces are always visited in the same order, so that is
-- the same piece every time. The cell is half a lightmap luxel (16 units) and far finer than Quake
-- III's 64 x 64 x 128 light grid; the refresh is the 100 ms each piece already had. Brass at a
-- shooter's feet and the gibs of one body then take one engine light sample instead of one each.
-- pos: the piece's position (a vector, x y z its numbers); now in milliseconds (the local entities' clock)
local CELL = 8
local cellT, cellR, cellG, cellB = {}, {}, {}, {}
local cellPrune = 0
function Q3NPC.AmbientCell(pos, x, y, z, now)
	local cx, cy, cz = floor(x / CELL), floor(y / CELL), floor(z / CELL)
	-- (one number per cell: +-8192 cells is +-65536 units on each axis, well inside a double's integers)
	local key = ((cx + 8192) * 16384 + (cy + 8192)) * 16384 + (cz + 8192)
	local t = cellT[key]
	if t and now < t then return cellR[key], cellG[key], cellB[key] end
	if now > cellPrune then
		-- (expired cells out once a second: the tables keep no more than the cells in use)
		cellPrune = now + 1000
		for k, kt in pairs(cellT) do
			if kt <= now then cellT[k], cellR[k], cellG[k], cellB[k] = nil, nil, nil, nil end
		end
	end
	local r, g, b = Q3NPC.AmbientAt(pos)
	r, g, b = floor(r * 255 + 0.5) / 255, floor(g * 255 + 0.5) / 255, floor(b * 255 + 0.5) / 255
	cellT[key], cellR[key], cellG[key], cellB[key] = now + 100, r, g, b
	return r, g, b
end
