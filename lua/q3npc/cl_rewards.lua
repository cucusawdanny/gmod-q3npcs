-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Hit sound, announcer and award medals on the client (cg_playerstate.c CG_CheckLocalSounds,
-- cg_draw.c CG_DrawReward). Awards queue up like cg.rewardStack: each one shows for
-- REWARD_TIME (3 s, fading at the end) and plays its announcer line when it comes up.

local cvHit = CreateClientConVar("q3npc_cl_hitsound", "0", true, false, "Quake III hit sound when you damage something")
local cvAnnouncer = CreateClientConVar("q3npc_cl_announcer", "0", true, false, "Quake III announcer (excellent, impressive, humiliation, lead changes)")
local cvMedals = CreateClientConVar("q3npc_cl_medals", "0", true, false, "Show Quake III award medals")

local REWARD_TIME = 3
local medals = {
	excellent = { mat = "q3npc/menu/medals/medal_excellent.png", snd = "feedback/excellent.wav" },
	impressive = { mat = "q3npc/menu/medals/medal_impressive.png", snd = "feedback/impressive.wav" },
	gauntlet = { mat = "q3npc/menu/medals/medal_gauntlet.png", snd = "feedback/humiliation.wav" },
	-- Capture the Flag awards (EF_AWARD_CAP / _ASSIST / _DEFEND)
	capture = { mat = "q3npc/menu/medals/medal_capture.png", snd = "teamplay/flagcapture_yourteam.wav" },
	assist = { mat = "q3npc/menu/medals/medal_assist.png", snd = "feedback/assist.wav" },
	defend = { mat = "q3npc/menu/medals/medal_defend.png", snd = "feedback/defense.wav" },
}
local leadSounds = { takenlead = "feedback/takenlead.wav", tiedlead = "feedback/tiedlead.wav", lostlead = "feedback/lostlead.wav" }
local matCache = {}
local function mat(path)
	local m = matCache[path]
	if not m then m = Material(path, "smooth"); matCache[path] = m end
	return m
end

local function announce(path)
	local dbg = Q3NPC.Debug
	if dbg then dbg.announces = (dbg.announces or 0) + 1 end
	if cvAnnouncer:GetBool() then surface.PlaySound(Q3NPC.Sound(path)) end
end

net.Receive("q3npc_hit", function()
	local team = net.ReadBool()
	local dbg = Q3NPC.Debug
	if dbg then dbg.hits = (dbg.hits or 0) + 1 end
	if cvHit:GetBool() then
		surface.PlaySound(Q3NPC.Sound(team and "feedback/hit_teammate.wav" or "feedback/hit.wav"))
		if dbg then dbg.hitSounds = (dbg.hitSounds or 0) + 1 end
	end
end)

local stack = {}      -- waiting awards { kind, count }
Q3NPC.RewardStack = stack
local current, currentTime = nil, 0

