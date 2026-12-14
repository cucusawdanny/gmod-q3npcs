-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Client-side Quake III player rendering, ported from cgame/cg_players.c:
-- three-part model (lower/upper/head) joined by tags, separate legs and
-- torso animations with frame interpolation, swinging leg/torso yaw,
-- movement lean, pain twitch, weapon + barrel + muzzle flash on tags.

-- No JIT for this file's functions (jit.off on this chunk and the functions in it; nothing global).
-- On the 64-bit build's LuaJIT 2.1 the draw code, which calls into the engine every few lines, kept
-- compiling traces: ~150 KB of trace memory a frame in a 20-bot fight and frames at ~95 fps, 1% low
-- ~50. Interpreted it allocates almost nothing: 157 fps, 1% low 83 (autotest "perf 20 bots").
if jit and jit.off then jit.off(true, true) end

local S = Q3NPC.SCALE
local A = Q3NPC.ANIM
local floor, abs = math.floor, math.abs

-- The bot's networked values read straight from its data table slots (as q3npc_bot/shared.lua
-- declares them: keep the two in step). ent:GetLegsAnim() is the entity's Lua __index (a meta lookup,
-- GetTable, the table lookup), then the NetworkVar closure, then GetDTInt: ~20 such reads a bot a
-- frame were a large part of SetupPlayer. The same values, one engine call each.
local EM = FindMetaTable("Entity")
local GetDTInt, GetDTFloat, GetDTBool, GetDTString, GetDTVector = EM.GetDTInt, EM.GetDTFloat, EM.GetDTBool, EM.GetDTString, EM.GetDTVector
local GetTable, GetPos, GetNW2Entity = EM.GetTable, EM.GetPos, EM.GetNW2Entity
-- (a method call: Entity's own IsPlayer, taken from the metatable, answers false for players too)
local function IsPlayerE(e) return e:IsPlayer() end
local DTS_MODEL, DTS_SKIN = 0, 1
local DTI_WEAPON, DTI_LEGS, DTI_TORSO = 0, 1, 2
local DTF_LEGSTIME, DTF_TORSOTIME, DTF_AIMPITCH, DTF_FLASHTIME, DTF_PAINTIME, DTF_VIEWYAW = 0, 1, 2, 3, 4, 6
local DTB_FIRING, DTB_DEAD, DTB_PAINDIR, DTB_QUAD, DTB_REGEN, DTB_HASTE, DTB_BATTLE, DTB_INVIS = 0, 1, 2, 3, 5, 6, 7, 8
local DTV_RAILCOLOR = 0

local cvLerp = GetConVar("q3npc_cl_lerpdist")
-- r_lodbias: 0 = Quake III's level of detail choice, 1 / 2 = coarser, -2 = always the full models
local cvLodBias = CreateClientConVar("q3npc_cl_lodbias", "0", true, false, "Like Quake III's r_lodbias: 0 = Quake III's level of detail by on-screen size, -2 = always the full models, 1 or 2 = coarser")
local LODSCALE = 5 -- r_lodscale (Quake III default)

-- the view, once a frame, for the level of detail choice: eye, forward and tan(vertical fov / 2)
local lodFrame, lex, ley, lez, lfx, lfy, lfz, lodTanY = -1, 0, 0, 0, 1, 0, 0, 0.575
local function lodView()
	local fn = FrameNumber()
	if fn == lodFrame then return end
	lodFrame = fn
	local eye, ang = EyePos(), EyeAngles()
	local f = ang:Forward()
	lex, ley, lez = eye:Unpack()
	lfx, lfy, lfz = f:Unpack()
	-- (the projection as drawn: a point 10 up at 100 ahead lands this far above the screen's middle)
	local p = (eye + f * 100 + ang:Up() * 10):ToScreen()
	local half = ScrH() * 0.5
	local dy = half - p.y
	if dy > 0.5 then lodTanY = 0.1 * half / dy end
end
-- R_ComputeLOD (tr_model.c): the part's radius in this frame projected to the screen (ProjectRadius),
-- flod = (1 - projected * r_lodscale) * numLods, truncated, plus r_lodbias, clamped
local function partLod(md3, fr, M, nl, bias)
	local r = md3.radius and md3.radius[fr]
	local lod = 0
	if r and r > 0 then
		local dist = (M:GetField(1, 4) - lex) * lfx + (M:GetField(2, 4) - ley) * lfy + (M:GetField(3, 4) - lez) * lfz
		if dist > 0 then
			local pr = r / (dist * lodTanY)
			if pr > 1 then pr = 1 end
			local flod = (1 - pr * LODSCALE) * nl
			if flod > 0 then lod = floor(flod) end
			if lod >= nl then lod = nl - 1 end
		end
	end
	lod = lod + bias
	if lod >= nl then lod = nl - 1 elseif lod < 0 then lod = 0 end
	return lod
end

local function AngleMod(a) return a % 360 end
local function AngleSubtract(a1, a2)
	local a = a1 - a2
	while a > 180 do a = a - 360 end
	while a < -180 do a = a + 360 end
	return a
end

-- CG_SwingAngles
local function SwingAngles(dest, swingTol, clampTol, speed, st, angKey, swingKey, frametime)
	local angle = st[angKey]
	if not st[swingKey] then
		local swing = AngleSubtract(angle, dest)
		if swing > swingTol or swing < -swingTol then st[swingKey] = true end
	end
	if st[swingKey] then
		local swing = AngleSubtract(dest, angle)
		local scale = abs(swing)
		if scale < swingTol * 0.5 then scale = 0.5
		elseif scale < swingTol then scale = 1
		else scale = 2 end
		if swing >= 0 then
			local move = frametime * scale * speed
			if move >= swing then move = swing; st[swingKey] = false end
			angle = AngleMod(angle + move)
		else
			local move = frametime * scale * -speed
			if move <= swing then move = swing; st[swingKey] = false end
			angle = AngleMod(angle + move)
		end
	end
	local swing = AngleSubtract(dest, angle)
	if swing > clampTol then angle = AngleMod(dest - (clampTol - 1))
	elseif swing < -clampTol then angle = AngleMod(dest + (clampTol - 1)) end
	st[angKey] = angle
end

-- CG_RunLerpFrame (time based, blends in from the previous animation)
-- (frame mapping as a plain function: a closure per call was garbage for every bot every frame)
local function mapAnimFrame(n, first, num, loop)
	if n >= num then
		if loop > 0 then n = (n - num) % loop + (num - loop) else n = num - 1 end
	end
	return first + n
end
local function RunLerp(ls, anims, animIndex, animTime, now)
	local anim = anims[animIndex] or anims[A.LEGS_IDLE]
	-- (the animation and its start time as two numbers: a "index@time" string was new garbage every call)
	if ls.keyIdx ~= animIndex or ls.keyTime ~= animTime then
		ls.from = ls.cur
		ls.keyIdx, ls.keyTime = animIndex, animTime
	end
	local first, num, loop, fps = anim[1], anim[2], anim[3], anim[4]
	if fps <= 0 then fps = 1 end
	if num <= 0 then num = 1 end
	local t = now - animTime
	if t < 0 then t = 0 end
	local f = t * fps
	local i = floor(f)
	local frac = f - i
	local a, b
	if i == 0 then
		b = mapAnimFrame(0, first, num, loop)
		a = ls.from or b
	else
		a, b = mapAnimFrame(i - 1, first, num, loop), mapAnimFrame(i, first, num, loop)
	end
	if a == b then frac = 0 end
	ls.cur = b
	return a, b, frac
end

local movementOffsets = { [0] = 0, 22, 45, -22, 0, 22, -45, -22 }

local function MoveDir(vx, vy, yaw)
	if vx * vx + vy * vy < 900 then return 0 end
	local rel = AngleSubtract(math.deg(math.atan2(vy, vx)), yaw)
	if rel >= -22.5 and rel < 22.5 then return 0
	elseif rel >= 22.5 and rel < 67.5 then return 1
	elseif rel >= 67.5 and rel < 112.5 then return 2
	elseif rel >= 112.5 and rel < 157.5 then return 3
	elseif rel >= -67.5 and rel < -22.5 then return 7
	elseif rel >= -112.5 and rel < -67.5 then return 6
	elseif rel >= -157.5 and rel < -112.5 then return 5 end
	return 4
end

-- where a bot looks (its networked ViewYaw; the entity's own yaw is the locomotion's facing), else the angles
function Q3NPC.BotYaw(ent)
	if ent.GetViewYaw then return ent:GetViewYaw() end
	return ent:GetAngles().y
end

local function GetState(ent)
	local st = GetTable(ent).q3state
	if not st then
		local yaw = Q3NPC.BotYaw(ent)
		st = {
			legs = {}, torso = {},
			torsoYaw = yaw, legsYaw = yaw, torsoPitch = 0,
			torsoYawing = false, legsYawing = false, torsoPitching = false,
			vel = Vector(), lastPos = ent:GetPos(), lastTime = CurTime(),
			barrelAngle = 0, barrelSpin = 0,
		}
		ent.q3state = st
	end
	return st
end

local function SkinFor(info, skinName, part)
	local sk = info.skins[skinName] or info.skins.default
	return sk and sk[part] or nil
end

-- the bot's glow colour for rgbGen entity weapon surfaces: team colour, else its rail colour
-- (the networked vector is read at most every half second into this bot's own numbers: reading it
-- makes a new Vector each time)
local plyRail = Vector(1, 1, 1)
local function weaponColor(ent, st, now, weaponNum, flashTime)
	if not st.railAt or now > st.railAt then
		st.railAt = now + 0.5
		local c
		if IsPlayerE(ent) then c = ent:GetNW2Vector("Q3Color1", plyRail) else c = GetDTVector(ent, DTV_RAILCOLOR) end
		st.railR, st.railG, st.railB = c.x, c.y, c.z
	end
	local r, g, b = st.railR, st.railG, st.railB
	-- railgun (CG_AddPlayerWeapon): color1 at rest; on firing it drops to black and comes back up to
	-- color1 over the 1.5 s recharge
	if weaponNum == 7 then
		local f = math.Clamp((now - flashTime) / 1.5, 0, 1)
		r, g, b = r * f, g * f, b * f
	end
	return r, g, b
end

-- The velocity of the mover a bot rides (networked by the bot as "Q3Ride"), smoothed like the bot's
-- own: Quake III's CG_PlayerAngles uses ps.velocity, which a mover's push (G_MoverPush) never adds to,
-- so a rider stands calmly instead of leaning and turning its legs as if it ran. The movers are moved
-- by SetPos, so GetVelocity is 0: their position delta, once a frame per mover, kept in numbers on it.
local function moverVelocity(m, now)
	local fn = FrameNumber()
	local last = m.q3rvFrame
	if last ~= fn then
		m.q3rvFrame = fn
		local x, y, z = m:GetPos():Unpack()
		local lt = m.q3rvT
		if last ~= fn - 1 or not lt then
			-- (not followed last frame: start over; the first delta is taken as it is)
			m.q3rvx, m.q3rvy, m.q3rvz, m.q3rvFresh = 0, 0, 0, true
			m.q3rvLx, m.q3rvLy, m.q3rvLz, m.q3rvT = x, y, z, now
		elseif now > lt then
			local dt = now - lt
			local vx, vy, vz = (x - m.q3rvLx) / dt, (y - m.q3rvLy) / dt, (z - m.q3rvLz) / dt
			if vx * vx + vy * vy + vz * vz > 4000000 then vx, vy, vz = 0, 0, 0 end -- teleported
			local f = m.q3rvFresh and 1 or math.min(1, dt * 12)
			m.q3rvFresh = nil
			local ox, oy, oz = m.q3rvx, m.q3rvy, m.q3rvz
			m.q3rvx, m.q3rvy, m.q3rvz = ox + (vx - ox) * f, oy + (vy - oy) * f, oz + (vz - oz) * f
			m.q3rvLx, m.q3rvLy, m.q3rvLz, m.q3rvT = x, y, z, now
		end
	end
	return m.q3rvx, m.q3rvy, m.q3rvz
end

-- does this model + skin have any translucent surface? (cached; skins are shared tables)
local transCache = setmetatable({}, { __mode = "k" })
local NOSKIN = {}
local function hasTranslucent(md3, skin)
	if not md3 then return false end
	local byMd3 = transCache[md3]
	if not byMd3 then byMd3 = setmetatable({}, { __mode = "k" }); transCache[md3] = byMd3 end
	local k = skin or NOSKIN
	local v = byMd3[k]
	if v == nil then v = Q3NPC.HasTranslucent(md3, skin); byMd3[k] = v end
	return v
end

-- Computes all part matrices for this frame; cached per render frame
local eyeFrame, eyeCache -- (the camera position, once a frame)
local lerpDist, lodBias = 0, 0 -- (the two settings, read with the camera once a frame)
-- A player drawn with a Quake III model (cl_plymodel.lua): the values a bot has networked, made from
-- the player's movement and active Q3 weapon (the same animation choices as the bot's AnimThink).
-- Returns netLegs, netTorso, legsTime, torsoTime, dead, firing, viewYaw, weaponNum, flashTime, aimPitch,
-- painTime, painDir, quad, regen, battle, invis, haste.
local function setPlyLegs(st, anim, now, force)
	if force or st.pLegs ~= anim then st.pLegs, st.pLegsT = anim, now end
end
local function plyValues(ply, st, now)
	local alive = ply:Alive()
	local ang = ply:EyeAngles() -- (one Angle per drawn player a frame)
	local vx, vy = st.vel:Unpack()
	local speed = math.sqrt(vx * vx + vy * vy)
	local onGround = ply:IsOnGround()
	local back = false
	if speed > 20 then
		back = abs(AngleSubtract(math.deg(math.atan2(vy, vx)) % 360, ang.y)) > 112.5
	end
	if not alive then
		st.pAir = false
		setPlyLegs(st, A.LEGS_IDLE, now)
	elseif not onGround and (ply:WaterLevel() > 1 or (ply.Q3WaterLevel or 0) > 1) then
		st.pAir = false
		setPlyLegs(st, A.LEGS_SWIM, now)
	elseif not onGround then
		if not st.pAir then
			st.pAir = true
			setPlyLegs(st, back and A.LEGS_JUMPB or A.LEGS_JUMP, now, true)
		end
	elseif st.pAir then
		st.pAir = false
		st.pLand = now + 0.3
		setPlyLegs(st, back and A.LEGS_LANDB or A.LEGS_LAND, now, true)
	elseif now >= (st.pLand or 0) then
		if ply:Crouching() then
			setPlyLegs(st, speed > 20 and A.LEGS_WALKCR or A.LEGS_IDLECR, now)
		elseif speed > 20 then
			setPlyLegs(st, back and A.LEGS_BACK or (speed < 160 * S and A.LEGS_WALK or A.LEGS_RUN), now)
		else
			setPlyLegs(st, A.LEGS_IDLE, now)
		end
	end
	local wn, ft, firing = 0, 0, false
	local wep = alive and ply:GetActiveWeapon() or nil
	if IsValid(wep) and wep.Q3Weapon then
		wn, ft, firing = wep.Q3Weapon, wep:GetFlashTime(), wep:GetFiring()
	end
	local w = Q3NPC.Weapons[wn]
	local ta, tt
	if w and w.beam and firing then
		-- (the lightning gun re-fires every 50 ms: hold one attack animation instead of restarting it)
		st.pBeam = st.pBeam or now
		ta, tt = A.TORSO_ATTACK, st.pBeam
	else
		st.pBeam = nil
		local gt = ply:GetNW2Float("Q3Taunt", -10)
		-- (PM_Weapon's TORSO_ATTACK replaces the gesture: firing after the taunt began cuts it short, but no new taunt until the 2.294 s are up)
		if alive and now - gt < 2.294 and gt <= now + 0.1 and not (wn > 0 and ft > gt) then
			ta, tt = A.TORSO_GESTURE, gt
		elseif wn > 0 and ft > 0 and now - ft < 0.4 and ft <= now + 0.1 then
			ta, tt = (w and w.melee) and A.TORSO_ATTACK2 or A.TORSO_ATTACK, ft
		else
			ta = wn == 1 and A.TORSO_STAND2 or A.TORSO_STAND
			if st.pTorso ~= ta then st.pTorsoT = now end
			tt = st.pTorsoT or now
		end
	end
	st.pTorso = ta
	return st.pLegs, ta, st.pLegsT, tt, not alive, firing, ang.y, wn, ft, ang.p, 0, false, false, false, false, false, false
end

-- how far a seated body goes down (the bent legs bring the feet up by 14 model units, Q3NPC.AddSitFrame)
Q3NPC.SitDrop = 14 * Q3NPC.SCALE

function Q3NPC.SetupPlayer(ent)
	local fn = FrameNumber()
	local st = GetState(ent)
	if st.frame == fn then return st.ready and st or nil end -- (a failed setup this frame stays failed: no half-filled state, e.g. no px yet, for the mirror and light passes)
	st.frame = fn
	st.ready = false

	local isPly = IsPlayerE(ent)
	local model, skinName
	if isPly then model, skinName = Q3NPC.PlyModelSkin(ent) else model = GetDTString(ent, DTS_MODEL) end
	local info = Q3NPC.PlayerModels[model]
	if not info then return nil end
	st.info = info
	-- the three body models, looked up again only when the model changes
	if st.modelName ~= model or not (st.lower and st.upper and st.head) then
		local base = "models/players/" .. model .. "/"
		st.lower = Q3NPC.LoadMD3(base .. "lower.md3")
		st.upper = Q3NPC.LoadMD3(base .. "upper.md3")
		st.head = Q3NPC.LoadMD3(base .. "head.md3")
		st.modelName = (st.lower and st.upper and st.head) and model or nil
	end
	if not (st.lower and st.upper and st.head) then return nil end
	-- this bot's part matrices, updated in place every frame (new matrices every frame were a large
	-- part of the garbage whose collections made frames hitch)
	local M = st.mats
	if not M then
		M = { legs = Matrix(), torso = Matrix(), head = Matrix(), gun = Matrix(), barrel = Matrix(), flash = Matrix(),
			tagFlash = Matrix(), t1 = Matrix(), t2 = Matrix() }
		st.mats = M
	end

	local now = CurTime()
	local frametime = FrameTime() * 1000
	-- velocity from position deltas (smoothed)
	local pos = GetPos(ent)
	local px, py, pz = pos:Unpack()
	st.px, st.py, st.pz = px, py, pz -- (the draw passes read these instead of asking the entity for another vector)
	local dt = now - st.lastTime
	if dt > 0 then
		-- (in numbers, into this bot's own vectors: no new ones every frame)
		local lx, ly, lz = st.lastPos:Unpack()
		local vx, vy, vz = (px - lx) / dt, (py - ly) / dt, (pz - lz) / dt
		if vx * vx + vy * vy + vz * vz > 4000000 then vx, vy, vz = 0, 0, 0 end -- teleported
		local f = math.min(1, dt * 12)
		local ox, oy, oz = st.vel:Unpack()
		st.vel:SetUnpacked(ox + (vx - ox) * f, oy + (vy - oy) * f, oz + (vz - oz) * f)
		st.lastPos:SetUnpacked(px, py, pz)
		st.lastTime = now
	end

	local anims = info.anims
	-- (every networked value this frame needs, read once: the draw passes use these too)
	local netLegs, netTorso, legsTimeN, torsoTimeN, dead, firing, viewYaw, weaponNum, flashTime, aimPitchN, paintTimeN, paintDirN, quad, regen, battle, invis, haste
	if isPly then
		netLegs, netTorso, legsTimeN, torsoTimeN, dead, firing, viewYaw, weaponNum, flashTime, aimPitchN, paintTimeN, paintDirN,
			quad, regen, battle, invis, haste = plyValues(ent, st, now)
	else
		netLegs, netTorso = GetDTInt(ent, DTI_LEGS), GetDTInt(ent, DTI_TORSO)
		legsTimeN, torsoTimeN = GetDTFloat(ent, DTF_LEGSTIME), GetDTFloat(ent, DTF_TORSOTIME)
		dead = GetDTBool(ent, DTB_DEAD)
		firing = GetDTBool(ent, DTB_FIRING)
		viewYaw = GetDTFloat(ent, DTF_VIEWYAW)
		weaponNum, flashTime = GetDTInt(ent, DTI_WEAPON), GetDTFloat(ent, DTF_FLASHTIME)
		aimPitchN, paintTimeN, paintDirN = GetDTFloat(ent, DTF_AIMPITCH), GetDTFloat(ent, DTF_PAINTIME), GetDTBool(ent, DTB_PAINDIR)
		quad, regen, battle = GetDTBool(ent, DTB_QUAD), GetDTBool(ent, DTB_REGEN), GetDTBool(ent, DTB_BATTLE)
		invis, haste = GetDTBool(ent, DTB_INVIS), GetDTBool(ent, DTB_HASTE)
	end
	-- seated in a vehicle or chair (players only): Quake III has no sitting, so the legs take the bent frame made by
	-- Q3NPC.AddSitFrame, the torso its relaxed stand (a driver's: the weapon stand, hands out in front on the wheel)
	local veh, sitFrame
	if isPly and not dead then
		local v = ent:GetVehicle()
		if IsValid(v) then
			sitFrame = Q3NPC.AddSitFrame(st.lower, anims[A.LEGS_IDLE][1])
			if sitFrame then
				veh = v
				local drives = v:GetClass() ~= "prop_vehicle_prisoner_pod" and v.GetDriver and v:GetDriver() == ent
				netTorso = drives and A.TORSO_STAND or A.TORSO_STAND2
			end
		end
	end
	st.seated = veh ~= nil
	st.netLegs, st.dead, st.firing, st.viewYaw = netLegs, dead, firing, viewYaw
	st.quad, st.regen, st.battle = quad, regen, battle
	st.invis, st.haste = invis, haste
	-- turning in place plays LEGS_TURN (CG_PlayerAnimation)
	local legsAnim, legsTime = netLegs, legsTimeN
	if legsAnim == A.LEGS_IDLE and st.legsYawing then
		st.turnStart = st.turnStart or now
		legsAnim, legsTime = A.LEGS_TURN, st.turnStart
	else
		st.turnStart = nil
	end
	local la, lb, lf = RunLerp(st.legs, anims, legsAnim, legsTime, now)
	if veh then la, lb, lf = sitFrame, sitFrame, 0 end
	local ta, tb, tf = RunLerp(st.torso, anims, netTorso, torsoTimeN, now)
	st.la, st.lb, st.lf, st.ta, st.tb, st.tf = la, lb, lf, ta, tb, tf

	-- CG_PlayerAngles
	local aimPitch = aimPitchN
	st.aimPitch = Lerp(math.min(1, FrameTime() * 15), st.aimPitch or aimPitch, aimPitch)
	-- (the angles are this bot's own objects, refilled every frame: no new ones)
	local AG = st.angs
	if not AG then AG = { head = Angle(), legs = Angle(), torso = Angle(), la3 = Angle(), headRel = Angle(), torsoRel = Angle(), spin = Angle(), flash = Angle() }; st.angs = AG end
	local headAngles = AG.head
	headAngles:SetUnpacked(st.aimPitch, viewYaw, 0)
	headAngles.y = AngleMod(headAngles.y)
	if netLegs ~= A.LEGS_IDLE or netTorso ~= A.TORSO_STAND then
		st.torsoYawing = true
		st.legsYawing = true
	end
	-- the bot's own velocity: its drawn motion less the mover it rides (moverVelocity)
	local vx, vy, vz = st.vel:Unpack()
	local ride = GetNW2Entity(ent, "Q3Ride")
	if IsValid(ride) then
		local mx, my, mz = moverVelocity(ride, now)
		vx, vy, vz = vx - mx, vy - my, vz - mz
	end
	if veh then vx, vy, vz = 0, 0, 0 end -- (the vehicle's motion is not the body's)
	local dir = dead and 0 or MoveDir(vx, vy, headAngles.y)
	local legsAngles = AG.legs
	legsAngles:SetUnpacked(0, headAngles.y + movementOffsets[dir], 0)
	local torsoAngles = AG.torso
	torsoAngles:SetUnpacked(0, headAngles.y + 0.25 * movementOffsets[dir], 0)
	SwingAngles(torsoAngles.y, 25, 90, 0.3, st, "torsoYaw", "torsoYawing", frametime)
	SwingAngles(legsAngles.y, 40, 90, 0.3, st, "legsYaw", "legsYawing", frametime)
	torsoAngles.y, legsAngles.y = st.torsoYaw, st.legsYaw
	if veh then
		-- seated: the legs face the way the seat does (Source vehicles face the entity's left), the torso follows the
		-- look half way, the head up to 85 degrees either side
		local seatYaw = AngleMod(veh:GetAngles().y + 90)
		local rel = AngleSubtract(headAngles.y, seatYaw)
		rel = rel < -85 and -85 or (rel > 85 and 85 or rel)
		headAngles.y = AngleMod(seatYaw + rel)
		legsAngles.y = seatYaw
		torsoAngles.y = AngleMod(seatYaw + rel * 0.5)
		st.legsYaw, st.torsoYaw = legsAngles.y, torsoAngles.y
	end
	local hp = headAngles.p
	if hp > 180 then hp = hp - 360 end
	if dead then hp = 0 end
	if veh then hp = hp * 0.4 end -- (seated: the torso only leans a little with the look)
	SwingAngles(hp * 0.75, 15, 30, 0.1, st, "torsoPitch", "torsoPitching", frametime)
	torsoAngles.p = st.torsoPitch
	-- lean towards the direction of travel
	local speed = math.sqrt(vx * vx + vy * vy + vz * vz)
	if speed > 1 and not dead then
		vx, vy, vz = vx / speed, vy / speed, vz / speed
		speed = speed * 0.05
		-- the legs' forward and right (they have no pitch or roll yet): (cos y, sin y, 0), (sin y, -cos y, 0)
		local yr = math.rad(legsAngles.y)
		local cy, sy = math.cos(yr), math.sin(yr)
		legsAngles.r = legsAngles.r - speed * (vx * -sy + vy * cy)
		legsAngles.p = legsAngles.p + speed * (vx * cy + vy * sy)
	end
	-- pain twitch (CG_AddPainTwitch)
	local pt = now - paintTimeN
	if pt >= 0 and pt < 0.2 then
		local f = 1 - pt / 0.2
		torsoAngles.r = torsoAngles.r + (paintDirN and 20 or -20) * f
	end
	-- pull the angles out of the hierarchy
	local headRel = AG.headRel
	headRel:SetUnpacked(AngleSubtract(headAngles.p, torsoAngles.p), AngleSubtract(headAngles.y, torsoAngles.y), AngleSubtract(headAngles.r, torsoAngles.r))
	local torsoRel = AG.torsoRel
	torsoRel:SetUnpacked(AngleSubtract(torsoAngles.p, legsAngles.p), AngleSubtract(torsoAngles.y, legsAngles.y), AngleSubtract(torsoAngles.r, legsAngles.r))

	-- (this bot's own origin vector, refilled: no new one every frame)
	local origin = st.originV
	if not origin then origin = Vector(); st.originV = origin end
	origin:SetUnpacked(px, py, pz + Q3NPC.ORIGIN_Z - (veh and Q3NPC.SitDrop or 0))
	st.legsM = Q3NPC.AngleMatrixInto(M.legs, legsAngles, origin)
	local torsoM = M.torso
	torsoM:Set(st.legsM)
	torsoM:Mul(Q3NPC.TagMatrixInto(M.t1, st.lower, "tag_torso", la, lb, lf))
	torsoM:Mul(Q3NPC.AngleMatrixInto(M.t2, torsoRel))
	st.torsoM = torsoM
	local headM = M.head
	headM:Set(torsoM)
	headM:Mul(Q3NPC.TagMatrixInto(M.t1, st.upper, "tag_head", ta, tb, tf))
	headM:Mul(Q3NPC.AngleMatrixInto(M.t2, headRel))
	st.headM = headM

	-- the drawn body models: Quake III's level of detail by on-screen size (the full models' tags place
	-- the parts either way, like trap_R_LerpTag on the model handle)
	if st.lodModel ~= st.modelName then
		st.lodModel = st.modelName
		local nl = info.lods or 1
		local base = "models/players/" .. model .. "/"
		local sets = {}
		for _, part in ipairs({ "lower", "upper", "head" }) do
			local t = { [0] = st[part] }
			for i = 1, nl - 1 do t[i] = Q3NPC.LoadMD3(base .. part .. "_" .. i .. ".md3") or t[i - 1] end
			sets[part] = t
		end
		st.lodSets, st.numLods = sets, nl
	end
	-- (the camera position and the two settings once a frame for every bot, not once per bot)
	if eyeFrame ~= fn then
		eyeFrame, eyeCache = fn, LocalPlayer():EyePos()
		lerpDist, lodBias = cvLerp:GetFloat(), cvLodBias:GetInt()
	end
	local nl = st.numLods
	if nl > 1 then
		lodView()
		local bias = lodBias
		local sets = st.lodSets
		st.dLower = sets.lower[partLod(st.lower, lb, st.legsM, nl, bias)]
		if veh then Q3NPC.AddSitFrame(st.dLower, anims[A.LEGS_IDLE][1]) end
		st.dUpper = sets.upper[partLod(st.upper, tb, torsoM, nl, bias)]
		st.dHead = sets.head[partLod(st.head, 0, headM, nl, bias)]
	else
		st.dLower, st.dUpper, st.dHead = st.lower, st.upper, st.head
	end

	-- the skin's part tables, looked up again only when the skin or the model changes
	skinName = skinName or GetDTString(ent, DTS_SKIN)
	if skinName ~= st.skinName or info ~= st.skinInfo then
		st.skinName, st.skinInfo = skinName, info
		st.skinLower = SkinFor(info, skinName, "lower")
		st.skinUpper = SkinFor(info, skinName, "upper")
		st.skinHead = SkinFor(info, skinName, "head")
	end

	-- the glow colour for rgbGen entity weapon surfaces, once a frame for both passes
	st.wr, st.wg, st.wb = weaponColor(ent, st, now, weaponNum, flashTime)

	-- weapon
	local w = not veh and Q3NPC.Weapons[weaponNum] or nil
	st.weapon = w
	st.gun, st.gunM, st.barrel, st.barrelM, st.flash, st.flashM = nil, nil, nil, nil, nil, nil
	if w and w.model and not dead then
		st.gun = Q3NPC.LoadMD3(w.model)
		if st.gun then
			local gunM = M.gun
			gunM:Set(torsoM)
			gunM:Mul(Q3NPC.TagMatrixInto(M.t1, st.upper, "tag_weapon", ta, tb, tf))
			st.gunM = gunM
			if w.barrelModel then
				st.spin = st.spin or {}
				st.barrel = Q3NPC.LoadMD3(w.barrelModel)
				local barrelM = M.barrel
				barrelM:Set(gunM)
				barrelM:Mul(Q3NPC.TagMatrixInto(M.t1, st.gun, "tag_barrel", 0, 0, 0))
				AG.spin:SetUnpacked(0, 0, Q3NPC.SpinAngle(st.spin, firing))
				barrelM:Mul(Q3NPC.AngleMatrixInto(M.t2, AG.spin))
				st.barrelM = barrelM
			end
			local tagFlash = Q3NPC.TagMatrixInto(M.tagFlash, st.gun, "tag_flash", 0, 0, 0)
			M.t1:Set(gunM)
			M.t1:Mul(tagFlash)
				local mz = st.muzzleV
				if not mz then mz = Vector(); st.muzzleV = mz end
			mz:SetUnpacked(M.t1:GetField(1, 4), M.t1:GetField(2, 4), M.t1:GetField(3, 4))
			st.muzzle = mz
			-- a new shot: eject brass (CG_FireWeapon -> ejectBrassFunc)
			local ft = flashTime
			if ft ~= st.lastFlash then
				local first = st.lastFlash == nil
				st.lastFlash = ft
				st.flashShown = false
				if not first and not isPly and (w.index == 2 or w.index == 3) then
					-- (this bot's own origin and angles for it, refilled: EjectBrass copies them)
					local bo, ba = st.brassOrgV, st.brassAngA
					if not bo then bo, ba = Vector(), Angle(); st.brassOrgV, st.brassAngA = bo, ba end
					bo:SetUnpacked(px, py, pz + Q3NPC.ORIGIN_Z)
					ba:SetUnpacked(0, viewYaw, 0)
					Q3NPC.EjectBrass(w.index, bo, ba)
				end
			end
			-- continuous flash for the lightning gun and gauntlet, else MUZZLE_FLASH_TIME (20 ms, at least one frame)
			local continuous = (w.beam or w.melee) and firing
			if w.flashModel and (continuous or now - ft < 0.02 or (not st.flashShown and now - ft < 0.2)) then
				st.flashShown = true
				st.flash = Q3NPC.LoadMD3(w.flashModel)
				local flashM = M.flash
				flashM:Set(gunM)
				flashM:Mul(tagFlash)
				AG.flash:SetUnpacked(0, 0, math.Rand(-10, 10))
				flashM:Mul(Q3NPC.AngleMatrixInto(M.t2, AG.flash))
				st.flashM = flashM
			end
		end
	end
	-- a player's other weapon (physgun, HL2 guns...): its own world model in the hand, at the weapon tag
	st.foreignWep = nil
	if isPly and not w and not dead and not veh then
		local fw = ent:GetActiveWeapon()
		if IsValid(fw) and not fw.Q3Weapon and fw:GetWeaponWorldModel() ~= "" then
			local fm = M.gun
			fm:Set(torsoM)
			fm:Mul(Q3NPC.TagMatrixInto(M.t1, st.upper, "tag_weapon", ta, tb, tf))
			st.foreignM, st.foreignWep = fm, fw
		end
	end
	if not st.muzzle or dead then
		local mz = st.muzzleV
		if not mz then mz = Vector(); st.muzzleV = mz end
		mz:SetUnpacked(px, py, pz + Q3NPC.VIEW_Z)
		st.muzzle = mz
	end

	local dist = eyeCache:Distance(pos)
	st.dist = dist
	st.interp = dist < lerpDist
	-- one light sample per bot every 100 ms, shared by every part and both passes
	if not st.light or now > (st.lightAt or 0) then
		st.lightAt = now + 0.1
		local L = st.light
		if not L then L = {}; st.light = L end
		-- (in 1/255 steps, what the screen shows, like the gibs: bots in the same light then share one
		-- material colour, which is then not set again for every surface of every bot)
		local r, g, b = Q3NPC.AmbientAt(origin)
		L[1], L[2], L[3] = floor(r * 255 + 0.5) / 255, floor(g * 255 + 0.5) / 255, floor(b * 255 + 0.5) / 255
	end
	-- does the translucent pass draw anything for this bot this frame? (DrawPlayer skips the visit when not)
	local gun = st.gun
	st.needTrans = (st.invis or st.quad or st.regen or st.battle or st.flash
		or (w and w.beam and firing and not dead)
		or (st.haste and not dead and (netLegs == A.LEGS_RUN or netLegs == A.LEGS_BACK))
		or hasTranslucent(st.dLower, st.skinLower) or hasTranslucent(st.dUpper, st.skinUpper) or hasTranslucent(st.dHead, st.skinHead)
		or (gun and (hasTranslucent(gun, nil) or (st.barrel and hasTranslucent(st.barrel, nil))))) and true or false
	st.ready = true
	return st
end

-- CG_AddRefEntityWithPowerups: the model, then the quad shell, then (every second) the regen shell
-- (the shell option tables are kept, one per shader, and refilled: new ones for every part drawn were
-- garbage every frame a bot carries a powerup; DrawMD3 only reads them during the call)
local shellOpts = {}
local function shellDraw(md3, a, b, f, m, interp, override)
	local o = shellOpts[override]
	if not o then o = { override = override, light = false }; shellOpts[override] = o end
	o.interp = interp
	Q3NPC.DrawMD3(md3, a, b, f, nil, m, o)
end
local function drawPart(st, md3, a, b, f, skin, m, opts, shellPass)
	if not shellPass then
		Q3NPC.DrawMD3(md3, a, b, f, skin, m, opts)
		return
	end
	if st.quad then
		shellDraw(md3, a, b, f, m, opts.interp, opts.weapon and "powerups/quadweapon" or "powerups/quad")
	end
	if st.regen and floor(CurTime() * 10) % 10 == 1 then
		shellDraw(md3, a, b, f, m, opts.interp, "powerups/regen")
	end
	if st.battle then
		shellDraw(md3, a, b, f, m, opts.interp, opts.weapon and "powerups/battleweapon" or "powerups/battlesuit")
	end
end

-- one body part in this pass (the translucent pass only visits parts with translucent surfaces)
local function drawPartPass(st, translucent, sh, md3, a, b, f, skin, m, o)
	if not sh then
		if translucent and not hasTranslucent(md3, skin) then return end
		return Q3NPC.DrawMD3(md3, a, b, f, skin, m, o) -- (what drawPart does outside the shell pass)
	end
	drawPart(st, md3, a, b, f, skin, m, o, sh)
end

local invisOpts = { override = "powerups/invisibility", light = false }
local invisGunOpts = { override = "powerups/invisibility", light = false } -- (read only)
local lgStart, lgEnd, lgTrOut = Vector(), Vector(), {}
local lgTrIn = { start = lgStart, endpos = lgEnd, mask = MASK_SHOT, output = lgTrOut }
local drawPlayerInner
-- a weapon that isn't a Quake III one, on a Quake III body: its world model drawn at the hand (a local model, moved
-- to the weapon tag each time; the engine's own weapon model hangs on the hidden player bones)
-- Garry's Mod's weapon world models hang on the player's right hand: the engine bone-merges the model's own right hand
-- bone onto it, so each model's mesh lies in a different frame (the AR2's barrel runs along -X, the SMG's along +X, the
-- crossbow's along +Y). Each model's hand bone matrix says how: the model is placed so that bone lands on the weapon tag.
-- One fixed turn takes Garry's Mod's hand frame to Quake III's tag; it is worked out from the AR2, whose barrel
-- (the muzzle attachment) must point along the tag's forward and whose top along its up.
local fgCache = {} -- world model path -> { model = the local model, m = turn from the tag to the model's own frame }
local fgPos = Vector()
local fgFinal = Matrix()
local fgRefDir -- the AR2 barrel in the hand frame
local fgC -- hand frame -> tag frame: inverse(AR2 muzzle frame) * AR2 hand bone rotation
local HAND_BONE = "ValveBiped.Bip01_R_Hand"
-- (debug / tuning: pitch, yaw, roll turn and forward, right, up shift (Quake III units) applied last, in the tag's frame)
Q3NPC.FGTune = Q3NPC.FGTune or { 0, 0, 0, 0, 0, 0 }
local fgTune = Matrix()
local fgTuneAng, fgTuneVec = Angle(), Vector()
local function handMatrix(cs)
	local b = cs:LookupBone(HAND_BONE)
	return b and cs:GetBoneMatrix(b) or nil
end
local function fgReference()
	local cs = ClientsideModel("models/weapons/w_irifle.mdl", RENDERGROUP_OPAQUE)
	if not IsValid(cs) then return nil end
	cs:SetNoDraw(true)
	cs:SetPos(vector_origin)
	cs:SetAngles(angle_zero)
	cs:SetupBones()
	local id = cs:LookupAttachment("muzzle")
	local a = id and id > 0 and cs:GetAttachment(id)
	local h = handMatrix(cs)
	cs:Remove()
	if not a or not h then return nil end
	local hr = Matrix(h)
	hr:SetTranslation(vector_origin)
	local f = Matrix()
	f:SetAngles(a.Ang)
	f:InvertTR()
	f:Mul(hr)
	local hi = Matrix(hr)
	hi:InvertTR()
	fgRefDir = hi * a.Ang:Forward()
	fgRefDir:Normalize()
	return f
end
local fgOwner
function Q3NPC.DrawForeignWeapon(st)
	local wep = st.foreignWep
	if not IsValid(wep) then return end
	local path = wep:GetWeaponWorldModel()
	if not path or path == "" then return end
	if not fgC then fgC = fgReference() or false end
	if not fgC then return end
	local e = fgCache[path]
	if not e or not IsValid(e.model) then
		local cs = ClientsideModel(path, RENDERGROUP_OPAQUE)
		if not IsValid(cs) then return end
		cs:SetNoDraw(true)
		cs:SetPos(vector_origin)
		cs:SetAngles(angle_zero)
		cs:SetupBones()
		local h = handMatrix(cs)
		local mm = Matrix(fgC)
		if h then
			-- a model held differently in the hand (the crossbow's barrel runs across it): swing it round so its barrel
			-- lies where the AR2's does
			local id = cs:LookupAttachment("muzzle")
			local at = id and id > 0 and cs:GetAttachment(id)
			if at then
				local hr = Matrix(h)
				hr:SetTranslation(vector_origin)
				hr:InvertTR()
				local d = hr * at.Ang:Forward()
				d:Normalize()
				-- (a muzzle attachment turned away from where the muzzle is, as on the crossbow: the barrel lies from the
				-- grip to the muzzle)
				local toMuzzle = (at.Pos - h:GetTranslation()):GetNormalized()
				if math.abs(at.Ang:Forward():Dot(toMuzzle)) < 0.5 then
					d = hr * toMuzzle
					d:Normalize()
				end
				local dot = d:Dot(fgRefDir)
				if dot < 0.9 then
					local axis = d:Cross(fgRefDir)
					if axis:LengthSqr() < 1e-6 then axis = Vector(0, 0, 1) else axis:Normalize() end
					local ang = Angle(0, 0, 0)
					ang:RotateAroundAxis(axis, math.deg(math.acos(math.Clamp(dot, -1, 1))))
					local sw = Matrix()
					sw:SetAngles(ang)
					if (sw * d):Dot(fgRefDir) < 0.99 then sw:InvertTR() end
					mm:Mul(sw)
				end
			end
			local inv = Matrix(h)
			inv:InvertTR()
			mm:Mul(inv)
		end
		-- the model's colour proxies (the physgun's weapon colour glow, player colours) ask the entity: the owner's
		cs.GetPlayerColor = function() return IsValid(fgOwner) and fgOwner:GetPlayerColor() or Vector(1, 1, 1) end
		cs.GetWeaponColor = function() return IsValid(fgOwner) and fgOwner:GetWeaponColor() or Vector(0.3, 0.7, 1) end
		e = { model = cs, m = mm }
		fgCache[path] = e
	end
	local cs = e.model
	fgFinal:Set(st.foreignM)
	fgFinal:Mul(e.m)
	local t = Q3NPC.FGTune
	if t[1] ~= 0 or t[2] ~= 0 or t[3] ~= 0 or t[4] ~= 0 or t[5] ~= 0 or t[6] ~= 0 then
		fgTuneAng:SetUnpacked(t[1], t[2], t[3])
		fgTuneVec:SetUnpacked(t[4], t[5], t[6])
		fgTune:Identity()
		fgTune:SetAngles(fgTuneAng)
		fgTune:SetTranslation(fgTuneVec)
		fgFinal:Mul(fgTune)
	end
	fgPos:SetUnpacked(fgFinal:GetField(1, 4), fgFinal:GetField(2, 4), fgFinal:GetField(3, 4))
	cs:SetPos(fgPos)
	cs:SetAngles(fgFinal:GetAngles())
	cs:SetupBones()
	-- the character's own surfaces may have left their render state set (a blended or faded stage, a colour, a depth
	-- override): the held model drew see-through on those characters. A plain opaque draw state for it.
	render.OverrideBlend(false)
	render.OverrideDepthEnable(false)
	render.SetBlend(1)
	render.SetColorModulation(1, 1, 1)
	render.MaterialOverride(nil)
	render.ModelMaterialOverride(nil)
	cs:SetRenderMode(RENDERMODE_NORMAL)
	cs:SetColor(color_white)
	fgOwner = wep:GetOwner()
	cs:SetOwner(fgOwner)
	cs:SetSkin(wep:GetSkin()) -- (the physgun is the gravity gun model in skin 1)
	cs:DrawModel()
	if Q3NPC.ResetShaderState then Q3NPC.ResetShaderState() end
end

function Q3NPC.DrawPlayer(ent, translucent)
	if translucent then
		-- nothing translucent on this bot this frame (SetupPlayer, from the opaque pass): no visit at all
		-- (most bots: the batch, the pcall, the options and five part checks drew nothing)
		local st = GetTable(ent).q3state
		if st and st.needTrans == false and st.frame == FrameNumber() then return end
	end
	-- one render state batch for the whole bot (every part and pass shares it)
	Q3NPC.BeginShaderBatch()
	local ok, err = pcall(drawPlayerInner, ent, translucent)
	Q3NPC.EndShaderBatch()
	if not ok then error(err) end
end
drawPlayerInner = function(ent, translucent)
	local st = Q3NPC.SetupPlayer(ent)
	if not st then return end
	-- (this bot's option tables and light position are kept and refilled: no new ones every draw)
	local lightPos = st.lightPosV
	if not lightPos then lightPos = Vector(); st.lightPosV = lightPos end
	local px, py, pz = st.px, st.py, st.pz
	lightPos:SetUnpacked(px, py, pz + Q3NPC.ORIGIN_Z)
	local pass = translucent and "translucent" or "opaque"
	local opts = st.optsT
	if not opts then opts = {}; st.optsT = opts end
	opts.interp, opts.pass, opts.lightPos, opts.lightColor = st.interp, pass, lightPos, st.light
	local r, g, b = st.wr, st.wg, st.wb
	-- the view weapon dims its glow while the railgun recharges (cg_weapons.c), here in team colour
	local gunOpts = st.gunOptsT
	if not gunOpts then gunOpts = { interp = false, a = 1, weapon = true }; st.gunOptsT = gunOpts end
	gunOpts.pass, gunOpts.lightPos, gunOpts.lightColor, gunOpts.r, gunOpts.g, gunOpts.b = pass, lightPos, st.light, r, g, b

	-- the translucent pass only visits parts that have translucent surfaces, and the shell pass
	-- only runs while quad or regeneration is active
	local shells = translucent and (st.quad or st.regen or st.battle)
	-- invisible: nothing but the invisibility shader, on body and gun (translucent pass)
	if st.invis then
		if not translucent then return end
		local io = invisOpts
		io.interp = st.interp
		Q3NPC.DrawMD3(st.dLower, st.la, st.lb, st.lf, nil, st.legsM, io)
		Q3NPC.DrawMD3(st.dUpper, st.ta, st.tb, st.tf, nil, st.torsoM, io)
		Q3NPC.DrawMD3(st.dHead, 0, 0, 0, nil, st.headM, io)
		if st.gun then Q3NPC.DrawMD3(st.gun, 0, 0, 0, nil, st.gunM, invisGunOpts) end
		return
	end
	for shell = 0, shells and 1 or 0 do
		local sh = shell == 1
		drawPartPass(st, translucent, sh, st.dLower, st.la, st.lb, st.lf, st.skinLower, st.legsM, opts)
		drawPartPass(st, translucent, sh, st.dUpper, st.ta, st.tb, st.tf, st.skinUpper, st.torsoM, opts)
		drawPartPass(st, translucent, sh, st.dHead, 0, 0, 0, st.skinHead, st.headM, opts)
		if st.gun then
			drawPartPass(st, translucent, sh, st.gun, 0, 0, 0, nil, st.gunM, gunOpts)
			if st.barrel then drawPartPass(st, translucent, sh, st.barrel, 0, 0, 0, nil, st.barrelM, gunOpts) end
		end
	end
	if not translucent then
		if st.foreignWep then Q3NPC.DrawForeignWeapon(st) end
		-- CG_PlayerShadow (skipped far away, where it's a few pixels): gathered here, while the body is
		-- drawn, and drawn with every other bot's before the translucent pass (Q3NPC.PlayerShadow)
		if not st.dead and (st.dist or 0) < 1500 then
			-- (feet: the light position's vector, one bot height down, refilled)
			local feet = st.feetV
			if not feet then feet = Vector(); st.feetV = feet end
			feet:SetUnpacked(px, py, pz)
			local sc = st.shadowC
			if not sc then sc = {}; st.shadowC = sc end
			local d = st.dist or 0
			Q3NPC.PlayerShadow(feet, st.legsYaw, sc, d * d)
		end
		return
	end

	if st.flash then
		-- colorize the railgun blast with color1 (this bot's own option table, refilled)
		local w = st.weapon
		local fo = st.flashOptsT
		if not fo then fo = { light = false }; st.flashOptsT = fo end
		if w and w.rail then fo.r, fo.g, fo.b = r, g, b else fo.r, fo.g, fo.b = nil, nil, nil end
		Q3NPC.DrawMD3(st.flash, 0, 0, 0, nil, st.flashM, fo)
	end

	-- CG_LightningBolt: beam from the flash tag, impact flare (crackle.md3) 16 units before the hit
	local w = st.weapon
	if w and w.beam and st.firing and not st.dead then
		-- (the aim in numbers and one trace input, refilled: no new vectors and tables a frame)
		local yaw, pitch = math.rad(st.viewYaw), math.rad(st.aimPitch or ent:GetAimPitch())
		local cp = math.cos(pitch)
		local ax, ay, az = cp * math.cos(yaw), cp * math.sin(yaw), -math.sin(pitch)
		local o, r = 14 * S, w.range * S
		local mx, my, mz = px + ax * o, py + ay * o, pz + Q3NPC.VIEW_Z + az * o
		lgStart:SetUnpacked(mx, my, mz)
		lgEnd:SetUnpacked(mx + ax * r, my + ay * r, mz + az * r)
		lgTrIn.filter = ent
		util.TraceLine(lgTrIn)
		Q3NPC.DrawLightningEffect(st.muzzle, lgTrOut)
	end

	if not st.dead then
		-- CG_HasteTrail (the shadow is gathered in the opaque pass)
		local la = st.netLegs
		if st.haste and (la == A.LEGS_RUN or la == A.LEGS_BACK) then Q3NPC.HasteTrail(ent, ent:GetPos()) end
	end
end

Q3NPC.Debug = Q3NPC.Debug or {}
local boltCtx, crackleAng, cracklePos, crackleMat, crackleOpts = {}, Angle(), Vector(), Matrix(), { light = false }
function Q3NPC.DrawLightningEffect(start, tr)
	local shader = Q3NPC.GetShader("lightningboltnew") and "lightningboltnew" or "lightningbolt"
	local dbg = Q3NPC.Debug
	dbg.bolts = (dbg.bolts or 0) + 1
	-- (the debug record, context, angles, matrix and options are kept and refilled: a bolt is drawn every
	-- frame a bot holds the trigger)
	local lb = dbg.lastBolt
	if not lb then lb = {}; dbg.lastBolt = lb end
	lb.shader, lb.start, lb.hit, lb.frac = shader, start, tr.HitPos, tr.Fraction
	lb.ok = Q3NPC.DrawLightningBolt(shader, start, tr.HitPos, boltCtx)
	if tr.Fraction < 1 then
		local md3 = Q3NPC.LoadMD3("models/weaphits/crackle.md3")
		if md3 then
			local hx, hy, hz = tr.HitPos:Unpack()
			local sx, sy, sz = start:Unpack()
			local dx, dy, dz = hx - sx, hy - sy, hz - sz
			local l = math.sqrt(dx * dx + dy * dy + dz * dz)
			if l > 0 then dx, dy, dz = dx / l, dy / l, dz / l end
			local o = 16 * S
			crackleAng:SetUnpacked(math.random(0, 359), math.random(0, 359), math.random(0, 359))
			cracklePos:SetUnpacked(hx - dx * o, hy - dy * o, hz - dz * o)
			Q3NPC.DrawMD3(md3, 0, 0, 0, nil, Q3NPC.AngleMatrixInto(crackleMat, crackleAng, cracklePos), crackleOpts)
		end
	end
end

-- flash dlight: 300 + (rand & 31) in the weapon's flashDlightColor
function Q3NPC.PlayerLights(ent)
	local st = GetTable(ent).q3state
	if not st or not st.flash or GetDTBool(ent, DTB_DEAD) then return end
	local c = st.weapon.flashColor
	Q3NPC.AddLight(st.muzzle, 300 + math.random(0, 31), c.r / 255, c.g / 255, c.b / 255, true)
end

-- names over bots you aim at
local cvNames = GetConVar("q3npc_cl_names")
local cvNameStyle = GetConVar("q3npc_cl_namestyle")

-- CG_DrawStringExt with gfx/2d/bigchars (16x16 glyph grid), drop shadow 2 px; x, y, size in pixels
local charset = Material("q3npc/gfx/2d/bigchars.png", "smooth")
local function drawBigString(text, x, y, size, alpha)
	surface.SetMaterial(charset)
	local shadow = size / 8
	for pass = 1, 2 do
		if pass == 1 then surface.SetDrawColor(0, 0, 0, alpha * 255) else surface.SetDrawColor(255, 255, 255, alpha * 255) end
		local off = pass == 1 and shadow or 0
		local cx = x
		for i = 1, #text do
			local ch = string.byte(text, i)
			if ch ~= 32 then
				local col, row = ch % 16, math.floor(ch / 16)
				surface.DrawTexturedRectUV(cx + off, y + off, size, size, col / 16, row / 16, (col + 1) / 16, (row + 1) / 16)
			end
			cx = cx + size
		end
	end
end

-- CG_ScanForCrosshairEntity + CG_DrawCrosshairNames: the name centred at y 170 of 480 in
-- BIGCHAR size, half transparent, fading out over the last 200 ms of a 1 s hold
local crossEnt, crossTime = nil, -10
local nameTrOut = {}
local nameTrIn = { mask = MASK_SHOT, output = nameTrOut } -- (one trace input table, refilled every frame)
local function drawQ3Name(ply)
	local eye = ply:EyePos()
	nameTrIn.start, nameTrIn.endpos, nameTrIn.filter = eye, eye + ply:GetAimVector() * 131072, ply
	util.TraceLine(nameTrIn)
	local ent = nameTrOut.Entity
	if Q3NPC.IsBot(ent) and not ent:GetDead() then crossEnt, crossTime = ent, CurTime() end
	if not IsValid(crossEnt) then return end
	local elapsed = CurTime() - crossTime
	if elapsed >= 1 then return end
	local alpha = 1
	if 1 - elapsed < 0.2 then alpha = (1 - elapsed) / 0.2 end
	local name = crossEnt:GetBotName()
	-- Q3's 16 px of 640 would be 48 px at 1080p; sized like GMod's HUD text instead (~20 px at 1080p)
	local size = math.Clamp(math.Round(ScrH() / 54), 12, 32)
	drawBigString(name, ScrW() / 2 - #name * size / 2, 170 * ScrH() / 480, size, alpha * 0.5)
end

hook.Add("HUDPaint", "Q3NPC_Names", function()
	if Q3NPC.SpecHUDOff() then return end
	if not cvNames:GetBool() then return end
	local ply = LocalPlayer()
	-- (following a bot: your eye sits inside it, and the spectator HUD names it; cl_spectate.lua)
	if ply:GetNW2Bool("Q3Spec", false) and ply:GetNW2Int("Q3SpecMode", 2) ~= 3 then return end
	if cvNameStyle:GetInt() == 0 then
		if not ply:ShouldDrawLocalPlayer() then drawQ3Name(ply) end -- not in third person, like Q3
		return
	end
	local tr = ply:GetEyeTrace()
	local ent = tr.Entity
	if not Q3NPC.IsBot(ent) or ent:GetDead() then return end
	if tr.HitPos:DistToSqr(ply:EyePos()) > 2000 * 2000 then return end
	local x, y = ScrW() / 2, ScrH() / 2 + 40
	local col = Q3NPC.TeamColors[ent:GetQ3Team()] or color_white
	draw.SimpleTextOutlined(ent:GetBotName(), "DermaLarge", x, y, col, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, 1, color_black)
	draw.SimpleTextOutlined(Q3NPC.TeamNames[ent:GetQ3Team()] .. "  |  " .. Q3NPC.SkillName(ent:GetSkill()) .. "  |  " .. ent:Health() .. " hp  " .. ent:GetQ3Armor() .. " armor",
		"DermaDefault", x, y + 32, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, 1, color_black)
end)

---------------------------------------------------------------------------
-- background pre-loading: the first time a character (or weapon) appears, its MD3 files are parsed
-- and its skins' materials and textures loaded, which showed as a ~40 ms hitch when a new bot
-- spawned or respawned. A few seconds after the map loads, every character's models, skin shaders
-- and voice sounds and every weapon model are loaded in the background, one piece per frame.
---------------------------------------------------------------------------
local prewarm
local function collectShaders(t, out, seen)
	for _, v in pairs(t) do
		if istable(v) then collectShaders(v, out, seen)
		elseif isstring(v) and v ~= "" and not seen[v] then seen[v] = true out[#out + 1] = v end
	end
end
local function buildPrewarm()
	local q, seen = {}, {}
	for name, info in SortedPairs(Q3NPC.PlayerModels or {}) do
		local base = "models/players/" .. name .. "/"
		for _, part in ipairs({ "lower", "upper", "head" }) do
			q[#q + 1] = function() Q3NPC.LoadMD3(base .. part .. ".md3") end
			for i = 1, (info.lods or 1) - 1 do
				q[#q + 1] = function() Q3NPC.LoadMD3(base .. part .. "_" .. i .. ".md3") end
			end
		end
		local shaders = {}
		collectShaders(info.skins or {}, shaders, seen)
		for _, s in ipairs(shaders) do q[#q + 1] = function() Q3NPC.GetShader(s) end end
		for _, snd in ipairs({ "death1", "death2", "death3", "pain25_1", "pain50_1", "pain75_1", "pain100_1", "jump1", "taunt", "fall1", "falling1" }) do
			q[#q + 1] = function() util.PrecacheSound(Q3NPC.Sound("player/" .. name .. "/" .. snd .. ".wav")) end
		end
	end
	for _, w in SortedPairs(Q3NPC.WeaponModels or {}) do
		for _, k in ipairs({ "model", "barrel", "flash", "hand" }) do
			if w[k] then q[#q + 1] = function() Q3NPC.LoadMD3(w[k]) end end
		end
	end
	return q
end
hook.Add("InitPostEntity", "Q3NPC_Prewarm", function()
	timer.Simple(3, function()
		if not Q3NPC.Loaded then return end
		prewarm = buildPrewarm()
		local i = 0
		hook.Add("Think", "Q3NPC_Prewarm", function()
			i = i + 1
			local job = prewarm[i]
			if not job then
				hook.Remove("Think", "Q3NPC_Prewarm")
				local dbg = Q3NPC.Debug
				if dbg then dbg.prewarmed = #prewarm end
				prewarm = nil
				return
			end
			job()
		end)
	end)
end)
