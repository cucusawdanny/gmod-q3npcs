-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III's status bar (cg_draw.c CG_DrawStatusBar), on when "Quake III HUD" or FULL QUAKE is on (Player page):
-- ammo on the left, health in the middle with the player's head in 3D beside it, armor on the right with its
-- spinning 3D model. The big digits and the 640x480 layout are Quake III's (positions spread over the screen width,
-- sizes follow the screen height). The head is the Quake III character's head.md3, or the Garry's Mod player model's
-- own head when no Quake III character is picked. GMod's own health, armor and ammo panels are hidden meanwhile.

local S = Q3NPC.SCALE
local ICON, CW, CH = 48, 32, 48
local digitNames = { [0] = "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine" }
local wepIcons = { "gauntlet", "machinegun", "shotgun", "grenade", "rocket", "lightning", "railgun", "plasma", "bfg" }

local matCache = {}
local function mat(path)
	local m = matCache[path]
	if not m then m = Material(path, "smooth"); matCache[path] = m end
	return m
end

-- CG_DrawField: the value in the big digits, right aligned in `width` characters
local digitMats, minusMat
local function drawField(x, y, width, value, cw, ch)
	if not digitMats then
		digitMats = {}
		for i = 0, 9 do digitMats[i] = mat("q3npc/gfx/2d/numbers/" .. digitNames[i] .. "_32b.png") end
		minusMat = mat("q3npc/gfx/2d/numbers/minus_32b.png")
	end
	local n = math.floor(value)
	local neg = n < 0
	if neg then n = -n end
	-- (the digits from the number itself: no string work per frame)
	local count = n >= 100 and 3 or (n >= 10 and 2 or 1)
	local room = neg and width - 1 or width
	if count > room then n = 10 ^ room - 1; count = room end
	x = x + 2 + cw * (width - count - (neg and 1 or 0))
	if neg then
		surface.SetMaterial(minusMat)
		surface.DrawTexturedRect(x, y, cw, ch)
		x = x + cw
	end
	local div = 10 ^ (count - 1)
	for _ = 1, count do
		surface.SetMaterial(digitMats[math.floor(n / div) % 10])
		surface.DrawTexturedRect(x, y, cw, ch)
		x = x + cw
		div = div / 10
	end
end

---------------------------------------------------------------------------
-- 3D models in the bar (CG_Draw3DModel): a 30 degree view into a small box, model in front of the camera turning
-- to face it
---------------------------------------------------------------------------
local camPos, camAng = Vector(), Angle(0, 0, 0)
local mPos, mAng, mMat = Vector(), Angle(), Matrix()
local modelOpts = { light = false }
local FOV, TAN = 30, 0.268

local function drawMD3(md3, skin, x, y, w, h, yaw, pitch, dist, cx, cz)
	camPos:SetUnpacked(0, 0, 0)
	cam.Start3D(camPos, camAng, FOV, x, y, w, h, 1, 4000)
	render.FogMode(MATERIAL_FOG_NONE) -- (a map's fog must not tint the bar's models)
	render.ClearDepth()
	mPos:SetUnpacked(dist, cx, cz)
	mAng:SetUnpacked(pitch, 180 + yaw, 0)
	mMat:Identity()
	mMat:SetAngles(mAng)
	mMat:SetTranslation(mPos)
	Q3NPC.DrawMD3(md3, 0, 0, 0, skin, mMat, modelOpts)
	cam.End3D()
end

