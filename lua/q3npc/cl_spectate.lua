-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Spectator mode camera (server side: sv_spectate.lua)
-- 1 first person: the bot's eyes, its aim smoothed between network updates, its own model hidden.
-- 2 follow cam: orbits the bot at your mouse's angles (free panning all around it), mouse wheel = distance.
-- 3 free fly: the engine's roaming spectator.
local MODE_FIRST, MODE_CHASE, MODE_FREE = 1, 2, 3
local modeNames = { "First person", "Follow cam", "Free fly" }

local dist = 120
local DIST_MIN, DIST_MAX = 40, 600
local fpAng = Angle()
local fpTarget
local view = { origin = Vector(), angles = Angle(), drawviewer = false }
local trOut = {}
local trIn = { mins = Vector(-6, -6, -6), maxs = Vector(6, 6, 6), mask = MASK_SOLID_BRUSHONLY, output = trOut }
local center, back = Vector(), Vector()
local aimAng = Angle()

local function spec(ply)
	return IsValid(ply) and ply:GetNW2Bool("Q3Spec", false)
end

-- HUD hidden while spectating: read straight from the NW2 flags (no dependence on CalcView order)
function Q3NPC.SpecHUDOff()
	local ply = LocalPlayer()
	return IsValid(ply) and ply:GetNW2Bool("Q3Spec", false) and ply:GetNW2Bool("Q3SpecNoHUD", false)
end

local function target(ply)
	local t = ply:GetNW2Entity("Q3SpecTarget")
	return IsValid(t) and t or nil
end

hook.Add("CalcView", "Q3NPC_Spectate", function(ply, origin, angles, fov)
	Q3NPC.SpecHide = nil
	Q3NPC.SpecNoHUD = spec(ply) and ply:GetNW2Bool("Q3SpecNoHUD", false) or nil
	if not spec(ply) then return end
	local mode = ply:GetNW2Int("Q3SpecMode", MODE_CHASE)
	local t = target(ply)
	if mode == MODE_FREE or not t then return end
	local s = Q3NPC.SCALE or 1
	local pos = t:GetPos()
	if mode == MODE_FIRST and not t:GetDead() then
		Q3NPC.SpecHide = t
		aimAng:SetUnpacked(t:GetAimPitch(), t:GetViewYaw(), 0)
		if fpTarget ~= t then fpTarget = t fpAng:Set(aimAng) end
		-- (aim is networked once a tick: ease toward it so the view turns smoothly at any frame rate)
		local k = math.min(1, FrameTime() * 25)
		fpAng:SetUnpacked(
			fpAng.p + math.AngleDifference(aimAng.p, fpAng.p) * k,
			fpAng.y + math.AngleDifference(aimAng.y, fpAng.y) * k, 0)
		view.origin:SetUnpacked(pos.x, pos.y, pos.z + (Q3NPC.VIEW_Z or 26 * s))
		view.angles:Set(fpAng)
		view.fov = fov
		view.drawviewer = false
		return view
	end
	fpTarget = nil
	-- follow cam: around the middle of the body, pulled in in front of walls
	center:SetUnpacked(pos.x, pos.y, pos.z + 36 * s)
	back:Set(angles:Forward())
	back:Mul(-dist)
	back:Add(center)
	trIn.start = center
	trIn.endpos = back
	trIn.filter = t
	util.TraceHull(trIn)
	view.origin:Set(trOut.HitPos)
	view.angles:Set(angles)
	view.fov = fov
	view.drawviewer = false
	return view
end)

