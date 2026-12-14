-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Looks for the jump pad and teleporter tools: Quake III map pads are brushes (a raised block with a
-- pad shader on top), so each style here is a small plinth built in code - square or round, `h` Q3
-- units tall, `half` Q3 units across - with one of Quake III's own pad shaders on top and trim on the
-- sides; teleporters can add a glowing energy column or stand an upright portal ring.
local S = Q3NPC.SCALE

Q3NPC.PadStyles = {
	jump = {
		{ key = "bounce", name = "Square bounce pad", top = "textures/sfx/bouncepad01block18b", side = "textures/base_trim/border11b", shape = "square", half = 32, h = 6 },
		{ key = "diamond", name = "Diamond jump pad (q3dm17)", top = "textures/sfx/diamond2cjumppad", side = "textures/base_trim/border11b", shape = "square", half = 24, h = 6 },
		{ key = "small", name = "Small jump pad", top = "textures/sfx/jumppadsmall", side = "textures/base_trim/pewter_shiney", shape = "square", half = 24, h = 6 },
		{ key = "blocks", name = "Stone block jump pad", top = "textures/sfx/bouncepad01_block17", side = "textures/gothic_trim/metalsupport4", shape = "square", half = 32, h = 8 },
		{ key = "round", name = "Round stone jump pad", top = "textures/sfx/bouncepad01_block17", side = "textures/gothic_trim/metalsupport4", shape = "round", half = 32, h = 8 },
		{ key = "concrete", name = "Concrete bounce pad", top = "textures/sfx/bounce_concrete", side = "textures/base_trim/border11b", shape = "square", half = 32, h = 6 },
		{ key = "launch_diamond", name = "Launch pad (diamond)", top = "textures/sfx/launchpad_diamond", side = "textures/base_trim/border11b", shape = "square", half = 32, h = 4 },
		{ key = "launch_arrow", name = "Launch pad (arrow)", top = "textures/sfx/launchpad_arrow", side = "textures/base_trim/border11b", shape = "square", half = 32, h = 4 },
		{ key = "launch_blocks", name = "Launch pad (blocks)", top = "textures/sfx/launchpad_blocks18d", side = "textures/gothic_trim/metalsupport4", shape = "square", half = 32, h = 4 },
	},
	tele = {
		{ key = "energy", name = "Energy teleporter (round, energy column)", top = "models/mapobjects/teleporter/energy", under = "textures/base_trim/border11b",
			side = "textures/base_trim/border11b", shape = "round", half = 32, h = 8, column = "models/mapobjects/teleporter/energy", colH = 80 },
		{ key = "energysq", name = "Energy pad (square, energy column)", top = "models/mapobjects/teleporter/energy", under = "textures/base_trim/border11b",
			side = "textures/base_trim/pewter_shiney", shape = "square", half = 32, h = 4, column = "models/mapobjects/teleporter/energy", colH = 80 },
		{ key = "red", name = "Red team pad", top = "textures/ctf/red_telep", under = "textures/base_trim/border11b", side = "textures/base_trim/border11b", shape = "round", half = 32, h = 6 },
		{ key = "blue", name = "Blue team pad", top = "textures/ctf/blue_telep", under = "textures/base_trim/border11b", side = "textures/base_trim/border11b", shape = "round", half = 32, h = 6 },
		{ key = "stone", name = "Stone pad", top = "textures/sfx/spawnpad", side = "textures/gothic_trim/metalsupport4", shape = "round", half = 32, h = 8 },
		{ key = "portal", name = "Portal ring (upright)", top = "models/mapobjects/teleporter/energy", under = "textures/base_trim/border11b", side = "textures/base_trim/border11b",
			shape = "square", half = 32, h = 4, ring = "textures/sfx/portal_sfx_ring", ringSize = 96 },
	},
}

-- style by kind ("jump" / "tele") and key, falling back to the first one
function Q3NPC.PadStyle(kind, key)
	local list = Q3NPC.PadStyles[kind] or Q3NPC.PadStyles.jump
	for _, st in ipairs(list) do if st.key == key then return st end end
	return list[1]
end

