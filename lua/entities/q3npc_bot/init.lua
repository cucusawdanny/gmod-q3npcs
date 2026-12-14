-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

AddCSLuaFile("cl_init.lua")
AddCSLuaFile("shared.lua")
include("shared.lua")
include("ai.lua")

local S = Q3NPC.SCALE
local A = Q3NPC.ANIM
local W = Q3NPC.Weapons

-- Q3 player palette for rail trails (color1)
local railColors = {
	Color(0, 0, 255), Color(0, 255, 0), Color(0, 255, 255), Color(255, 0, 0),
	Color(255, 0, 255), Color(255, 255, 0), Color(255, 255, 255),
}

function ENT:KeyValue(k, v)
	if k == "q3bot" then self.ProfileKey = string.lower(v) end
end

function ENT:Initialize()
	if not Q3NPC.Loaded then self:Remove() return end
	if not self.ProfileKey or not Q3NPC.BotProfiles[self.ProfileKey] then
		self.ProfileKey = Q3NPC.RandomProfile()
	end
	self.Profile = Q3NPC.BotProfiles[self.ProfileKey]
	-- identity across respawns (undo/respawn cancel, frag count); SpawnBot passes the old one on
	self.Lineage = self.Lineage or {}

	-- hits: an invisible player model stands in for the drawn Q3 model, scaled to its height and held
	-- in a still standing (or crouching) pose that faces the bot's way, so its hitboxes stay lined up
	-- with what you see instead of swinging through a run animation; moving bots are lag
	-- compensated so shots land where the shooter saw them
	self:SetModel("models/player/kleiner.mdl")
	self:SetModelScale(56 * S / 72)
	self:SetHitPose(false)
	self:SetLagCompensated(true)
	self:DrawShadow(false)
	self:SetHull(Q3NPC.HULL_MINS, Q3NPC.HULL_MAXS)
	self:SetBotName(self.Profile.name)
	self:SetQ3Model(self.Profile.model)

	local loco = self.loco
	-- Q3 numbers in the addon's scale: g_speed 320, pm_accelerate 10 (x 320), STEPSIZE 18, jump 270 (a
	-- 45.6 high jump), g_gravity 800
	loco:SetDesiredSpeed(320 * S)
	loco:SetAcceleration(3200 * S)
	loco:SetDeceleration(3200 * S)
	loco:SetStepHeight(18 * S)
	loco:SetJumpHeight(45.6 * S)
	loco:SetGravity(800 * S)
	loco:SetMaxYawRate(1440)
	-- paths never drop further than a fall that hurts: Q3 fall damage starts at impact speed 632
	-- (PM_CrashLand delta 40), a 250 unit fall
	loco:SetDeathDropHeight(250 * S)

	self:SetHealth(125) -- spawn health counts down to 100
	self:SetMaxHealth(100)
	self:SetQ3Armor(0)
	self.HomePos = self.HomePos or self:GetPos()
	self.HomeAng = self.HomeAng or self:GetAngles()

	self.grudge = {}
	self.avoid = {}
	self.powerups = {}
	self.view = Angle(0, self:GetAngles().y, 0)
	self.ideal = Angle(self.view)
	self.viewSpeed = { 0, 0 }
	self.nextFire = 0
	self.weaponState = "ready"
	self.Path = Path("Follow")
	-- per-bot colour for q3npc_bot_color1/2 "random"
	self.OwnRailColor = railColors[(tonumber(util.CRC(self.Profile.name)) or 0) % #railColors + 1]

	local info = Q3NPC.PlayerModels[self.Profile.model]
	self.SoundDir = "player/" .. self.Profile.model .. "/"
	if not file.Exists("sound/q3npc/" .. self.SoundDir .. "death1.wav", "GAME") then
		self.SoundDir = info and info.sex == "f" and "player/major/" or "player/sarge/"
	end
	local fs = info and info.footsteps or "normal"
	self.FootstepSound = ({ normal = "step", boot = "boot", flesh = "flesh", mech = "mech", energy = "energy" })[fs] or "step"
	if not file.Exists("sound/q3npc/player/footsteps/" .. self.FootstepSound .. "1.wav", "GAME") then self.FootstepSound = "step" end

	self:Setup({ team = Q3NPC.TEAM_FFA, skill = 3 })
	self:SetLegs(A.LEGS_IDLE, true)
	self:SetTorso(A.TORSO_STAND, true)
	self:AIInit()
	-- Source NPCs only look at players, other NPCs and FL_OBJECT entities: without this flag HL2
	-- NPCs hate the bot (AddEntityRelationship) but never notice it, so they never attack
	self:AddFlags(FL_OBJECT)

	timer.Simple(0, function() if IsValid(self) then Q3NPC.UpdateRelations(self) end end)
end

-- railgun glow / rail core (color1) and rail rings (color2): red/blue team colour in team play,
-- else the q3npc_bot_color1/2 setting. The gun's glow follows color1. On their defaults ("4" / "5", what g_bot.c
-- gives every bot) that is Quake III's own look: a red core and magenta rings (CG_ColorFromString).
function ENT:UpdateRailColors()
	local team = self:GetQ3Team()
	local c1, c2, glow
	if team == Q3NPC.TEAM_RED then c1, c2 = Color(255, 0, 0), Color(255, 0, 0)
	elseif team == Q3NPC.TEAM_BLUE then c1, c2 = Color(0, 0, 255), Color(0, 0, 255)
	else
		local s1, s2 = Q3NPC.cv.bot_color1:GetString(), Q3NPC.cv.bot_color2:GetString()
		c1 = s1 == "random" and self.OwnRailColor or Q3NPC.ParseRailColor(s1) or Color(255, 0, 0)
		c2 = s2 == "random" and self.OwnRailColor or Q3NPC.ParseRailColor(s2) or Color(255, 0, 255)
	end
	glow = glow or c1
	self.RailColor, self.RailColor2 = c1, c2
	self:SetRailColor(Vector(glow.r, glow.g, glow.b) / 255)
end

