-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Flight powerup for players: bg_pmove.c PM_FlyMove, plus the looping flight sound (cg_players.c).
-- Runs in the shared Move hook so the client predicts it like normal movement.

local S = Q3NPC.SCALE

local function flying(ply)
	return ply:Alive() and ply:GetMoveType() == MOVETYPE_WALK and ply:GetNW2Float("Q3Flight", 0) > CurTime()
end

-- PM_ClipVelocity with OVERCLIP 1.001
local function clip(vel, normal)
	local backoff = vel:Dot(normal)
	if backoff < 0 then backoff = backoff * 1.001 else backoff = backoff / 1.001 end
	return vel - normal * backoff
end

hook.Add("Move", "Q3NPC_Flight", function(ply, mv)
	if not flying(ply) then return end
	local dt = FrameTime()
	local vel = mv:GetVelocity()

	-- PM_Friction: flying uses pm_flightfriction (3) on the whole velocity
	local speed = vel:Length()
	if speed < 1 then
		vel = Vector()
	else
		local newspeed = math.max(0, speed - speed * 3 * dt)
		vel = vel * (newspeed / speed)
	end

	-- PM_CmdScale + wishvel: full speed in the pressed direction, jump = up, crouch = down
	local ang = mv:GetMoveAngles()
	local fwd, right = ang:Forward(), ang:Right()
	local fm, sm = mv:GetForwardSpeed(), mv:GetSideSpeed()
	local um = (mv:KeyDown(IN_JUMP) and 1 or 0) - (mv:KeyDown(IN_DUCK) and 1 or 0)
	local wish = fwd * (fm > 0 and 1 or fm < 0 and -1 or 0) + right * (sm > 0 and 1 or sm < 0 and -1 or 0) + Vector(0, 0, um)
	if wish:LengthSqr() > 0 then
		wish:Normalize()
		local wishspeed = 320 * S
		-- PM_Accelerate with pm_flyaccelerate (8)
		local current = vel:Dot(wish)
		local add = wishspeed - current
		if add > 0 then
			vel = vel + wish * math.min(add, 8 * dt * wishspeed)
		end
	end

	-- PM_SlideMove without gravity: move, clip against what we hit, up to 4 bumps
	local mins, maxs = ply:GetHull()
	local pos = mv:GetOrigin()
	local left = dt
	for _ = 1, 4 do
		local target = pos + vel * left
		local tr = util.TraceHull({ start = pos, endpos = target, mins = mins, maxs = maxs, filter = ply, mask = MASK_PLAYERSOLID })
		if tr.AllSolid then break end
		pos = tr.HitPos
		if tr.Fraction >= 1 then break end
		left = left * (1 - tr.Fraction)
		vel = clip(vel, tr.HitNormal)
	end
	mv:SetVelocity(vel)
	mv:SetOrigin(pos)
	return true
end)

if CLIENT then
	-- trap_S_AddLoopingSound(flightSound) on every flying player and bot: from them, and only while
	-- the flight lasts
	local loops = {}
	Q3NPC.FlightLoops = loops -- (read by the autotest)
	local function loop(ent, on)
		local s = loops[ent]
		if on and not s then
			s = CreateSound(ent, Q3NPC.Sound("items/flight.wav"))
			s:SetSoundLevel(75)
			s:PlayEx(0.6, 100)
			loops[ent] = s
		elseif not on and s then
			s:Stop()
			loops[ent] = nil
		end
	end
	timer.Create("Q3NPC_FlightSound", 0.25, 0, function()
		for _, ply in ipairs(player.GetAll()) do loop(ply, flying(ply)) end
		for _, b in ipairs(ents.FindByClass("q3npc_bot*")) do loop(b, b.GetFlight and b:GetFlight() and not b:GetDead()) end
		for ply, s in pairs(loops) do
			if not IsValid(ply) then s:Stop() loops[ply] = nil end
		end
	end)
end
