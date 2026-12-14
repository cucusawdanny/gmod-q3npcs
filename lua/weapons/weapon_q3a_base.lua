-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

if CLIENT and jit and jit.off then jit.off(true, true) end -- no JIT for this file (client only): on 64-bit GMod (LuaJIT 2.1) its trace churn made the draw code allocate far more
-- Base for the Quake III player weapons. Concrete classes are registered in
-- lua/q3npc/sh_sweps.lua. Rendering uses the original MD3 weapon and hand models.
AddCSLuaFile()

SWEP.Base = "weapon_base"
SWEP.PrintName = "Quake III Weapon"
SWEP.Category = "Quake III Arena"
SWEP.Spawnable = false
SWEP.ViewModel = "models/weapons/c_arms.mdl"
SWEP.WorldModel = "models/weapons/w_smg1.mdl"
SWEP.UseHands = false
SWEP.ViewModelFOV = 90
SWEP.DrawAmmo = true
SWEP.DrawCrosshair = true
SWEP.AutoSwitchTo = false
SWEP.AutoSwitchFrom = false
SWEP.Weight = 5
SWEP.RenderGroup = RENDERGROUP_BOTH
SWEP.Q3Weapon = 2
SWEP.HoldType = "ar2"
SWEP.Primary = { ClipSize = -1, DefaultClip = -1, Automatic = true, Ammo = "none" }
SWEP.Secondary = { ClipSize = -1, DefaultClip = -1, Automatic = false, Ammo = "none" }

-- extra rotation for the third-person model on the hand attachment
SWEP.WorldAngOffset = Angle(0, 0, 0)
SWEP.WorldPosOffset = Vector(0, 0, 0)

function SWEP:SetupDataTables()
	self:NetworkVar("Float", 0, "FlashTime")
	self:NetworkVar("Float", 1, "DeployTime")
	self:NetworkVar("Float", 2, "LastAttack")
	self:NetworkVar("Bool", 0, "Firing")
end

function SWEP:Def()
	return Q3NPC.Weapons[self.Q3Weapon]
end

function SWEP:Initialize()
	self:SetHoldType(self.HoldType)
end

function SWEP:Deploy()
	self:SetHoldType(self.HoldType)
	self:SetDeployTime(CurTime())
	self:SetNextPrimaryFire(CurTime() + 0.25)
	self:SetFiring(false)
	if IsFirstTimePredicted() then self:EmitSound(Q3NPC.Sound("weapons/change.wav"), 60) end
	return true
end

function SWEP:Holster()
	self:StopLoop()
	self:SetFiring(false)
	return true
end

function SWEP:OnRemove() self:StopLoop() end
function SWEP:OwnerChanged() self:StopLoop() end

function SWEP:StopLoop()
	if self.loop then
		self.loop:Stop()
		self.loop = nil
	end
end

function SWEP:HasQ3Ammo()
	local w = self:Def()
	if not w.ammoName then return true end
	local owner = self:GetOwner()
	return IsValid(owner) and owner:GetAmmoCount(w.ammoName) > 0
end