-- Garry's Mod's own model: its head bone seen from the front
local csModel, csPath, csBone, csPly, csHead, csYaw, csScale
local lightDirs = { 1, 0.85, 0.85, 0.85, 0.85, 0.6 }
local function drawGModHead(ply, x, y, w, h, yaw, pitch)
	local path = ply:GetModel()
	if not path or path == "" then return end
	if not IsValid(csModel) or csPath ~= path then
		if IsValid(csModel) then csModel:Remove() end
		csModel = ClientsideModel(path, RENDERGROUP_OTHER)
		if not IsValid(csModel) then return end
		csModel:SetNoDraw(true)
		csModel:SetPos(vector_origin)
		csModel:SetAngles(angle_zero)
		csModel:SetupBones()
		csPath = path
		csBone = csModel:LookupBone("ValveBiped.Bip01_Head1")
		-- (the pose never changes: the head position and facing are read once.) Any model: the "eyes" attachment gives the
		-- face's centre and the way it looks (models that face another axis or have no Valve head bone), else the head bone
		-- (any bone named head), else the top of the model's bounds
		csYaw, csScale = 0, 1
		local att = csModel:LookupAttachment("eyes")
		local a = att and att > 0 and csModel:GetAttachment(att)
		if a then
			csHead = a.Pos
			csYaw = a.Ang:Forward():Angle().y
		else
			if not csBone then
				for b = 0, (csModel:GetBoneCount() or 0) - 1 do
					if string.find(string.lower(csModel:GetBoneName(b) or ""), "head", 1, true) then csBone = b break end
				end
			end
			if csBone then csHead = csModel:GetBonePosition(csBone) end
			if not csHead then
				local mn, mx = csModel:GetModelBounds()
				csHead = Vector(0, 0, mx.z - 8)
			end
		end
		csScale = math.Clamp(csModel:GetModelRadius() / 45, 0.6, 3)
		csModel.GetPlayerColor = function() return csPly and csPly:GetPlayerColor() or vector_origin end
	end
	csPly = ply
	local hp = csHead
	csModel:SetSkin(ply:GetSkin())
	-- the camera circles the head: the head seems to turn
	local d = 26 * csScale
	local rad = math.rad(csYaw - yaw)
	camPos:SetUnpacked(hp.x + math.cos(rad) * d, hp.y + math.sin(rad) * d, hp.z + math.sin(math.rad(pitch)) * d * 0.5)
	camAng:SetUnpacked(pitch * 0.5, csYaw - yaw + 180, 0)
	cam.Start3D(camPos, camAng, FOV, x, y, w, h, 1, 500)
	render.FogMode(MATERIAL_FOG_NONE)
	render.ClearDepth()
	render.SuppressEngineLighting(true)
	for i = 0, 5 do render.SetModelLighting(i, lightDirs[i + 1], lightDirs[i + 1], lightDirs[i + 1]) end
	csModel:DrawModel()
	render.SuppressEngineLighting(false)
	cam.End3D()
	camAng:SetUnpacked(0, 0, 0)
end

---------------------------------------------------------------------------
-- the head: Quake III's idle look around, a turn toward the hit, and a bobbing head at low health
---------------------------------------------------------------------------
local lastHealth, painTime, painSide = 100, -10, 1
local function headAngles(ply)
	local now = CurTime()
	local hp = ply:Health()
	-- (a drop of 1 is the health above 100 counting down, once a second: not a hit, no turn)
	if hp < lastHealth - 1 then
		painTime = now
		painSide = math.random() < 0.5 and -1 or 1
	end
	lastHealth = hp
	local yaw = 18 * math.sin(now * 0.7) + 7 * math.sin(now * 1.9)
	local pitch = 4 * math.sin(now * 0.9)
	if hp <= 25 and hp > 0 then pitch = pitch + 9 * math.sin(now * 6) end
	local since = now - painTime
	if since < 0.7 then yaw = yaw + painSide * 45 * (1 - since / 0.7) end
	if hp <= 0 then yaw, pitch = 0, 25 end
	return yaw, pitch
end

local function drawHead(ply, x, y, w, h)
	local yaw, pitch = headAngles(ply)
	local m = Q3NPC.PlyModelSkin(ply)
	if m then
		local st = Q3NPC.SetupPlayer(ply)
		local md3 = st and st.head
		local b = md3 and md3.bounds
		if b then
			-- CG_DrawHead: a distance that fits the head's height in the 30 degree view, centred on its bounds
			local len = 0.75 * (b[6] - b[3])
			-- (a touch up, 0.11 of the head's half height: the bounds' centre sits low in the picture beside the digits)
				drawMD3(md3, st.skinHead, x, y, w, h, yaw, pitch, len / TAN, 0.5 * (b[2] + b[5]), -0.5 * (b[3] + b[6]) + 0.11 * len)
			return
		end
	end
	drawGModHead(ply, x, y, w, h, yaw, pitch)
end

