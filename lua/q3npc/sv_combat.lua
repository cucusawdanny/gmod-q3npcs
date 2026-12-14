-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Damage and weapon fire, after game/g_combat.c and game/g_weapon.c

local S = Q3NPC.SCALE
util.AddNetworkString("q3npc_fx")

-- an invisible player's held weapon shimmers too (CG_AddWeaponWithPowerups). Q3 weapons draw the
-- invisibility shader themselves; any other weapon gets the same refracting material as the body.
local INVIS_MAT = "models/shadertest/predator"
function Q3NPC.InvisWeapon(ply, on)
	local w = on and ply:GetActiveWeapon() or nil
	if IsValid(w) and w.Q3Weapon then w = nil end
	if ply.q3InvisWep == w then return end
	if IsValid(ply.q3InvisWep) then ply.q3InvisWep:SetMaterial("") end
	if IsValid(w) then w:SetMaterial(INVIS_MAT) end
	ply.q3InvisWep = w
end

---------------------------------------------------------------------------
-- effects
---------------------------------------------------------------------------
-- EV_BULLET_HIT_WALL / EV_BULLET_HIT_FLESH / EV_SHOTGUN: the shooter is sent so the client can draw
-- tracers and the shotgun smoke from his muzzle
function Q3NPC.FXBullets(shooter, weapon, list, pos)
	if #list == 0 then return end
	net.Start("q3npc_fx")
	net.WriteUInt(Q3NPC.FX_BULLET, 4)
	net.WriteEntity(shooter)
	net.WriteUInt(math.min(#list, 31), 5)
	net.WriteUInt(weapon, 4)
	for i = 1, math.min(#list, 31) do
		local b = list[i]
		net.WriteVector(b.pos)
		net.WriteNormal(b.normal)
		net.WriteBool(b.flesh)
		net.WriteBool(b.world)
	end
	net.SendPVS(pos)
end

-- EV_RAILTRAIL: color1 is the core and impact, color2 the rings and mark
function Q3NPC.FXRail(shooter, s, e, normal, col1, col2, world, impact)
	net.Start("q3npc_fx")
	net.WriteUInt(Q3NPC.FX_RAIL, 4)
	net.WriteEntity(shooter)
	net.WriteVector(s)
	net.WriteVector(e)
	net.WriteNormal(normal)
	net.WriteColor(col1, false)
	net.WriteColor(col2 or col1, false)
	net.WriteBool(world)
	net.WriteBool(impact)
	net.Broadcast()
end

-- EV_MISSILE_MISS / EV_MISSILE_HIT for weapon number 'weapon'
function Q3NPC.FXExplosion(pos, normal, weapon, flesh, world)
	net.Start("q3npc_fx")
	net.WriteUInt(Q3NPC.FX_EXPLOSION, 4)
	net.WriteVector(pos)
	net.WriteNormal(normal)
	net.WriteUInt(weapon, 4)
	net.WriteBool(flesh)
	net.WriteBool(world)
	net.SendPAS(pos)
end

function Q3NPC.FXGibs(pos, vel)
	net.Start("q3npc_fx")
	net.WriteUInt(Q3NPC.FX_GIBS, 4)
	net.WriteVector(pos)
	net.WriteVector(vel)
	net.SendPVS(pos)
end

function Q3NPC.FXTeleport(pos)
	net.Start("q3npc_fx")
	net.WriteUInt(Q3NPC.FX_TELEPORT, 4)
	net.WriteVector(pos)
	net.SendPVS(pos)
end

function Q3NPC.FXBlood(pos)
	net.Start("q3npc_fx")
	net.WriteUInt(Q3NPC.FX_BLOOD, 4)
	net.WriteVector(pos)
	net.SendPVS(pos)
end

---------------------------------------------------------------------------
-- damage
---------------------------------------------------------------------------
local function isFlesh(ent)
	return IsValid(ent) and (ent:IsPlayer() or ent:IsNPC() or ent:IsNextBot())
end
Q3NPC.IsFlesh = isFlesh

-- G_Damage entry point for bot weapons
function Q3NPC.Damage(target, attacker, inflictor, amount, dmgType, dir, pos)
	if not IsValid(target) then return end
	if Q3NPC.IsBot(attacker) then
		amount = amount * Q3NPC.cv.damage_scale:GetFloat()
		if attacker:HasPowerup("quad") then amount = amount * 3 end
		-- (G_Damage: the attacker's handicap, a low-skill bot's 50 / 70 / 90 %; not on itself)
		if target ~= attacker and Q3NPC.cv.skill_handicap:GetBool() then amount = amount * (attacker.Handicap or 100) / 100 end
		-- team mates don't hurt each other unless friendly fire is on
		if target ~= attacker and not Q3NPC.InKillBox and not Q3NPC.cv.friendlyfire:GetBool() and Q3NPC.SameTeam(attacker, target) then return end
	end
	if amount <= 0 then return end
	dir = dir or Vector(0, 0, 1)
	-- hitscan from a player's Q3 SWEP: credit the weapon (kill feed icon)
	if IsValid(attacker) and attacker:IsPlayer() and inflictor == attacker then
		local w = attacker:GetActiveWeapon()
		if IsValid(w) and w.Q3Weapon then inflictor = w end
	end

	-- knockback: g_knockback 1000, mass 200 -> 5 Q3 units/s per point of damage (scaled)
	local knock = math.min(amount, 200)
	if Q3NPC.IsBot(target) then
		target:AddKnockback(dir * knock * 5 * S)
	elseif target:IsPlayer() then
		target:SetVelocity(dir * knock * 5 * S)
	end

	local d = DamageInfo()
	d:SetDamage(amount)
	d:SetAttacker(IsValid(attacker) and attacker or game.GetWorld())
	d:SetInflictor(IsValid(inflictor) and inflictor or (IsValid(attacker) and attacker or game.GetWorld()))
	d:SetDamageType(dmgType or DMG_BULLET)
	d:SetDamagePosition(pos or target:WorldSpaceCenter())
	d:SetDamageForce(dir * amount * 300)
	-- (Q3 damage did its own knockback above; sv_physics' generic knockback skips it)
	Q3NPC.InQ3Damage = true
	target:TakeDamageInfo(d)
	Q3NPC.InQ3Damage = nil
end

-- G_RadiusDamage
local radTr = {}
function Q3NPC.RadiusDamage(origin, attacker, inflictor, damage, radius, ignore)
	if radius < 1 then radius = 1 end
	for _, ent in ipairs(ents.FindInSphere(origin, radius + 64)) do
		if ent ~= ignore and ent ~= inflictor and (ent:IsSolid() or Q3NPC.IsBot(ent)) and ent:GetClass() ~= "q3npc_item" then
			local nearest = ent:NearestPoint(origin)
			local dist = nearest:Distance(origin)
			if dist < radius then
				local points = damage * (1 - dist / radius)
				local center = ent:WorldSpaceCenter()
				-- CanDamage: line of sight to the centre
				-- (one input table, its mask and filter set again each time: WorldTr may change them)
				radTr.start, radTr.endpos, radTr.mask, radTr.filter = origin, center, MASK_SOLID_BRUSHONLY, nil
				local tr = util.TraceLine(Q3NPC.WorldTr(radTr))
				if not tr.Hit or tr.Fraction > 0.98 then
					if ent == attacker then points = points * 0.5 end -- self damage is halved
					local dir = center - origin
					dir.z = dir.z + 24 * S
					dir:Normalize()
					Q3NPC.Damage(ent, attacker, inflictor, points, DMG_BLAST, dir, nearest)
				end
			end
		end
	end
end

---------------------------------------------------------------------------
-- hitscan (Bullet_Fire / ShotgunPattern / weapon_railgun_fire / Weapon_LightningFire)
---------------------------------------------------------------------------
local function spreadDir(forward, right, up, spread, square)
	local r, u
	if square then
		r = math.Rand(-1, 1) * spread * 16
		u = math.Rand(-1, 1) * spread * 16
	else
		local a = math.Rand(0, math.pi * 2)
		u = math.sin(a) * math.Rand(-1, 1) * spread * 16
		r = math.cos(a) * math.Rand(-1, 1) * spread * 16
	end
	local d = forward * 8192 * 16 + right * r + up * u
	d:Normalize()
	return d
end

-- Quake III tests a shot against a client's whole box (30 x 30 x 56, ducked 30 x 30 x 40), not against
-- limbs. A bot's stand-in model only offers the engine a thin human outline, so machinegun, shotgun,
-- lightning and rail shots at bots hit far less often than in Quake III. A shot's line is also tested
-- against the box of every living bot and player (the user's choice: bots hit players as in Quake III):
-- the first box it enters before anything else stops it is the hit.
-- (A dead bot's body is left to the engine's trace as before; the railgun's pass-through loop filters each
-- box it has hit and traces on from there.)
local shotAng = Angle(0, 0, 0)
local shotMins, shotMaxs, shotCrouchMaxs = Vector(-15 * S, -15 * S, 0), Vector(15 * S, 15 * S, 56 * S), Vector(15 * S, 15 * S, 40 * S)
-- every target's position, read once a tick (numbers): the shot's reach is first tested against these
-- with a margin wider than anyone moves in a tick, and only the bodies near the shot are looked up again
-- for the exact box test (a GetPos, one new vector, for every target and every shot was most of the
-- garbage of a 50-bot fight)
local WEAK = { __mode = "k" }
local posT, posX, posY, posZ = setmetatable({}, WEAK), setmetatable({}, WEAK), setmetatable({}, WEAK), setmetatable({}, WEAK)
local POS_MARGIN = 64 * S
-- (the farthest corner of the standing box from its origin is sqrt(15^2 + 15^2 + 56^2) = 59.9 units; 61 to spare)
local BOX_REACH2 = (61 * S) * (61 * S)
local function targetPos(ent)
	local t = engine.TickCount()
	if posT[ent] ~= t then
		local x, y, z = ent:GetPos():Unpack()
		posT[ent], posX[ent], posY[ent], posZ[ent] = t, x, y, z
		return x, y, z
	end
	return posX[ent], posY[ent], posZ[ent]
end
local function shotTrace(start, endpos, filter)
	local tr = util.TraceLine({ start = start, endpos = endpos, filter = filter, mask = MASK_SHOT })
	local delta = endpos - start
	local bestF, best, bestPos, bestN = tr.Fraction, nil, nil, nil
	local mins, maxs = shotMins, shotMaxs
	local reach = delta:Length() * bestF + 60 -- (as far as the engine's own hit, and a body's width)
	reach = reach * reach
	local skip = istable(filter) and filter or nil
	local sx, sy, sz = start:Unpack()
	local lx, ly, lz = delta:Unpack()
	local len2 = lx * lx + ly * ly + lz * lz
	for _, ent in ipairs(Q3NPC.GetTargets()) do
		if ent ~= filter and IsValid(ent) and ((Q3NPC.IsBot(ent) and not ent:GetDead())
			or (ent:IsPlayer() and ent:Alive() and ent:GetObserverMode() == OBS_MODE_NONE and not ent:InVehicle()))
			and not (skip and table.HasValue(skip, ent)) then
			-- (out of the shot's reach: no box test)
			local tx, ty, tz = targetPos(ent)
			local dx, dy, dz = tx - sx, ty - sy, tz - sz
			local d = math.sqrt(dx * dx + dy * dy + dz * dz) - POS_MARGIN
			local at = (d <= 0 or d * d <= reach) and ent:GetPos()
			-- (every point of the box is within BOX_REACH of its origin: a segment that passes further from the
			-- origin can't enter it, and the box test is left out; exact, on the body's real position)
			if at and len2 > 0 then
				local ax, ay, az = at:Unpack()
				local wx, wy, wz = ax - sx, ay - sy, az - sz
				local t = (wx * lx + wy * ly + wz * lz) / len2
				if t < 0 then t = 0 elseif t > 1 then t = 1 end
				wx, wy, wz = wx - t * lx, wy - t * ly, wz - t * lz
				if wx * wx + wy * wy + wz * wz > BOX_REACH2 then at = nil end
			end
			if at and at:DistToSqr(start) <= reach then
				local pos, n, f = util.IntersectRayWithOBB(start, delta, at, shotAng, mins, (ent:IsPlayer() and ent:Crouching() or (not ent:IsPlayer() and ent:Crouched())) and shotCrouchMaxs or maxs)
				if pos and f and f <= bestF then bestF, best, bestPos, bestN = f, ent, pos, n end
			end
		end
	end
	if not best then return tr end
	return { Hit = true, HitSky = false, HitWorld = false, HitNonWorld = true, Entity = best, HitPos = bestPos, HitNormal = bestN or -delta:GetNormalized(),
		Fraction = bestF, StartPos = start, Normal = delta:GetNormalized(), MatType = MAT_FLESH, HitGroup = 0, PhysicsBone = 0, HitBox = 0 }
end
Q3NPC.ShotTrace = shotTrace

function Q3NPC.FireBullets(bot, muzzle, aim, w, count, ricochet)
	local ang = aim:Angle()
	local forward, right, up = ang:Forward(), ang:Right(), ang:Up()
	local fx = {}
	for _ = 1, count do
		local dir = spreadDir(forward, right, up, w.spread, count > 1)
		local tr = shotTrace(muzzle, muzzle + dir * 8192 * S, bot)
		if tr.Hit and not tr.HitSky then
			local flesh = isFlesh(tr.Entity)
			if IsValid(tr.Entity) then
				Q3NPC.Damage(tr.Entity, bot, bot, w.damage, DMG_BULLET, dir, tr.HitPos)
			end
			fx[#fx + 1] = { pos = tr.HitPos, normal = tr.HitNormal, flesh = flesh, world = tr.HitWorld }
		end
	end
	Q3NPC.FXBullets(bot, w.index, fx, muzzle)
end

function Q3NPC.FireRail(bot, muzzle, aim, w, col, col2)
	local filter = { bot }
	local start = muzzle
	local endpos = muzzle + aim * 8192 * S
	local tr
	local hits = 0
	for _ = 1, 4 do -- pierce up to 4 bodies
		tr = shotTrace(start, endpos, filter)
		if IsValid(tr.Entity) then
			Q3NPC.Damage(tr.Entity, bot, bot, w.damage, DMG_ENERGYBEAM, aim, tr.HitPos)
			if isFlesh(tr.Entity) then
				hits = hits + 1
				filter[#filter + 1] = tr.Entity
				start = tr.HitPos
			else
				break
			end
		else
			break
		end
	end
	local hit = tr and tr.Hit and not tr.HitSky
	if Q3NPC.RailAccuracy then Q3NPC.RailAccuracy(bot, hits > 0) end
	Q3NPC.FXRail(bot, muzzle, tr.HitPos, tr.HitNormal, col, col2, hit and tr.HitWorld or false, hit or false)
end

-- Weapon_LightningFire: every hit is an EV_MISSILE_HIT (flesh) or EV_MISSILE_MISS (hole mark + sound)
function Q3NPC.FireLightning(bot, muzzle, aim, w)
	local tr = shotTrace(muzzle, muzzle + aim * w.range * S, bot)
	if IsValid(tr.Entity) then
		-- (DMG_GENERIC, not DMG_SHOCK: the engine throws white sparks off an NPC hurt by shock damage; Quake III draws only the blood sprite and the crackle)
		Q3NPC.Damage(tr.Entity, bot, bot, w.damage, DMG_GENERIC, aim, tr.HitPos)
	end
	if tr.Hit and not tr.HitSky then
		Q3NPC.FXExplosion(tr.HitPos, tr.HitNormal, 6, isFlesh(tr.Entity), tr.HitWorld)
	end
end

function Q3NPC.FireGauntlet(bot, muzzle, aim, w)
	local tr = util.TraceHull({ start = muzzle, endpos = muzzle + aim * w.range, filter = bot, mask = MASK_SHOT,
		mins = Vector(-4, -4, -4), maxs = Vector(4, 4, 4) })
	if IsValid(tr.Entity) and (isFlesh(tr.Entity) or tr.Entity:Health() > 0) then
		local dmg = w.damage
		-- other NPCs (Half-Life 2's Combine, zombies...): never more than 45% of their health in one hit, so even the
		-- toughest take at least 3 jabs (the gauntlet's 50 against a Combine elite's 70 health was two)
		local t = tr.Entity
		if (t:IsNPC() or t:IsNextBot()) and not Q3NPC.IsBot(t) then
			dmg = math.min(dmg, math.max(1, math.floor(t:GetMaxHealth() * 0.45)))
		end
		Q3NPC.Damage(tr.Entity, bot, bot, dmg, DMG_CLUB, aim, tr.HitPos)
		return true
	end
	return false
end

function Q3NPC.FireMissile(bot, w, muzzle, aim)
	local m = Q3NPC.Missiles[w.projectile]
	local dir = Vector(aim)
	if w.projectile == "grenade" then
		dir.z = dir.z + 0.2
		dir:Normalize()
	end
	local ent = ents.Create("q3npc_missile")
	if not IsValid(ent) then return end
	ent:SetPos(muzzle)
	ent:SetAngles(dir:Angle())
	ent:SetOwner(bot)
	ent:SetKind(m.id)
	ent.Attacker = bot
	-- speeds are Q3 units per second; the world is Q3NPC.SCALE times bigger (grenade 700, rocket 900, plasma / BFG 2000)
	ent.Velocity = dir * w.speed * S
	ent.Damage = w.damage
	ent.SplashDamage = w.splashDamage
	ent.SplashRadius = w.splashRadius
	ent:Spawn()
	return ent
end

---------------------------------------------------------------------------
-- player powerups (quad, regen, haste)
---------------------------------------------------------------------------
local powerKeys = {}
for _, pw in ipairs(Q3NPC.Powerups) do powerKeys[pw.key] = pw.nw end

function Q3NPC.GivePlayerPowerup(ply, k, dur)
	local f = powerKeys[k]
	if not f then return end
	ply[f] = math.max(ply[f] or 0, CurTime()) + dur
	ply:SetNW2Float(f, ply[f])
end

-- TossClientItems: every powerup with time left is dropped (45 degree steps, LaunchItem speed),
-- and whoever picks it up gets the seconds that were left (at least 1)
function Q3NPC.TossPowerups(pos, yaw, remaining)
	if not Q3NPC.cv.drop_powerups:GetBool() then return end
	local angle = 45
	for _, pw in ipairs(Q3NPC.Powerups) do
		local k = pw.key
		local secs = remaining[k]
		if secs and secs > 0 then
			local ent = ents.Create("q3npc_item_" .. k)
			if IsValid(ent) then
				ent:SetPos(pos + Vector(0, 0, 32 * S))
				ent.Dropped = true
				ent.PowerupSeconds = math.max(1, math.floor(secs))
				ent:Spawn()
				local dir = Angle(0, yaw + angle, 0):Forward()
				ent:Toss(dir * 150 * S + Vector(0, 0, (200 + math.Rand(-50, 50)) * S))
			end
			angle = angle + 45
		end
	end
end

local function clearPowerups(ply)
	for _, f in pairs(powerKeys) do
		ply[f] = nil
		ply:SetNW2Float(f, 0)
	end
	if ply.q3HasteOn then
		ply:SetLaggedMovementValue(1)
		ply.q3HasteOn = nil
	end
	if ply.q3InvisOn then
		ply:SetMaterial("")
		ply.q3InvisOn = nil
	end
	Q3NPC.InvisWeapon(ply, false)
	ply:SetNW2String("Q3Holdable", "")
	ply.q3HadPowerup = nil
end
hook.Add("PlayerSpawn", "Q3NPC_Powerups", clearPowerups)
hook.Add("PlayerDeath", "Q3NPC_Powerups", function(ply)
	local now, left = CurTime(), {}
	for k, f in pairs(powerKeys) do
		if (ply[f] or 0) > now then left[k] = ply[f] - now end
	end
	Q3NPC.TossPowerups(ply:GetPos(), ply:EyeAngles().y, left)
	clearPowerups(ply)
end)

-- invisibility: like Q3's invisibility shader, others see a see-through, wobbling outline of you, not
-- nothing. A GMod player model can't take a Q3 shader; HL2's refracting "predator" material gives the
-- same glassy shimmer. Checked 10x a second, so a newly drawn weapon or the end of the powerup shows at once.
timer.Create("Q3NPC_PlayerInvis", 0.1, 0, function()
	local now = CurTime()
	for _, ply in ipairs(player.GetAll()) do
		if ply:Alive() and (ply.Q3Invis or 0) > now then
			if not ply.q3InvisOn then
				ply.q3InvisOn = true
				ply:SetMaterial(INVIS_MAT)
			end
			Q3NPC.InvisWeapon(ply, true)
		elseif ply.q3InvisOn then
			ply.q3InvisOn = nil
			ply:SetMaterial("")
			Q3NPC.InvisWeapon(ply, false)
		end
	end
end)

timer.Create("Q3NPC_PlayerPowerups", 1, 0, function()
	local now = CurTime()
	for _, ply in ipairs(player.GetAll()) do
		if ply:Alive() then
			local any = false
			-- ClientTimerActions (g_active.c), once a second: regeneration adds 15 below the maximum (up to 110% of it), then 5
			-- up to twice the maximum, with the regen sound each time; without regeneration health and armor above the
			-- maximum count down by 1 (mega health, armor over 100)
			local mx = ply:GetMaxHealth()
			if not mx or mx <= 0 then mx = 100 end
			local hp = ply:Health()
			if (ply.Q3Regen or 0) > now then
				any = true
				local nh = hp
				if hp < mx then nh = math.min(math.floor(mx * 1.1), hp + 15) elseif hp < mx * 2 then nh = math.min(mx * 2, hp + 5) end
				if nh ~= hp then
					ply:SetHealth(nh)
					ply:EmitSound(Q3NPC.Sound("items/regen.wav"), 65)
				end
			else
				if hp > mx then ply:SetHealth(hp - 1) end
				if ply:Armor() > mx then ply:SetArmor(ply:Armor() - 1) end
			end
			if (ply.Q3Haste or 0) > now then
				any = true
				if not ply.q3HasteOn then
					ply.q3HasteOn = true
					ply:SetLaggedMovementValue(1.3)
				end
			elseif ply.q3HasteOn then
				ply.q3HasteOn = nil
				ply:SetLaggedMovementValue(1)
			end
			if (ply.Q3Quad or 0) > now or (ply.Q3Enviro or 0) > now or (ply.Q3Flight or 0) > now then any = true end
			if (ply.Q3Invis or 0) > now then any = true end
			-- CG_PowerupTimerSounds: the wear-off sound once a second through a powerup's last 5 seconds
			for _, f in ipairs({ "Q3Quad", "Q3Regen", "Q3Haste", "Q3Enviro", "Q3Invis", "Q3Flight" }) do
				local left = (ply[f] or 0) - now
				if left > 0 and left <= 5 then Q3NPC.GlobalSound("items/wearoff.wav", ply) break end
			end
			ply.q3HadPowerup = any
		end
	end
end)

---------------------------------------------------------------------------
-- incoming damage to bots: armor, self damage, team checks, quad for players
---------------------------------------------------------------------------
hook.Add("EntityTakeDamage", "Q3NPC_Damage", function(target, dmg)
	local attacker = dmg:GetAttacker()
	if IsValid(attacker) and attacker:IsPlayer() and (attacker.Q3Quad or 0) > CurTime() and target ~= attacker then
		dmg:ScaleDamage(3)
	end
	-- battle suit: immune to splash and falling damage (knockback still applies), half of the rest
	if Q3NPC.HasBattleSuit(target) and target ~= attacker or Q3NPC.HasBattleSuit(target) and dmg:IsFallDamage() then
		if (target.q3suitSound or 0) < CurTime() then
			target.q3suitSound = CurTime() + 0.5
			target:EmitSound(Q3NPC.Sound("items/protect3.wav"), 75)
		end
		if dmg:IsDamageType(DMG_BLAST) or dmg:IsFallDamage() then return true end
		dmg:ScaleDamage(0.5)
	end
	if not Q3NPC.IsBot(target) then return end
	if target:GetDead() then
		target:CorpseDamage(dmg)
		return true
	end
	if IsValid(attacker) and attacker ~= target and not Q3NPC.InKillBox and not Q3NPC.cv.friendlyfire:GetBool() then
		if (Q3NPC.IsBot(attacker) and Q3NPC.SameTeam(target, attacker)) or (attacker:IsPlayer() and target:GetQ3Team() ~= Q3NPC.TEAM_FFA and Q3NPC.SameTeam(target, attacker) and target:GetQ3Team() ~= Q3NPC.TEAM_FRIENDLY) then
			return true
		end
	end
	-- armor absorbs 66% (ARMOR_PROTECTION)
	local amount = dmg:GetDamage()
	local armor = target:GetQ3Armor()
	if armor > 0 and not dmg:IsFallDamage() and not dmg:IsDamageType(DMG_DROWN) then -- (DAMAGE_NO_ARMOR: drowning)
		local save = math.ceil(amount * 0.66)
		if save >= armor then save = armor end
		target:SetQ3Armor(armor - save)
		amount = amount - save
		dmg:SetDamage(amount)
	end
	-- remember the real (possibly very negative) health for GIB_HEALTH checks
	target.q3HealthAfter = target:Health() - amount
	target:OnQ3Damaged(dmg)
end)

---------------------------------------------------------------------------
-- holdable items and teleporting (g_items.c / g_misc.c TeleportPlayer)
---------------------------------------------------------------------------
-- Personal Teleporter: to a random spawn spot, with the teleport effects at both ends
function Q3NPC.TeleportEntity(ent)
	local pos, ang = Q3NPC.RandomSpawnPoint and Q3NPC.RandomSpawnPoint() or nil
	if not pos then return false end
	Q3NPC.FXTeleport(ent:GetPos())
	sound.Play(Q3NPC.Sound("world/teleout.wav"), ent:GetPos(), 80, 100)
	ent:SetPos(pos + Vector(0, 0, 4))
	if ent:IsPlayer() then
		ent:SetEyeAngles(Angle(0, ang and ang.y or ent:EyeAngles().y, 0))
		ent:SetVelocity(-ent:GetVelocity())
	elseif ent.loco then
		ent.loco:SetVelocity(Vector())
	end
	Q3NPC.FXTeleport(pos)
	sound.Play(Q3NPC.Sound("world/telein.wav"), pos, 80, 100)
	return true
end

function Q3NPC.PlayerUseHoldable(ply)
	if not (IsValid(ply) and ply:Alive()) then return end
	local h = ply:GetNW2String("Q3Holdable", "")
	if h == "" then
		ply:EmitSound(Q3NPC.Sound("items/use_nothing.wav"), 60)
		return
	end
	ply:SetNW2String("Q3Holdable", "")
	if h == "medkit" then
		ply:SetHealth(ply:GetMaxHealth() + 25)
		ply:EmitSound(Q3NPC.Sound("items/use_medkit.wav"), 80)
	elseif h == "teleporter" then
		Q3NPC.TeleportEntity(ply)
	end
end
concommand.Add("q3npc_useitem", function(ply) Q3NPC.PlayerUseHoldable(ply) end)

-- Quake III's taunt (+button talk / "taunt" in the team menu): the character's gesture and *taunt voice, at most
-- once a second, not while dead. The body's gesture is drawn from Q3Taunt (cl_player.lua).
concommand.Add("q3npc_taunt", function(ply)
	if not (IsValid(ply) and ply:Alive()) or (ply.q3nextTaunt or 0) > CurTime() then return end
	ply.q3nextTaunt = CurTime() + 2.294 -- (Quake III's TIMER_GESTURE: the gesture plays out, no new one until it ends)
	ply:SetNW2Float("Q3Taunt", CurTime())
	if not (Q3NPC.PlayerVoice and Q3NPC.PlayerVoice(ply, "taunt")) then ply:EmitSound(Q3NPC.Sound("player/sarge/taunt.wav"), 85, 100, 1, CHAN_VOICE) end
end)
---------------------------------------------------------------------------
-- map hazards: trigger_hurt / trigger_kill. Source triggers only touch players and real NPCs, so they
-- never hurt a NextBot, even with the NPCs flag. Living bots are checked against them 10x a second and
-- take the same damage a player would: trigger_kill kills, trigger_hurt deals its damage per second
-- every half second (CTriggerHurt). Disabled triggers and spawnflag filters are ignored like for players.
---------------------------------------------------------------------------
local hazards, hazardsAt = {}, 0
local function hazardList()
	local now = CurTime()
	if now >= hazardsAt then
		hazardsAt = now + 2
		hazards = {}
		for _, c in ipairs({ "trigger_hurt", "trigger_kill" }) do
			for _, e in ipairs(ents.FindByClass(c)) do hazards[#hazards + 1] = e end
		end
	end
	return hazards
end

local function overlaps(amin, amax, bmin, bmax)
	return amin.x <= bmax.x and amax.x >= bmin.x and amin.y <= bmax.y and amax.y >= bmin.y and amin.z <= bmax.z and amax.z >= bmin.z
end

-- for the bots' movement: does the map have hazards at all, and is a point inside an active one?
function Q3NPC.HasHazards() return #hazardList() > 0 end
function Q3NPC.HazardAt(p, margin)
	local m = margin or 0
	for _, t in ipairs(hazardList()) do
		if IsValid(t) and not t:GetInternalVariable("m_bDisabled") then
			local tmin, tmax = t:WorldSpaceAABB()
			if p.x >= tmin.x - m and p.x <= tmax.x + m and p.y >= tmin.y - m and p.y <= tmax.y + m and p.z >= tmin.z - m and p.z <= tmax.z + m then return t end
		end
	end
	return nil
end
function Q3NPC.InHazard(p) return Q3NPC.HazardAt(p) ~= nil end

-- a trigger made after the list was built (mid-game spawns, map logic) counts at once
hook.Add("OnEntityCreated", "Q3NPC_Hazards", function(ent)
	local c = IsValid(ent) and ent:GetClass()
	if c == "trigger_hurt" or c == "trigger_kill" then hazardsAt = 0 end
end)

timer.Create("Q3NPC_Hazards", 0.1, 0, function()
	local list = hazardList()
	if #list == 0 then return end
	local now = CurTime()
	for _, bot in ipairs(ents.FindByClass("q3npc_bot*")) do
		if not bot:GetDead() then
			local bmin, bmax = bot:WorldSpaceAABB()
			for _, t in ipairs(list) do
				if IsValid(t) and not t:GetInternalVariable("m_bDisabled") then
					local tmin, tmax = t:WorldSpaceAABB()
					if overlaps(bmin, bmax, tmin, tmax) then
						bot.q3hazard = bot.q3hazard or {}
						if (bot.q3hazard[t] or 0) <= now then
							bot.q3hazard[t] = now + 0.5
							local kill = t:GetClass() == "trigger_kill"
							local amount = kill and 100000 or (tonumber(t:GetInternalVariable("m_flDamage")) or 10) * 0.5
							if amount <= 0 then continue end -- healing triggers: bots have their own health rules
							local dmg = DamageInfo()
							dmg:SetDamage(amount)
							dmg:SetDamageType(kill and DMG_GENERIC or (tonumber(t:GetInternalVariable("m_bitsDamageInflict")) or DMG_GENERIC))
							dmg:SetAttacker(t)
							dmg:SetInflictor(t)
							dmg:SetDamagePosition(bot:WorldSpaceCenter())
							bot:TakeDamageInfo(dmg)
							if bot:GetDead() then break end
						end
					end
				end
			end
		end
	end
end)

---------------------------------------------------------------------------
-- the AR2's energy ball (prop_combine_ball) only collides with physics objects and passed through the
-- bots (NextBots without one). It dissolves NPCs it touches in HL2; bots get the same: every tick, a
-- ball overlapping a living bot kills it with the ball owner's dissolve damage (once per ball and bot).
---------------------------------------------------------------------------
hook.Add("Tick", "Q3NPC_CombineBall", function()
	local balls = ents.FindByClass("prop_combine_ball")
	if #balls == 0 then return end
	local bots = ents.FindByClass("q3npc_bot*")
	if #bots == 0 then return end
	for _, ball in ipairs(balls) do
		local p = ball:GetPos()
		local r = (ball:GetModelRadius() or 12) * 0.5
		for _, bot in ipairs(bots) do
			if not bot:GetDead() and not (ball.q3hit and ball.q3hit[bot]) then
				local mn, mx = bot:WorldSpaceAABB()
				if p.x + r >= mn.x and p.x - r <= mx.x and p.y + r >= mn.y and p.y - r <= mx.y and p.z + r >= mn.z and p.z - r <= mx.z then
					ball.q3hit = ball.q3hit or {}
					ball.q3hit[bot] = true
					local owner = ball:GetOwner()
					if not IsValid(owner) and ball.GetPhysicsAttacker then owner = ball:GetPhysicsAttacker(1) end
					local d = DamageInfo()
					d:SetDamage(1000)
					d:SetDamageType(bit.bor(DMG_DISSOLVE, DMG_SHOCK))
					d:SetAttacker(IsValid(owner) and owner or ball)
					d:SetInflictor(ball)
					d:SetDamagePosition(p)
					d:SetDamageForce(ball:GetVelocity() * 20)
					bot:TakeDamageInfo(d)
				end
			end
		end
	end
end)

-- no headshots, like Quake III: guns from HL2 and other addons fire engine bullets that carry a hit
-- group, and the gamemode's ScaleNPCDamage would double a head hit and cut limb hits; returning a
-- value from the hook skips that scaling for Quake III bots (false = the damage still applies)
hook.Add("ScaleNPCDamage", "Q3NPC_NoHeadshots", function(npc, hitgroup, dmg)
	if Q3NPC.IsBot(npc) then return false end
end)

-- a sound everyone (or one player) hears at full volume, not from a spot in the world (global events)
util.AddNetworkString("q3npc_globalsound")
-- powerup pickup sounds: from whoever took it (a sound on them, heard around them like any other),
-- stopped once the powerup wears off or they die. Flight has none: its hum loops on the flier for as
-- long as it flies (sh_powerups.lua), so a looping wav never plays on unattached.
local pwSounds = {} -- [ent] = { [key] = CSoundPatch }
Q3NPC.PowerupSounds = pwSounds -- (read by the autotest)
local function powerupActive(ent, key)
	if Q3NPC.IsBot(ent) then return not ent:GetDead() and ent:HasPowerup(key) end
	local f = powerKeys[key]
	return ent:IsPlayer() and ent:Alive() and f ~= nil and (ent[f] or 0) > CurTime()
end
function Q3NPC.PowerupSound(ent, key, path)
	if key == "flight" or not IsValid(ent) then return end
	local t = pwSounds[ent]
	if not t then t = {} pwSounds[ent] = t end
	if t[key] then t[key]:Stop() end
	local s = CreateSound(ent, Q3NPC.Sound(path))
	s:SetSoundLevel(85)
	s:Play()
	t[key] = s
end
timer.Create("Q3NPC_PowerupSounds", 0.2, 0, function()
	for ent, t in pairs(pwSounds) do
		local valid = IsValid(ent)
		for key, s in pairs(t) do
			if not valid or not s:IsPlaying() or not powerupActive(ent, key) then s:Stop() t[key] = nil end
		end
		if not valid or next(t) == nil then pwSounds[ent] = nil end
	end
end)

function Q3NPC.GlobalSound(path, ply)
	net.Start("q3npc_globalsound")
	net.WriteString(path)
	if ply then net.Send(ply) else net.Broadcast() end
end

-- The keys picked on the Player page (client settings sent as userinfo): the server sees the press itself, like
-- GMod's own tools do, so the client has nothing to poll.
hook.Add("PlayerButtonDown", "Q3NPC_PlyKeys", function(ply, key)
	if key == ply:GetInfoNum("q3npc_cl_key_use", 0) then Q3NPC.PlayerUseHoldable(ply)
	elseif key == ply:GetInfoNum("q3npc_cl_key_taunt", 0) then ply:ConCommand("q3npc_taunt") end
end)

---------------------------------------------------------------------------
-- Player handicap (Quake III Player Settings > Handicap; userinfo q3npc_cl_handicap 5-100, default 100 = none): a
-- handicap of h is your maximum health (you spawn with it; Quake III adds 25 more that count down) and the percentage
-- of your damage that others take (G_Damage)
---------------------------------------------------------------------------
local function handicapOf(ply)
	-- (a player bot has no userinfo: GetInfoNum gives it 0, which is "none", not the lowest handicap)
	if ply:IsBot() then return 100 end
	local v = ply:GetInfoNum("q3npc_cl_handicap", 100)
	if v <= 0 then return 100 end
	return math.Clamp(math.floor(v / 5 + 0.5) * 5, 5, 100)
end
hook.Add("PlayerSpawn", "Q3NPC_Handicap", function(ply)
	-- (the player class sets the health and maximum after this hook: a moment later)
	timer.Simple(0, function()
		if not (IsValid(ply) and ply:Alive()) then return end
		local h = handicapOf(ply)
		local extra = ply:GetInfoNum("q3npc_cl_q3spawn", 0) ~= 0 and 25 or 0
		if h < 100 then
			ply:SetMaxHealth(h)
			ply:SetHealth(h + extra)
			ply.q3Handicapped = true
		elseif ply.q3Handicapped then
			ply:SetMaxHealth(100)
			ply:SetHealth(100 + extra)
			ply.q3Handicapped = nil
		end
	end)
end)
hook.Add("EntityTakeDamage", "Q3NPC_Handicap", function(target, dmg)
	local atk = dmg:GetAttacker()
	if not (IsValid(atk) and atk:IsPlayer()) or atk == target then return end
	local h = handicapOf(atk)
	if h < 100 then dmg:ScaleDamage(h / 100) end
end)
