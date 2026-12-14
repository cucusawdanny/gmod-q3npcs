-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Optional Quake III player movement (bg_pmove.c), q3npc_movement 1. Quake III's numbers, scaled to the
-- addon's world size (Q3NPC.SCALE):
--   g_speed 320, pm_accelerate 10, pm_airaccelerate 1 (no air speed cap: strafe / circle jumping),
--   pm_friction 6, pm_stopspeed 100, pm_duckScale 0.25, JUMP_VELOCITY 270, g_gravity 800, STEPSIZE 18.
-- Friction, acceleration and jumping are done here (PM_Friction / PM_Accelerate / PM_CheckJump);
-- GMod's own movement then only moves and collides (stairs, slopes, crouch hull, props): its wish
-- speed is zeroed, its jump is taken over and its ground friction is cancelled out in advance.
-- Ladders, water, noclip and vehicles keep GMod's movement.

local S = Q3NPC.SCALE
local cvMove = CreateConVar("q3npc_movement", "0", { FCVAR_ARCHIVE, FCVAR_REPLICATED, FCVAR_NOTIFY },
	"Quake III movement for players (speed, acceleration, friction, air control / strafe jumping, jump, gravity)", 0, 1)

-- on for everyone (admin setting) or for a player who switched on FULL QUAKE (Player page)
local function moveOn(ply)
	return cvMove:GetBool() or ply:GetNW2Bool("Q3Full", false)
end

local SPEED, ACCEL, AIRACCEL = 320 * S, 10, 1
local FRICTION, STOPSPEED = 6, 100 * S
local DUCKSCALE, WALKSCALE = 0.25, 64 / 127
local JUMP_VELOCITY, GRAVITY, STEPSIZE = 270 * S, 800 * S, 18 * S

local cvGravity = GetConVar("sv_gravity")
local cvFriction = GetConVar("sv_friction")
local cvStopSpeed = GetConVar("sv_stopspeed")

-- PM_Accelerate (Quake III 1.32 behaviour)
local function accelerate(vel, wishdir, wishspeed, accel, ft)
	local current = vel:Dot(wishdir)
	local add = wishspeed - current
	if add <= 0 then return vel end
	local accelspeed = accel * ft * wishspeed
	if accelspeed > add then accelspeed = add end
	return vel + wishdir * accelspeed
end

-- PM_Friction on the ground (walking): only the horizontal part, like pml.walking
local function friction(vel, ft)
	local speed = math.sqrt(vel.x * vel.x + vel.y * vel.y)
	if speed < 1 then return Vector(0, 0, vel.z) end
	local control = speed < STOPSPEED and STOPSPEED or speed
	local newspeed = math.max(0, speed - control * FRICTION * ft) / speed
	return Vector(vel.x * newspeed, vel.y * newspeed, vel.z)
end

-- the speed to hand GMod so that, after its own ground friction (CGameMovement::Friction:
-- sv_friction, sv_stopspeed), the player moves at exactly `want`
local function preFriction(want, ft)
	if want <= 0 then return 0 end
	local k = (cvFriction and cvFriction:GetFloat() or 8) * ft
	local stop = cvStopSpeed and cvStopSpeed:GetFloat() or 100
	if k >= 1 then return want end
	local s = want / (1 - k)
	if s >= stop then return s end
	return want + stop * k
end

local function setDefaults(ply)
	if not ply.q3moveOn then return end
	ply.q3moveOn = nil
	ply:SetGravity(1)
	ply:SetStepSize(18)
end