-- mouse wheel: follow cam distance (instead of switching weapons, which spectators don't have)
hook.Add("PlayerBindPress", "Q3NPC_Spectate", function(ply, bind, pressed)
	if not pressed or not spec(ply) then return end
	if bind:find("invnext", 1, true) then dist = math.min(DIST_MAX, dist * 1.15) return true end
	if bind:find("invprev", 1, true) then dist = math.max(DIST_MIN, dist / 1.15) return true end
end)

-- (the chat stays hidden with the HUD, but shows while the player has it open to type)
hook.Add("StartChat", "Q3NPC_Spectate_Chat", function() Q3NPC.SpecChatOpen = true end)
hook.Add("FinishChat", "Q3NPC_Spectate_Chat", function() Q3NPC.SpecChatOpen = nil end)

hook.Add("HUDShouldDraw", "Q3NPC_Spectate", function(name)
	-- (the crosshair only in first person, where it shows the bot's aim)
	if Q3NPC.SpecHUDOff() and name ~= "CHudGMod" and not (name == "CHudChat" and Q3NPC.SpecChatOpen) then return false end
	if name == "CHudCrosshair" and spec(LocalPlayer()) and Q3NPC.SpecHide == nil then return false end
end)

-- (no kill feed with the HUD hidden: GMod's death notices go through this hook)
hook.Add("DrawDeathNotice", "Q3NPC_Spectate", function()
	if Q3NPC.SpecHUDOff() or (Q3NPC.KillFeedOn and Q3NPC.KillFeedOn()) then return false end
end)
-- (and the gamemode function itself, in case a gamemode calls it directly instead of via hook.Run)
hook.Add("InitPostEntity", "Q3NPC_Spectate_Notice", function()
	local gm = GAMEMODE
	if not gm or gm.Q3NPC_NoticeWrap or not gm.DrawDeathNotice then return end
	gm.Q3NPC_NoticeWrap = true
	local orig = gm.DrawDeathNotice
	gm.DrawDeathNotice = function(self, x, y)
		if Q3NPC.SpecHUDOff() or (Q3NPC.KillFeedOn and Q3NPC.KillFeedOn()) then return end
		return orig(self, x, y)
	end
end)

surface.CreateFont("Q3NPC_Spec", { font = "Roboto", size = 22, weight = 700 })
surface.CreateFont("Q3NPC_SpecSmall", { font = "Roboto", size = 16, weight = 500 })

hook.Add("HUDPaint", "Q3NPC_Spectate", function()
	local ply = LocalPlayer()
	if not spec(ply) or Q3NPC.SpecHUDOff() then return end
	local mode = ply:GetNW2Int("Q3SpecMode", MODE_CHASE)
	local t = target(ply)
	local w, h = ScrW(), ScrH()
	local title
	if mode ~= MODE_FREE and t then
		title = string.format("Spectating %s", t:GetBotName() ~= "" and t:GetBotName() or "bot")
		if t:GetDead() then title = title .. " (dead)" end
		if mode == MODE_FIRST then
			title = title .. string.format("   %d health  %d armor", math.max(0, t:Health()), t:GetQ3Armor())
		end
	else
		title = "Spectating: free fly"
	end
	draw.SimpleTextOutlined(title, "Q3NPC_Spec", w / 2, h - 86, color_white, TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, color_black)
	draw.SimpleTextOutlined(modeNames[mode] or "", "Q3NPC_SpecSmall", w / 2, h - 62, Color(255, 220, 120), TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, color_black)
	draw.SimpleTextOutlined(
		"Attack / Attack 2: next / previous bot    Jump: change view    Mouse wheel: distance    Reload: hide HUD    Use: stop spectating",
		"Q3NPC_SpecSmall", w / 2, h - 40, Color(200, 200, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_BOTTOM, 1, color_black)
end)

---------------------------------------------------------------------------
-- First person: the spectated bot's weapon as a view weapon (Quake III's follow mode).
-- The SWEP's own drawing code (weapon_q3a_base: DrawGun, ViewAngles bob) runs on a proxy "weapon" whose
-- networked state is the bot's: weapon number, firing flag, flash time, rail colour. Drawn after the world,
-- on a cleared depth buffer (RF_DEPTHHACK) at the view weapon's field of view; the lightning bolt after it,
-- from the barrel's point in the world's projection.
---------------------------------------------------------------------------
local fpw -- the proxy weapon (created once the SWEP base is registered)
local fpwBot
local fpwNum, fpwDeploy = 0, 0
local fpwBotOrigin = Vector()
local fpwVel, fpwGround, fpwFresh, fpwFlash = Vector(), true, true, nil
local brassOrg, brassAng = Vector(), Angle()
local lgStart, lgEnd, lgTrOut = Vector(), Vector(), {}
local lgTrIn = { start = lgStart, endpos = lgEnd, mask = MASK_SHOT, output = lgTrOut }
local FP_FOV = 90 -- SWEP.ViewModelFOV

-- The proxy's owner: what the SWEP code asks its owner (powerup NW2 floats, velocity, ground) answered from the
-- bot's networked bools and its client-side movement (a position delta: bots are moved by SetPos).
local FOREVER = 1e9
local fpwOwner = {
	IsValid = function() return IsValid(fpwBot) end,
	GetNW2Float = function(_, k)
		if not IsValid(fpwBot) then return 0 end
		if k == "Q3Quad" then return fpwBot:GetQuad() and FOREVER or 0 end
		if k == "Q3Invis" then return fpwBot:GetInvis() and FOREVER or 0 end
		if k == "Q3Enviro" then return fpwBot:GetBattle() and FOREVER or 0 end
		return 0
	end,
	GetVelocity = function() return fpwVel end,
	OnGround = function() return fpwGround end,
}
local lastPos, lastT = Vector(), 0
local gTrIn = { start = Vector(), endpos = Vector(), mask = MASK_PLAYERSOLID_BRUSHONLY, output = {} }
local function trackBot(t, now)
	local p = t:GetPos()
	local dt = now - lastT
	if dt > 0 and dt < 0.2 and not fpwFresh then
		fpwVel:SetUnpacked((p.x - lastPos.x) / dt, (p.y - lastPos.y) / dt, (p.z - lastPos.z) / dt)
	else
		fpwVel:SetUnpacked(0, 0, 0)
	end
	fpwFresh = false
	lastPos:Set(p)
	lastT = now
	-- on the ground: a short trace under its feet (the bot's origin is at its feet)
	gTrIn.start:Set(p)
	gTrIn.endpos:SetUnpacked(p.x, p.y, p.z - 4 * (Q3NPC.SCALE or 1))
	gTrIn.filter = t
	fpwGround = util.TraceLine(gTrIn).Hit
end

local function proxy()
	if fpw then return fpw end
	local base = weapons.GetStored("weapon_q3a_base")
	if not base or not base.DrawGun then return nil end
	fpw = setmetatable({
		Q3Weapon = 2,
		GetOwner = function() return fpwOwner end,
		GetFlashTime = function() return IsValid(fpwBot) and fpwBot:GetFlashTime() or 0 end,
		GetFiring = function() return IsValid(fpwBot) and fpwBot:GetFiring() or false end,
		GetDeployTime = function() return fpwDeploy end,
		RailColor1 = function()
			local c = IsValid(fpwBot) and fpwBot:GetRailColor()
			if c and (c.x ~= 0 or c.y ~= 0 or c.z ~= 0) then return c.x, c.y, c.z end
			return 1, 0, 0
		end,
	}, { __index = base })
	return fpw
end

-- CG_MapTorsoToWeaponFrame (as handFrames in weapon_q3a_base.lua)
local function handFrames(self)
	local now = CurTime()
	local td = now - fpwDeploy
	if td >= 0 and td < 0.2 then
		local f = td * 20
		local i = math.floor(f)
		return 11 + i, math.min(14, 12 + i), f - i
	end
	local w = self:Def()
	if w.beam and self:GetFiring() then return 1, 1, 0 end
	local ta = now - self:GetFlashTime()
	if ta >= 0 and ta < 0.4 then
		local f = ta * 15
		local i = math.floor(f)
		return 1 + i, math.min(6, 2 + i), f - i
	end
	return 0, 0, 0
end

local muzzleWorld, dipPos = Vector(), Vector()
local beamOn, beamFrame = false, 0
local function drawViewWeapon()
	local t = Q3NPC.SpecHide
	if not t or not IsValid(t) or not Q3NPC.Loaded then fpwBot = nil return end
	local self = proxy()
	if not self then return end
	local num = t:GetWeaponNum()
	if t ~= fpwBot or num ~= fpwNum then
		-- (a new bot or weapon: raise it)
		fpwBot, fpwNum, fpwDeploy = t, num, CurTime()
		self.Q3Weapon = num
		self.q3bobCycle, self.q3wasAir, self.q3fallSpeed = nil, nil, nil
		self.q3landChange, self.q3landTime = nil, nil
		fpwFresh, fpwFlash = true, nil
	end
	local now = CurTime()
	trackBot(t, now)
	local w = Q3NPC.Weapons[num]
	-- a new shot: eject brass (CG_FireWeapon; the bot's own model, which does this, is hidden)
	local ft = t:GetFlashTime()
	if ft ~= fpwFlash then
		local first = fpwFlash == nil
		fpwFlash = ft
		if not first and w and (w.index == 2 or w.index == 3) and not t:GetDead() then
			local p = t:GetPos()
			brassOrg:SetUnpacked(p.x, p.y, p.z + Q3NPC.ORIGIN_Z)
			brassAng:SetUnpacked(0, t:GetViewYaw(), 0)
			Q3NPC.EjectBrass(w.index, brassOrg, brassAng)
		end
	end
	if not w or not w.handModel or t:GetDead() then return end
	local hand = Q3NPC.LoadMD3(w.handModel)
	if not hand then return end

	local vs = render.GetViewSetup()
	local eyePos, eyeAng = vs.origin, vs.angles
	-- (PostDrawEffects: after every world translucent, so clearing the depth can't hide them behind terrain)
	render.ClearDepth()
	cam.Start3D(eyePos, eyeAng, FP_FOV)
	local ang = self:ViewAngles(eyeAng)
	-- CG_CalculateWeaponPosition: the landing dip (LAND_DEFLECT_TIME 150, LAND_RETURN_TIME 300; set by
	-- ViewAngles above, only for a landing delta over 7)
	local dl = now * 1000 - (self.q3landTime or -1e9)
	local change = self.q3landChange or 0
	local dz = 0
	if dl < 150 then dz = change * 0.25 * dl / 150 elseif dl < 450 then dz = change * 0.25 * (450 - dl) / 300 end
	if dz ~= 0 then
		dipPos:Set(eyePos)
		dipPos.z = dipPos.z + dz * (Q3NPC.SCALE or 1)
	end
	local handM = Q3NPC.AngleMatrix(ang, dz ~= 0 and dipPos or eyePos)
	local fa, fb, fr = handFrames(self)
	local gunM = handM * Q3NPC.TagMatrix(hand, "tag_weapon", fa, fb, fr)
	local flashOn = self:FlashActive()
	self:DrawGun(gunM, false, nil, true)
	local muzzle = self:DrawGun(gunM, true, flashOn, true)
	cam.End3D()
	beamOn = false
	if not muzzle then return end

	-- the barrel's point in the world's projection (the view weapon has its own field of view)
	local fwd, right, up = eyeAng:Forward(), eyeAng:Right(), eyeAng:Up()
	local d = muzzle - eyePos
	local k = math.tan(math.rad(vs.fov) * 0.5) / math.tan(math.rad(FP_FOV) * 0.5)
	muzzleWorld:Set(eyePos)
	muzzleWorld:Add(fwd * d:Dot(fwd))
	muzzleWorld:Add(right * (d:Dot(right) * k))
	muzzleWorld:Add(up * (d:Dot(up) * k))

	if flashOn then
		local c = w.flashColor
		Q3NPC.AddLight(muzzleWorld, 300 + math.random(0, 31), c.r / 255, c.g / 255, c.b / 255)
	end
	if w.beam and self:GetFiring() then
		-- CG_LightningBolt: from the barrel along the bot's aim (drawn next frame in the world pass)
		local S = Q3NPC.SCALE or 1
		local r = w.range * S
		lgStart:Set(muzzleWorld)
		lgEnd:Set(fwd)
		lgEnd:Mul(r)
		lgEnd:Add(eyePos)
		lgTrIn.filter = t
		util.TraceLine(lgTrIn)
		beamOn, beamFrame = true, FrameNumber()
	end
end

-- The view weapon after all world rendering (it clears the depth buffer; doing that inside the translucent
-- pass made glow sprites and flares drawn after it show through terrain).
hook.Add("PostDrawEffects", "Q3NPC_SpectateViewWeapon", function()
	drawViewWeapon()
end)

-- The lightning bolt in the world pass (depth-tested against the world), from last frame's barrel point.
hook.Add("PostDrawTranslucentRenderables", "Q3NPC_SpectateBeam", function(depth, sky, sky3d)
	if depth or sky or sky3d or not beamOn or not Q3NPC.SpecHide then return end
	if FrameNumber() - beamFrame > 2 then return end
	Q3NPC.DrawLightningEffect(muzzleWorld, lgTrOut)
end)

-- (the CS NPC addon draws its own kill feed from a HUDPaint hook, which DrawDeathNotice can't stop: take that hook out while the HUD is hidden)
local foreignFeed = { { "HUDPaint", "CZNPC_KillFeed" } }
local stashed = {}
hook.Add("Think", "Q3NPC_SpectateForeignFeed", function()
	local off = Q3NPC.SpecHUDOff() or (Q3NPC.KillFeedOn and Q3NPC.KillFeedOn())
	for _, f in ipairs(foreignFeed) do
		local ev, id = f[1], f[2]
		if off then
			local fn = hook.GetTable()[ev] and hook.GetTable()[ev][id]
			if fn then stashed[id] = fn hook.Remove(ev, id) end
		elseif stashed[id] then
			hook.Add(ev, id, stashed[id])
			stashed[id] = nil
		end
	end
end)
