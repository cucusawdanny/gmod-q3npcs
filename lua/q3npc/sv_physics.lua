-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Physics against Quake III bots. NextBots have no physics object, so GMod's vehicles and props went
-- straight through them and the engine never dealt impact damage. Here:
--   * vehicles (HL2 jeep / airboat, any prop_vehicle_*, simfphys, LVS...) and thrown / falling physics
--     props that touch a living bot hit it: damage from speed and mass, credited to the driver /
--     thrower, and the bot is knocked along the impact;
--   * corpses take the same hits (they gib at -40 like Q3 bodies);
--   * any other damage that pushes (HL2 guns, exploding barrels, the gravity gun) knocks a bot back the
--     Quake III way (G_Damage: knockback = damage, x 1000 / mass 200, at most 200);
--   * the gravity gun punts a bot it's aimed at.
local S = Q3NPC.SCALE

local MIN_PROP_SPEED = 220      -- slower props just rest against the bot
local MIN_VEHICLE_SPEED = 120
local HIT_COOLDOWN = 0.4

local function isVehicle(e)
	if e:IsVehicle() then return true end
	local c = e:GetClass()
	return c:find("^prop_vehicle_") ~= nil or c == "gmod_sent_vehicle_fphysics_base" or c:find("^lvs_") ~= nil
end

local function driverOf(v)
	if v.GetDriver then
		local d = v:GetDriver()
		if IsValid(d) then return d end
	end
	return nil
end

-- impact damage: kinetic energy, tuned so a 20 kg crate at 600 u/s does ~25, a jeep at 400 u/s ~90
local function impactDamage(mass, speed)
	return math.Clamp(mass * speed * speed / 3e5, 0, 500)
end

local function knock(bot, vel, mass)
	if not bot.AddKnockback then return end
	-- momentum shared with a 200 "mass" Q3 player body, capped
	local push = vel * math.min(1, mass / (mass + 200))
	if push:Length() > 800 * S then push = push:GetNormalized() * 800 * S end
	push.z = math.max(push.z, 120 * S)
	bot:AddKnockback(push)
end

local recent = {}
local function hit(bot, src, dmgAmount, dmgType, attacker, vel, mass)
	local key = bot:EntIndex() .. ":" .. src:EntIndex()
	local now = CurTime()
	if (recent[key] or 0) > now then return end
	recent[key] = now + HIT_COOLDOWN
	local d = DamageInfo()
	d:SetDamage(dmgAmount)
	d:SetDamageType(dmgType)
	d:SetAttacker(IsValid(attacker) and attacker or src)
	d:SetInflictor(src)
	d:SetDamagePosition(bot:WorldSpaceCenter())
	d:SetDamageForce(vel * mass)
	bot:TakeDamageInfo(d)
	if not bot:GetDead() then knock(bot, vel, mass) end
	-- the prop bounces off a little instead of passing through the body
	local phys = src:GetPhysicsObject()
	if IsValid(phys) and not isVehicle(src) then phys:SetVelocity(phys:GetVelocity() * 0.4) end
end

