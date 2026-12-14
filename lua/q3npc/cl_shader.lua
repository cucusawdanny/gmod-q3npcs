-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III shader stages, ported from renderer/tr_shader.c, tr_shade.c and tr_shade_calc.c.
-- Every stage of a shader is drawn as its own pass with Q3's blend function, depth write,
-- rgbGen / alphaGen, tcGen and tcMod chain, animMap and alphaFunc.

-- No JIT for this file's functions (jit.off on this chunk and the functions in it; nothing global).
-- On the 64-bit build's LuaJIT 2.1 the draw code, which calls into the engine every few lines, kept
-- compiling traces: ~150 KB of trace memory a frame in a 20-bot fight and frames at ~95 fps, 1% low
-- ~50. Interpreted it allocates almost nothing: 157 fps, 1% low 83 (autotest "perf 20 bots").
if jit and jit.off then jit.off(true, true) end

local S = Q3NPC.SCALE
local floor, sin, cos, pi, min, max = math.floor, math.sin, math.cos, math.pi, math.min, math.max

local BLEND = {
	GL_ONE = BLEND_ONE, GL_ZERO = BLEND_ZERO,
	GL_SRC_ALPHA = BLEND_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA = BLEND_ONE_MINUS_SRC_ALPHA,
	GL_DST_COLOR = BLEND_DST_COLOR, GL_ONE_MINUS_DST_COLOR = BLEND_ONE_MINUS_DST_COLOR,
	GL_SRC_COLOR = BLEND_SRC_COLOR, GL_ONE_MINUS_SRC_COLOR = BLEND_ONE_MINUS_SRC_COLOR,
	GL_DST_ALPHA = BLEND_DST_ALPHA, GL_ONE_MINUS_DST_ALPHA = BLEND_ONE_MINUS_DST_ALPHA,
	GL_SRC_ALPHA_SATURATE = BLEND_SRC_ALPHA_SATURATE,
}

---------------------------------------------------------------------------
-- waveforms (EvalWaveForm: table lookup of (phase + time * freq))
---------------------------------------------------------------------------
local function waveTable(func, x)
	x = x - floor(x)
	if func == "sin" then return sin(x * 2 * pi) end
	if func == "square" then return x < 0.5 and 1 or -1 end
	if func == "sawtooth" then return x end
	if func == "inversesawtooth" then return 1 - x end
	if func == "triangle" then
		if x < 0.25 then return x * 4 end
		if x < 0.5 then return 1 - (x - 0.25) * 4 end
		if x < 0.75 then return -(x - 0.5) * 4 end
		return -1 + (x - 0.75) * 4
	end
	if func == "noise" then return math.Rand(-1, 1) end
	return 0
end

-- w = { func, base, amp, phase, freq } (as exported, offset by k)
function Q3NPC.EvalWave(func, base, amp, phase, freq, t)
	return base + waveTable(func, phase + t * freq) * amp
end
local EvalWave = Q3NPC.EvalWave

---------------------------------------------------------------------------
-- stage materials
---------------------------------------------------------------------------
local matCount = 0
local texCache = {}
local white = Material("vgui/white")

local function baseTexture(path, clamp)
	local key = path .. (clamp and "|c" or "|r")
	local t = texCache[key]
	if t ~= nil then return t end
	if path == "$white" then
		t = white:GetTexture("$basetexture")
	else
		local m = Material(path, clamp and "mips smooth" or "mips smooth noclamp")
		t = (not m:IsError()) and m:GetTexture("$basetexture") or false
	end
	texCache[key] = t
	return t
end

local function stageMaterial(tex, stage, nocull)
	local t = baseTexture(tex, stage.clamp)
	matCount = matCount + 1
	local params = { ["$vertexcolor"] = 1, ["$vertexalpha"] = 1, ["$color"] = "[1 1 1]", ["$alpha"] = 1 }
	if nocull then params["$nocull"] = 1 end
	local af = stage.alphaFunc
	if af == "GT0" then
		params["$alphatest"] = 1
		params["$alphatestreference"] = 0.01
	elseif af == "GE128" or af == "LT128" then
		params["$alphatest"] = 1
		params["$alphatestreference"] = 0.5
	end
	local m = CreateMaterial("q3sh_" .. matCount, "UnlitGeneric", params)
	if t then m:SetTexture("$basetexture", t) end
	return m
end

-- compiled shader: { stages = { { mats = {...}, def = stageDef } }, translucent, nocull, deforms }
Q3NPC.CompiledShaders = Q3NPC.CompiledShaders or {}
local fallback

-- hand-made replacement textures (materials/q3npc/static, not written by the porter).
-- Invisibility adds an environment-mapped invismap that is almost black (peak 22/255): on Q3's dark
-- maps that faint additive shimmer outlines the player, in GMod's bright HDR scenes it vanished
-- completely. invismap_bright.png is the same texture at 10x, so the body reads as a glassy shimmer.
local TEXTURE_SWAPS = {
	["powerups/invisibility"] = { ["q3npc/textures/effects/invismap.jpg"] = "q3npc/static/invismap_bright.png" },
}