-- team / skill / extra weapon. Called on spawn and when settings change.
function ENT:Setup(o)
	if o.team ~= nil then
		self:SetQ3Team(o.team)
		self.enemy = nil
		self.grudge = {}
		Q3NPC.SetModClass(self)
		Q3NPC.UpdateRelations(self)
	end
	if o.skill ~= nil then
		-- g_bot.c: a bot of skill 1 / 2 / 3 plays with a handicap of 50 / 70 / 90: that is its maximum
		-- health (it spawns with 25 more) and the percentage of its damage that others take
		local sk = tonumber(o.skill) or 4
		local h = (sk >= 1 and sk < 2) and 50 or (sk >= 2 and sk < 3) and 70 or (sk >= 3 and sk < 4) and 90 or 100
		if not Q3NPC.cv.skill_handicap:GetBool() then h = 100 end -- (the setting: no handicap)
		if self:Health() == self:GetMaxHealth() + 25 then self:SetHealth(h + 25) end -- (fresh from the spawn)
		self:SetMaxHealth(h)
		self.Handicap = h
		self.Skill = o.skill
		self:SetSkill(o.skill)
		self.char = Q3NPC.BuildCharacter(self.ProfileKey, o.skill)
	end
	local info = Q3NPC.PlayerModels[self:GetQ3Model()]
	local team = self:GetQ3Team()
	local skin = self.Profile.skin or "default"
	if team == Q3NPC.TEAM_RED and info.skins.red then skin = "red"
	elseif team == Q3NPC.TEAM_BLUE and info.skins.blue then skin = "blue" end
	if not info.skins[skin] then skin = "default" end
	self:SetQ3Skin(skin)
	self:UpdateRailColors()

	if o.weapon ~= nil then self.ExtraWeapon = o.weapon end
	-- behavior: "default" (Quake III AI), "crazy" (crazy gauntlet), "warrior" (never retreats)
	if o.crazy ~= nil and o.behavior == nil then o.behavior = o.crazy and "crazy" or "default" end
	if o.behavior ~= nil then
		local b = (o.behavior == "crazy" or o.behavior == "warrior") and o.behavior or "default"
		self.Behavior = b
		self.CrazyGauntlet = b == "crazy" or nil
		self.Warrior = b == "warrior" or nil
		o.crazy = self.CrazyGauntlet == true -- (re-arms the weapons below)
	end
	if o.hl2mode ~= nil then self.HL2Mode = o.hl2mode or nil end
	if o.movemode ~= nil then self:SetMoveMode(o.movemode) end
	if not self.inv or o.weapon ~= nil or o.crazy ~= nil then self:GiveStartingWeapons() end
end

---------------------------------------------------------------------------
-- inventory
---------------------------------------------------------------------------
function ENT:GiveStartingWeapons()
	-- "Gauntlet only": nothing but the gauntlet, and weapon / ammo pickups are off (q3npc_item CanPickup)
	if self:GauntletOnly() then
		self.inv = { weapons = { [1] = true }, ammo = {} }
		self.weapon = nil
		self:Q3SelectWeapon(1, true)
		return
	end
	self.inv = { weapons = { [1] = true, [2] = true }, ammo = { [2] = 100 } }
	if Q3NPC.cv.all_weapons:GetBool() then
		for i = 3, 9 do self:GiveWeapon(i, W[i].startAmmo) end
	end
	local extra = Q3NPC.WeaponByKey[self.ExtraWeapon or ""]
	if extra then self:GiveWeapon(extra.index, extra.startAmmo) end
	self.weapon = nil
	self:Q3SelectWeapon(self:BestWeapon(), true)
end

-- gauntlet only: the "Gauntlet only" weapon choice (normal behaviour) or Crazy gauntlet mode (which
-- also charges without fear, see ai.lua)
function ENT:GauntletOnly() return self.ExtraWeapon == Q3NPC.GAUNTLET_ONLY or self.CrazyGauntlet == true end

function ENT:GiveWeapon(i, ammo)
	self.inv.weapons[i] = true
	self:GiveAmmo(i, ammo or 0)
end

function ENT:GiveAmmo(i, n)
	self.inv.ammo[i] = math.min(Q3NPC.MAX_AMMO, (self.inv.ammo[i] or 0) + n)
end

function ENT:HasWeapon(i) return self.inv.weapons[i] == true end

function ENT:AmmoCount(i)
	if i == 1 or Q3NPC.cv.infinite_ammo:GetBool() then return 999 end
	return self.inv.ammo[i] or 0
end

function ENT:HasAmmo(i) return self:AmmoCount(i) > 0 end

function ENT:HasPowerup(k) return (self.powerups[k] or 0) > CurTime() end

local powerFlag = {}
for _, p in ipairs(Q3NPC.Powerups) do powerFlag[p.key] = p.flag end

function ENT:GivePowerup(k, dur)
	local t = math.max(self.powerups[k] or 0, CurTime()) + dur
	self.powerups[k] = t
	local flag = powerFlag[k]
	if flag then self["Set" .. flag](self, true) end
	if k == "haste" then self:UpdateSpeed() end
	-- flight: the navmesh walker can't fly, so it floats down slowly instead of falling
	if k == "flight" then self.loco:SetGravity(200 * S) end
end

-- clear the flags of powerups that ran out (called every second and on death)
function ENT:ExpirePowerups(all)
	local now = CurTime()
	for _, p in ipairs(Q3NPC.Powerups) do
		local on = self["Get" .. p.flag](self)
		if on and (all or (self.powerups[p.key] or 0) <= now) then
			self["Set" .. p.flag](self, false)
			if all then self.powerups[p.key] = nil end
			if p.key == "haste" then self:UpdateSpeed() end
			if p.key == "flight" then self.loco:SetGravity(800 * S) end
			if not all and p.key == "quad" then self:EmitSound(Q3NPC.Sound("items/wearoff.wav"), 70) end
		end
	end
end

-- holdable items (bg_misc HI_TELEPORTER / HI_MEDKIT), used with trap_EA_Use
function ENT:UseHoldable()
	local h = self:GetHoldable()
	if h == "" then return end
	self:SetHoldable("")
	if h == "medkit" then
		self:SetHealth(self:GetMaxHealth() + 25)
		self:EmitSound(Q3NPC.Sound("items/use_medkit.wav"), 80)
	elseif h == "teleporter" then
		Q3NPC.TeleportEntity(self)
		self.teleport_time = CurTime()
	end
end

function ENT:GetArmor() return self:GetQ3Armor() end

---------------------------------------------------------------------------
-- animation helpers
---------------------------------------------------------------------------
function ENT:SetLegs(anim, force)
	if force or self:GetLegsAnim() ~= anim then
		self:SetLegsAnim(anim)
		self:SetLegsAnimTime(CurTime())
	end
end

function ENT:SetTorso(anim, force)
	if force or self:GetTorsoAnim() ~= anim then
		self:SetTorsoAnim(anim)
		self:SetTorsoAnimTime(CurTime())
	end
end

function ENT:StandAnim()
	return self.weapon == Q3NPC.WP_GAUNTLET and A.TORSO_STAND2 or A.TORSO_STAND
end

function ENT:PlaySound(path, level)
	self:EmitSound(Q3NPC.Sound(path), level or 80, 100, 1, CHAN_AUTO)
end

-- (a model without that sound, like Crash's taunt: the default model's, as Quake III falls back to it)
local voiceExists = {}
function ENT:PlayVoice(name)
	local path = Q3NPC.Sound(self.SoundDir .. name .. ".wav")
	local ok = voiceExists[path]
	if ok == nil then ok = file.Exists("sound/" .. path, "GAME") voiceExists[path] = ok end
	if not ok then path = Q3NPC.Sound("player/sarge/" .. name .. ".wav") end
	self:EmitSound(path, 85, 100, 1, CHAN_VOICE)
end

