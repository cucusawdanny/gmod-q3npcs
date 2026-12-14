-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Draws players who picked a Quake III model (sh_plymodel.lua) with the bot body code
-- (Q3NPC.DrawPlayer / SetupPlayer in cl_player.lua) instead of their engine model.

local EM = FindMetaTable("Entity")
local GetNW2String, GetNW2Int = EM.GetNW2String, EM.GetNW2Int
local models = Q3NPC.PlayerModels

-- your choice (Quake 3 Settings > Player): a character name, "" = your Garry's Mod player model
CreateClientConVar("q3npc_cl_model", "", true, true, "Your Quake III player model (character name), empty for your Garry's Mod model")

-- FULL QUAKE (Player page, off by default): Quake III movement, HUD, spawn, leaderboard and dead view in one switch.
-- The other settings stay as they are; this one just overrides them while it is on. (userinfo: the server reads it
-- for the movement and the spawn)
local cvFull = CreateClientConVar("q3npc_cl_fullquake", "0", true, false, "FULL QUAKE: ticks every Quake III setting below (each can be unticked after)")
CreateClientConVar("q3npc_cl_q3spawn", "0", true, true, "Spawn with the gauntlet and machine gun, like Quake III")
CreateClientConVar("q3npc_cl_onlyq3weapons", "0", true, true, "Only pick up Quake III weapons (not Half-Life 2 or other addons' weapons)")
CreateClientConVar("q3npc_cl_handicap", "100", true, true, "Quake III handicap 5-100 (100 = none): your maximum health and the percentage of your damage that others take")
CreateClientConVar("q3npc_cl_movement", "0", true, true, "Quake III movement for you")
local cvHud = CreateClientConVar("q3npc_cl_hud", "0", true, false, "Show the Quake III status bar (health, armor, ammo, your character's head) instead of GMod's HUD")
CreateClientConVar("q3npc_cl_ctfhud", "0", true, false, "Quake III CTF HUD: team scores and flag status, the flag you carry")
CreateClientConVar("q3npc_cl_killfeed", "0", true, false, "Quake III kill messages, top left, instead of Garry's Mod's kill feed")
CreateClientConVar("q3npc_cl_chatfeed", "0", true, false, "Chat and bot chat in the top left notify lines, like Quake III, instead of the chat box")
CreateClientConVar("q3npc_cl_ctfbox", "1", true, false, "The addon's own flag status and score box, top right (Quake III has none)")
CreateClientConVar("q3npc_cl_railzoom", "1", true, false, "Zoom in with the railgun (attack 2)")
CreateClientConVar("q3npc_cl_scorehud", "0", true, false, "Quake III score boxes (your score and the leader's, or the team scores) bottom right")
CreateClientConVar("q3npc_cl_crosshair", "0", true, false, "Quake III crosshair (coloured by your health) instead of GMod's")
CreateClientConVar("q3npc_cl_crosshairstyle", "4", true, false, "Which Quake III crosshair (0-9, Quake III default 4)")
function Q3NPC.UseHud() return cvHud:GetBool() end

-- FULL QUAKE is a shortcut: ticking it ticks each Quake III setting (they can be unticked one by one afterwards),
-- unticking it puts them back to their defaults
local fullOn = {
	q3npc_cl_hud = "1", q3npc_cl_q3spawn = "1", q3npc_cl_movement = "1", q3npc_cl_leaderboard = "1", q3npc_cl_ctfhud = "1",
	q3npc_cl_scorehud = "1", q3npc_cl_crosshair = "1", q3npc_cl_freedeadcam = "0", q3npc_cl_ctfbox = "0", q3npc_cl_killfeed = "1", q3npc_cl_chatfeed = "1", q3npc_friendlyfire = "1", q3npc_random_items = "1",
	q3npc_cl_hitsound = "1", q3npc_cl_announcer = "1", q3npc_cl_medals = "1", q3npc_cl_poweruphud = "1",
}
local fullOffOnly = { q3npc_cl_poweruphud = true }
cvars.AddChangeCallback("q3npc_cl_fullquake", function(_, _, new)
	local on = tonumber(new) ~= 0
	for name, v in pairs(fullOn) do
		if on then
			RunConsoleCommand(name, v)
		elseif not fullOffOnly[name] then
			local cv = GetConVar(name)
			if cv then RunConsoleCommand(name, cv:GetDefault()) end
		end
	end
end, "Q3NPC_FullQuake")