net.Receive("q3npc_reward", function()
	local kind, count = net.ReadString(), net.ReadUInt(16)
	local dbg = Q3NPC.Debug
	if dbg then dbg.rewards = (dbg.rewards or "") .. kind .. "x" .. count .. " " end
	if leadSounds[kind] then
		announce(leadSounds[kind])
		return
	end
	if not medals[kind] then return end
	-- the same medal as the one on screen: stack onto it (new count, timer restarts) instead of
	-- queuing another, so a burst of kills doesn't announce "excellent" for half a minute after
	if current and current.kind == kind and RealTime() - currentTime <= REWARD_TIME then
		current.count = count
		currentTime = RealTime()
		if RealTime() - (current.sndTime or 0) > 1 then
			current.sndTime = RealTime()
			announce(medals[kind].snd)
		end
		return
	end
	for _, q in ipairs(stack) do
		if q.kind == kind then q.count = count return end
	end
	stack[#stack + 1] = { kind = kind, count = count }
	while #stack > 3 do table.remove(stack, 1) end -- never fall far behind the action
end)

local function nextReward()
	current = table.remove(stack, 1)
	currentTime = RealTime()
	if current then
		current.sndTime = RealTime()
		announce(medals[current.kind].snd)
	end
end

hook.Add("HUDPaint", "Q3NPC_Rewards", function()
	if Q3NPC.SpecHUDOff() then return end
	if not current or RealTime() - currentTime > REWARD_TIME then
		if #stack == 0 then current = nil return end
		nextReward()
	end
	if not cvMedals:GetBool() or not current then return end
	-- CG_FadeColor: full for most of the time, fading over the last 200 ms
	local left = REWARD_TIME - (RealTime() - currentTime)
	local alpha = left < 0.2 and left / 0.2 or 1
	-- Q3 lays it out on 640x480 (ICON_SIZE 48 at y 56); scaled down to sit with GMod's HUD
	local u = ScrH() / 864
	local icon = math.Round(48 * u)
	local y = math.Round(56 * u)
	local m = mat(medals[current.kind].mat)
	surface.SetDrawColor(255, 255, 255, 255 * alpha)
	surface.SetMaterial(m)
	if current.count >= 10 then
		local x = ScrW() / 2 - icon / 2
		surface.DrawTexturedRect(x + 2, y, icon - 4, icon - 4)
		draw.SimpleTextOutlined(tostring(current.count), "DermaLarge", ScrW() / 2, y + icon, Color(255, 255, 255, 255 * alpha),
			TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, 1, Color(0, 0, 0, 255 * alpha))
	else
		local x = ScrW() / 2 - current.count * icon / 2
		for _ = 1, current.count do
			surface.DrawTexturedRect(x + 2, y, icon - 4, icon - 4)
			x = x + icon
		end
	end
end)

---------------------------------------------------------------------------
-- CG_DrawPowerups: active powerups stacked at the bottom right, least time left at the bottom,
-- seconds left in the big status-bar digits, the icon pulsing for 200 ms on pickup (PULSE_SCALE
-- 1.5) and blinking once a second for the last 5 seconds
---------------------------------------------------------------------------
local cvPowerHud = CreateClientConVar("q3npc_cl_poweruphud", "1", true, false, "Show active Quake III powerups (icon + seconds left) on the HUD")
local powerups = Q3NPC.Powerups
local digitNames = { [0] = "zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine" }
local lastEnd, pulseKey, pulseTime = {}, nil, 0

-- CG_DrawField: right aligned in a field of `width` digits
local function drawField(x, y, width, value, cw, ch, r, g, b, a)
	local s = tostring(math.max(0, math.floor(value)))
	if #s > width then s = string.rep("9", width) end
	x = x + 2 + cw * (width - #s)
	surface.SetDrawColor(r, g, b, a)
	for i = 1, #s do
		surface.SetMaterial(mat("q3npc/gfx/2d/numbers/" .. digitNames[tonumber(s:sub(i, i))] .. "_32b.png"))
		surface.DrawTexturedRect(x, y, cw, ch)
		x = x + cw
	end
end

hook.Add("HUDPaint", "Q3NPC_Powerups", function()
	if Q3NPC.SpecHUDOff() then return end
	local ply = LocalPlayer()
	if not IsValid(ply) then return end
	local now = CurTime()
	local active = {}
	for _, p in ipairs(powerups) do
		local t = ply:GetNW2Float(p.nw, 0)
		-- a fresh pickup (or more time added) pulses the icon
		if t > (lastEnd[p.key] or 0) + 0.5 and t > now then pulseKey, pulseTime = p.key, RealTime() end
		lastEnd[p.key] = t
		if t > now and ply:Alive() then active[#active + 1] = { key = p.key, icon = p.icon, left = t - now } end
	end
	if #active == 0 or not cvPowerHud:GetBool() then return end
	table.sort(active, function(a, b) return a.left < b.left end)
	-- Q3 lays this out on 640x480 (ICON_SIZE 48, CHAR 32x48), scaled like the medals and lifted
	-- above GMod's ammo panel
	local u = ScrH() / 864
	local icon, cw, ch = 48 * u, 32 * u, 48 * u
	local right = ScrW() - 24 * u
	local y = ScrH() - 140 * u
	for _, p in ipairs(active) do
		y = y - icon
		-- colors[1] = { 1, 0.2, 0.2 }
		drawField(right - icon - cw * 2 - 4 * u, y, 2, p.left, cw, ch, 255, 51, 51, 255)
		local c = 255
		if p.left < 5 then c = 255 * (p.left - math.floor(p.left)) end -- POWERUP_BLINKS
		local size = icon
		local since = RealTime() - pulseTime
		if pulseKey == p.key and since < 0.2 then size = icon * (1 + 0.5 * (1 - since / 0.2)) end -- PULSE_TIME / PULSE_SCALE
		surface.SetDrawColor(c, c, c, 255)
		surface.SetMaterial(mat("q3npc/icons/" .. p.icon .. ".png"))
		surface.DrawTexturedRect(right - size, y + icon / 2 - size / 2, size, size)
	end
end)
-- CG_DrawHoldableItem: the carried teleporter / medkit at the right edge, half way down
hook.Add("HUDPaint", "Q3NPC_Holdable", function()
	if Q3NPC.SpecHUDOff() then return end
	local ply = LocalPlayer()
	if not IsValid(ply) or not ply:Alive() or not cvPowerHud:GetBool() then return end
	local h = ply:GetNW2String("Q3Holdable", "")
	if h == "" then return end
	local u = ScrH() / 864
	local icon = 48 * u
	local x, y = ScrW() - icon - 24 * u, (ScrH() - icon) / 2
	surface.SetDrawColor(255, 255, 255, 255)
	surface.SetMaterial(mat("q3npc/icons/" .. h .. ".png"))
	surface.DrawTexturedRect(x, y, icon, icon)
	local w = ply:GetActiveWeapon()
	local hint = (IsValid(w) and w.Q3Weapon) and "RELOAD" or "q3npc_useitem"
	draw.SimpleTextOutlined(hint, "DermaDefault", x + icon / 2, y + icon + 2, Color(255, 255, 255, 200), TEXT_ALIGN_CENTER, TEXT_ALIGN_TOP, 1, Color(0, 0, 0, 200))
end)
net.Receive("q3npc_globalsound", function()
	surface.PlaySound(Q3NPC.Sound(net.ReadString()))
end)