hook.Add("Move", "Q3NPC_Movement", function(ply, mv)
	-- (the water jump has its own move: Q3NPC_WaterJump below)
	if ply.q3wjUntil then return end
	-- (in water: Source's swimming, or on a Quake III map the map pack's own PM_WaterMove, Q3WaterLevel)
	if not moveOn(ply) or ply:GetMoveType() ~= MOVETYPE_WALK or ply:WaterLevel() >= 2 or (ply.Q3WaterLevel or 0) >= 2 or ply:InVehicle() then
		setDefaults(ply)
		return
	end
	-- the flight powerup has its own movement (sh_powerups.lua)
	if ply:GetNW2Float("Q3Flight", 0) > CurTime() then setDefaults(ply) return end
	if not ply.q3moveOn then
		ply.q3moveOn = true
		ply:SetStepSize(STEPSIZE)
	end
	ply:SetGravity(GRAVITY / math.max(1, cvGravity and cvGravity:GetFloat() or 600))

	local ft = FrameTime()
	if ft <= 0 then return end
	local vel = mv:GetVelocity()
	local onGround = ply:OnGround()
	local buttons = mv:GetButtons()
	-- landed during the last move? (airborne before, on the ground now)
	Q3NPC.CrashLandView(ply, onGround, vel.z, mv:GetOrigin().z)

	-- wish direction and speed (PM_CmdScale: diagonal moves aren't faster)
	local ang = mv:GetMoveAngles()
	local fwd = Angle(0, ang.y, 0):Forward()
	local right = Angle(0, ang.y, 0):Right()
	local fm, sm = mv:GetForwardSpeed(), mv:GetSideSpeed()
	local wish = fwd * fm + right * sm
	wish.z = 0
	local wishspeed = 0
	if wish:LengthSqr() > 0 then
		wish:Normalize()
		wishspeed = SPEED
		if bit.band(buttons, bit.bor(IN_WALK, IN_SPEED)) ~= 0 then wishspeed = wishspeed * WALKSCALE end
		if ply:Crouching() then wishspeed = wishspeed * DUCKSCALE end
	end

	-- PM_CheckJump: a jump needs the key let go since the last one (PMF_JUMP_HELD); holding it
	-- while landing jumps once
	local jumpDown = bit.band(buttons, IN_JUMP) ~= 0
	if not jumpDown then ply.q3jumpHeld = false end
	local jumped = false
	if onGround and jumpDown and not ply.q3jumpHeld then
		jumped = true
		if SERVER and Q3NPC.PlayerVoice then Q3NPC.PlayerVoice(ply, "jump1") end -- (EV_JUMP: the character's *jump1)
		ply.q3jumpHeld = true
		vel.z = JUMP_VELOCITY
		onGround = false
	end
	-- GMod's jump is replaced by ours
	mv:SetButtons(bit.band(buttons, bit.bnot(IN_JUMP)))

	if onGround then
		-- PM_WalkMove: friction, then ground acceleration
		vel = friction(vel, ft)
		vel = accelerate(vel, wish, wishspeed, ACCEL, ft)
		-- GMod applies its ground friction after this: hand it the speed that friction brings back to ours
		local hs = math.sqrt(vel.x * vel.x + vel.y * vel.y)
		if hs > 0 then
			local f = preFriction(hs, ft) / hs
			vel.x, vel.y = vel.x * f, vel.y * f
		end
	else
		-- PM_AirMove: no friction, air acceleration 1 and no cap on the wish speed
		vel = accelerate(vel, wish, wishspeed, AIRACCEL, ft)
	end

	mv:SetVelocity(vel)
	-- GMod's movement adds nothing of its own
	mv:SetForwardSpeed(0)
	mv:SetSideSpeed(0)
	mv:SetUpSpeed(0)
end)

-- landing view: Quake III has no camera kick on landing, only CG_OffsetFirstPersonView's dip. GMod's
-- rough-landing punch (it scales with fall speed, so Q3's stronger gravity made every jump jolt the
-- view) is cleared after each move; the dip is added client side below.
-- EV_FALL_SHORT / MEDIUM / FAR (PM_CrashLand: delta = impact speed^2 * 0.0001, Q3 units) -> cg.landChange
-- -8 / -16 / -24. Detected after each move (shared: predicted by the client in multiplayer, sent by the
-- server in singleplayer where the client doesn't run player movement).
-- (landing detection is in the Move hook: Q3NPC.CrashLandView)
function Q3NPC.CrashLandView(ply, onGround, vz, z)
	if not onGround then
		-- previous_origin / previous_velocity of the last airborne move
		ply.q3prevZ, ply.q3prevVz, ply.q3prevT = z, vz, CurTime()
		ply.q3wasAir = true
		return
	end
	if ply.q3wasAir then
		ply.q3wasAir = false
		-- PM_CrashLand: the exact speed at impact, from the last airborne move's speed and the height
		-- it still fell (v^2 = v0^2 + 2 g d), so a plain jump lands at 270 (delta 7.29: EV_FALL_SHORT)
		local d = math.max(0, (ply.q3prevZ or z) - z)
		local v0 = math.min(0, ply.q3prevVz or 0)
		local v = math.sqrt(v0 * v0 + 2 * GRAVITY * d) / S
		if v0 >= 0 and d <= 0 then v = 0 end
		-- the last airborne move must be the one just before this landing and the height still fallen what a move
		-- (or a frame hitch) can fall. Otherwise the air state is stale: another life (died in the air, respawned
		-- on the floor: that was a 10 damage "far fall" on every spawn), a teleport, or leaving the water / noclip.
		if CurTime() - (ply.q3prevT or 0) > 0.25 or d > math.abs(v0) * 0.25 + 8 * S then v = 0 end
		local delta = v * v * 0.0001
		-- landing in water softens it (feet wet: half, waist deep: a quarter)
		local wl = ply:WaterLevel()
		if wl == 1 then delta = delta * 0.5 elseif wl >= 2 then delta = delta * 0.25 end
		local change = delta > 60 and -24 or delta > 40 and -16 or delta > 7 and -8 or 0
		-- EV_FALL_FAR / EV_FALL_MEDIUM (ClientEvents): 10 / 5 falling damage, Quake III's only fall damage
		if SERVER and delta > 40 and ply:Alive() then
			local dmg = DamageInfo()
			dmg:SetDamage(delta > 60 and 10 or 5)
			dmg:SetDamageType(DMG_FALL)
			dmg:SetAttacker(game.GetWorld())
			dmg:SetInflictor(game.GetWorld())
			-- (a Quake III character's own *fall1 / *pain100_1 comes with the damage: sv_plyvoice.lua)
			if not Q3NPC.PlyChosen(ply) then ply:EmitSound("Player.FallDamage") end
			ply:TakeDamageInfo(dmg)
			ply.q3lastFallDamage = dmg:GetDamage() -- (read by the autotest)
		end
		if change ~= 0 then
			ply.q3landTime, ply.q3landChange = CurTime(), change
			if SERVER then
				ply:SetNW2Float("Q3LandTime", CurTime())
				ply:SetNW2Int("Q3LandChange", change)
			end
		end
	end
end

-- with Quake III movement, falling hurts the Quake III way (above) instead of GMod's speed-based damage
hook.Add("GetFallDamage", "Q3NPC_Movement", function(ply, speed)
	if ply.q3moveOn then return 0 end
end)

hook.Add("FinishMove", "Q3NPC_Movement", function(ply)
	if not ply.q3moveOn then return end
	local p = ply:GetViewPunchAngles()
	if p.p ~= 0 or p.y ~= 0 or p.r ~= 0 then ply:SetViewPunchAngles(Angle()) end
end)

if CLIENT then
	-- (in singleplayer the client doesn't run Move, so it asks the setting directly)
	local function active(ply)
		return moveOn(ply) and ply:GetMoveType() == MOVETYPE_WALK and ply:WaterLevel() < 2 and (ply.Q3WaterLevel or 0) < 2 and not ply:InVehicle()
	end
	-- the view sinks over LAND_DEFLECT_TIME 150 ms and comes back over LAND_RETURN_TIME 300 ms
	local LAND_DEFLECT, LAND_RETURN = 0.15, 0.3
	local lastSeen = -1
	function Q3NPC.LandViewOffset()
		local ply = LocalPlayer()
		local landTime, landChange = ply.q3landTime or -1, ply.q3landChange or 0
		local nt = ply:GetNW2Float("Q3LandTime", -1)
		if nt > landTime + 0.05 then landTime, landChange = nt, ply:GetNW2Int("Q3LandChange", 0) end
		if landTime ~= lastSeen and landChange ~= 0 then
			lastSeen = landTime
			local dbg = Q3NPC.Debug
			if dbg then dbg.landChanges = (dbg.landChanges or "") .. landChange .. " " end
		end
		local d = CurTime() - landTime
		if d < 0 or d >= LAND_DEFLECT + LAND_RETURN then return 0 end
		local f = d < LAND_DEFLECT and d / LAND_DEFLECT or 1 - (d - LAND_DEFLECT) / LAND_RETURN
		return landChange * f * S
	end

	hook.Add("CalcView", "Q3NPC_MovementLand", function(ply, origin, angles, fov, znear, zfar)
		local dbg = Q3NPC.Debug
		if dbg then dbg.landCalc = (dbg.landCalc or 0) + 1 if active(ply) then dbg.landActive = (dbg.landActive or 0) + 1 end end
		if not active(ply) or ply:ShouldDrawLocalPlayer() then return end
		local dz = Q3NPC.LandViewOffset()
		if dz == 0 or ply.q3landCalc then return end
		-- let the gamemode / weapon build the view as usual, from the lowered eye
		ply.q3landCalc = true
		local view = hook.Run("CalcView", ply, origin + Vector(0, 0, dz), angles, fov, znear, zfar)
		ply.q3landCalc = nil
		return view
	end)
end

-- Quake III footsteps for the player (EV_FOOTSTEP, CHAN_BODY): replaces GMod's own step sound while q3npc_movement
-- is on. Never when walking (+walk) or ducked, like PM_Footsteps; in water GMod's own sounds stay.
hook.Add("PlayerFootstep", "Q3NPC_Footstep", function(ply, pos, foot, snd, vol, rf)
	if not moveOn(ply) or ply:GetMoveType() ~= MOVETYPE_WALK or ply:WaterLevel() > 0 then return end
	-- in a Quake III map's water (PM_Footsteps): level 1 and 2 splash (EV_FOOTSPLASH / EV_SWIM), walking or
	-- ducked too; level 3 silent
	local wl = Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() and ply.Q3WaterLevel or 0
	if wl > 0 then
		if wl < 3 and SERVER then
			ply:EmitSound(Q3NPC.Sound("player/footsteps/splash" .. math.random(1, 4) .. ".wav"), Q3NPC.FOOTSTEP.level, 100, Q3NPC.FOOTSTEP.volume, CHAN_BODY)
		end
		return true
	end
	if not ply:KeyDown(IN_WALK) and not ply:KeyDown(IN_SPEED) and not ply:Crouching() and SERVER then
		ply:EmitSound(Q3NPC.Sound("player/footsteps/" .. Q3NPC.PlyFootstep(ply) .. math.random(1, 4) .. ".wav"), Q3NPC.FOOTSTEP.level, 100, Q3NPC.FOOTSTEP.volume, CHAN_BODY)
	end
	return true
end)

---------------------------------------------------------------------------
-- Water on a Quake III map (loaded by the map pack, whose Move hook "q3map_water" is PM_WaterMove only):
-- PM_CheckWaterJump / PM_WaterJumpMove, PM_WaterEvents sounds and the drowning gurgle. Not tied to
-- q3npc_movement (the jump is needed with GMod's own movement too); the sounds follow it, like the footsteps.
---------------------------------------------------------------------------

-- Quake III footsteps are as loud as GMod's own (EmitSound's default 75 dB at full volume); the Q3 wavs are
-- quiet by themselves. (Moved here from sh_config.lua's 60 dB / 0.45)
Q3NPC.FOOTSTEP.level, Q3NPC.FOOTSTEP.volume = 75, 1

local WJ_FORWARD, WJ_UP, WJ_TIME = 200 * S, 350 * S, 2
local wjTr = { mask = MASK_PLAYERSOLID_BRUSHONLY, mins = Vector(-1, -1, -1), maxs = Vector(1, 1, 1), output = {} }
local wjA, wjB = Vector(), Vector()
local wjFlat = Vector()

local function wjSolid(ply, p)
	wjTr.start, wjTr.endpos, wjTr.filter, wjTr.mask = p, p, ply, MASK_PLAYERSOLID_BRUSHONLY
	Q3NPC.WorldTr(wjTr) -- (a Quake III map's brushes are q3map_* entities, which the brush-only masks skip)
	util.TraceHull(wjTr)
	return wjTr.output.StartSolid or wjTr.output.Hit
end

-- PM_CheckWaterJump (bg_pmove.c): water level 2 (feet / waist 25 / eyes 50 of Q3's 56-unit player), solid 30 ahead
-- (along the view, flat) 4 over the origin, nothing at all 16 above that (no wall, no water): out with
-- 200 x view forward and 350 up for up to 2 s (PMF_TIME_WATERJUMP), no control until it starts to fall
local function checkWaterJump(ply, mv, world)
	local o = mv:GetOrigin()
	wjA:SetUnpacked(o.x, o.y, o.z + S)
	if Q3MAP.LiquidAt(world, wjA) == 0 then return end
	wjA:SetUnpacked(o.x, o.y, o.z + 25 * S)
	if Q3MAP.LiquidAt(world, wjA) == 0 then return end
	wjA:SetUnpacked(o.x, o.y, o.z + 50 * S)
	if Q3MAP.LiquidAt(world, wjA) ~= 0 then return end
	local fwd = mv:GetMoveAngles():Forward()
	local fl = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
	if fl < 0.001 then return end
	wjFlat:SetUnpacked(fwd.x / fl, fwd.y / fl, 0)
	wjA:SetUnpacked(o.x + wjFlat.x * 30 * S, o.y + wjFlat.y * 30 * S, o.z + 28 * S)
	if not wjSolid(ply, wjA) then return end
	wjB:SetUnpacked(wjA.x, wjA.y, wjA.z + 16 * S)
	if wjSolid(ply, wjB) or Q3MAP.LiquidAt(world, wjB) ~= 0 then return end
	local now = CurTime()
	ply.q3wjStart, ply.q3wjUntil = now, now + WJ_TIME
	mv:SetVelocity(Vector(fwd.x * WJ_FORWARD, fwd.y * WJ_FORWARD, WJ_UP))
	ply:SetGravity(GRAVITY / math.max(1, cvGravity and cvGravity:GetFloat() or 600))
end

-- PM_WaterJumpMove: no control (GMod's move only moves, collides and pulls down with Quake III's gravity)
-- until the player is falling again or the time is up
local function waterJumpMove(ply, mv)
	local now = CurTime()
	if now > ply.q3wjUntil or (now - ply.q3wjStart > 0.1 and mv:GetVelocity().z < 0) or not ply:Alive() then
		ply.q3wjUntil = nil
		if not ply.q3moveOn then ply:SetGravity(1) end
		return
	end
	mv:SetForwardSpeed(0)
	mv:SetSideSpeed(0)
	mv:SetUpSpeed(0)
	mv:SetButtons(bit.band(mv:GetButtons(), bit.bnot(IN_JUMP)))
end

-- PM_WaterEvents (EV_WATER_TOUCH / LEAVE / UNDER) for the player, server side
local function waterEvents(ply, lvl)
	local old = ply.q3wlPrev or 0
	ply.q3wlPrev = lvl
	if old == lvl then return end
	if old == 0 then ply:EmitSound(Q3NPC.Sound("player/watr_in.wav"), 75)
	elseif lvl == 0 then ply:EmitSound(Q3NPC.Sound("player/watr_out.wav"), 75) end
	if old ~= 3 and lvl == 3 then ply:EmitSound(Q3NPC.Sound("player/watr_un.wav"), 75) end
end

-- PM_WaterMove with Quake III's numbers (the map pack's own version used GMod's walk speed, 200 x 0.5, where Quake III
-- swims at g_speed 320 x pm_swimScale 0.5 = 160 Q3 units/s, and left GMod's air accelerate running on the raw
-- move values): friction drop = speed x pm_waterfriction 1 x waterlevel x frametime, wish = PM_CmdScale'd
-- forward / side (+ jump as up) of the view, no input: sink at 60, pm_wateraccelerate 4. All in world units (x S).
local WATER_SPEED, WATER_SCALE, WATER_ACCEL, WATER_SINK = 320 * S, 0.5, 4, 60 * S
local wmWish = Vector()
local swimOut = {}
local swimTr = { output = swimOut }
local swimEnd = Vector()
local function q3WaterMove(ply, mv, world)
	local level = Q3MAP.WaterLevel(world, mv:GetOrigin())
	ply.Q3WaterLevel = level
	if level < 2 then return end
	local dt = FrameTime()
	if dt <= 0 then return end
	local vel = mv:GetVelocity()
	local speed = vel:Length()
	if speed > 0 then
		vel = vel * (math.max(speed - speed * level * dt, 0) / speed)
	end
	-- PM_CmdScale: the command's axes as a fraction of the full 127, the longest axis sets the length
	local mx = math.max(mv:GetMaxSpeed(), 1)
	local f = math.Clamp(mv:GetForwardSpeed() / mx, -1, 1)
	local s = math.Clamp(mv:GetSideSpeed() / mx, -1, 1)
	local u = mv:KeyDown(IN_JUMP) and 1 or 0
	local total = math.sqrt(f * f + s * s + u * u)
	local wish = wmWish
	local wishspeed
	if total > 0 then
		local scale = WATER_SPEED * math.max(math.abs(f), math.abs(s), u) / total
		local ang = mv:GetMoveAngles()
		wish:Set(ang:Forward() * (f * scale) + ang:Right() * (s * scale))
		wish.z = wish.z + u * scale
		wishspeed = wish:Length()
	else
		wish:SetUnpacked(0, 0, -WATER_SINK) -- sink slowly
		wishspeed = WATER_SINK
	end
	if wishspeed > WATER_SPEED * WATER_SCALE then wishspeed = WATER_SPEED * WATER_SCALE end
	if wishspeed > 0 and wish:LengthSqr() > 0 then
		wish:Normalize()
		local add = wishspeed - vel:Dot(wish)
		if add > 0 then vel = vel + wish * math.min(WATER_ACCEL * dt * wishspeed, add) end
	end
	-- The whole swim move is done here (PM_StepSlideMove without the step): the engine's walk move would add ground
	-- friction on the bottom and at a wall (this water is no engine water), which made swimming slow down again
	-- after touching the ground until you jumped. Slide along what is hit, keep the speed along it.
	local o = mv:GetOrigin()
	local mins, maxs
	if ply:Crouching() then mins, maxs = ply:GetHullDuck() else mins, maxs = ply:GetHull() end
	local tr = swimTr
	tr.mins, tr.maxs, tr.filter, tr.mask = mins, maxs, ply, MASK_PLAYERSOLID
	local left = dt
	for _ = 1, 4 do
		swimEnd:SetUnpacked(o.x + vel.x * left, o.y + vel.y * left, o.z + vel.z * left)
		tr.start, tr.endpos = o, swimEnd
		Q3NPC.WorldTr(tr)
		util.TraceHull(tr)
		local out = tr.output
		if out.StartSolid or out.AllSolid then break end
		if out.Fraction >= 1 then o = Vector(swimEnd) break end
		if out.Fraction > 0 then o = out.HitPos end
		left = left * (1 - out.Fraction)
		local n = out.HitNormal
		vel = vel - n * (vel:Dot(n) * 1.001)
		if left <= 0.0001 then break end
	end
	mv:SetOrigin(o)
	ply:SetGroundEntity(NULL) -- (swimming is no ground contact: the engine move that would clear it is skipped)
	mv:SetVelocity(vel)
	return true
end

local origWater
local function waterMove(ply, mv)
	if ply.q3wjUntil then return waterJumpMove(ply, mv) end
	local moved
	local world = Q3MAP.World
	if ply:GetMoveType() == MOVETYPE_WALK and world and world.bsp and (world.ready or SERVER) then
		moved = q3WaterMove(ply, mv, world)
	else
		origWater(ply, mv)
	end
	world = Q3MAP.World
	if ply:GetMoveType() ~= MOVETYPE_WALK or not (world and world.bsp and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return end
	local lvl = ply.Q3WaterLevel or 0
	if SERVER and moveOn(ply) then waterEvents(ply, lvl) end
	if lvl > 0 and ply:Alive() then checkWaterJump(ply, mv, world) end
	return moved
end

-- takes over the map pack's Move hook once it exists (it is added when its own files load)
local function wrapWater()
	local f = hook.GetTable().Move
	f = f and f.q3map_water
	if not f then return false end
	origWater = f
	hook.Add("Move", "q3map_water", waterMove)
	return true
end
hook.Add("Move", "Q3NPC_WaterJump", function()
	if wrapWater() then hook.Remove("Move", "Q3NPC_WaterJump") end
end)

-- P_WorldEffects: drowning damage plays a gurgle (gurp1 / gurp2, CHAN_VOICE) unless it kills
if SERVER then
	hook.Add("EntityTakeDamage", "Q3NPC_Drown", function(ent, dmg)
		if not (ent:IsPlayer() and dmg:IsDamageType(DMG_DROWN) and moveOn(ent)) then return end
		if dmg:GetDamage() < ent:Health() then
			ent:EmitSound(Q3NPC.Sound("player/gurp" .. math.random(1, 2) .. ".wav"), 85, 100, 1, CHAN_VOICE)
		end
	end)
end