-- a model picked while the characters were in GMod's Player Model window (cl_playermodel "q3npc_<model>"
-- or "q3npc_<model>__<skin>") moves to the addon's setting; GMod's own choice goes back to the default
hook.Add("InitPostEntity", "Q3NPC_PlyModelMigrate", function()
	local old = GetConVar("cl_playermodel")
	local v = old and old:GetString() or ""
	if string.sub(v, 1, 6) == "q3npc_" then
		local m = string.match(string.sub(v, 7), "^[^_]+") or ""
		if models[m] then RunConsoleCommand("q3npc_cl_model", m) end
		RunConsoleCommand("cl_playermodel", "kleiner")
	end
end)

-- model and skin of a player's Q3 body (nil: not using one). The character's default (free for all)
-- skin; teams switch it like Quake III: red / blue when the player joined that team.
function Q3NPC.PlyModelSkin(ply)
	local m = GetNW2String(ply, "Q3PlyModel", "")
	local info = models[m]
	if not info then return nil end
	local t = GetNW2Int(ply, "Q3NPCTeam", 0)
	local s = GetNW2String(ply, "Q3PlySkin", "default")
	if not info.skins[s] then s = "default" end
	if t == Q3NPC.TEAM_RED and info.skins.red then s = "red"
	elseif t == Q3NPC.TEAM_BLUE and info.skins.blue then s = "blue" end
	return m, s
end

function Q3NPC.PlyIsQ3(ply)
	return models[GetNW2String(ply, "Q3PlyModel", "")] ~= nil
end

-- players drawn this frame (opaque pass), for the translucent pass; one array, reused
local drawn, nDrawn, drawnFrame = {}, 0, -1
local LocalPlayer = LocalPlayer