---------------------------------------------------------------------------
-- weapons (bg_pmove.c PM_Weapon)
---------------------------------------------------------------------------
-- movement mode from the Bot Commander: nil (its own choice), "run", "walk", "crouch", "walkcrouch".
-- Walking is Q3's walk key (64 / 127 of full speed), crouching pm_duckScale 0.25 with the crouch hull
-- (maxs z 16 instead of 32) and view height (12 instead of 26) and the crouch animations.
local WALKSCALE, DUCKSCALE = 64 / 127, 0.25
local CROUCH_MAXS = Vector(16, 16, 40 * S) -- (24 + 16 above the feet)
local CROUCH_VIEW_Z = (24 + 12) * S
function ENT:Crouched() local m = self.MoveMode return m == "crouch" or m == "walkcrouch" or self.duck == true end
function ENT:Walking() local m = self.MoveMode return m == "walk" or m == "walkcrouch" end
function ENT:UpdateSpeed()
	local v = 320 * S
	if self:HasPowerup("haste") then v = v * 1.3 end
	local full = v -- (ps->speed: the clamps below are fractions of it)
	if self:Walking() then v = v * WALKSCALE end
	-- (EA_Move's speed: a route step that asks for less than the full 400; ducked, PM_WalkMove clamps
	-- whatever is asked to a quarter of the full speed)
	local f = self.speedF or 1
	v = v * f
	-- PM_WalkMove's clamps (bg_pmove.c 752-767): ducked a quarter of the full speed (walking ducked too: 80,
	-- not a quarter of the walk), wading (water level 1 on the ground: 1 - 0.5 x 1/3 of it, 267)
	if self:Crouched() then v = math.min(v, full * DUCKSCALE) end
	if (self.q3WaterLevel or 0) == 1 then v = math.min(v, full * (1 - 0.5 / 3)) end
	self.loco:SetDesiredSpeed(v)
end
-- the engine multiplies collision bounds by the model scale, and the hit model is scaled to the Q3
-- body's height: undo that so the movement box is exactly Quake III's (32 x 32 x 56, x SCALE)
function ENT:SetHull(mins, maxs)
	local sc = self:GetModelScale()
	if not sc or sc <= 0 then sc = 1 end
	self:SetCollisionBounds(mins / sc, maxs / sc)
end