local cvCtf = GetConVar("q3npc_cl_ctfhud")
local cvScore = GetConVar("q3npc_cl_scorehud")
local cvCross = GetConVar("q3npc_cl_crosshair")
local cvStyle = GetConVar("q3npc_cl_crosshairstyle")
local armorMd3
local function drawArmor(x, y, w, h)
	armorMd3 = armorMd3 or Q3NPC.LoadMD3("models/powerups/armor/armor_yel.md3")
	if not armorMd3 then return end
	-- (the bar's own origin and spin: 90 in front, 10 down, a turn every 2 s)
	drawMD3(armorMd3, nil, x, y, w, h, (CurTime() * 180) % 360, 0, 90 * S, 0, -10 * S)
end

---------------------------------------------------------------------------
-- the bar
---------------------------------------------------------------------------
local function color(value)
	-- CG_DrawStatusBar's colors: yellow, white above 100, red at 25 or less
	if value > 100 then return 255, 255, 255 end
	if value > 25 then return 255, 176, 0 end
	return 255, 51, 51
end

hook.Add("HUDPaint", "Q3NPC_StatusBar", function()
	if not Q3NPC.UseHud() or not Q3NPC.Loaded or Q3NPC.SpecHUDOff() then return end
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply:Alive() or ply:InVehicle() then return end
	local u = ScrH() / 480
	local sx = ScrW() / 640
	local y = ScrH() - ICON * u
	local icon, cw, ch = ICON * u, CW * u, CH * u

	-- ammo (Quake III weapons: their own ammo; others: the clip or the reserve) and its icon, left
	local wep = ply:GetActiveWeapon()
	if IsValid(wep) then
		local ammo
		local qw = wep.Q3Weapon and Q3NPC.Weapons[wep.Q3Weapon]
		if qw then
			if qw.ammoName then ammo = ply:GetAmmoCount(qw.ammoName) end
		else
			local clip = wep:Clip1()
			if clip >= 0 then ammo = clip
			elseif wep:GetPrimaryAmmoType() >= 0 then ammo = ply:GetAmmoCount(wep:GetPrimaryAmmoType()) end
		end
		if ammo then
			local r, g, b = color(ammo > 5 and 100 or ammo)
			surface.SetDrawColor(r, g, b, 255)
			drawField(0, y, 3, ammo, cw, ch)
			if qw then
				surface.SetDrawColor(255, 255, 255, 255)
				surface.SetMaterial(mat("q3npc/icons/iconw_" .. wepIcons[wep.Q3Weapon] .. ".png"))
				surface.DrawTexturedRect((CW * 3 + 4) * u, y, icon, icon)
			end
		end
	end

	-- health, with the head beside it
	local hp = ply:Health()
	local hx = 185 * sx
	local r, g, b = color(hp)
	surface.SetDrawColor(r, g, b, 255)
	drawField(hx, y, 3, hp, cw, ch)
	drawHead(ply, hx + (CW * 3 + 4) * u, y, icon, icon)
	-- (CG_DrawStatusBarFlag: the flag you carry, beside the head, with the CTF HUD)
	if cvCtf:GetBool() and Q3NPC.CarriedFlag then
		local f = Q3NPC.CarriedFlag(ply)
		if IsValid(f) then
			-- CG_DrawFlagModel: the team's flag model in 3D, swaying side to side, centred on its bounds
			local md3 = Q3NPC.LoadMD3(f.FlagModel)
			local b = md3 and md3.bounds
			if b then
				local len = 0.5 * (b[6] - b[3])
				drawMD3(md3, nil, hx + (CW * 3 + 4) * u + icon, y, icon, icon, 60 * math.sin(CurTime() / 2), 0, len / TAN, 0.5 * (b[2] + b[5]), -0.5 * (b[3] + b[6]))
			end
		end
	end

	-- armor and its model, right
	local ar = ply:Armor()
	if ar > 0 then
		local ax = 370 * sx
		local r2, g2, b2 = color(ar)
		surface.SetDrawColor(r2, g2, b2, 255)
		drawField(ax, y, 3, ar, cw, ch)
		surface.SetDrawColor(255, 255, 255, 255)
		drawArmor(ax + (CW * 3 + 4) * u, y, icon, icon)
	end
end)

-- GMod's own health, armor and ammo panels stay out of the way
local hidden = { CHudHealth = true, CHudBattery = true, CHudAmmo = true, CHudSecondaryAmmo = true }
hook.Add("HUDShouldDraw", "Q3NPC_Crosshair", function(name)
	if name == "CHudCrosshair" and cvCross:GetBool() and Q3NPC.Loaded then return false end
end)
hook.Add("HUDShouldDraw", "Q3NPC_StatusBar", function(name)
	if hidden[name] and Q3NPC.UseHud() then return false end
	-- GMod's pickup list (ammo, weapon and item boxes at the right): Quake III shows a pickup icon and name instead
	if name == "CHudHistoryResource" and (Q3NPC.UseHud() or engine.ActiveGamemode() == "quake3") then return false end
end)

---------------------------------------------------------------------------
-- the crosshair (CG_DrawCrosshair): one of Quake III's ten, 24 of 480 high, coloured by your health and armor
-- (CG_ColorForHealth: white at 100 or more, through yellow to red)
---------------------------------------------------------------------------
local crossMats = {}
hook.Add("HUDPaint", "Q3NPC_Crosshair", function()
	if not cvCross:GetBool() or not Q3NPC.Loaded or Q3NPC.SpecHUDOff() then return end
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply:Alive() or ply:InVehicle() or ply:ShouldDrawLocalPlayer() then return end
	local wep = ply:GetActiveWeapon()
	if IsValid(wep) and (wep:GetClass() == "gmod_camera" or wep:GetClass() == "weapon_physgun") then return end
	local style = math.Clamp(cvStyle:GetInt(), 0, 9)
	local m = crossMats[style]
	if not m then m = Material("q3npc/gfx/2d/crosshair" .. string.char(97 + style) .. ".png", "smooth"); crossMats[style] = m end
	local hp = ply:Health()
	local eff = hp + math.min(ply:Armor(), hp * 0.66 / 0.34)
	local r, g, b = 255, 255, 255
	if hp <= 0 then g, b = 0, 0
	else
		g = eff > 60 and 255 or (eff < 30 and 0 or (eff - 30) / 30 * 255)
		b = eff >= 100 and 255 or (eff < 66 and 0 or (eff - 66) / 33 * 255)
	end
	-- (the images carry 4 clear pixels all round so the ring isn't cut off: 40 wide for Quake III's 32)
	local s = 24 * 1.25 * ScrH() / 480
	surface.SetDrawColor(r, g, b, 255)
	surface.SetMaterial(m)
	surface.DrawTexturedRect(ScrW() / 2 - s / 2, ScrH() / 2 - s / 2, s, s)
end)

---------------------------------------------------------------------------
-- score boxes (CG_DrawScores), bottom right above the status bar: free for all shows the leader's score and yours,
-- team games (CTF) the red and blue scores. The digits are Quake III's 16 pixel charset.
---------------------------------------------------------------------------
local scoreText = {}
local function score2(n)
	local t = scoreText[n]
	if not t then
		t = string.format("%2d", n)
		if n >= -99 and n <= 999 then scoreText[n] = t end
	end
	return t
end
local bigMat
local function drawBig(str, x, y, size)
	bigMat = bigMat or Material("q3npc/gfx/2d/bigchars.png", "smooth")
	surface.SetMaterial(bigMat)
	surface.SetDrawColor(255, 255, 255, 255)
	for i = 1, #str do
		local c = string.byte(str, i)
		if c ~= 32 then
			local u0, v0 = (c % 16) / 16, math.floor(c / 16) / 16
			surface.DrawTexturedRectUV(x + (i - 1) * size, y, size, size, u0, v0, u0 + 1 / 16, v0 + 1 / 16)
		end
	end
end
local selectMat
local flagMats = {}
local function flagMat(red, state)
	local k = (red and 10 or 20) + state
	local m = flagMats[k]
	if not m then m = Material("q3npc/icons/iconf_" .. (red and "red" or "blu") .. (state + 1) .. ".png", "smooth"); flagMats[k] = m end
	return m
end
-- flagState: nil (no flag shown) or 0 at base, 1 taken (the cross), 2 dropped (the question mark): CG_DrawScores puts
-- iconf_red1-3 / iconf_blu1-3 above the team's box, as wide as the box
local function scoreBox(x, y, text, size, r, g, b, a, outline, flagRed, flagState)
	local w = (#text * size) + 8
	x = x - w
	if flagState then
		surface.SetDrawColor(255, 255, 255, 255)
		surface.SetMaterial(flagMat(flagRed, flagState))
		surface.DrawTexturedRect(x, y - size - 12, w, size + 8)
	end
	surface.SetDrawColor(r, g, b, a)
	surface.DrawRect(x, y - 4, w, size + 8)
	if outline then
		-- (CG_DrawScores: the selectShader picture over the box, Quake III's yellowish thick outline)
		selectMat = selectMat or Material("q3npc/gfx/2d/select.png", "smooth")
		surface.SetDrawColor(255, 255, 255, 255)
		surface.SetMaterial(selectMat)
		surface.DrawTexturedRect(x, y - 4, w, size + 8)
	end
	drawBig(text, x + 4, y, size)
	return x
end

hook.Add("HUDPaint", "Q3NPC_ScoreBoxes", function()
	if not cvScore:GetBool() or not Q3NPC.Loaded or Q3NPC.SpecHUDOff() then return end
	local ply = LocalPlayer()
	if not IsValid(ply) then return end
	local u = ScrH() / 480
	local size = 16 * u
	local x, y = ScrW() - 4 * u, ScrH() - 60 * u
	local fr, fb = GetGlobal2Int("Q3CTFFlag" .. Q3NPC.TEAM_RED, 0), GetGlobal2Int("Q3CTFFlag" .. Q3NPC.TEAM_BLUE, 0)
	if fr ~= 0 or fb ~= 0 then
		-- team game: blue on the right, red left of it, a box outlined for your own team
		local mine = Q3NPC.PlayerTeam and Q3NPC.PlayerTeam(ply) or 0
		x = scoreBox(x, y, score2(GetGlobal2Int("Q3CTFBlue", 0)), size, 0, 0, 255, 84, mine == Q3NPC.TEAM_BLUE, false, fb ~= 0 and fb - 1 or nil)
		scoreBox(x, y, score2(GetGlobal2Int("Q3CTFRed", 0)), size, 255, 0, 0, 84, mine == Q3NPC.TEAM_RED, true, fr ~= 0 and fr - 1 or nil)
		return
	end
	local board = Q3NPC.Leaderboard and Q3NPC.Leaderboard() or {}
	if #board == 0 then return end
	local me, name = nil, ply:Nick()
	for i, e in ipairs(board) do if not e.bot and e.name == name then me = i break end end
	local score = me and board[me].frags or 0
	local s1 = board[1].frags
	local s2 = score
	if me == 1 or s1 == score then s2 = board[2] and board[2].frags end
	-- (second place, or you if you are not first, on the right; first place left of it, blue when it is you)
	if s2 then
		local you = s1 ~= score and me ~= nil
		x = scoreBox(x, y, score2(s2), size, you and 0 or 128, you and 0 or 128, you and 255 or 128, 84, you)
	end
	scoreBox(x, y, score2(s1), size, s1 == score and 0 or 128, s1 == score and 0 or 128, s1 == score and 255 or 128, 84, s1 == score)
end)

---------------------------------------------------------------------------
-- railgun zoom: hold attack 2 with the railgun to zoom in (the view narrows to a quarter, the mouse slows with it)
---------------------------------------------------------------------------
local cvZoom = GetConVar("q3npc_cl_railzoom")
local zoom = 0 -- 0 = normal, 1 = fully zoomed
local zoomView = {}
local function zooming()
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply:Alive() then return false end
	local wep = ply:GetActiveWeapon()
	return IsValid(wep) and wep.Q3Weapon == 7 and ply:KeyDown(IN_ATTACK2) and cvZoom:GetBool()
end
-- CG_CalcFov: zoomed, the horizontal field of view goes to cg_zoomFov (22.5) over ZOOM_TIME (150 ms), linearly; the mouse
-- is scaled by the vertical field of view / 75 (cg.zoomSensitivity). Garry's Mod's fov is the one of a 4:3 screen, so the
-- 22.5 degrees across the real screen go in as 22.5 on 4:3: atan(tan(11.25) * (4/3) / aspect).
local ZOOM_FOV, ZOOM_TIME = 22.5, 0.15
local zoomTan = math.tan(math.rad(ZOOM_FOV / 2))
hook.Add("CalcView", "Q3NPC_RailZoom", function(ply, pos, ang, fov)
	zoom = math.Approach(zoom, zooming() and 1 or 0, FrameTime() / ZOOM_TIME)
	if zoom <= 0 then return end
	local target = math.deg(2 * math.atan(zoomTan * (4 / 3) * ScrH() / ScrW()))
	zoomView.origin, zoomView.angles, zoomView.fov = pos, ang, fov + (target - fov) * zoom
	return zoomView
end)
hook.Add("AdjustMouseSensitivity", "Q3NPC_RailZoom", function()
	if zoom <= 0 then return end
	local fovY = math.deg(2 * math.atan(zoomTan * ScrH() / ScrW()))
	return 1 + (fovY / 75 - 1) * zoom
end)

---------------------------------------------------------------------------
-- the notify lines (Con_DrawNotify): Quake III's kill messages (CG_Obituary) and, with its own setting, the chat, in
-- small text top left, four lines of 3 seconds each. Garry's Mod's kill feed is hidden meanwhile. A line is a list of
-- colours and strings, like chat.AddText.
---------------------------------------------------------------------------
local cvKill = GetConVar("q3npc_cl_killfeed")
local cvChatFeed = GetConVar("q3npc_cl_chatfeed")
local KILL_LINES, KILL_TIME = 4, 3
local feed = {}
local WHITE = Color(255, 255, 255)
function Q3NPC.KillFeedOn() return cvKill:GetBool() and Q3NPC.Loaded == true end
function Q3NPC.ChatFeedOn() return cvChatFeed:GetBool() and Q3NPC.Loaded == true end
function Q3NPC.NotifyAdd(parts)
	feed[#feed + 1] = { parts, CurTime() + KILL_TIME }
	while #feed > KILL_LINES do table.remove(feed, 1) end
end
-- (text per weapon: 1 gauntlet .. 9 BFG; %s = the killer; the victim goes in front)
local byWeapon = {
	"was pummeled by %s", "was machinegunned by %s", "was gunned down by %s", "ate %s's grenade", "ate %s's rocket",
	"was electrocuted by %s", "was railed by %s", "was melted by %s's plasmagun", "was blasted by %s's BFG",
}
local selfWeapon = { [4] = "tripped on his own grenade", [5] = "blew himself up", [8] = "melted himself", [9] = "should have used a smaller gun" }
-- (other addons' NPCs come as "#npc_class": the name Garry's Mod shows for them)
local function nice(name)
	if string.sub(name, 1, 1) == "#" then return language.GetPhrase(string.sub(name, 2)) end
	return name
end
net.Receive("q3npc_obit", function()
	local victim, killer, w = nice(net.ReadString()), nice(net.ReadString()), net.ReadUInt(4)
	if not Q3NPC.KillFeedOn() then return end
	local text
	if killer == "" or killer == victim then
		text = victim .. " " .. (selfWeapon[w] or "killed himself")
	else
		text = victim .. " " .. string.format(byWeapon[w] or "was killed by %s", killer)
	end
	Q3NPC.NotifyAdd({ WHITE, text })
end)
-- chat: the player's line goes to the notify lines instead of the chat box
hook.Add("OnPlayerChat", "Q3NPC_ChatFeed", function(ply, text, teamChat)
	if not Q3NPC.ChatFeedOn() then return end
	local name = IsValid(ply) and ply:Nick() or "Console"
	-- (the talk sound of Quake III's chat, as for the bots' lines)
	local cs = GetConVar("q3npc_bot_chat_sound")
	if not cs or cs:GetBool() then surface.PlaySound(Q3NPC.Sound("player/talk.wav")) end
	Q3NPC.NotifyAdd({ WHITE, teamChat and ("(" .. name .. ")") or name, WHITE, ": ", teamChat and Color(0, 255, 255) or Color(0, 255, 0), text })
	return true
end)
hook.Add("DrawDeathNotice", "Q3NPC_KillFeed", function()
	if Q3NPC.KillFeedOn() then return false end
end)
hook.Add("HUDPaint", "Q3NPC_KillFeed", function()
	if #feed == 0 then return end
	local now = CurTime()
	while feed[1] and feed[1][2] < now do table.remove(feed, 1) end
	if Q3NPC.SpecHUDOff() then return end
	-- (the console's 8 x 16 characters on a 1024 x 768 screen)
	local k = ScrH() / 768
	local cw, ch = 8 * k, 16 * k
	bigMat = bigMat or Material("q3npc/gfx/2d/bigchars.png", "smooth")
	surface.SetMaterial(bigMat)
	for line = 1, #feed do
		local y, x = (line - 1) * ch, 0
		surface.SetDrawColor(255, 255, 255, 255)
		for _, part in ipairs(feed[line][1]) do
			if isstring(part) then
				for i = 1, #part do
					local c = string.byte(part, i)
					if c ~= 32 then
						local u0, v0 = (c % 16) / 16, math.floor(c / 16) / 16
						surface.DrawTexturedRectUV(x, y, cw, ch, u0, v0, u0 + 1 / 16, v0 + 1 / 16)
					end
					x = x + cw
				end
			elseif part.r then
				surface.SetDrawColor(part.r, part.g, part.b, 255)
			end
		end
	end
end)