-- the flat version of a look (the tools' "Flat" option): the top texture lying on the floor like the
-- first pads, with no thickness or side trim; effects (energy column, portal ring) stay
local flatCache = {}
function Q3NPC.FlatStyle(st)
	local f = flatCache[st]
	if not f then
		f = table.Copy(st)
		f.h, f.side = 0.25, nil
		flatCache[st] = f
	end
	return f
end

-- the collision box of a style, in GMod units (the plinth; walkable, Q3 step height is 18)
function Q3NPC.PadBounds(st)
	local half = st.half * S
	return Vector(-half, -half, 0), Vector(half, half, st.h * S)
end

if SERVER then return end

local SEGS = 16

-- outline of the top face in local x (forward) / y (left) units
local function outline(st)
	local half = st.half * S
	if st.shape == "round" then
		local pts = {}
		for i = 0, SEGS - 1 do
			local a = i / SEGS * math.pi * 2
			pts[#pts + 1] = { math.cos(a) * half, math.sin(a) * half }
		end
		return pts
	end
	return { { half, half }, { -half, half }, { -half, -half }, { half, -half } }
end

local function lit(pos)
	local c = render.ComputeLighting(pos, Vector(0, 0, 1)) + render.GetAmbientLightColor()
	return math.min(1, c.x * 1.6 + 0.15), math.min(1, c.y * 1.6 + 0.15), math.min(1, c.z * 1.6 + 0.15)
end

-- draw a pad: base = world position of the plinth's bottom centre, fwd = the way its top texture's
-- "up" points (a jump pad's arrows towards its target), pass "opaque" / "translucent"
function Q3NPC.DrawPadModel(st, base, fwd, pass)
	fwd = Vector(fwd.x, fwd.y, 0)
	if fwd:LengthSqr() < 0.01 then fwd = Vector(1, 0, 0) end
	fwd:Normalize()
	local left = Vector(0, 0, 1):Cross(fwd)
	local up = Vector(0, 0, 1)
	local half, h = st.half * S, st.h * S
	local top = base + up * h
	local lr, lg, lb = lit(top + up * 8)
	local ctx = { time = CurTime(), pass = pass, lr = lr, lg = lg, lb = lb }
	local pts = outline(st)

	-- top: planar mapping, texture "up" (v = 0) towards fwd
	local verts = {}
	for i = #pts, 1, -1 do -- counter-clockwise seen from above
		local p = pts[i]
		verts[#verts + 1] = { top + fwd * p[1] + left * p[2] + up * 0.05, 0.5 - p[2] / (2 * half), 0.5 - p[1] / (2 * half), 255, 255, 255, 255 }
	end
	-- a glow-only (additive) top shader gets a solid floor under it
	if st.under then
		local uv = {}
		for i, v in ipairs(verts) do uv[i] = { v[1] - up * 0.03, v[2], v[3], 255, 255, 255, 255 } end
		Q3NPC.DrawPoly(st.under, uv, ctx)
	end
	Q3NPC.DrawPoly(st.top, verts, ctx)

	-- sides: the trim texture repeats every 64 Q3 units
	if st.side and h > 0.5 then
		local quads, u = {}, 0
		local vb = h / (64 * S)
		for i = 1, #pts do
			local a, b = pts[i], pts[i % #pts + 1]
			local pa = base + fwd * a[1] + left * a[2]
			local pb = base + fwd * b[1] + left * b[2]
			local len = pa:Distance(pb) / (64 * S)
			quads[#quads + 1] = {
				{ pa + up * h, u, 0, 255, 255, 255, 255 }, { pb + up * h, u + len, 0, 255, 255, 255, 255 },
				{ pb, u + len, vb, 255, 255, 255, 255 }, { pa, u, vb, 255, 255, 255, 255 },
			}
			u = u + len
		end
		Q3NPC.DrawQuads(st.side, quads, ctx)
	end

	-- energy column: an open cylinder of the teleporter energy shader rising off the pad
	if st.column then
		local quads = {}
		local r, ch = half * 0.85, (st.colH or 80) * S
		for i = 0, SEGS - 1 do
			local a0, a1 = i / SEGS * math.pi * 2, (i + 1) / SEGS * math.pi * 2
			local p0 = top + fwd * math.cos(a0) * r + left * math.sin(a0) * r
			local p1 = top + fwd * math.cos(a1) * r + left * math.sin(a1) * r
			local u0, u1 = i / SEGS * 2, (i + 1) / SEGS * 2
			quads[#quads + 1] = {
				{ p0 + up * ch, u0, 0, 255, 255, 255, 255 }, { p1 + up * ch, u1, 0, 255, 255, 255, 255 },
				{ p1, u1, 1, 255, 255, 255, 255 }, { p0, u0, 1, 255, 255, 255, 255 },
			}
		end
		Q3NPC.DrawQuads(st.column, quads, ctx)
	end

	-- upright portal ring across the pad, facing fwd
	if st.ring then
		local rs = (st.ringSize or 96) * S * 0.5
		local c = top + up * rs
		Q3NPC.DrawPoly(st.ring, {
			{ c + left * rs + up * rs, 0, 0, 255, 255, 255, 255 }, { c - left * rs + up * rs, 1, 0, 255, 255, 255, 255 },
			{ c - left * rs - up * rs, 1, 1, 255, 255, 255, 255 }, { c + left * rs - up * rs, 0, 1, 255, 255, 255, 255 },
		}, ctx)
	end
end