-- ducking for a moment on its own (EA_Crouch: BotAttackMove's crouch, a crouch reachability), whatever
-- the movement mode: the crouch hull, speed, view height and animations
function ENT:SetDuck(on)
	on = on and true or nil
	if self.duck == on then return end
	if self.MoveMode == "crouch" or self.MoveMode == "walkcrouch" then self.duck = on return end -- (crouched already)
	if not on then
		-- (no standing up under something low)
		local p = self:GetPos()
		local tr = util.TraceHull({ start = p, endpos = p, mins = Q3NPC.HULL_MINS, maxs = Q3NPC.HULL_MAXS, filter = self, mask = MASK_NPCSOLID })
		if tr.StartSolid then return end
	end
	self.duck = on
	self:SetNW2String("Q3MoveMode", on and (self:Walking() and "walkcrouch" or "crouch") or (self.MoveMode or ""))
	self:UpdateSpeed()
	if not self:GetDead() then
		self:SetHull(Q3NPC.HULL_MINS, on and CROUCH_MAXS or Q3NPC.HULL_MAXS)
		self:SetHitPose(on or false)
	end
end

function ENT:SetMoveMode(mode)
	if mode == "default" or mode == "" then mode = nil end
	self.MoveMode = mode
	self:SetNW2String("Q3MoveMode", mode or "")
	self:UpdateSpeed()
	if not self:GetDead() then
		self:SetHull(Q3NPC.HULL_MINS, self:Crouched() and CROUCH_MAXS or Q3NPC.HULL_MAXS)
		self:SetHitPose(self:Crouched())
	end
end

---------------------------------------------------------------------------
-- Quake III liquids (bg_pmove.c PM_SetWaterLevel / PM_WaterEvents, g_active.c P_WorldEffects,
-- ai_dmq3.c BotCheckAir / BotGoForAir) on a Quake III map loaded by the map pack
---------------------------------------------------------------------------
local CONTENTS_LAVA, CONTENTS_SLIME = 8, 16
local function liquidWorld()
	if not (Q3MAP and Q3MAP.WaterLevel and Q3MAP.IsLoaded and Q3MAP.IsLoaded()) then return nil end
	return Q3MAP.World
end

-- swimming: no gravity (PM_WaterMove's slide move has none), Q3's swim speed (pm_swimScale 0.5)
function ENT:SetSwimming(on)
	if (self.swimming or false) == on then return end
	self.swimming = on or nil
	if on then
		self.loco:SetGravity(0)
		self.loco:SetDesiredSpeed(320 * S * 0.5)
	else
		self.loco:SetGravity(self:HasPowerup("flight") and 200 * S or 800 * S)
		self:UpdateSpeed()
	end
end

function ENT:WaterThink(now)
	local world = liquidWorld()
	local level, kind = 0, 0
	if world then level, kind = Q3MAP.WaterLevel(world, self:GetPos()) end
	local old = self.q3WaterLevel or 0
	self.q3WaterLevel, self.q3WaterType = level, kind
	if (old == 1) ~= (level == 1) and not self.swimming then self:UpdateSpeed() end -- (the wading clamp)
	-- PM_WaterEvents: in, out, under, and the gasp coming back up
	if old == 0 and level ~= 0 then self:EmitSound(Q3NPC.Sound("player/watr_in.wav"), 75) end
	if old ~= 0 and level == 0 then self:EmitSound(Q3NPC.Sound("player/watr_out.wav"), 75) end
	if old ~= 3 and level == 3 then self:EmitSound(Q3NPC.Sound("player/watr_un.wav"), 75) end
	if old == 3 and level ~= 3 then self:PlayVoice("gasp") end
	if level == 0 and not self.swimming then self.airGoal = nil return end

	local suit = self:HasPowerup("battlesuit")
	-- drowning: 12 s of air, then 2 more damage every second (4, 6, ... 15 at most), armor no help
	if level == 3 then
		if suit then self.airOutTime = now + 10 end
		self.airOutTime = self.airOutTime or (now + 12)
		if self.airOutTime < now then
			self.airOutTime = self.airOutTime + 1
			if self:Health() > 0 then
				self.drownDamage = math.min((self.drownDamage or 2) + 2, 15)
				self.nextPain = now + 0.2 -- (no normal pain sound)
				local d = DamageInfo()
				d:SetDamage(self.drownDamage)
				d:SetDamageType(DMG_DROWN)
				d:SetAttacker(game.GetWorld())
				d:SetInflictor(game.GetWorld())
				self:TakeDamageInfo(d)
			end
		end
	else
		self.airOutTime = now + 12
		self.drownDamage = 2
	end
	-- lava and slime: 30 / 10 damage per water level, at the pain sound's pace (700 ms)
	if level > 0 and bit.band(kind, CONTENTS_LAVA + CONTENTS_SLIME) ~= 0 and self:Health() > 0 and now >= (self.nextPain or 0) then
		if suit then
			if (self.q3suitSound or 0) < now then
				self.q3suitSound = now + 0.5
				self:EmitSound(Q3NPC.Sound("items/protect3.wav"), 75)
			end
		else
			local d = DamageInfo()
			d:SetDamage(bit.band(kind, CONTENTS_LAVA) ~= 0 and 30 * level or 10 * level)
			d:SetDamageType(bit.band(kind, CONTENTS_LAVA) ~= 0 and DMG_BURN or DMG_ACID)
			d:SetAttacker(game.GetWorld())
			d:SetInflictor(game.GetWorld())
			self:TakeDamageInfo(d)
		end
	end
	-- BotCheckAir / BotGoForAir: 6 s with the head under water, swim up for air
	self.lastAirTime = self.lastAirTime or now -- (spawned under water: counting from then)
	if level < 3 or suit then
		self.lastAirTime, self.airGoal = now, nil
	elseif now - (self.lastAirTime or now) > 6 and now >= (self.airGoalT or 0) and world then
		self.airGoalT = now + 1
		local pos = self:GetPos()
		-- (BotGetAirGoal: the surface above, not through a ceiling; without one BotGoForAir takes a dry item)
		self.airGoal = self.BotGetAirGoal and self:BotGetAirGoal() or nil
	end
end

function ENT:EyePosQ3()
	if self:Crouched() then return self:GetPos() + Vector(0, 0, CROUCH_VIEW_Z) end
	return self:GetPos() + Vector(0, 0, Q3NPC.VIEW_Z)
end
-- EyePosQ3 written into `out` (the same float sums, one new vector fewer... two: for the AI's sight checks)
local eyeOff = Vector()
function ENT:EyePosQ3Into(out)
	eyeOff:SetUnpacked(0, 0, self:Crouched() and CROUCH_VIEW_Z or Q3NPC.VIEW_Z)
	out:Set(self:GetPos())
	out:Add(eyeOff)
	return out
end

function ENT:MuzzlePoint()
	local aim = self.view:Forward()
	return self:EyePosQ3() + aim * 14 * S, aim
end

function ENT:Q3SelectWeapon(i, instant)
	if not i or i == self.weapon or self.switchTo == i then return end
	self:StopFiringSounds()
	if instant or not self.weapon then
		self.weapon = i
		self.switchTo = nil
		self:SetWeaponNum(i)
		self.weaponState = "ready"
		return
	end
	self.switchTo = i
	self.weaponchange_time = CurTime()
	if CurTime() < (self.nextFire or 0) then
		-- (still in the fire time of the shot before: the change starts when that is over)
		self.weaponState = "waiting"
		self.weaponTime = self.nextFire
		return
	end
	self.weaponState = "dropping"
	self.weaponTime = CurTime() + 0.2
	self:SetTorso(A.TORSO_DROP, true)
end

function ENT:StopFiringSounds()
	if self.loopSound then
		self.loopSound:Stop()
		self.loopSound = nil
	end
	self:SetFiring(false)
end

function ENT:WeaponThink()
	local now = CurTime()
	if self.weaponState == "waiting" and now >= self.weaponTime then
		self.weaponState = "dropping"
		self.weaponTime = now + 0.2
		self:SetTorso(A.TORSO_DROP, true)
	elseif self.weaponState == "dropping" and now >= self.weaponTime then
		self.weapon = self.switchTo
		self.switchTo = nil
		self:SetWeaponNum(self.weapon)
		self.weaponState = "raising"
		self.weaponTime = now + 0.25
		self:SetTorso(A.TORSO_RAISE, true)
		self:EmitSound(Q3NPC.Sound("weapons/change.wav"), 70)
	elseif self.weaponState == "raising" and now >= self.weaponTime then
		self.weaponState = "ready"
		self:SetTorso(self:StandAnim(), true)
	end

	local w = W[self.weapon]
	if not w then return end
	local attacking = self.attackButton and self.weaponState == "ready"
	if not attacking then
		if self:GetFiring() then self:StopFiringSounds() end
		local ta = self:GetTorsoAnim()
		if now >= self.nextFire and (ta == A.TORSO_ATTACK or ta == A.TORSO_ATTACK2) and now - self:GetTorsoAnimTime() > 0.4 then
			self:SetTorso(self:StandAnim())
		end
		return
	end
	if now < self.nextFire then return end
	if not self:HasAmmo(self.weapon) then
		self:EmitSound(Q3NPC.Sound("weapons/noammo.wav"), 70)
		self.nextFire = now + 0.5
		self:Q3SelectWeapon(self:BestWeapon())
		return
	end

	local muzzle, aim = self:MuzzlePoint()
	local fired = true
	if w.melee then
		fired = Q3NPC.FireGauntlet(self, muzzle, aim, w)
	elseif w.rail then
		Q3NPC.FireRail(self, muzzle, aim, w, self.RailColor, self.RailColor2)
	elseif w.hitscan then
		Q3NPC.FireBullets(self, muzzle, aim, w, w.pellets or 1, w.key == "machinegun")
	elseif w.beam then
		Q3NPC.FireLightning(self, muzzle, aim, w)
	elseif w.projectile then
		Q3NPC.FireMissile(self, w, muzzle, aim)
	end

	local wasFiring = self:GetFiring()
	self:SetFiring(true)
	if w.sounds.firing and not self.loopSound then
		self.loopSound = CreateSound(self, Q3NPC.Sound(w.sounds.firing))
		self.loopSound:PlayEx(0.8, 100)
	end

	if fired then
		local haste = self:HasPowerup("haste") and 1 / 1.3 or 1
		self.nextFire = now + w.fireTime * haste
		self:SetFlashTime(now)
		self.lastShotTime = now
		local snd = w.sounds.fire
		if istable(snd) then snd = snd[math.random(#snd)] end
		if snd and not (w.beam and wasFiring) then self:EmitSound(Q3NPC.Sound(snd), 90, 100, 1, CHAN_WEAPON) end
		if self:HasPowerup("quad") then self:EmitSound(Q3NPC.Sound("items/damage3.wav"), 80, 100, 1, CHAN_ITEM) end
		self:SetTorso(w.melee and A.TORSO_ATTACK2 or A.TORSO_ATTACK, true)
		if self.weapon ~= 1 and not Q3NPC.cv.infinite_ammo:GetBool() then
			self.inv.ammo[self.weapon] = math.max(0, (self.inv.ammo[self.weapon] or 0) - 1)
		end
	else
		self.nextFire = now + 0.05 -- gauntlet keeps probing for contact
	end
end

---------------------------------------------------------------------------
-- legs animation (PM_Footsteps / PM_GroundTrace)
---------------------------------------------------------------------------
local function angleDiff(a, b)
	local d = (a - b) % 360
	if d > 180 then d = d - 360 end
	return d
end

function ENT:MovingBackward(vel)
	if vel:Length2DSqr() < 400 then return false end
	return math.abs(angleDiff(vel:Angle().y, self.view.y)) > 112.5
end

function ENT:AnimThink()
	local now = CurTime()
	local onGround = self.loco:IsOnGround()
	local vel = self.loco:GetVelocity()
	local speed = vel:Length2D()
	local back = self:MovingBackward(vel)
	if not onGround and (self.q3WaterLevel or 0) > 1 then
		-- PM_Footsteps: off the ground in water deeper than the waist, the swim cycle (no fall, no landing)
		self.inAir, self.fallSpeed, self.lastAirZ, self.fallApex = false, 0, nil, nil
		self:SetLegs(A.LEGS_SWIM)
	elseif not onGround then
		if not self.inAir then
			self.inAir = true
			self.airStartZ = self:GetPos().z
			self.fallSpeed = 0
			self.screamed = false
			self:SetLegs(back and A.LEGS_JUMPB or A.LEGS_JUMP, true)
		end
		-- fastest downward speed of this fall, in Q3 units (the landing frame's velocity is already 0),
		-- and where / how fast it was last seen airborne (for the exact impact speed on landing)
		self.fallSpeed = math.max(self.fallSpeed or 0, -vel.z / S)
		self.lastAirZ, self.lastAirVz = self:GetPos().z, vel.z
		-- where this fall began (rising: the apex still to come, from v^2 / 2g; the first sample of a
		-- drop: extrapolated back up to rest), so the impact speed is Quake III's for the height fallen
		local g = self.loco:GetGravity()
		if g > 0 and (not self.fallApex or vel.z > 0) then self.fallApex = self.lastAirZ + vel.z * vel.z / (2 * g) end
		self:FallScream(vel)
	else
		if self.inAir then
			self.inAir = false
			self:SetLegs(back and A.LEGS_LANDB or A.LEGS_LAND, true)
			self.landUntil = now + 0.3
			-- PM_CrashLand: the speed at impact, from the last airborne speed and the height still
			-- fallen since (v^2 = v0^2 + 2 g d)
			if self.lastAirZ then
				local d = math.max(0, self.lastAirZ - self:GetPos().z)
				local v0 = math.min(0, self.lastAirVz or 0)
				local v = math.sqrt(v0 * v0 + 2 * self.loco:GetGravity() * d) / S
				local g = self.loco:GetGravity()
				if self.fallApex and g > 0 then
					-- PM_CrashLand: the speed at impact from the height fallen (the engine's own fall may run slower)
					self.fallSpeed = math.sqrt(2 * g * math.max(0, self.fallApex - self:GetPos().z)) / S
				elseif v0 < 0 or d > 0 then self.fallSpeed = v end
				self.lastAirZ = nil
				self.fallApex = nil
			end
			self:CrashLand()
		end
		if now >= (self.landUntil or 0) then
			if self:Crouched() then
				self:SetLegs(speed > 20 and A.LEGS_WALKCR or A.LEGS_IDLECR)
			elseif speed > 20 then
				-- PM_Footsteps: under walking speed (or told to walk) the walk cycle, else the run
				local walk = self:Walking() or (self.MoveMode ~= "run" and speed < 160 * S)
				self:SetLegs(back and A.LEGS_BACK or (walk and A.LEGS_WALK or A.LEGS_RUN))
			else
				self:SetLegs(A.LEGS_IDLE)
			end
		end
		-- PM_Footsteps in water (bobCycle crossings: run 0.4 / walk 0.3 / duck 0.5 per ms of 128): level 1 and 2 on
		-- the ground splash (EV_FOOTSPLASH / EV_SWIM: footsteps/splash1-4), walking and ducked too; level 3 silent
		local wl = self.q3WaterLevel or 0
		if wl > 0 then
			if wl < 3 and speed > 5 * S and now >= (self.nextStep or 0) then
				self.nextStep = now + (self:Crouched() and 0.256 or self:Walking() and 0.427 or Q3NPC.FOOTSTEP.interval)
				self:EmitSound(Q3NPC.Sound("player/footsteps/splash" .. math.random(1, 4) .. ".wav"), Q3NPC.FOOTSTEP.level, 100, Q3NPC.FOOTSTEP.volume, CHAN_BODY)
			end
		-- footsteps while running
		elseif speed > 200 * S and not self:Walking() and not self:Crouched() and now >= (self.nextStep or 0) then
			self.nextStep = now + Q3NPC.FOOTSTEP.interval
			self:EmitSound(Q3NPC.Sound("player/footsteps/" .. self.FootstepSound .. math.random(1, 4) .. ".wav"), Q3NPC.FOOTSTEP.level, 100, Q3NPC.FOOTSTEP.volume, CHAN_BODY)
		end
	end
end

-- dropped from high up: the character's falling scream (*falling1.wav), once per fall, as soon as
-- it is dropping fast with no ground within FALL_SCREAM_DEPTH below.
-- This is the addon's own trigger, for maps that aren't Quake III maps. A Quake III map has its own: the
-- "*falling1.wav" speakers behind its pits (Q3NPC.CharacterSound, used by the map pack), so a hop down from a
-- trap door to a lower platform is silent there, as in Quake III.
local FALL_SCREAM_SPEED, FALL_SCREAM_DEPTH = 300, 400
function ENT:FallScream(vel)
	if self.screamed or -vel.z / S < FALL_SCREAM_SPEED or self:HasPowerup("flight") then return end
	if Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() then return end
	if (self.nextScreamTrace or 0) > CurTime() then return end
	self.nextScreamTrace = CurTime() + 0.1
	local p = self:GetPos()
	local tr = util.TraceLine(Q3NPC.WorldTr({ start = p, endpos = p - Vector(0, 0, FALL_SCREAM_DEPTH * S), mask = MASK_PLAYERSOLID_BRUSHONLY }))
	if tr.Hit then return end
	self.screamed = true
	if self.GetHoldable and self:GetHoldable() == "teleporter" then self:UseHoldable() end
	self.screamSound = Q3NPC.Sound(self.SoundDir .. "falling1.wav")
	self.screamEnd = CurTime() + SoundDuration(self.screamSound)
	self:EmitSound(self.screamSound, 90, 100, 1, CHAN_VOICE)
end

-- PM_CrashLand + ClientEvents: delta = impact speed^2 * 0.0001 (Q3 units). Far (> 60): *fall1 and
-- 10 damage; medium (> 40): *pain100_1 and 5 damage; short (> 7): the land sound
function ENT:CrashLand()
	local v = self.fallSpeed or 0
	self.fallSpeed = 0
	if self.screamSound then
		self:StopSound(self.screamSound)
		self.screamSound = nil
	end
	local delta = v * v * 0.0001
	-- landing in water softens it (feet wet: half, waist deep: a quarter, under water: nothing)
	-- (ducking while falling doubles it, before the water lowers it: PM_CrashLand)
	if self:Crouched() then delta = delta * 2 end
	local wl = math.max(self:WaterLevel(), self.q3WaterLevel or 0)
	if wl == 1 then delta = delta * 0.5 elseif wl == 2 then delta = delta * 0.25 elseif wl >= 3 then delta = 0 end
	self.q3lastFallDelta = delta -- (read by the autotest)
	if delta > 40 and not self:HasPowerup("flight") then
		local far = delta > 60
		self:PlayVoice(far and "fall1" or "pain100_1")
		local dmg = DamageInfo()
		dmg:SetDamage(far and 10 or 5)
		dmg:SetDamageType(DMG_FALL)
		dmg:SetAttacker(game.GetWorld())
		dmg:SetInflictor(game.GetWorld())
		self.nextPain = CurTime() + 0.2 -- the fall sound stands in for the pain sound (painTime)
		self:TakeDamageInfo(dmg)
	elseif delta > 7 then
		self:EmitSound(Q3NPC.Sound("player/land1.wav"), 70)
	end
end

-- the stand-in's pose is set by SetHitPose and never animates (playback rate 0); its bones are set up
-- again every tick so its hitboxes follow the moving bot (an unanimated model's bone cache otherwise
-- went stale and shots at a running bot missed)
-- the body's yaw, never set with SetAngles (nor FaceTowards against the locomotion's own facing):
-- on a server with clients (multiplayer, a listen server) SetAngles on a NextBot resets the client's
-- interpolation of its position, and bots stuttered and snapped about on screen (29% of frames stalled
-- or jumped, 5% without it). Single player has no interpolation, so it never showed there.
-- (Q3NPC.Debug.noFaceYaw: the autotest's A/B switch)
-- So the entity keeps the locomotion's own facing, and where the bot looks goes to the clients as a
-- networked value (ViewYaw) that the drawn model uses.
function ENT:FaceYaw(y)
	if Q3NPC.Debug and Q3NPC.Debug.noFaceYaw then return end
	if self.q3faceYaw and math.abs(math.AngleDifference(self.q3faceYaw, y)) < 0.5 then return end
	self.q3faceYaw = y
	self:SetViewYaw(y)
end

function ENT:BodyUpdate()
	-- (no bone read here: the server builds the skeleton lazily on the first trace after this tick's
	-- move; forcing it now would cache the pre-move pose and the hitboxes would trail a moving bot)
	self:FrameAdvance()
end

-- the hit pose of the stand-in model: standing, crouched, or (dead) a low heap like the corpse box
local HIT_SEQ = { stand = "idle_all_01", crouch = "cidle_all" }
function ENT:SetHitPose(crouch)
	local seq = self:LookupSequence(crouch and HIT_SEQ.crouch or HIT_SEQ.stand)
	if seq and seq >= 0 then
		self:ResetSequence(seq)
		self:SetPlaybackRate(0)
		self:SetCycle(0)
	end
end

-- room to jump here (and, going somewhere, at the top of the jump just ahead)? No jumping into a
-- ceiling, a door frame's top or a low overhang: that wedged bots in doorways
function ENT:CanJump(dir)
	local p = self:GetPos()
	local mins, maxs = self:GetCollisionBounds()
	local up = Vector(0, 0, 46 * S)
	local tr = util.TraceHull({ start = p + Vector(0, 0, 2), endpos = p + up, mins = mins, maxs = maxs, filter = self, mask = MASK_NPCSOLID })
	if tr.Hit then return false end
	if dir and dir:LengthSqr() > 0 then
		local d = Vector(dir.x, dir.y, 0):GetNormalized() * 32
		local high = util.TraceHull({ start = p + up, endpos = p + up + d, mins = mins, maxs = maxs, filter = self, mask = MASK_NPCSOLID })
		local low = util.TraceHull({ start = p + Vector(0, 0, 20), endpos = p + Vector(0, 0, 20) + d, mins = mins, maxs = maxs - Vector(0, 0, 20), filter = self, mask = MASK_NPCSOLID })
		-- blocked up high but open at the feet (a door frame / overhang): walk, don't jump
		if high.Hit and not low.Hit then return false end
	end
	return true
end

function ENT:DoJump(dir, predicted)
	-- crouching: no jumps (PM_CheckJump needs upmove >= 10)
	if self:Crouched() or not self.loco:IsOnGround() or CurTime() < (self.nextJump or 0) then return end
	if not self:CanJump(dir or self.loco:GetVelocity()) then return end
	-- never a jump that carries it over the edge of a drop that would hurt
	-- (a jump BotWalkInDirection played out is known to land safely, even across a gap)
	if not predicted and self.LedgeAhead and self:LedgeAhead(dir or self.loco:GetVelocity(), self.loco:GetDeathDropHeight()) then return end
	local now = CurTime()
	-- jumping again and again on the same spot (a ledge or a block it cannot get over): after 5 jumps within 6 s and
	-- 48 units of where the run began, give the goal up (and avoid the item), plan again and stop jumping for 3 s
	local p = self:GetPos()
	if not self.jumpRunPos or now - (self.jumpRunT or 0) > 6 or p:DistToSqr(self.jumpRunPos) > 48 * 48 * Q3NPC.SCALE * Q3NPC.SCALE then
		self.jumpRunPos, self.jumpRunT, self.jumpRunN = p, now, 0
	end
	self.jumpRunN = self.jumpRunN + 1
	if self.jumpRunN > 5 then
		local g = self.ltg
		if istable(g) and IsValid(g.item) and self.avoid then self.avoid[g.item] = now + 15 end
		self.ltg, self.stallPos, self.pathGoal, self.padVia, self.jumpFlight = nil, nil, nil, nil, nil
		self.pathRecompute = 0
		self.jumpRunPos, self.nextJump = nil, now + 3
		return
	end
	self.nextJump = now + 0.6
	self.loco:Jump()
	self:PlayVoice("jump1")
	return true
end

-- inside solid geometry (or another body)? move to the nearest free spot around
function ENT:Unembed()
	local p = self:GetPos()
	local mins, maxs = self:GetCollisionBounds()
	local function free(q)
		-- (world geometry only: bots standing close together aren't "embedded" in each other)
		local tr = util.TraceHull(Q3NPC.WorldTr({ start = q, endpos = q, mins = mins, maxs = maxs, filter = self, mask = MASK_NPCSOLID_BRUSHONLY }))
		return not tr.StartSolid and not tr.AllSolid
	end
	if free(p) then return false end
	-- (a hair first: walking into a Quake III map's brush, the physics contact margin lets the hull
	-- sink in a fraction of a unit, and from there every move starts solid)
	for _, r in ipairs({ 2, 4, 8, 16, 32, 48, 72 }) do
		for a = 0, 315, 45 do
			local rad = math.rad(a)
			for _, dz in ipairs({ 0, 12, 24 }) do
				local q = p + Vector(math.cos(rad) * r, math.sin(rad) * r, dz)
				if free(q) then
					self.unembedCount = (self.unembedCount or 0) + 1
					self:SetPos(q)
					self.loco:SetVelocity(Vector())
					return true
				end
			end
		end
	end
	return false
end

-- Q3 knockback (PMF_TIME_KNOCKBACK: no ground friction for a moment): on the ground the walker's
-- braking would stop a shove at once, so a real push lifts the bot a little and it slides / flies
function ENT:AddKnockback(v)
	if (self.noKnockUntil or 0) > CurTime() then return end -- (its own rocket jump: the launch is planned)
	self.jumpFlight = nil -- (a hit ends a planned jump's flight: the push takes over)
	local vel = self.loco:GetVelocity() + v
	-- a NextBot on the ground only slides if it leaves the ground: big pushes (rockets, a close
	-- shotgun, the gauntlet) lift it a little; small steady ones (lightning gun 40 u/s a hit, machine
	-- gun) just nudge it, or it hopped 20 times a second under the lightning gun
	if self.loco:IsOnGround() and (v:Length2D() > 150 * S or v.z > 100 * S) then
		vel.z = math.max(vel.z, 60 * S)
		self.loco:Jump()
	end
	self.loco:SetVelocity(vel)
end

---------------------------------------------------------------------------
-- think
---------------------------------------------------------------------------
local pickLo, pickHi, PICK_PAD = Vector(), Vector(), Vector(8, 8, 8)
function ENT:Think()
	local now = CurTime()
	if self:GetDead() then
		self:DeadThink(now)
		self:NextThink(now)
		return true
	end
	-- wedged inside geometry (a door frame after a jump, a prop dropped on it): out, twice a second
	if now >= (self.nextEmbedCheck or 0) then
		self.nextEmbedCheck = now + 0.5
		-- (not moving: slow, or trying to move but in the same spot as half a second ago)
		local p = self:GetPos()
		if self.loco:GetVelocity():LengthSqr() < 100 or (self.embedPos and p:DistToSqr(self.embedPos) < 1) then self:Unembed() end
		self.embedPos = p
	end
	-- Quake III liquids on a loaded Quake III map (water, lava, slime): 20 times a second, like a
	-- bot's server frames
	if now >= (self.nextWaterThink or 0) then
		self.nextWaterThink = now + 0.05
		self:WaterThink(now)
	end
	-- health at or below 0 but still standing: damage that landed while the NextBot couldn't die yet
	-- (right after spawning) lowers health without the engine calling OnKilled. Die now.
	if self:Health() <= 0 then
		local d = DamageInfo()
		local last = self.q3lastHurt or {}
		d:SetDamage(1)
		d:SetDamageType(last.type or DMG_GENERIC)
		d:SetAttacker(IsValid(last.attacker) and last.attacker or game.GetWorld())
		d:SetInflictor(IsValid(last.inflictor) and last.inflictor or game.GetWorld())
		self:OnKilled(d)
		self:NextThink(now)
		return true
	end
	if now >= (self.nextViewThink or 0) then
		local dt = math.Clamp(now - (self.lastViewThink or (now - 0.05)), 0.01, 0.2)
		self.lastViewThink = now
		self.nextViewThink = now + 0.05
		self:ChangeViewAngles(dt)
	end
	self:FaceYaw(self.view.y)
	self:SetAimPitch(self.view.p)
	self:WeaponThink()
	self:AnimThink()

	if now >= (self.nextItemThink or 0) then
		self.nextItemThink = now + 0.1
		local mins, maxs = self:GetCollisionBounds()
		local p = self:GetPos()
		-- (the same sums, in place on two kept vectors)
		pickLo:Set(p) pickLo:Add(mins) pickLo:Sub(PICK_PAD)
		pickHi:Set(p) pickHi:Add(maxs) pickHi:Add(PICK_PAD)
		for _, e in ipairs(ents.FindInBox(pickLo, pickHi)) do
			if e.IsQ3Item then e:TryPickup(self) end
		end
	end

	if now >= (self.nextStatus or 0) then
		self.nextStatus = now + 1
		local hp, armor = self:Health(), self:GetQ3Armor()
		if self:HasPowerup("regen") then
			local mx = self:GetMaxHealth()
			local nh = hp
			if hp < mx then nh = math.min(math.floor(mx * 1.1), hp + 15) elseif hp < mx * 2 then nh = math.min(mx * 2, hp + 5) end
			if nh ~= hp then
				self:SetHealth(nh)
				self:EmitSound(Q3NPC.Sound("items/regen.wav"), 65)
			end
			elseif hp > self:GetMaxHealth() then
				self:SetHealth(hp - 1)
			end
			if not self:HasPowerup("regen") and armor > self:GetMaxHealth() then self:SetQ3Armor(armor - 1) end
		self:ExpirePowerups(false)
	end

	self:NextThink(now)
	return true
end

---------------------------------------------------------------------------
-- damage & death (g_combat.c)
---------------------------------------------------------------------------
function ENT:OnQ3Damaged(dmg)
	local now = CurTime()
	local attacker = dmg:GetAttacker()
	self.q3lastHurt = { attacker = attacker, inflictor = dmg:GetInflictor(), type = dmg:GetDamageType() }
	local amount = dmg:GetDamage()
	if IsValid(attacker) and attacker ~= self and not Q3NPC.IsAlly(self, attacker) then
		local veng = Q3NPC.CharFloat(self.char, "vengefulness", 0, 1)
		self.grudge[attacker] = now + 5 + 10 * veng
		self.lastAttacker = attacker
	end
	self.damagedTime = now
	if amount <= 0 then return end
	-- P_DamageFeedback: EV_PAIN (the pain sound and the head twitch, whose side flips each time) at most
	-- every 700 ms. Twitching on every hit made bots shake under the lightning gun's 20 hits a second.
	local hp = self:Health() - amount
	if hp > 0 and now >= (self.nextPain or 0) then
		self.nextPain = now + 0.7
		self:SetPainTime(now)
		self:SetPainDir(not self:GetPainDir())
		if (self.q3WaterLevel or 0) == 3 then
			-- CG_PainEvent: under water the gurgle, not the pain cry
			self:EmitSound(Q3NPC.Sound("player/gurp" .. math.random(1, 2) .. ".wav"), 85, 100, 1, CHAN_VOICE)
		else
			local s = hp < 25 and "pain25_1" or hp < 50 and "pain50_1" or hp < 75 and "pain75_1" or "pain100_1"
			self:PlayVoice(s)
		end
	end
end

function ENT:OnInjured(dmg)
end

function ENT:OnKilled(dmg)
	if self:GetDead() then return end
	hook.Run("OnNPCKilled", self, dmg:GetAttacker(), dmg:GetInflictor())
	self:Die(dmg)
end

function ENT:Die(dmg)
	local now = CurTime()
	self:SetDead(true)
	self:SetSwimming(false) -- (the body sinks with normal gravity)
	-- NPCs stop shooting the corpse. (Never by removing FL_OBJECT: the engine's list of objects NPCs look at
	-- only lets go of an entity that still has the flag when it's deleted. Without it a null entry stays in
	-- that list, and NPCs stop looking at the first null entry: no NPC would see any bot again.)
	for _, npc in ipairs(ents.FindByClass("npc_*")) do
		if npc.AddEntityRelationship and not npc.IsVJBaseSNPC then
			npc:AddEntityRelationship(self, D_NU, 99)
			if npc.GetEnemy and npc:GetEnemy() == self then npc:ClearEnemyMemory(self) npc:SetEnemy(NULL) end
		end
	end
	self.attackButton = false
	self:StopFiringSounds()
	self.deathTime = now
	self.corpseHealth = math.min(self:Health(), self.q3HealthAfter or self:Health())
	-- corpse box (Q3 shrinks maxs to -8); the stand-in crouches low, so the body can still be shot to gibs
	self:SetHitPose(true)
	self:SetModelScale(56 * S / 72 * 0.55)
	self:SetAimPitch(0) -- LookAtKiller: the body lies level, the head doesn't keep its aim pitch
	self:SetHull(Vector(-15, -15, 0) * S, Vector(15, 15, 16) * S)
	self:SetCollisionGroup(COLLISION_GROUP_WEAPON)

	-- BotChat_Death (AIEnter_Respawn), and the means of death the killer's BotChat_Kill uses
	if Q3NPC.BotChat_Death then Q3NPC.BotChat_Death(self, dmg) end
	local attacker = dmg:GetAttacker()
	if Q3NPC.IsBot(attacker) and attacker ~= self and attacker.OnKilledEnemy then
		attacker:OnKilledEnemy(self)
	end

	self:Q3DropWeapon()
	local left = {}
	for k, t in pairs(self.powerups) do
		if t > now then left[k] = t - now end
	end
	self:ExpirePowerups(true)
	self.powerups = {}
	self:SetHoldable("")
	Q3NPC.TossPowerups(self:GetPos(), self.view and self.view.y or self:GetAngles().y, left)
	if self.corpseHealth <= -40 then
		self:Gib(dmg)
	else
		local n = math.random(1, 3)
		local anim = A["BOTH_DEATH" .. n]
		self:SetLegs(anim, true)
		self:SetTorso(anim, true)
		self:PlayVoice((self.q3WaterLevel or 0) == 3 and "drown" or ("death" .. n)) -- (EV_DEATHx: *drown under water)
	end
	Q3NPC.ScheduleRespawn(self)
end

-- body_die: corpses keep taking damage and burst at GIB_HEALTH (-40)
function ENT:CorpseDamage(dmg)
	if self:GetGibbed() or self.sinking then return end
	self.corpseHealth = (self.corpseHealth or 0) - dmg:GetDamage()
	if self.corpseHealth <= -40 then self:Gib(dmg) end
end

function ENT:Gib(dmg)
	if self:GetGibbed() then return end
	self:SetGibbed(true)
	self:SetNotSolid(true)
	local force = dmg and dmg:GetDamageForce() or Vector()
	Q3NPC.FXGibs(self:GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z), force:GetNormalized() * math.min(force:Length() / 300, 400))
	-- (Quake III: a burst makes no death cry and the gib sound is on another channel, so a falling scream already
	-- playing (CHAN_VOICE) plays to its end: the body is only removed once it has)
	local wait = 0.5
	if self.screamSound and self.screamEnd then wait = math.max(wait, self.screamEnd - CurTime() + 0.1) end
	timer.Simple(wait, function() if IsValid(self) then self.naturalRemove = true self:Remove() end end)
end

-- Q3 drops the held weapon (anything better than the machinegun)
function ENT:Q3DropWeapon()
	local i = self.weapon
	if not i or i <= 2 or not self:HasAmmo(i) then return end
	local ent = ents.Create("q3npc_item_weapon_" .. W[i].key)
	if not IsValid(ent) then return end
	ent:SetPos(self:GetPos() + Vector(0, 0, 32 * S))
	ent.Dropped = true
	ent:Spawn()
	ent:Toss(VectorRand() * 100 + Vector(0, 0, 200))
end

-- a corpse keeps obeying the floor: it rides a moving platform (q3map_mover) and falls when nothing is under
-- it (the locomotion no longer steps a dead body, so a platform that left would strand it in the air).
-- Support is re-tested 5 times a second on plain floor, every tick on a mover; falling steps every tick.
local cSt, cEn, cTr = Vector(), Vector(), {}
local cQ = { start = cSt, endpos = cEn, output = cTr, mask = MASK_SOLID_BRUSHONLY }
function ENT:CorpseSupport(now)
	local p = self:GetPos()
	local vz = self.corpseVz
	if vz then
		-- falling
		local dt = math.Clamp(now - (self.corpseFallT or now - 0.015), 0.005, 0.1)
		self.corpseFallT = now
		vz = vz - 800 * S * dt
		local nz = p.z + vz * dt
		cSt:SetUnpacked(p.x, p.y, p.z + 2 * S)
		cEn:SetUnpacked(p.x, p.y, nz)
		cQ.mask, cQ.filter = MASK_SOLID_BRUSHONLY, nil
		util.TraceLine(Q3NPC.WorldTr(cQ))
		if cTr.Hit then
			nz = cTr.HitPos.z
			self.corpseVz, self.corpseFallT = nil, nil
			self.corpseNext = now + 0.2
		else
			self.corpseVz = vz
		end
		p.z = nz
		self:SetPos(p)
		return
	end
	local ride = self.corpseRide
	if not ride and now < (self.corpseNext or 0) then return end
	self.corpseNext = now + 0.2
	cSt:SetUnpacked(p.x, p.y, p.z + 4 * S)
	cEn:SetUnpacked(p.x, p.y, p.z - 6 * S)
	cQ.mask, cQ.filter = MASK_SOLID_BRUSHONLY, nil
	util.TraceLine(Q3NPC.WorldTr(cQ))
	if cTr.Hit then
		local e = cTr.Entity
		if IsValid(e) and e:GetClass() == "q3map_mover" then
			local mp = e:GetPos()
			if ride == e and self.corpseRideAt then
				local d = mp - self.corpseRideAt
				if d.x ~= 0 or d.y ~= 0 or d.z ~= 0 then self:SetPos(p + d) end
			end
			self.corpseRide, self.corpseRideAt = e, mp
		else
			self.corpseRide, self.corpseRideAt = nil, nil
		end
		return
	end
	self.corpseRide, self.corpseRideAt = nil, nil
	self.corpseVz, self.corpseFallT = 0, nil
end

function ENT:DeadThink(now)
	local corpse = Q3NPC.cv.corpse_time:GetFloat()
	local t = now - (self.deathTime or now)
	if t <= corpse and not self:GetGibbed() then self:CorpseSupport(now) end
	if t > corpse then
		if not self.sinking then
			self.sinking = true
			self.sinkStart = self:GetPos()
			self:SetNotSolid(true)
		end
		local d = (t - corpse) * 16 * S
		self:SetPos(self.sinkStart - Vector(0, 0, d))
		if d > 48 * S then self.naturalRemove = true self:Remove() end
	end
end

-- Player:IsBot() for other addons that call it on any attacker without checking IsPlayer first (G-Bots'
-- PlayerDeath hook errored on every player a Quake 3 bot killed). Not a player bot: false.
function ENT:IsBot() return false end

function ENT:OnRemove()
	-- the flag must be on when the entity is deleted, so the engine takes it off the NPCs' sensed-object list
	self:AddFlags(FL_OBJECT)
	self:StopFiringSounds()
	-- removed by undo / cleanup / remover (not by gibbing or sinking): no more respawns
	if not self.naturalRemove and self.Lineage then self.Lineage.cancelled = true end
end

-- the walker reports being stuck: get out of the snag instead of jumping into it. Embedded in
-- something: to the nearest free spot. Else step sideways / back (whichever is open) and re-plan;
-- a jump only when there's headroom and the block is low (a step, a crate).
function ENT:OnStuck()
	self.stuckCount = (self.stuckCount or 0) + 1
	if not self:Unembed() then
		local fwd = self.loco:GetVelocity()
		fwd.z = 0
		if fwd:LengthSqr() < 1 then fwd = self:GetForward() end
		fwd:Normalize()
		local side = fwd:Cross(Vector(0, 0, 1))
		local moved = false
		for _, d in ipairs({ (self.stuckCount % 2 == 0) and side or -side, (self.stuckCount % 2 == 0) and -side or side, -fwd }) do
			if self.MoveInDirection and self:MoveInDirection(d, false, true) then
				self.loco:Approach(self:GetPos() + d * 64, 1)
				moved = true
				break
			end
		end
		-- (stopped at a ledge: no jump off it)
		if not moved and not (self.LedgeAhead and self:LedgeAhead(fwd, self.loco:GetDeathDropHeight())) then self:DoJump(fwd) end
	end
	self.pathRecompute = 0 -- plan the route again from here
	if self.stuckCount > 3 then
		self.ltg = nil
		self.stuckCount = 0
	end
	self.loco:ClearStuck()
end

function ENT:OnUnStuck()
	self.stuckCount = 0
end