function SWEP:PrimaryAttack()
	local owner = self:GetOwner()
	if not IsValid(owner) then return end
	local w = self:Def()
	local now = CurTime()
	if not self:HasQ3Ammo() then
		self:SetNextPrimaryFire(now + 0.5)
		if IsFirstTimePredicted() then self:EmitSound(Q3NPC.Sound("weapons/noammo.wav"), 70) end
		self:SetFiring(false)
		return
	end

	local fired = true
	if CLIENT and w.melee then
		-- predict the gauntlet like the server decides it (PM_Weapon: it only "fires" when it hits)
		local aim = owner:GetAimVector()
		local eye = owner:GetShootPos() + aim * 14 * Q3NPC.SCALE -- CalcMuzzlePoint
		local tr = util.TraceHull({ start = eye, endpos = eye + aim * w.range, filter = owner, mask = MASK_SHOT,
			mins = Vector(-4, -4, -4), maxs = Vector(4, 4, 4) })
		fired = IsValid(tr.Entity) and (tr.Entity:IsPlayer() or tr.Entity:IsNPC() or tr.Entity:IsNextBot() or tr.Entity:Health() > 0)
	end
	if SERVER then
		local aim = owner:GetAimVector()
		local eye = owner:GetShootPos()
		owner:LagCompensation(true)
		if w.melee then
			-- Weapon_Gauntlet: 32 units from the muzzle point, which is 14 in front of the eyes
			fired = Q3NPC.FireGauntlet(owner, eye + aim * 14 * Q3NPC.SCALE, aim, w)
		elseif w.rail then
			local c1, c2 = Q3NPC.PlayerRailColors(owner)
			Q3NPC.FireRail(owner, eye, aim, w, c1, c2)
		elseif w.hitscan then
			Q3NPC.FireBullets(owner, eye, aim, w, w.pellets or 1, w.key == "machinegun")
		elseif w.beam then
			Q3NPC.FireLightning(owner, eye, aim, w)
		elseif w.projectile then
			Q3NPC.FireMissile(owner, w, eye + aim * 14 * Q3NPC.SCALE, aim)
		end
		owner:LagCompensation(false)
		if (w.sounds.firing) and not self.loop then
			self.loop = CreateSound(self, Q3NPC.Sound(w.sounds.firing))
			self.loop:PlayEx(0.8, 100)
		end
	end

	local wasFiring = self:GetFiring()
	self:SetFiring(true)
	self:SetLastAttack(now)
	local haste = owner:GetNW2Float("Q3Haste", 0) > now and 1 / 1.3 or 1
	if not fired then
		self:SetNextPrimaryFire(now + 0.05)
		return
	end
	self:SetNextPrimaryFire(now + w.fireTime * haste)
	self:SetFlashTime(now)
	-- the lightning gun's beam is one long attack: restarting the gesture every 50 ms shook the arms
	if not (w.beam and wasFiring) then owner:SetAnimation(PLAYER_ATTACK1) end
	if w.ammoName then self:TakePrimaryAmmo(1) end
	if IsFirstTimePredicted() then
		local snd = w.sounds.fire
		if istable(snd) then snd = snd[math.random(#snd)] end
		if snd and not (w.beam and wasFiring) then self:EmitSound(Q3NPC.Sound(snd), 90, 100, 1, CHAN_WEAPON) end
		if owner:GetNW2Float("Q3Quad", 0) > now then self:EmitSound(Q3NPC.Sound("items/damage3.wav"), 80, 100, 1, CHAN_ITEM) end
	end
end

function SWEP:SecondaryAttack() end
-- Q3 weapons never reload: Reload uses the holdable item (teleporter / medkit), like +button2
function SWEP:Reload()
	if CLIENT or not IsFirstTimePredicted() then return end
	local owner = self:GetOwner()
	if not IsValid(owner) or (owner.q3useNext or 0) > CurTime() then return end
	owner.q3useNext = CurTime() + 0.5
	Q3NPC.PlayerUseHoldable(owner)
end

function SWEP:Think()
	local owner = self:GetOwner()
	if not IsValid(owner) then return end
	local w = self:Def()
	-- share the owner's railgun colour so everyone sees the right glow on this gun
	if SERVER and owner:IsPlayer() and (self.q3colorCheck or 0) < CurTime() then
		self.q3colorCheck = CurTime() + 0.5
		local c1 = Q3NPC.PlayerRailColors(owner)
		owner:SetNW2Vector("Q3Color1", Vector(c1.r, c1.g, c1.b) / 255)
	end
	if self:GetFiring() and (not owner:KeyDown(IN_ATTACK) or CurTime() - self:GetLastAttack() > w.fireTime + 0.2) then
		self:SetFiring(false)
		if SERVER then self:StopLoop() end
	end
end

if SERVER then return end

---------------------------------------------------------------------------
-- rendering
---------------------------------------------------------------------------
local S = Q3NPC.SCALE

-- the owner's color1 (team colour in red/blue play): the rail core, the railgun's muzzle flash and, seen
-- by others, the railgun's glow
function SWEP:RailColor1()
	local owner = self:GetOwner()
	local r, g, b = 1, 0, 0 -- Quake III default color1 "4" (red)
	if IsValid(owner) and owner:IsPlayer() then
		local pt = Q3NPC.PlayerTeam(owner)
		if pt == Q3NPC.TEAM_RED then r, g, b = 1, 0, 0
		elseif pt == Q3NPC.TEAM_BLUE then r, g, b = 0, 0, 1
		elseif owner == LocalPlayer() then
			local c = Q3NPC.ParseRailColor(GetConVar("q3npc_cl_color1"):GetString())
			if c then r, g, b = c.r / 255, c.g / 255, c.b / 255 end
		else
			local v = owner:GetNW2Vector("Q3Color1", Vector(1, 0, 0))
			r, g, b = v.x, v.y, v.z
		end
	end
	return r, g, b
end

-- rgbGen entity colour of the gun. First person, exactly CG_AddPlayerWeapon: white at rest; after a rail
-- shot black, fading up to magenta over the 1.5 s recharge, then white again. Seen by others: color1,
-- with the same drop to black and ramp back up.
function SWEP:GlowColor(firstPerson)
	local w = self:Def()
	if firstPerson then
		if not w.rail then return 1, 1, 1 end
		local f = (CurTime() - self:GetFlashTime()) / 1.5
		if f >= 1 or f < 0 then return 1, 1, 1 end
		return f, 0, f
	end
	local r, g, b = self:RailColor1()
	if w.rail then
		-- CG_AddPlayerWeapon: color1 at rest; black on firing, back up to color1 over the 1.5 s recharge
		local f = math.Clamp((CurTime() - self:GetFlashTime()) / 1.5, 0, 1)
		r, g, b = r * f, g * f, b * f
	end
	return r, g, b
end

-- impulse flash (MUZZLE_FLASH_TIME 20 ms, at least one frame) or continuous for LG / gauntlet
function SWEP:FlashActive()
	local w = self:Def()
	if (w.beam or w.melee) and self:GetFiring() then return true end
	local ft = self:GetFlashTime()
	if ft ~= self.q3flashSeen then
		self.q3flashSeen = ft
		self.q3flashShown = false
	end
	if CurTime() - ft < 0.02 or (not self.q3flashShown and CurTime() - ft < 0.2) then
		self.q3flashShown = true
		return true
	end
	return false
end

-- gun + barrel + flash on the parent matrix; returns the flash tag origin
function SWEP:DrawGun(gunM, translucent, flashOn, firstPerson)
	local w = self:Def()
	local gun = Q3NPC.LoadMD3(w.model)
	if not gun then return end
	local r, g, b = self:GlowColor(firstPerson)
	local owner = self:GetOwner()
	local now = CurTime()
	local function has(nw) return IsValid(owner) and owner:GetNW2Float(nw, 0) > now end
	-- CG_AddWeaponWithPowerups: invisible = only the invisibility shader (translucent pass)
	local invis = has("Q3Invis")
	local opts = { pass = translucent and "translucent" or "opaque", r = r, g = g, b = b, a = 1 }
	if invis then opts = { override = "powerups/invisibility", light = false } end
	local drawBody = not invis or translucent
	if drawBody then Q3NPC.DrawMD3(gun, 0, 0, 0, nil, gunM, opts) end
	local barrel
	if w.barrelModel then
		self.q3spin = self.q3spin or {}
		barrel = Q3NPC.LoadMD3(w.barrelModel)
		local bm = gunM * Q3NPC.TagMatrix(gun, "tag_barrel", 0, 0, 0) * Q3NPC.AngleMatrix(Angle(0, 0, Q3NPC.SpinAngle(self.q3spin, self:GetFiring())))
		self.q3barrelM = bm
		if drawBody then Q3NPC.DrawMD3(barrel, 0, 0, 0, nil, bm, opts) end
	end
	-- ...else the gun, then the battle suit and quad weapon shells on top
	if translucent and not invis then
		for _, s in ipairs({ { "Q3Enviro", "powerups/battleweapon" }, { "Q3Quad", "powerups/quadweapon" } }) do
			if has(s[1]) then
				local so = { override = s[2], light = false }
				Q3NPC.DrawMD3(gun, 0, 0, 0, nil, gunM, so)
				if barrel then Q3NPC.DrawMD3(barrel, 0, 0, 0, nil, self.q3barrelM, so) end
			end
		end
	end
	local flashM = gunM * Q3NPC.TagMatrix(gun, "tag_flash", 0, 0, 0)
	if translucent and flashOn and w.flashModel then
		local flash = Q3NPC.LoadMD3(w.flashModel)
		local fo = { light = false }
		if w.rail then fo.r, fo.g, fo.b = self:RailColor1() end -- ("colorize the railgun blast": color1)
		Q3NPC.DrawMD3(flash, 0, 0, 0, nil, flashM * Q3NPC.AngleMatrix(Angle(0, 0, math.Rand(-10, 10))), fo)
	end
	return flashM:GetTranslation()
end

function SWEP:Effects(muzzle, flashOn, noBeam)
	if not muzzle then return end
	local w = self:Def()
	local owner = self:GetOwner()
	if flashOn then
		local c = w.flashColor
		Q3NPC.AddLight(muzzle, 300 + math.random(0, 31), c.r / 255, c.g / 255, c.b / 255, owner == LocalPlayer() and nil or true)
	end
	if w.beam and not noBeam and self:GetFiring() and IsValid(owner) then
		local aim = owner:GetAimVector()
		local start = owner:GetShootPos() + aim * 14 * S
		local tr = util.TraceLine({ start = start, endpos = start + aim * w.range * S, filter = owner, mask = MASK_SHOT })
		Q3NPC.DrawLightningEffect(muzzle, tr)
	end
end

-- brass on every new shot (CG_FireWeapon). The firing flag belongs to the server: writing it here
-- would stick on the client (the server never resends an unchanged value) and hide the LG beam.
function SWEP:Think()
	local owner = self:GetOwner()
	if IsValid(owner) then
		local w = self:Def()
		local ft = self:GetFlashTime()
		if ft ~= self.q3brassSeen then
			local first = self.q3brassSeen == nil
			self.q3brassSeen = ft
			if not first and (w.index == 2 or w.index == 3) and Q3NPC.Loaded then
				Q3NPC.EjectBrass(w.index, owner:GetPos() + Vector(0, 0, Q3NPC.ORIGIN_Z), Angle(0, owner:EyeAngles().y, 0))
			end
		end
	end
end

-- first person: CG_AddViewWeapon / CG_CalculateWeaponPosition / CG_MapTorsoToWeaponFrame
local function handFrames(self)
	local now = CurTime()
	local td = now - self:GetDeployTime()
	if td >= 0 and td < 0.2 then -- TORSO_RAISE (4 frames, 20 fps) -> hand frames 11..14
		local f = td * 20
		local i = math.floor(f)
		return 11 + i, math.min(14, 12 + i), f - i
	end
	-- the lightning gun fires every 50 ms: each shot would restart the attack animation and jerk the
	-- gun between its first frames; hold its attack pose steady instead. The gauntlet plays its jab
	-- (TORSO_ATTACK2) from every hit, 0.4 s apart, and stays in the idle pose while it misses.
	local w = self:Def()
	if w.beam and self:GetFiring() then return 1, 1, 0 end
	local ta = now - self:GetFlashTime()
	if ta >= 0 and ta < 0.4 then -- TORSO_ATTACK / TORSO_ATTACK2 (6 frames, 15 fps) -> hand frames 1..6
		local f = ta * 15
		local i = math.floor(f)
		return 1 + i, math.min(6, 2 + i), f - i
	end
	return 0, 0, 0
end

function SWEP:ViewAngles(ang)
	local owner = self:GetOwner()
	local xyspeed = IsValid(owner) and owner:GetVelocity():Length2D() or 0
	local onGround = IsValid(owner) and owner:OnGround()
	-- PM_Footsteps: bobCycle advances 0.4 per ms while running on the ground
	local now = CurTime() * 1000
	local last = self.q3bobTime or now
	self.q3bobTime = now
	-- PM_Footsteps: airborne "leaves position in cycle intact, but doesn't advance"; only standing
	-- still on the ground restarts the cycle. The bob keeps scaling with the real horizontal speed.
	if onGround then
		if xyspeed < 5 then
			self.q3bobCycle = 0
		else
			self.q3bobCycle = ((self.q3bobCycle or 0) + 0.4 * (now - last)) % 256
		end
	end
	-- landing: remember how hard (EV_FALL_SHORT/MEDIUM/FAR -> landChange -8/-16/-24)
	if IsValid(owner) then
		local vz = owner:GetVelocity().z
		if not onGround then
			self.q3fallSpeed = math.min(self.q3fallSpeed or 0, vz)
		elseif self.q3wasAir then
			local v = -(self.q3fallSpeed or 0) / S -- Q3 units/s
			local delta = v * v * 0.0001            -- PM_CrashLand
			local change = delta > 60 and -24 or delta > 40 and -16 or delta > 7 and -8 or 0
			if change ~= 0 then self.q3landChange, self.q3landTime = change, now end
			self.q3fallSpeed = 0
		end
		self.q3wasAir = not onGround
	end
	local cycle = math.floor(self.q3bobCycle or 0) -- unset until the first tick on the ground
	local bobfracsin = math.abs(math.sin((cycle % 128) / 127 * math.pi))
	local odd = math.floor(cycle / 128) % 2 == 1
	local a = Angle(ang)
	local scale = odd and -xyspeed or xyspeed
	a.r = a.r + scale * bobfracsin * 0.005
	a.y = a.y + scale * bobfracsin * 0.01
	a.p = a.p + xyspeed * bobfracsin * 0.005
	-- idle drift
	scale = xyspeed + 40
	local fracsin = math.sin(now * 0.001)
	a.r = a.r + scale * fracsin * 0.01
	a.y = a.y + scale * fracsin * 0.01
	a.p = a.p + scale * fracsin * 0.01
	return a
end

function SWEP:PostDrawViewModel(vm, wep, ply)
	if not Q3NPC.Loaded then return end
	local w = self:Def()
	local hand = Q3NPC.LoadMD3(w.handModel)
	if not hand then return end
	-- RF_DEPTHHACK: the view weapon never sinks into walls and only occludes itself
	render.ClearDepth()
	local ang = self:ViewAngles(EyeAngles())
	-- CG_CalculateWeaponPosition: drop the weapon when landing (LAND_DEFLECT_TIME 150, LAND_RETURN_TIME 300)
	local origin = EyePos()
	local delta = CurTime() * 1000 - (self.q3landTime or -1e9)
	local change = self.q3landChange or 0
	local dz = 0
	if delta < 150 then
		dz = change * 0.25 * delta / 150
	elseif delta < 450 then
		dz = change * 0.25 * (450 - delta) / 300
	end
	if dz ~= 0 then origin = origin + Vector(0, 0, dz * S) end
	local handM = Q3NPC.AngleMatrix(ang, origin)
	local fa, fb, fr = handFrames(self)
	self.q3hand = fa + fr * (fb - fa) -- (read by the autotest)
	local gunM = handM * Q3NPC.TagMatrix(hand, "tag_weapon", fa, fb, fr)
	local flashOn = self:FlashActive()
	self:DrawGun(gunM, false, nil, true)
	local muzzle = self:DrawGun(gunM, true, flashOn, true)
	self.q3ViewMuzzle, self.q3ViewMuzzleFrame = muzzle, FrameNumber()
	-- the view model is drawn at its own field of view: the same point in the world's projection, so
	-- missiles and rails drawn in the world start where the gun's barrel shows on screen
	if muzzle then
		local vs = render.GetViewSetup()
		local eye, fwd, right, up = vs.origin, vs.angles:Forward(), vs.angles:Right(), vs.angles:Up()
		local d = muzzle - eye
		local k = math.tan(math.rad(vs.fov) * 0.5) / math.tan(math.rad(vs.fov_viewmodel or vs.fov) * 0.5)
		self.q3ViewMuzzleWorld = eye + fwd * d:Dot(fwd) + right * (d:Dot(right) * k) + up * (d:Dot(up) * k)
	end
	-- (the lightning bolt is not drawn here: see Q3NPC_ViewBeam below)
	self:Effects(muzzle, flashOn, true)
end

-- The first-person lightning bolt. In Quake III it's a world entity (CG_LightningBolt adds it to the scene
-- from the view weapon's flash tag), drawn with the world and its field of view. Drawn in the view model's
-- pass instead, it used the view model's narrower projection on a cleared depth buffer: its near end sat
-- just in front of the eye, where the bolt's flat 8 unit quads showed as a wide hard-edged wedge. Here
-- it's drawn with the world, from the barrel's point in the world's projection (the view model is drawn
-- after the world, so that point is from the frame before).
if CLIENT then
	hook.Add("PostDrawTranslucentRenderables", "Q3NPC_ViewBeam", function(depth, sky, sky3d)
		if depth or sky or sky3d then return end
		local ply = LocalPlayer()
		if not IsValid(ply) or ply:ShouldDrawLocalPlayer() then return end
		local w = ply:GetActiveWeapon()
		if not IsValid(w) or not w.Effects or not w.q3ViewMuzzleWorld or FrameNumber() - (w.q3ViewMuzzleFrame or 0) > 2 then return end
		w:Effects(w.q3ViewMuzzleWorld, false)
	end)
end

-- third person / dropped
-- the right hand bone of a player model without the anim_attachment_RH attachment (custom models)
local handBoneNames = { "ValveBiped.Bip01_R_Hand", "Bip01_R_Hand", "bip01_r_hand", "R_Hand", "r_hand", "RightHand", "hand_R", "hand.R" }
local function findHandBone(owner)
	local mdl = owner:GetModel()
	if owner.q3handModel == mdl then return owner.q3handBone end
	owner.q3handModel, owner.q3handBone = mdl, nil
	for _, n in ipairs(handBoneNames) do
		local b = owner:LookupBone(n)
		if b then owner.q3handBone = b return b end
	end
	for b = 0, (owner:GetBoneCount() or 0) - 1 do
		local n = string.lower(owner:GetBoneName(b) or "")
		if n:find("hand") and (n:find("r_") or n:find("_r") or n:find("right") or n:find("%.r")) then owner.q3handBone = b return b end
	end
	return nil
end

function SWEP:WorldGunMatrix()
	local owner = self:GetOwner()
	if IsValid(owner) then
		local id = self.q3ForceNoAttachment and 0 or owner:LookupAttachment("anim_attachment_RH") -- (autotest flag)
		local att = id and id > 0 and owner:GetAttachment(id)
		if not att then
			-- no hand attachment (custom player model): the gun in the right hand, aimed where the player
			-- looks; without a hand bone, in front of the chest. Never the dropped-item spin while held.
			local aim = owner:EyeAngles()
			local pos
			local bone = findHandBone(owner)
			local m = bone and owner:GetBoneMatrix(bone)
			if m then
				pos = m:GetTranslation() + aim:Forward() * 2 * S
			else
				pos = owner:EyePos() + aim:Forward() * 10 * S + aim:Right() * 6 * S - Vector(0, 0, 14 * S)
			end
			return Q3NPC.AngleMatrix(aim, pos)
		end
		if att then
			local ang = Angle(att.Ang)
			ang:RotateAroundAxis(ang:Up(), self.WorldAngOffset.y)
			ang:RotateAroundAxis(ang:Right(), self.WorldAngOffset.p)
			ang:RotateAroundAxis(ang:Forward(), self.WorldAngOffset.r)
			local pos = att.Pos + ang:Forward() * self.WorldPosOffset.x + ang:Right() * self.WorldPosOffset.y + ang:Up() * self.WorldPosOffset.z
			return Q3NPC.AngleMatrix(ang, pos)
		end
	end
	-- dropped: Q3 items spin (2.048 s per turn)
	local yaw = ((CurTime() * 1000) % 2048) * 360 / 2048
	return Q3NPC.AngleMatrix(Angle(0, yaw, 0), self:GetPos() + Vector(0, 0, 8))
end

-- the weapon selection menu (top left): Quake III's HUD weapon icon instead of GMod's placeholder
local iconMats = {}
function SWEP:DrawWeaponSelection(x, y, wide, tall, alpha)
	local path = self.Q3Icon
	if not path then return end
	local m = iconMats[path]
	if not m then m = Material(path, "smooth"); iconMats[path] = m end
	local s = math.min(wide, tall) * 0.85
	surface.SetDrawColor(255, 255, 255, alpha)
	surface.SetMaterial(m)
	surface.DrawTexturedRect(x + (wide - s) / 2, y + (tall - s) / 2, s, s)
end

-- an owner drawn as a Quake III player model (cl_plymodel.lua) carries the gun on its own body
local function ownerHasQ3Body(self)
	local o = self:GetOwner()
	return IsValid(o) and Q3NPC.PlyIsQ3 and Q3NPC.PlyIsQ3(o)
end

function SWEP:DrawWorldModel()
	if not Q3NPC.Loaded or ownerHasQ3Body(self) then return end
	self:DrawGun(self:WorldGunMatrix(), false)
end

function SWEP:DrawWorldModelTranslucent()
	if not Q3NPC.Loaded or ownerHasQ3Body(self) then return end
	local flashOn = self:FlashActive()
	local muzzle = self:DrawGun(self:WorldGunMatrix(), true, flashOn)
	self.q3WorldMuzzle, self.q3WorldMuzzleFrame = muzzle, FrameNumber()
	self:Effects(muzzle, flashOn)
end