function Q3NPC.GetShader(name)
	-- (the compiled table's keys are lower case: a hit on the name as given is the same entry, without
	-- string.lower making a string for every call; the batched puffs and marks ask for every one)
	local cs = Q3NPC.CompiledShaders
	local c = name and cs[name]
	if c ~= nil then return c or nil end
	name = string.lower(name or "")
	c = cs[name]
	if c ~= nil then return c or nil end
	local def = Q3NPC.Shaders[name]
	if not def then
		Q3NPC.CompiledShaders[name] = false
		return nil
	end
	c = { name = name, translucent = def.translucent, nocull = def.cull == "none", deforms = def.deforms,
		polygonOffset = def.polygonOffset, stages = {} }
	local swap = TEXTURE_SWAPS[name]
	for _, st in ipairs(def.stages) do
		if swap and swap[st.maps[1]] then st.maps = { swap[st.maps[1]] } end
		-- Q3 default (ParseStage): depthWrite unless the stage blends; implicit shaders carry no flag
		if st.depthWrite == nil then
			local src, dst = st.src or "GL_ONE", st.dst or "GL_ZERO"
			st.depthWrite = (src == "GL_ONE" and dst == "GL_ZERO")
		end
		local s = { def = st, mats = {} }
		for i, tex in ipairs(st.maps) do s.mats[i] = stageMaterial(tex, st, c.nocull) end
		local rg = st.rgbGen and st.rgbGen[1] or "identity"
		local ag = st.alphaGen and st.alphaGen[1] or "identity"
		s.lit = rg == "lightingdiffuse"
		s.vertex = rg == "vertex" or rg == "exactvertex" or rg == "oneminusvertex" or ag == "vertex" or ag == "oneminusvertex"
		s.env = st.tcGen == "environment"
		-- r_overBrightBits 1: Quake III doubles the whole picture on display and only
		-- identityLighting / lightingDiffuse are pre-halved. Vertex-coloured blends (blood trail,
		-- smoke) would otherwise come out at half brightness (the dark blood discs).
		-- Source clamps colour modulation at 1, so the porter writes doubled (_ob) textures instead
		s.overbright = st.overbright or false
		local srcName, dstName = st.src or "GL_ONE", st.dst or "GL_ZERO"
		s.src, s.dst = BLEND[srcName] or BLEND_ONE, BLEND[dstName] or BLEND_ZERO
		s.depthWrite = st.depthWrite and true or false
		-- additive stages coloured by vertex or entity colour have no doubled texture (JPGs, entity
		-- colours); drawing them twice gives exactly Q3's 2x display brightness
		s.double = not s.overbright and srcName == "GL_ONE" and dstName == "GL_ONE"
			and (rg == "vertex" or rg == "exactvertex" or rg == "entity")
		-- time independent shaders can be batched (no animMap, tcMod or waves)
		if #st.maps > 1 or st.tcMods or rg == "wave" or ag == "wave" or c.deforms then c.timed = true end
		c.stages[#c.stages + 1] = s
	end
	Q3NPC.CompiledShaders[name] = c
	return c
end

---------------------------------------------------------------------------
-- tcMod chain -> one affine texture matrix (RB_CalcScrollTexCoords etc.)
-- st' = (a*s + b*t + e, c*s + d*t + f)
---------------------------------------------------------------------------
-- texture coordinate matrices: { a, b, c, d, e, f } meaning s' = a*s + b*t + e ; t' = c*s + d*t + f.
-- tcMatrix fills one scratch table (no new tables for every stage drawn): n applied after m
local TCM = { 1, 0, 0, 1, 0, 0 }
local function composeInto(m, n1, n2, n3, n4, n5, n6)
	local m1, m2, m3, m4, m5, m6 = m[1], m[2], m[3], m[4], m[5], m[6]
	m[1], m[2] = n1 * m1 + n2 * m3, n1 * m2 + n2 * m4
	m[3], m[4] = n3 * m1 + n4 * m3, n3 * m2 + n4 * m4
	m[5], m[6] = n1 * m5 + n2 * m6 + n5, n3 * m5 + n4 * m6 + n6
end

local function tcMatrix(mods, t)
	local m = TCM
	m[1], m[2], m[3], m[4], m[5], m[6] = 1, 0, 0, 1, 0, 0
	if not mods then return m end
	for _, md in ipairs(mods) do
		local k = md[1]
		if k == "scroll" then
			local ss, tt = (md[2] or 0) * t, (md[3] or 0) * t
			ss, tt = ss - floor(ss), tt - floor(tt)
			composeInto(m, 1, 0, 0, 1, ss, tt)
		elseif k == "scale" then
			composeInto(m, md[2] or 1, 0, 0, md[3] or 1, 0, 0)
		elseif k == "rotate" then
			local deg = -(md[2] or 0) * t
			local r = deg * pi / 180
			local sn, cs = sin(r), cos(r)
			-- RB_CalcRotateTexCoords: matrix[0][0]=cs matrix[1][0]=-sn matrix[2][0]=0.5-0.5cs+0.5sn
			--                         matrix[0][1]=sn matrix[1][1]=cs  matrix[2][1]=0.5-0.5sn-0.5cs
			composeInto(m, cs, -sn, sn, cs, 0.5 - 0.5 * cs + 0.5 * sn, 0.5 - 0.5 * sn - 0.5 * cs)
		elseif k == "stretch" then
			local v = EvalWave(md[2], md[3], md[4], md[5], md[6], t)
			local p = v ~= 0 and 1 / v or 1
			composeInto(m, p, 0, 0, p, 0.5 - 0.5 * p, 0.5 - 0.5 * p)
		elseif k == "transform" then
			composeInto(m, md[2] or 1, md[4] or 0, md[3] or 0, md[5] or 1, md[6] or 0, md[7] or 0)
		elseif k == "turb" then
			-- per-vertex sine in Q3; the shared part is this drifting offset
			local amp, phase, freq = md[3] or 0, md[4] or 0, md[5] or 0
			local off = sin((phase + t * freq) * 2 * pi) * amp
			composeInto(m, 1, 0, 0, 1, off, off)
		end
	end
	return m
end

local IDENT = { 1, 0, 0, 1, 0, 0 }
local identSet = {} -- materials whose texture transform is already identity
local texMat = Matrix()
local function applyTexMatrix(mat, m)
	texMat:Identity()
	texMat:SetField(1, 1, m[1]) texMat:SetField(1, 2, m[2]) texMat:SetField(1, 4, m[5])
	texMat:SetField(2, 1, m[3]) texMat:SetField(2, 2, m[4]) texMat:SetField(2, 4, m[6])
	mat:SetMatrix("$basetexturetransform", texMat)
end

---------------------------------------------------------------------------
-- rgbGen / alphaGen constants (per pass); per-vertex parts are done by geometry
---------------------------------------------------------------------------
local RGB_IDENTITY = { "identity" }
local function stageColor(def, ctx, t)
	local rg = def.rgbGen or RGB_IDENTITY
	local k = rg[1]
	local r, g, b = 1, 1, 1
	if k == "entity" then
		r, g, b = ctx.r or 1, ctx.g or 1, ctx.b or 1
	elseif k == "oneminusentity" then
		r, g, b = 1 - (ctx.r or 1), 1 - (ctx.g or 1), 1 - (ctx.b or 1)
	elseif k == "wave" then
		local v = math.Clamp(EvalWave(rg[2], rg[3], rg[4], rg[5], rg[6], t), 0, 1)
		r, g, b = v, v, v
	elseif k == "const" then
		r, g, b = rg[2], rg[3], rg[4]
	elseif k == "lightingdiffuse" then
		r, g, b = ctx.lr or 1, ctx.lg or 1, ctx.lb or 1
	end
	local ag = def.alphaGen
	local a = 1
	if ag then
		local ak = ag[1]
		if ak == "entity" then a = ctx.a or 1
		elseif ak == "oneminusentity" then a = 1 - (ctx.a or 1)
		elseif ak == "wave" then a = math.Clamp(EvalWave(ag[2], ag[3], ag[4], ag[5], ag[6], t), 0, 1)
		elseif ak == "const" then a = ag[2] or 1 end
	end
	return r, g, b, a
end

---------------------------------------------------------------------------
-- the stage loop (RB_IterateStagesGeneric)
-- draw(stageInfo) must emit the geometry; it receives the compiled stage.
-- ctx: time (shader time, s), r g b a (shaderRGBA 0-1), lr lg lb (light), pass ("opaque"/"translucent"/nil)
---------------------------------------------------------------------------
-- render.SetColorModulation / SetBlend don't reach Lua meshes (only studio models), so the stage
-- colour goes into the stage material's $color / $alpha, set only when it changes
local matColor = {}
local colorVec = Vector()
-- (returns true when a material parameter changed: the material is bound again for it to apply)
local function setStageColor(mat, r, g, b, a)
	local c = matColor[mat]
	if not c then c = { -1, -1, -1, -1 }; matColor[mat] = c end
	local changed = false
	if c[1] ~= r or c[2] ~= g or c[3] ~= b then
		c[1], c[2], c[3] = r, g, b
		colorVec:SetUnpacked(r, g, b)
		mat:SetVector("$color", colorVec)
		changed = true
	end
	if c[4] ~= a then
		c[4] = a
		mat:SetFloat("$alpha", a)
		changed = true
	end
	return changed
end

-- render state batching: inside a batch (a whole bot, a model, all gibs) the blend / depth overrides
-- and the bound material are only sent to the engine when they change, and reset once at the end
-- (re-sending identical state for every pass was a large part of the per-draw cost). Batches nest.
local batchDepth = 0
local cSrc, cDst, cDepth, cMat
-- the stage ApplyStage last set up and the colour it set (everything of it is in force while these hold:
-- RenderShader and ApplyFogPass change the state, so they clear cStage)
local cStage, cR, cG, cB
local function resetState() cSrc, cDst, cDepth, cMat = nil, nil, nil, nil; cStage = nil end
function Q3NPC.BeginShaderBatch()
	if batchDepth == 0 then resetState() end
	batchDepth = batchDepth + 1
end
function Q3NPC.EndShaderBatch()
	batchDepth = batchDepth - 1
	if batchDepth > 0 then return end
	batchDepth = 0
	render.OverrideBlend(false)
	render.OverrideDepthEnable(false)
	resetState()
end
Q3NPC.ResetShaderState = resetState

function Q3NPC.RenderShader(shader, ctx, draw)
	if isstring(shader) then shader = Q3NPC.GetShader(shader) end
	if not shader then return false end
	if ctx.pass == "opaque" and shader.translucent then return true end
	if ctx.pass == "translucent" and not shader.translucent then return true end
	local t = ctx.time or CurTime()
	cStage = nil
	local stages = shader.stages
	for i = 1, #stages do
		local s = stages[i]
		local def = s.def
		local mat = s.mats[1]
		if #s.mats > 1 then
			mat = s.mats[floor(t * (def.fps or 10)) % #s.mats + 1]
		end
		local dirty = false
		if def.tcMods then
			applyTexMatrix(mat, tcMatrix(def.tcMods, t))
			identSet[mat] = nil
			dirty = true
		elseif not identSet[mat] then
			applyTexMatrix(mat, IDENT)
			identSet[mat] = true
			dirty = true
		end
		local r, g, b, a = stageColor(def, ctx, t)
		if setStageColor(mat, r, g, b, a) then dirty = true end
		local src, dst, dw = s.src, s.dst, s.depthWrite
		if src ~= cSrc or dst ~= cDst then
			render.OverrideBlend(true, src, dst, BLENDFUNC_ADD, src, dst, BLENDFUNC_ADD)
			cSrc, cDst = src, dst
		end
		if dw ~= cDepth then
			render.OverrideDepthEnable(true, dw)
			cDepth = dw
		end
		if dirty or mat ~= cMat then
			render.SetMaterial(mat)
			cMat = mat
		end
		draw(s)
		-- additive and coloured by vertex / entity: Q3 shows it at twice the brightness (overbright)
		if s.double then draw(s) end
		local dbg = Q3NPC.Debug
		if dbg and dbg.stageDraws then dbg.stageDraws = dbg.stageDraws + (s.double and 2 or 1) end
	end
	if batchDepth == 0 then
		render.OverrideBlend(false)
		render.OverrideDepthEnable(false)
		resetState()
	end
	return true
end

-- a shader drawn without the stage loop: one stage, one texture, no tcMod, no deform, no
-- environment map, colour from the light (lightingDiffuse) or white, alpha 1 (most model skins, gibs,
-- shells). Its stage, or false. (RenderShader's per-call work - the loop, stageColor, the checks - was
-- a large part of drawing hundreds of model surfaces a frame.)
function Q3NPC.SimpleStage(shader)
	local v = shader.simple
	if v ~= nil then return v end
	v = false
	local stages = shader.stages
	if #stages == 1 and not shader.deforms then
		local s = stages[1]
		local d = s.def
		local rg = d.rgbGen and d.rgbGen[1] or "identity"
		if #s.mats == 1 and not d.tcMods and not s.double and not s.env and not d.alphaGen
			and rg ~= "entity" and rg ~= "oneminusentity" and rg ~= "wave" and rg ~= "const" then
			v = s
		end
	end
	shader.simple = v
	return v
end
-- that stage's render state (texture transform, colour, blend, depth, material), inside a shader batch;
-- exactly what RenderShader sets for it
function Q3NPC.ApplyStage(s, r, g, b)
	if not s.lit then r, g, b = 1, 1, 1 end
	-- the same stage in the same colour as the last one: its state is all in force already (gibs of one
	-- kind in one light, parts sharing a shader)
	if s == cStage and r == cR and g == cG and b == cB then
		local dbg = Q3NPC.Debug
		if dbg and dbg.stageDraws then dbg.stageDraws = dbg.stageDraws + 1 end
		return
	end
	cStage, cR, cG, cB = s, r, g, b
	local mat = s.mats[1]
	local dirty = false
	if not identSet[mat] then
		applyTexMatrix(mat, IDENT)
		identSet[mat] = true
		dirty = true
	end
	if setStageColor(mat, r, g, b, 1) then dirty = true end
	local src, dst, dw = s.src, s.dst, s.depthWrite
	if src ~= cSrc or dst ~= cDst then
		render.OverrideBlend(true, src, dst, BLENDFUNC_ADD, src, dst, BLENDFUNC_ADD)
		cSrc, cDst = src, dst
	end
	if dw ~= cDepth then
		render.OverrideDepthEnable(true, dw)
		cDepth = dw
	end
	if dirty or mat ~= cMat then
		render.SetMaterial(mat)
		cMat = mat
	end
	local dbg = Q3NPC.Debug
	if dbg and dbg.stageDraws then dbg.stageDraws = dbg.stageDraws + 1 end
end

-- fog over a model inside a map fog volume (RB_FogPass), as the map loader draws its fogged surfaces:
-- the finished surface is drawn again, first multiplied by (mr, mg, mb), then (ar, ag, ab) added on top.
-- Plain white materials without vertex colour (the cached meshes carry the light in it), no depth
-- write; the depth test passes on the surface's own depth. Inside a shader batch; i = 1 or 2.
local fogMats = {}
local function fogMaterial(i)
	local m = fogMats[i]
	if not m then
		m = CreateMaterial("q3npc_modelfog" .. i, "UnlitGeneric", { ["$basetexture"] = "vgui/white", ["$color"] = "[1 1 1]" })
		fogMats[i] = m
	end
	return m
end
function Q3NPC.ApplyFogPass(i, r, g, b)
	cStage = nil
	local mat = fogMaterial(i)
	local dirty = setStageColor(mat, r, g, b, 1)
	local src, dst = BLEND_ZERO, BLEND_SRC_COLOR
	if i == 2 then src, dst = BLEND_ONE, BLEND_ONE end
	if src ~= cSrc or dst ~= cDst then
		render.OverrideBlend(true, src, dst, BLENDFUNC_ADD, src, dst, BLENDFUNC_ADD)
		cSrc, cDst = src, dst
	end
	if cDepth ~= false then
		render.OverrideDepthEnable(true, false)
		cDepth = false
	end
	if dirty or mat ~= cMat then
		render.SetMaterial(mat)
		cMat = mat
	end
end

---------------------------------------------------------------------------
-- simple polygons (sprites, beams, marks): verts = { {pos, s, t, r, g, b, a}, ... } (fan)
---------------------------------------------------------------------------
local function drawFan(verts, s)
	mesh.Begin(MATERIAL_POLYGON, #verts)
	for _, v in ipairs(verts) do
		mesh.Position(v[1])
		mesh.TexCoord(0, v[2], v[3])
		if s.vertex then
			mesh.Color(v[4], v[5], v[6], v[7])
		else
			mesh.Color(255, 255, 255, 255)
		end
		mesh.AdvanceVertex()
	end
	mesh.End()
end

-- (the verts and the stage callback are shared upvalues: a new closure and an empty context table for every
-- sprite, shadow and effect polygon drawn each frame were garbage; RenderShader draws before it returns)
local EMPTY_CTX = {}
local dpVerts
local function drawPolyStage(s) drawFan(dpVerts, s) end
function Q3NPC.DrawPoly(shader, verts, ctx)
	dpVerts = verts
	return Q3NPC.RenderShader(shader, ctx or EMPTY_CTX, drawPolyStage)
end

-- quads list: { {v1, v2, v3, v4}, ... } for multi-quad geometry (lightning)
-- every quad has 4 verts: one mesh per stage for all of them
local function drawQuadList(quads, s, n)
	n = n or #quads
	if n == 0 then return end
	mesh.Begin(MATERIAL_QUADS, n)
	local vc = s.vertex
	for i = 1, n do
		local q = quads[i]
		for j = 1, 4 do
			local v = q[j]
			mesh.Position(v[1])
			mesh.TexCoord(0, v[2], v[3])
			if vc then mesh.Color(v[4], v[5], v[6], v[7]) else mesh.Color(255, 255, 255, 255) end
			mesh.AdvanceVertex()
		end
	end
	mesh.End()
end

local dqQuads, dqN
local function drawQuadsStage(s) drawQuadList(dqQuads, s, dqN) end
-- (n: draw only the first n quads of a list kept from frame to frame)
function Q3NPC.DrawQuads(shader, quads, ctx, n)
	dqQuads, dqN = quads, n
	return Q3NPC.RenderShader(shader, ctx or EMPTY_CTX, drawQuadsStage)
end

-- batching of polys that share a time independent shader (marks, smoke and blood puffs)
-- (the lists are kept from frame to frame with a count each: a new, growing table for every shader every frame
-- was garbage)
local batches, batchN, batchOrder, batchOrderN = {}, {}, {}, 0
function Q3NPC.BatchQuad(shader, quad, ctx)
	local c = Q3NPC.GetShader(shader)
	if not c then return end
	if c.timed then return Q3NPC.DrawPoly(c, quad, ctx) end
	local b = batches[c]
	if not b then
		b = {}
		batches[c] = b
		batchN[c] = 0
	end
	local n = batchN[c]
	if n == 0 then
		batchOrderN = batchOrderN + 1
		batchOrder[batchOrderN] = c
	end
	n = n + 1
	b[n] = quad
	batchN[c] = n
end

local batchCtx = { time = 0 }
local quadPoolN = 0
local flushList, flushN
local function flushStage(s) drawQuadList(flushList, s, flushN) end
function Q3NPC.FlushBatches()
	for i = 1, batchOrderN do
		local c = batchOrder[i]
		local n = batchN[c]
		if n > 0 then flushList, flushN = batches[c], n; Q3NPC.RenderShader(c, batchCtx, flushStage) end
		batchN[c] = 0
		batchOrder[i] = nil
	end
	batchOrderN = 0
	quadPoolN = 0 -- every pooled sprite quad has been drawn: they can be reused
end

-- RT_SPRITE (RB_SurfaceSprite): view aligned quad of half-size radius, optional rotation in degrees
function Q3NPC.DrawSprite(shader, origin, radius, rotation, r, g, b, a, ctx)
	-- (drawn at once, so a pooled quad will do: no new tables and vectors per sprite)
	return Q3NPC.DrawPoly(shader, Q3NPC.SpriteVertsPooled(origin, radius, rotation, r, g, b, a), ctx)
end

-- SpriteVerts for the batched sprites (smoke, blood trails): the quads (tables and vectors) come from
-- a pool reused after every FlushBatches, instead of new ones for every puff every frame
local quadPool = {}
local spFrame, spLx, spLy, spLz, spUx, spUy, spUz = -1, 0, 0, 0, 0, 0, 0
function Q3NPC.SpriteVertsPooled(origin, radius, rotation, r, g, b, a)
	local fn = FrameNumber()
	if fn ~= spFrame then
		spFrame = fn
		quadPoolN = 0 -- (a new frame: last frame's quads were flushed)
		local ang = EyeAngles()
		local rt, up = ang:Right(), ang:Up()
		spLx, spLy, spLz = -rt.x, -rt.y, -rt.z
		spUx, spUy, spUz = up.x, up.y, up.z
	end
	local lx, ly, lz, ux, uy, uz
	if not rotation or rotation == 0 then
		lx, ly, lz, ux, uy, uz = spLx * radius, spLy * radius, spLz * radius, spUx * radius, spUy * radius, spUz * radius
	else
		local rad = rotation * math.pi / 180
		local sn, cs = math.sin(rad) * radius, math.cos(rad) * radius
		lx, ly, lz = spLx * cs + spUx * sn, spLy * cs + spUy * sn, spLz * cs + spUz * sn
		ux, uy, uz = spUx * cs - spLx * sn, spUy * cs - spLy * sn, spUz * cs - spLz * sn
	end
	r, g, b, a = r or 255, g or 255, b or 255, a or 255
	quadPoolN = quadPoolN + 1
	local q = quadPool[quadPoolN]
	if not q then
		-- (all seven slots from the start: filling the colour in later grew each corner's table)
		q = { { Vector(), 0, 0, 255, 255, 255, 255 }, { Vector(), 1, 0, 255, 255, 255, 255 }, { Vector(), 1, 1, 255, 255, 255, 255 }, { Vector(), 0, 1, 255, 255, 255, 255 } }
		quadPool[quadPoolN] = q
	end
	local ox, oy, oz = origin:Unpack()
	q[1][1]:SetUnpacked(ox + lx + ux, oy + ly + uy, oz + lz + uz)
	q[2][1]:SetUnpacked(ox - lx + ux, oy - ly + uy, oz - lz + uz)
	q[3][1]:SetUnpacked(ox - lx - ux, oy - ly - uy, oz - lz - uz)
	q[4][1]:SetUnpacked(ox + lx - ux, oy + ly - uy, oz + lz - uz)
	for i = 1, 4 do local v = q[i] v[4], v[5], v[6], v[7] = r, g, b, a end
	return q
end

function Q3NPC.SpriteVerts(origin, radius, rotation, r, g, b, a)
	local ang = EyeAngles()
	local left, up = -ang:Right(), ang:Up()
	local vl, vu
	if not rotation or rotation == 0 then
		vl, vu = left * radius, up * radius
	else
		local rad = rotation * pi / 180
		local sn, cs = sin(rad), cos(rad)
		vl = left * (cs * radius) + up * (sn * radius)
		vu = up * (cs * radius) - left * (sn * radius)
	end
	r, g, b, a = r or 255, g or 255, b or 255, a or 255
	return {
		{ origin + vl + vu, 0, 0, r, g, b, a },
		{ origin - vl + vu, 1, 0, r, g, b, a },
		{ origin - vl - vu, 1, 1, r, g, b, a },
		{ origin + vl - vu, 0, 1, r, g, b, a },
	}
end

-- DoRailCore: one quad from start to end across the side vector (the beam seen from the eye), texture
-- repeats every 256 units. RB_SurfaceRailCore (r_railCoreWidth 6). Colour = shaderRGBA (0-255).
-- (in numbers, into one kept quad: DrawPoly draws it at once. A rail trail was ~15 new vectors and
-- tables every frame for as long as it fades)
local railQuad = { { Vector(), 0, 0, 0, 0, 0, 255 }, { Vector(), 0, 1, 0, 0, 0, 255 }, { Vector(), 0, 1, 0, 0, 0, 255 }, { Vector(), 0, 0, 0, 0, 0, 255 } }
function Q3NPC.DrawRailCore(startPos, endPos, r, g, b, ctx)
	-- railCoreQuad(endPos, startPos, sideVector(endPos, startPos), len, 6 * S, r, g, b)
	local sx, sy, sz = endPos:Unpack()
	local ex, ey, ez = startPos:Unpack()
	local dx, dy, dz = ex - sx, ey - sy, ez - sz
	local len = math.sqrt(dx * dx + dy * dy + dz * dz)
	local cx, cy, cz = EyePos():Unpack()
	local ax, ay, az = sx - cx, sy - cy, sz - cz
	local l = math.sqrt(ax * ax + ay * ay + az * az)
	if l > 0 then ax, ay, az = ax / l, ay / l, az / l end
	local bx, by, bz = ex - cx, ey - cy, ez - cz
	l = math.sqrt(bx * bx + by * by + bz * bz)
	if l > 0 then bx, by, bz = bx / l, by / l, bz / l end
	local rx, ry, rz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
	l = math.sqrt(rx * rx + ry * ry + rz * rz)
	if l > 0 then rx, ry, rz = rx / l, ry / l, rz / l end
	local w, t = 6 * S, len / 256
	local ux, uy, uz = rx * w, ry * w, rz * w
	local q = railQuad
	local v = q[1]
	v[1]:SetUnpacked(sx + ux, sy + uy, sz + uz) v[2], v[3], v[4], v[5], v[6] = 0, 0, r * 0.25, g * 0.25, b * 0.25
	v = q[2]
	v[1]:SetUnpacked(sx - ux, sy - uy, sz - uz) v[2], v[3], v[4], v[5], v[6] = 0, 1, r, g, b
	v = q[3]
	v[1]:SetUnpacked(ex - ux, ey - uy, ez - uz) v[2], v[3], v[4], v[5], v[6] = t, 1, r, g, b
	v = q[4]
	v[1]:SetUnpacked(ex + ux, ey + uy, ez + uz) v[2], v[3], v[4], v[5], v[6] = t, 0, r, g, b
	return Q3NPC.DrawPoly("railcore", q, ctx)
end

-- RB_SurfaceLightningBolt: four quads 8 wide rotated 45 degrees around the beam
-- (in numbers, into four kept quads: a bolt was ~80 new vectors and tables, every frame a bot fires)
local boltQuads = {}
for i = 1, 4 do
	boltQuads[i] = { { Vector(), 0, 0, 0, 0, 0, 255 }, { Vector(), 0, 1, 0, 0, 0, 255 }, { Vector(), 0, 1, 0, 0, 0, 255 }, { Vector(), 0, 0, 0, 0, 0, 255 } }
end
local C45, S45 = math.cos(math.rad(45)), math.sin(math.rad(45))
function Q3NPC.DrawLightningBolt(shader, startPos, endPos, ctx)
	local sx, sy, sz = startPos:Unpack()
	local ex, ey, ez = endPos:Unpack()
	local vx, vy, vz = ex - sx, ey - sy, ez - sz
	local len = math.sqrt(vx * vx + vy * vy + vz * vz)
	if len < 1 then return end
	vx, vy, vz = vx / len, vy / len, vz / len
	-- sideVector: across the beam as seen from the eye
	local cx, cy, cz = EyePos():Unpack()
	local ax, ay, az = sx - cx, sy - cy, sz - cz
	local l = math.sqrt(ax * ax + ay * ay + az * az)
	if l > 0 then ax, ay, az = ax / l, ay / l, az / l end
	local bx, by, bz = ex - cx, ey - cy, ez - cz
	l = math.sqrt(bx * bx + by * by + bz * bz)
	if l > 0 then bx, by, bz = bx / l, by / l, bz / l end
	local rx, ry, rz = ay * bz - az * by, az * bx - ax * bz, ax * by - ay * bx
	l = math.sqrt(rx * rx + ry * ry + rz * rz)
	if l > 0 then rx, ry, rz = rx / l, ry / l, rz / l end
	local w, t = 8 * S, len / 256
	for i = 1, 4 do
		-- railCoreQuad(startPos, endPos, right, len, width, 0, 0, 0)
		local q = boltQuads[i]
		local ux, uy, uz = rx * w, ry * w, rz * w
		q[1][1]:SetUnpacked(sx + ux, sy + uy, sz + uz)
		q[2][1]:SetUnpacked(sx - ux, sy - uy, sz - uz)
		q[3][1]:SetUnpacked(ex - ux, ey - uy, ez - uz)
		q[4][1]:SetUnpacked(ex + ux, ey + uy, ez + uz)
		q[3][2], q[4][2] = t, t
		-- right = right * cos 45 + (vec x right) * sin 45
		local kx, ky, kz = vy * rz - vz * ry, vz * rx - vx * rz, vx * ry - vy * rx
		rx, ry, rz = rx * C45 + kx * S45, ry * C45 + ky * S45, rz * C45 + kz * S45
	end
	return Q3NPC.DrawQuads(shader, boltQuads, ctx, 4)
end

-- CG_ImpactMark geometry: square of half-size radius on the surface, rotated by orientation
function Q3NPC.MarkVerts(origin, dir, orientation, radius, r, g, b, a)
	local axis0 = dir:GetNormalized()
	local perp = axis0:Angle():Up()
	-- RotatePointAroundVector(axis2, axis0, perp, orientation)
	local rad = math.rad(orientation)
	local axis2 = perp * math.cos(rad) + axis0:Cross(perp) * math.sin(rad) + axis0 * axis0:Dot(perp) * (1 - math.cos(rad))
	local axis1 = axis0:Cross(axis2)
	local verts = {}
	local corners = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 } }
	local o = origin + axis0 * 0.5
	for i, c in ipairs(corners) do
		local p = o + axis1 * (c[1] * radius) + axis2 * (c[2] * radius)
		verts[i] = { p, 0.5 + c[1] * 0.5, 0.5 + c[2] * 0.5, r, g, b, a }
	end
	return verts
end

---------------------------------------------------------------------------
-- CG_MachinegunSpinAngle (SPIN_SPEED 0.9 deg/ms, COAST_TIME 1000 ms). st keeps the state.
---------------------------------------------------------------------------
function Q3NPC.SpinAngle(st, firing)
	local now = CurTime() * 1000
	st.barrelTime = st.barrelTime or now
	st.barrelAngle = st.barrelAngle or 0
	local delta = now - st.barrelTime
	local angle
	if st.barrelSpinning then
		angle = st.barrelAngle + delta * 0.9
	else
		if delta > 1000 then delta = 1000 end
		local speed = 0.5 * (0.9 + (1000 - delta) / 1000)
		angle = st.barrelAngle + delta * speed
	end
	if (st.barrelSpinning or false) == not firing then
		st.barrelTime = now
		st.barrelAngle = angle % 360
		st.barrelSpinning = firing and true or false
	end
	return angle
end

---------------------------------------------------------------------------
-- dynamic lights (trap_R_AddLightToScene: intensity = radius, colour 0-1)
---------------------------------------------------------------------------
local lightIndex = 0
-- Source re-lights the lightmap of every world surface a dynamic light touches, every frame: many
-- at once (every muzzle flash in a 20-bot fight) cost more than all the drawing. At most 8 a frame
-- light the world; the rest light models only. Explosions, missiles and flag glows (priority) come
-- first; muzzle flashes (minor) get a world slot while fewer than 4 are taken and they are near you.
local WORLD_LIGHTS, MINOR_WORLD_LIGHTS, MINOR_NEAR2 = 8, 4, (1200 * 1.2) ^ 2
local wlFrame, wlCount = -1, 0
function Q3NPC.AddLight(pos, intensity, r, g, b, minor)
	if intensity <= 0 then return end
	local fn = FrameNumber()
	if fn ~= wlFrame then wlFrame, wlCount = fn, 0 end
	local world
	if minor then
		world = wlCount < MINOR_WORLD_LIGHTS and pos:DistToSqr(EyePos()) < MINOR_NEAR2
	else
		world = wlCount < WORLD_LIGHTS
	end
	if world then wlCount = wlCount + 1 end
	lightIndex = (lightIndex + 1) % 64
	local dl = DynamicLight(30000 + lightIndex)
	if not dl then return end
	dl.noworld = not world
	dl.pos = pos
	dl.r, dl.g, dl.b = r * 255, g * 255, b * 255
	dl.brightness = 1
	dl.size = intensity * S
	dl.decay = 0
	dl.dietime = CurTime() + 0.05
end