hook.Add("PrePlayerDraw", "Q3NPC_PlyDraw", function(ply)
	if not Q3NPC.Loaded then return end
	local m = GetNW2String(ply, "Q3PlyModel", "")
	if m == "" or not models[m] then
		if ply.q3NoShadow then ply.q3NoShadow = nil ply:DrawShadow(true) end
		return
	end
	if not ply:Alive() then return true end -- (the dead body is drawn by the corpse pass below, never the engine model)
	if not ply.q3NoShadow then ply.q3NoShadow = true ply:DrawShadow(false) end -- (Q3's own shadow is drawn)
	if not Q3NPC.SetupPlayer(ply) then return end -- (model not loaded yet: the stand-in stays visible)
	local fn = FrameNumber()
	if fn ~= drawnFrame then drawnFrame, nDrawn = fn, 0 end
	Q3NPC.DrawPlayer(ply, false)
	nDrawn = nDrawn + 1
	drawn[nDrawn] = ply
	return true
end)

-- The dead body of a player with a Quake III character is its own entity (q3npc_corpse, drawn like a bot's
-- body); the server takes GMod's ragdoll of the player away in the tick it is made (sv_plyvoice.lua).
--
-- The view of a dead player is Quake III's (CG_OffsetFirstPersonView, health <= 0): from where the body lies, at
-- DEAD_VIEWHEIGHT (-16 units from the box centre, 8 above the floor), turned to face the killer (STAT_DEAD_YAW,
-- sent as Q3DeadYaw), roll 40 and pitch -15. It follows the body entity wherever it goes (a mover, a fall) and stays
-- where it was last when the body has sunk away. The player's own body is not drawn in this view (Q3 draws it
-- only in a mirror), until the next life.
local S = Q3NPC.SCALE
-- Your choice (Quake 3 Settings > Player): 0 = Quake III's dead view above, 1 = a camera you turn freely around the
-- body, like Garry's Mod's (the body is drawn, the mouse orbits it, the view keeps off walls)
local cvDeadCam = CreateClientConVar("q3npc_cl_freedeadcam", "1", true, false, "Dead view of a Quake III player model: 1 = free camera around your body (default), 0 = Quake III's")
function Q3NPC.DeadCamFree() return cvDeadCam:GetBool() end
local deadView = { origin = Vector(), angles = Angle() }
local deadPos, deadHave = Vector(), false
local orbitTr, orbitOut = { mins = Vector(-4, -4, -4), maxs = Vector(4, 4, 4), mask = MASK_SOLID_BRUSHONLY }, {}
orbitTr.output = orbitOut
orbitTr.start, orbitTr.endpos = Vector(), Vector()
local ORBIT_DIST = 90
hook.Add("CalcView", "Q3NPC_PlyDeadView", function(ply, origin, angles, fov, znear, zfar)
	if ply ~= LocalPlayer() then return end
	if ply:Alive() then deadHave = false return end
	if not models[GetNW2String(ply, "Q3PlyModel", "")] then return end
	local c = ply:GetNW2Entity("Q3Corpse")
	if IsValid(c) then
		-- (a sinking body does not take the camera down with it)
		if not c:GetNW2Bool("Q3Sink", false) or not deadHave then
			local p = c:GetPos()
			deadPos:SetUnpacked(p.x, p.y, p.z)
			deadHave = true
		end
	elseif not deadHave then
		local p = ply:GetPos()
		deadPos:SetUnpacked(p.x, p.y, p.z)
		deadHave = true
	end
	if Q3NPC.DeadCamFree() then
		-- free orbit: around the middle of the body, where the mouse looks
		local cz = deadPos.z + Q3NPC.ORIGIN_Z
		local fw = angles:Forward()
		local d = ORBIT_DIST * S
		orbitTr.start:SetUnpacked(deadPos.x, deadPos.y, cz)
		orbitTr.endpos:SetUnpacked(deadPos.x - fw.x * d, deadPos.y - fw.y * d, cz - fw.z * d)
		util.TraceHull(orbitTr)
		local hp = orbitOut.HitPos
		deadView.origin:SetUnpacked(hp.x, hp.y, hp.z)
		deadView.angles:SetUnpacked(angles.p, angles.y, 0)
		deadView.fov, deadView.znear, deadView.zfar, deadView.drawviewer = fov, znear, zfar, true
		return deadView
	end
	deadView.origin:SetUnpacked(deadPos.x, deadPos.y, deadPos.z + (Q3NPC.ORIGIN_Z - 16 * S))
	deadView.angles:SetUnpacked(-15, ply:GetNW2Float("Q3DeadYaw", angles.y), 40)
	deadView.fov, deadView.znear, deadView.zfar, deadView.drawviewer = fov, znear, zfar, false
	return deadView
end)

hook.Add("PostDrawTranslucentRenderables", "Q3NPC_PlyDrawT", function(depth, sky)
	if depth or sky or drawnFrame ~= FrameNumber() then return end
	local me = LocalPlayer()
	-- (the list is of the bodies drawn in THIS view: a mirror or portal view of the map pack draws your own body
	-- for the reflection, and the next view in the same frame must not draw it again, with the camera inside it)
	local firstPerson = not me:ShouldDrawLocalPlayer()
	local n = nDrawn
	nDrawn = 0
	for i = 1, n do
		local ply = drawn[i]
		if IsValid(ply) and not (ply == me and firstPerson) then
			Q3NPC.DrawPlayer(ply, true)
			-- the muzzle light the weapon's world model would have added
			local st = ply.q3state
			if st and st.flash and st.weapon and st.muzzle then
				local c = st.weapon.flashColor
				Q3NPC.AddLight(st.muzzle, 300 + math.random(0, 31), c.r / 255, c.g / 255, c.b / 255, ply ~= me or nil)
			end
		end
	end
end)

-- Your keys (Quake 3 Settings > Player): the personal teleporter and the taunt. (Addons may not use the "bind"
-- command, so the keys are the addon's own settings.)
-- (sent to the server as userinfo: it reacts to PlayerButtonDown like GMod's own tools, sv_combat.lua; nothing to poll here)
CreateClientConVar("q3npc_cl_key_use", "0", true, true, "Key that uses your personal teleporter / medkit (0 = none)")
CreateClientConVar("q3npc_cl_key_taunt", "0", true, true, "Key that taunts (0 = none)")