local nextSweep, candidates = 0, {}
hook.Add("Tick", "Q3NPC_PhysicsHits", function()
	local bots = ents.FindByClass("q3npc_bot*")
	if #bots == 0 then return end
	local now = CurTime()
	-- the moving physics objects / vehicles near bots, refreshed 5x a second
	if now >= nextSweep then
		nextSweep = now + 0.2
		candidates = {}
		-- (one search of the box around every bot, 400 out, instead of a sphere per bot: 50 bots in one
		-- fight were 50 searches returning each other again and again. A wider net only adds props that
		-- are then never touching a bot: hits still need the boxes to overlap.)
		local x0, y0, z0, x1, y1, z1 = math.huge, math.huge, math.huge, -math.huge, -math.huge, -math.huge
		for _, b in ipairs(bots) do
			local x, y, z = b:GetPos():Unpack()
			if x < x0 then x0 = x end if x > x1 then x1 = x end
			if y < y0 then y0 = y end if y > y1 then y1 = y end
			if z < z0 then z0 = z end if z > z1 then z1 = z end
		end
		local r = 400 * S
		for _, e in ipairs(ents.FindInBox(Vector(x0 - r, y0 - r, z0 - r), Vector(x1 + r, y1 + r, z1 + r))) do
			if not e:IsPlayer() and not e:IsNPC() and not Q3NPC.IsBot(e) and (e:GetMoveType() == MOVETYPE_VPHYSICS or isVehicle(e)) then
				local phys = e:GetPhysicsObject()
				if isVehicle(e) or (IsValid(phys) and phys:IsMoveable()) then
					candidates[#candidates + 1] = e
				end
			end
		end
	end
	if #candidates == 0 then return end
	for _, e in ipairs(candidates) do
		if IsValid(e) then
			local veh = isVehicle(e)
			local vel = e:GetVelocity()
			local speed = vel:Length()
			if speed >= (veh and MIN_VEHICLE_SPEED or MIN_PROP_SPEED) * S then
				local emin, emax = e:WorldSpaceAABB()
				for _, b in ipairs(bots) do
					local bmin, bmax = b:WorldSpaceAABB()
					if emin.x <= bmax.x and emax.x >= bmin.x and emin.y <= bmax.y and emax.y >= bmin.y and emin.z <= bmax.z and emax.z >= bmin.z then
						local phys = e:GetPhysicsObject()
						local mass = IsValid(phys) and phys:GetMass() or 1000
						local q3speed = speed / S
						if veh then
							hit(b, e, impactDamage(math.min(mass, 300), q3speed), bit.bor(DMG_VEHICLE, DMG_CRUSH), driverOf(e) or e, vel, mass)
						else
							local thrower = e.GetPhysicsAttacker and e:GetPhysicsAttacker(3) or nil
							hit(b, e, impactDamage(mass, q3speed), DMG_CRUSH, thrower, vel, mass)
						end
					end
				end
			end
		end
	end
end)

-- knockback from any other damage that pushes (Q3 weapons do their own in Q3NPC.Damage)
hook.Add("PostEntityTakeDamage", "Q3NPC_Knockback", function(target, dmg, took)
	if not (took and Q3NPC.IsBot(target)) or target:GetDead() or Q3NPC.InQ3Damage then return end
	if dmg:IsDamageType(DMG_CRUSH) or dmg:IsDamageType(DMG_VEHICLE) then return end -- (pushed by hit())
	local force = dmg:GetDamageForce()
	if force:LengthSqr() < 1 then return end
	local k = math.min(200, dmg:GetDamage()) * 1000 / 200 * S
	local v = force:GetNormalized() * k
	if target.AddKnockback and k > 1 then target:AddKnockback(v) end
end)

-- the gravity gun's punt (primary fire) shoves a bot it's aimed at, like any physics object
hook.Add("KeyPress", "Q3NPC_GravGunPunt", function(ply, key)
	if key ~= IN_ATTACK then return end
	local w = ply:GetActiveWeapon()
	if not (IsValid(w) and w:GetClass() == "weapon_physcannon") then return end
	local tr = ply:GetEyeTrace()
	local b = tr.Entity
	if not (Q3NPC.IsBot(b) and not b:GetDead() and tr.HitPos:Distance(ply:GetShootPos()) < 250 * S) then return end
	local dir = ply:GetAimVector()
	b:AddKnockback(dir * 600 * S + Vector(0, 0, 200 * S))
	if b.OnQ3Damaged then
		-- a punt hurts a little and makes the bot turn on you (vengefulness)
		local d = DamageInfo()
		d:SetDamage(5) d:SetDamageType(DMG_PHYSGUN) d:SetAttacker(ply) d:SetInflictor(w)
		b:TakeDamageInfo(d)
	end
end)
