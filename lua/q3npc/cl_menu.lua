-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Spawn menu: Utilities > Quake III NPCs, and right-click options on bots

-- the stock controls put the label in a fixed-width column that cuts long text off; these put a
-- wrapping label on its own line and give the control the full width
-- every adjustable option shows its default (the convar's own): in the title, or in the help line
local function defStr(cvar, kind)
	local cv = GetConVar(cvar)
	local d = cv and cv:GetDefault()
	if not d then return nil end
	if kind == "bool" then return tonumber(d) ~= 0 and "on" or "off" end
	return tostring(tonumber(d) or d)
end
local function withDefault(text, cvar, kind)
	if string.find(text, "efault", 1, true) then return text end
	local d = defStr(cvar, kind)
	return d and (text .. " (default: " .. d .. ")") or text
end

local function slider(p, text, cvar, min, max, dec)
	p:Help(withDefault(text, cvar))
	local s = p:NumSlider("", cvar, min, max, dec)
	s.Label:SetVisible(false)
	local layout = s.PerformLayout
	s.PerformLayout = function(self, w, h)
		if layout then layout(self, w, h) end
		self.Label:SetWide(0)
	end
	return s
end

local function combo(p, text, cvar)
	local lbl = p:Help(text)
	local c = vgui.Create("DComboBox", p)
	c:SetTall(22)
	-- the default choice is named in the title once the choices are added
	local cv = GetConVar(cvar)
	local def = cv and cv:GetDefault()
	local addChoice = c.AddChoice
	c.AddChoice = function(self, label, data, ...)
		if def and tostring(data) == def and not string.find(text, "efault", 1, true) then lbl:SetText(text .. " (default: " .. label .. ")") end
		return addChoice(self, label, data, ...)
	end
	-- write the choice ourselves (DComboBox doesn't reliably push its data to the convar) and
	-- show the convar's current value when the panel opens or it changes elsewhere
	c.OnSelect = function(_, _, _, data) RunConsoleCommand(cvar, tostring(data)) end
	c.Think = function(s)
		local v = GetConVar(cvar):GetString()
		if s.q3shown == v then return end
		s.q3shown = v
		for id, d in pairs(s.Data or {}) do
			if tostring(d) == v then s:SetText(s:GetOptionText(id)) return end
		end
	end
	p:AddItem(c)
	return c
end

-- Quake Live style colour picker writing "r g b" into a color1/color2 convar
local function railColorPicker(p, text, cvar, default)
	p:Help(text)
	local mixer = vgui.Create("DColorMixer", p)
	mixer:SetPalette(true)
	mixer:SetAlphaBar(false)
	mixer:SetWangs(true)
	mixer:SetTall(150)
	local c = Q3NPC.ParseRailColor(GetConVar(cvar):GetString()) or Q3NPC.ParseRailColor(default)
	mixer:SetColor(c)
	mixer.ValueChanged = function(_, col)
		RunConsoleCommand(cvar, string.format("%d %d %d", col.r, col.g, col.b))
	end
	p:AddItem(mixer)
	return mixer
end

local function check(p, text, cvar, help)
	local d = defStr(cvar, "bool")
	if help then
		if d and not string.find(help .. text, "efault", 1, true) then help = help .. " (Default: " .. d .. ".)" end
	elseif d and not string.find(text, "efault", 1, true) then
		text = text .. " (default: " .. d .. ")"
	end
	local c = p:CheckBox(text, cvar)
	if help then p:ControlHelp(help) end
	return c
end

local function botSettings(p)
		p:ClearControls()
		p:Help("Settings used when you spawn a bot from the NPC tab (category \"Quake III Arena\").")

		local team = combo(p, "Team for new bots", "q3npc_cl_team")
		for i = 0, 3 do team:AddChoice(Q3NPC.TeamNames[i], i) end

		-- difficulty: the five skirmish skill icons from Quake III's menu
		p:Help("Difficulty")
		local picker = vgui.Create("DPanel", p)
		picker:SetTall(84)
		picker:SetPaintBackground(false)
		local current = function() return math.Clamp(math.Round(GetConVar("q3npc_cl_skill"):GetFloat()), 1, 5) end
		local label = vgui.Create("DLabel", picker)
		label:SetFont("DermaLarge")
		label:SetTextColor(Color(20, 20, 20)) -- the panel background is light grey
		label:SetContentAlignment(5)
		label:Dock(BOTTOM)
		label:SetTall(30)
		label.Think = function(s)
			local txt = Q3NPC.SkillName(GetConVar("q3npc_cl_skill"):GetFloat())
			if s:GetText() ~= txt then s:SetText(txt) end
		end
		local row = vgui.Create("DPanel", picker)
		row:Dock(FILL)
		row:SetPaintBackground(false)
		local icons = {}
		for i = 1, 5 do icons[i] = Material("q3npc/menu/art/skill" .. i .. ".png", "smooth") end
		row.PerformLayout = function(s, w, h)
			local size = math.min(h, (w - 4 * 6) / 5)
			local total = size * 5 + 4 * 6
			for i, b in ipairs(s.buttons or {}) do
				b:SetSize(size, size)
				b:SetPos((w - total) / 2 + (i - 1) * (size + 6), (h - size) / 2)
			end
		end
		row.buttons = {}
		for i = 1, 5 do
			local b = vgui.Create("DButton", row)
			b:SetText("")
			b:SetTooltip(Q3NPC.SkillNames[i])
			b.Paint = function(s, w, h)
				local sel = current() == i
				local hover = s:IsHovered()
				surface.SetDrawColor(sel and Color(200, 40, 20) or (hover and Color(90, 90, 90) or Color(30, 30, 30)))
				surface.DrawRect(0, 0, w, h)
				surface.SetMaterial(icons[i])
				surface.SetDrawColor(255, 255, 255, sel and 255 or (hover and 230 or 140))
				surface.DrawTexturedRect(3, 3, w - 6, h - 6)
			end
			b.DoClick = function()
				RunConsoleCommand("q3npc_cl_skill", tostring(i))
				surface.PlaySound("q3npc/misc/menu1.wav")
			end
			row.buttons[i] = b
		end
		p:AddItem(picker)
		slider(p, "Fine skill (between levels)", "q3npc_cl_skill", 1, 5, 1)
		p:ControlHelp("Fractional skills blend the bot's skill tables like Quake III does.")
		local applyAll = p:Button("Apply to all bots (admin)")
		applyAll.DoClick = function() RunConsoleCommand("q3npc_setskill_all", GetConVar("q3npc_cl_skill"):GetString()) end

		local wep = combo(p, "Extra starting weapon", "q3npc_cl_weapon")
		wep:AddChoice("None (gauntlet + machinegun)", "")
		wep:AddChoice("Gauntlet only (no other weapons)", Q3NPC.GAUNTLET_ONLY)
		for i = 3, 9 do wep:AddChoice(Q3NPC.Weapons[i].name, Q3NPC.Weapons[i].key) end
		local bh = combo(p, "Behavior", "q3npc_cl_behavior")
		bh:AddChoice("Default (Quake III bot AI)", "default")
		bh:AddChoice("Crazy gauntlet (gauntlet only, charges without fear)", "crazy")
		bh:AddChoice("Warrior (never retreats, fights every enemy it sees)", "warrior")
		p:ControlHelp("Crazy gauntlet: only the gauntlet, runs straight at its enemy and never retreats. Warrior: all weapons, never retreats, always fights an enemy on sight; once the enemy is dead it goes back to collecting weapons and items.")

		local mm = combo(p, "Movement of bots you spawn (walking and crouching use Quake III's speeds)", "q3npc_cl_movemode")
		for _, o in ipairs({ { "Default (their own choice)", "default" }, { "Run only", "run" }, { "Slow walk only", "walk" },
			{ "Crouch only", "crouch" }, { "Slow walk and crouch", "walkcrouch" } }) do
			mm:AddChoice(o[1], o[2])
		end
		check(p, "HL2 NPC mode", "q3npc_cl_hl2mode",
			"Bots you spawn stand where they are, like Half-Life 2 NPCs. They still fight any enemy they see, then stay put again (no item runs or roaming).")

		p:Help("Server (admin):")
		local rs = combo(p, "Bots respawn after dying", "q3npc_respawn")
		rs:AddChoice("Off (bots stay dead)", "0")
		rs:AddChoice("Yes, where they were spawned", "1")
		rs:AddChoice("Yes, at a random spawn point (the spawn points in Quake 3 maps)", "2")
		slider(p, "Respawn delay (seconds)", "q3npc_respawn_delay", 0, 10, 1)
		check(p, "Quake 3 respawn timing", "q3npc_respawn_q3timing",
			"Bots come back 1 to 2 seconds after dying, like Quake 3's bots pressing respawn (never sooner than the respawn delay). Off: exactly the respawn delay.")
		check(p, "Quake 3 skill handicap", "q3npc_skill_handicap",
			"Like Quake 3: skill 1, 2 and 3 bots have 50, 70 and 90 maximum health and deal 50, 70 and 90% damage. Skill 4 and 5 are full strength. Off: every skill has full health and damage.")
		check(p, "Infinite ammo", "q3npc_infinite_ammo")
		check(p, "Spawn with all weapons", "q3npc_all_weapons")
		check(p, "Red/blue bots fight NPCs", "q3npc_team_attack_npcs")
		check(p, "Use Quake 3 route data on Quake 3 maps", "q3npc_q3routes",
			"With a Quake 3 map loaded (map pack), bots also take the map's own routes like Quake 3 bots: jumps over gaps, barrier jumps onto ledges, drops off ledges and rocket jumps.")
		check(p, "Red/blue bots attack teamless players", "q3npc_team_attack_neutral_players")
		check(p, "Taunt after kills", "q3npc_taunts")
		slider(p, "Damage scale", "q3npc_damage_scale", 0, 5, 2)
		slider(p, "Corpse time (seconds)", "q3npc_corpse_time", 0, 30, 0)
		check(p, "NPC bots (experimental)", "q3npc_bot_npc",
			"Bots spawn as engine NPCs instead of NextBots: the same Quake III AI and the same bot settings, with the movement and pathfinding done in Lua. In our tests it is not faster than NextBots, so leave it off unless you want to try it. Applies to bots spawned after changing it.")
		check(p, "Far bots think less often (faster big battles)", "q3npc_bot_far_think",
			"Bots far from every player make their decisions every 200 ms instead of every 100 ms, the slowest rate Quake III's own bot_thinktime allows. Nearby bots are unchanged. Saves a lot of CPU with many bots on a big map.")
		slider(p, "Far bot distance", "q3npc_bot_far_dist", 500, 6000, 0)
		p:Help("Railgun colours of bots without a red/blue team:")
		local bc = vgui.Create("DComboBox", p)
		bc:SetTall(22)
		bc:AddChoice("Quake III default (red core, magenta rings)", "q3")
		bc:AddChoice("A different colour per bot", "random")
		bc:AddChoice("Same as my railgun colours", "mine")
		local cur = GetConVar("q3npc_bot_color1"):GetString()
		bc:SetValue(cur == "random" and "A different colour per bot" or (cur == "4" and "Quake III default (red core, magenta rings)" or "Custom (" .. cur .. ")"))
		bc.OnSelect = function(_, _, _, data)
			local c1, c2 = Q3NPC.DEFAULT_COLOR1, Q3NPC.DEFAULT_COLOR2
			if data == "random" then c1, c2 = "random", "random"
			elseif data == "mine" then
				c1, c2 = GetConVar("q3npc_cl_color1"):GetString(), GetConVar("q3npc_cl_color2"):GetString()
			end
			RunConsoleCommand("q3npc_bot_color1", c1)
			RunConsoleCommand("q3npc_bot_color2", c2)
		end
		p:AddItem(bc)
		p:Button("Remove all bots", "q3npc_removeall")
end

-- Quake 3 Settings tab: you (team, railgun colours, feedback), the game (pickups), effects
local function teamButtons(p)
	p:Help("Your team (red/blue bots won't shoot their team mates):")
	local row = vgui.Create("DPanel", p)
	row:SetTall(24)
	row:SetPaintBackground(false)
	row.buttons = {}
	for i, t in ipairs({ { "Join Red", "red" }, { "Join Blue", "blue" }, { "No team", "none" } }) do
		local b = vgui.Create("DButton", row)
		b:SetText(t[1])
		b.DoClick = function() RunConsoleCommand("q3npc_jointeam", t[2]) end
		row.buttons[i] = b
	end
	-- three equal buttons across the panel width
	row.PerformLayout = function(s, w, h)
		local bw = (w - 8) / 3
		for i, b in ipairs(s.buttons) do b:SetPos((i - 1) * (bw + 4), 0) b:SetSize(bw, h) end
	end
	p:AddItem(row)
end

-- Quake III player model: an icon per character (its free for all skin; joining red or blue switches
-- to the team skin). Not in GMod's Player Model window: your GMod model stays as you set it there.
local function modelPicker(p)
	p:Help("Your Quake III model (others see it too). Joining red or blue switches it to that team's skin. Quake III weapons show their own hand model in first person; other weapons use your Garry's Mod hands.")
	local cv = GetConVar("q3npc_cl_model")
	local scroll = vgui.Create("DScrollPanel", p)
	scroll:SetTall(345)
	local grid = vgui.Create("DIconLayout", scroll)
	grid:Dock(TOP)
	grid:SetSpaceX(3)
	grid:SetSpaceY(3)
	for _, e in ipairs(Q3NPC.PlyModelList) do
		local b = grid:Add("DImageButton")
		b:SetSize(56, 56)
		b:SetImage(e.icon or "icon16/user.png")
		b:SetTooltip(e.label)
		b:SetKeepAspect(true)
		b.DoClick = function() RunConsoleCommand("q3npc_cl_model", e.id) end
		-- the chosen character gets a frame
		b.PaintOver = function(s, w, h)
			if cv and cv:GetString() == e.id then
				surface.SetDrawColor(255, 200, 0, 255)
				surface.DrawOutlinedRect(0, 0, w, h, 2)
			end
		end
	end
	p:AddItem(scroll)
	local off = p:Button("Use my Garry's Mod player model")
	off.DoClick = function() RunConsoleCommand("q3npc_cl_model", "") end
end

local function playerBasic(p)
	p:ClearControls()
	teamButtons(p)
	modelPicker(p)
	p:Help("Your railgun colours (red/blue team play uses the team colour):")
	local m1 = railColorPicker(p, "Glow and rail core (color1)", "q3npc_cl_color1", Q3NPC.DEFAULT_COLOR1)
	local m2 = railColorPicker(p, "Rail rings (color2)", "q3npc_cl_color2", Q3NPC.DEFAULT_COLOR2)
	local reset = p:Button("Reset to Quake III default (red and magenta)")
	reset.DoClick = function()
		RunConsoleCommand("q3npc_cl_color1", Q3NPC.DEFAULT_COLOR1)
		RunConsoleCommand("q3npc_cl_color2", Q3NPC.DEFAULT_COLOR2)
		-- SetColor doesn't fire ValueChanged, so the convars keep the Q3 index form
		m1:SetColor(Q3NPC.ParseRailColor(Q3NPC.DEFAULT_COLOR1))
		m2:SetColor(Q3NPC.ParseRailColor(Q3NPC.DEFAULT_COLOR2))
	end

end

local function playerSettings(p)
	p:ClearControls()
	check(p, "FULL QUAKE", "q3npc_cl_fullquake",
		"Ticks every Quake III setting below at once (movement, HUD, crosshair, CTF HUD, score boxes, spawn, leaderboard, Quake III dead view, hit sound, announcer, medals, powerup HUD) to mimic the full Quake III experience. Untick any of them afterwards to tune it; unticking FULL QUAKE puts them back to their defaults.")
	check(p, "Quake III movement (for me)", "q3npc_cl_movement",
		"You run, accelerate, jump and air-strafe like in Quake III, whatever the server setting is.")
	check(p, "Quake III crosshair", "q3npc_cl_crosshair",
		"Quake III's crosshair, coloured by your health and armor, instead of Garry's Mod's.")
	local cs = combo(p, "Crosshair style", "q3npc_cl_crosshairstyle")
	for i = 0, 9 do cs:AddChoice("Crosshair " .. (i + 1), tostring(i)) end
	check(p, "Quake III CTF HUD", "q3npc_cl_ctfhud",
		"Capture the Flag: the flag you carry, shown in 3D beside your head in the Quake III HUD, like Quake III.")
	check(p, "Flag status and score box (top right)", "q3npc_cl_ctfbox",
		"The addon's own box with both team scores and the state of each flag. Quake III has none, so FULL QUAKE turns it off.")
	check(p, "Zoom with the railgun (attack 2)", "q3npc_cl_railzoom",
		"Hold attack 2 with the railgun in your hands to zoom in.")
	check(p, "Quake III kill messages", "q3npc_cl_killfeed",
		"Quake III's kill messages (like: Wrack was gunned down by Daemia), small white text top left for 3 seconds, instead of Garry's Mod's kill feed. FULL QUAKE turns it on.")
	check(p, "Quake III chat lines", "q3npc_cl_chatfeed",
		"Chat and bot chat show in the same top left lines as the kill messages (3 seconds each), like Quake III, instead of the chat box. FULL QUAKE turns it on.")
	check(p, "Quake III score boxes", "q3npc_cl_scorehud",
		"Bottom right: your score and the leader's in free for all, the red and blue scores in team games.")
	check(p, "Quake III movement (admin: for everyone)", "q3npc_movement",
		"Players run, accelerate, jump and air-strafe like in Quake III (strafe and circle jumping work), at the addon's scale. Off: Garry's Mod movement. ")
	check(p, "Quake III HUD", "q3npc_cl_hud",
		"Quake III's status bar instead of Garry's Mod's: ammo, health with your head in 3D (your Quake III character's, or your Garry's Mod model's), armor.")
	check(p, "Friendly fire (admin: team mates can hurt each other)", "q3npc_friendlyfire",
		"Team mates (red/blue bots and players on the same team) can hurt each other. Default on; FULL QUAKE turns it on too. Needs admin rights.")
	check(p, "Quake III spawn", "q3npc_cl_q3spawn",
		"You spawn like in Quake III: the gauntlet and the machine gun (100 bullets), 125 health counting down to 100 (no physgun or tool gun). Weapons you pick up stay until you die.")
	check(p, "Only pick up Quake III weapons", "q3npc_cl_onlyq3weapons",
		"Half-Life 2's weapons and other addons' weapons on the ground are left alone. The tool gun, physgun, camera and gravity gun still come.")
	local hc = combo(p, "Handicap (Quake III: your maximum health, and the percentage of your damage that others take)", "q3npc_cl_handicap")
	hc:AddChoice("None", "100")
	for v = 95, 5, -5 do hc:AddChoice(tostring(v), tostring(v)) end
	check(p, "Free camera around your body when dead", "q3npc_cl_freedeadcam", "On: like Garry's Mod, you turn the camera freely around your body. Off: Quake III's dead view (the camera stays at the body, turned to your killer and tilted).")

	p:Help("Keys (click the box, then press the key; default: none):")
	local function binder(label, cvar)
		p:Help(label)
		local b = vgui.Create("DBinder", p)
		b:SetTall(24)
		local cv = GetConVar(cvar)
		b:SetValue(cv:GetInt())
		b.OnChange = function(_, key) RunConsoleCommand(cvar, tostring(key or 0)) end
		p:AddItem(b)
	end
	binder("Use the personal teleporter (or medkit) you carry:", "q3npc_cl_key_use")
	binder("Taunt (the character's gesture and taunt voice):", "q3npc_cl_key_taunt")

	p:Help("Feedback:")
	check(p, "Hit sound when you damage something", "q3npc_cl_hitsound")
	check(p, "Announcer (excellent, impressive, humiliation, lead changes)", "q3npc_cl_announcer")
	check(p, "Award medals on screen", "q3npc_cl_medals")
	check(p, "Active powerups on the HUD (icon + seconds left)", "q3npc_cl_poweruphud")
	p:Button("Reset scores and medals (admin)", "q3npc_resetscores")
	p:Button("Spectate the bots (toggle)", "q3npc_spectate")
	p:Help("Spectating: attack / attack 2 switch bots, jump changes the view (first person, follow cam with free mouse panning, free fly), mouse wheel sets the follow distance, use stops. Console: q3npc_spectate 1, 2 or 3 picks the view.")

	check(p, "Show bot names", "q3npc_cl_names")
	local ns = combo(p, "Name display", "q3npc_cl_namestyle")
	ns:AddChoice("Quake III (name above the crosshair, fades)", "0")
	ns:AddChoice("Detailed (team, skill, health, armor)", "1")
end

local function itemSettings(p)
	p:ClearControls()
	p:Help("Leaderboard:")
	check(p, "Quake III leaderboard on the scoreboard key (Tab)", "q3npc_cl_leaderboard",
		"Every player and bot with score (frags, plus 5 per flag capture like Quake III), deaths, captures and ping, highest score first. Off: GMod's own scoreboard. FULL QUAKE turns it on for you.")
	p:Button("Reset scores, medals and flags (admin)", "q3npc_resetscores")
	p:ControlHelp("Sets every score, death count, capture and medal back to 0, and sends both CTF flags home.")

	p:Help("Pickups (admin):")
	check(p, "Items respawn after being picked up", "q3npc_item_respawn")
	slider(p, "Respawn time in seconds (0 = Quake III times: health 35, armor 25, weapons 5, ammo 40, powerups 120)", "q3npc_item_respawn_time", 0, 180, 0)
	check(p, "Random Quake III items on other maps (admin)", "q3npc_random_items", "For Half-Life 2 and other maps without Quake III items: weapons, ammo, health, armor and powerups turn up around you, out of sight, and the ones left behind go. FULL QUAKE turns it on. Not used on Quake III maps.")
	slider(p, "Most random items in the world at once", "q3npc_random_items_max", 4, 100, 0)
	check(p, "Drop powerups on death", "q3npc_drop_powerups", "Like Quake III: a dying bot or player drops quad, haste and regeneration with the time they had left.")

	p:Help("Capture the Flag (admin):")
	slider(p, "Captures to win (0 = no limit, Quake III default 8)", "q3npc_ctf_capturelimit", 0, 25, 0)
	p:ControlHelp("When a team reaches it, that team wins: the score shows for a few seconds, then a new match starts (scores to 0, flags home).")
end

local function effectSettings(p)
	p:ClearControls()
	check(p, "Impact marks", "q3npc_cl_marks")
	check(p, "Blob shadows under bots", "q3npc_cl_shadows")
	slider(p, "Ejected shells stay for (ms, 0 = off)", "q3npc_cl_brasstime", 0, 10000, 0)
	local rs = combo(p, "Rail gun trail", "q3npc_cl_oldrail")
	rs:AddChoice("Quake III 1.32 default (core beam)", "1")
	rs:AddChoice("Core and spiral rings", "0")
	slider(p, "Rail gun trail time (ms, Quake III default 400)", "q3npc_cl_railtrailtime", 100, 3000, 0)
	slider(p, "Smooth animation distance", "q3npc_cl_lerpdist", 0, 5000, 0)
	p:ControlHelp("Bots closer than this many units animate smoothly (frames blended like Quake III). Further away they step between frames, which is cheaper. 0 = never smooth.")
	check(p, "Always show jump pad aim (arc and target)", "q3npc_cl_padaim", "Otherwise they show while the tool gun has the Jump Pad or Teleporter tool selected.")
	p:Help("Performance:")
	check(p, "GMod multicore rendering (recommended)", "q3npc_cl_mcore",
		"Switches on Garry's Mod's multicore rendering (gmod_mcore_test 1) when you join a game. In testing it raised the frame rate of a 20-bot fight by about half. Uncheck it to turn multicore rendering off again (for example if your game becomes unstable).")
end

-- multicore rendering: the addon's own setting (on by default) drives GMod's gmod_mcore_test. Applied
-- when the game starts and whenever the box is ticked or cleared; GMod switches it live.
local cvMcore = CreateClientConVar("q3npc_cl_mcore", "1", true, false, "Turn on Garry's Mod multicore rendering (gmod_mcore_test) for better frame rates in big fights")
local function applyMcore()
	local gm = GetConVar("gmod_mcore_test")
	if not gm then return end
	local want = cvMcore:GetBool() and "1" or "0"
	if gm:GetString() ~= want then RunConsoleCommand("gmod_mcore_test", want) end
end
cvars.AddChangeCallback("q3npc_cl_mcore", function() applyMcore() end, "Q3NPC_Mcore")
hook.Add("InitPostEntity", "Q3NPC_Mcore", function() timer.Simple(1, applyMcore) end)

hook.Add("AddToolMenuTabs", "Q3NPC_Tab", function()
	spawnmenu.AddToolTab("Quake3Settings", "Quake 3 Settings", "q3npc/icon16/q3.png")
end)

-- Bot Chat: Quake III's bot chat (lines, replies, team chat commands), its own page
local function chatSettings(p)
	p:ClearControls()
	p:Help("Server (admin): Quake III's bot chat. Bots type with a balloon over their heads, say lines from their own Quake III chat files, answer what is said in the chat and take orders in team chat.")
	check(p, "Bot chat", "q3npc_bot_chat",
		"Bots chat like Quake III's bots: lines from Quake III's chat files when they enter, kill, die or get hit, with the typing balloon over their heads. Off: no chat (taunts after kills have their own switch).")
	check(p, "Fast bot chat", "q3npc_bot_fastchat",
		"Like Quake III's bot_fastchat: bots chat at every chance instead of rolling their character's chat chance (still at most one line every 25 seconds).")
	check(p, "Show bot chat in the chat box", "q3npc_bot_chat_show",
		"Bot lines appear in the chat box, like Quake III's chat lines: name, then the text in green; team chat in cyan, a bot telling you something in magenta. Off: you only see the typing balloon over the bots.")
	check(p, "Bot chat sound", "q3npc_bot_chat_sound",
		"Play Quake III's chat sound (sound/player/talk.wav) when a bot line arrives, like Quake III does for every chat message.")
	slider(p, "Seconds between a bot's chats (Quake III: 25)", "q3npc_bot_chat_interval", 0, 120, 0)
	slider(p, "Bot typing time in seconds (Quake III: 2)", "q3npc_bot_chat_time", 0, 10, 1)
	check(p, "Bots reply to chat", "q3npc_bot_chat_reply",
		"Bots answer what players and other bots type in the chat, with Quake III's reply chats (rchat.c). How often depends on each bot's character and on how many bots there are, like in Quake III. Off: bots never answer, they only say their own lines.")
	check(p, "Team chat commands", "q3npc_bot_chat_commands",
		"Red and blue team bots obey what you type in team chat (for example: follow me, get the flag, defend the base, rush the base, return the flag, what are you doing, dismissed). Say the bot's name first to give the order to one bot. A bot answers you directly when you give it an order.")
	check(p, "Bots chat in team play", "q3npc_bot_chat_team",
		"Red and blue team bots tell their team what they are doing in team chat: I'm going to get the enemy flag, I will defend the base, who is the team leader. Off (default): no such team lines. Orders you give still work, and a bot still answers you directly.")
end

-- Admin: put every Quake 3 setting (yours and the server's) back to its default
local function adminSettings(p)
	p:ClearControls()
	p:Help("Admin: reset every Quake 3 setting of this addon to its default value: your own settings (client) and, for admins, the server settings (bots, rules, items, movement).")
	local b = p:Button("Reset all Quake 3 settings to default")
	b.DoClick = function()
		Derma_Query("Reset every Quake 3 setting to its default?", "Quake 3 Settings", "Reset", function()
			for _, name in ipairs(Q3NPC.CvarNames or {}) do
				local cv = GetConVar(name)
				if cv then RunConsoleCommand(name, cv:GetDefault()) end
			end
			RunConsoleCommand("q3npc_reset_settings")
			chat.AddText(Color(255, 200, 0), "[Quake 3] settings reset to default.")
		end, "Cancel")
	end
	p:ControlHelp("Server settings only change if you are an admin. Reopen the Quake 3 Settings pages to see the new values.")
end

hook.Add("PopulateToolMenu", "Q3NPC_Menu", function()
	spawnmenu.AddToolMenuOption("Quake3Settings", "Admin", "q3npc_q3_admin", "Reset Settings", "", "", adminSettings)
	local function bots(p) p:ClearControls() botSettings(p) end
	spawnmenu.AddToolMenuOption("Quake3Settings", "Quake III", "q3npc_q3_bots", "Bots", "", "", bots)
	spawnmenu.AddToolMenuOption("Quake3Settings", "Quake III", "q3npc_q3_chat", "Bot Chat", "", "", chatSettings)
	spawnmenu.AddToolMenuOption("Quake3Settings", "Quake III", "q3npc_q3_playerbasic", "Player basic", "", "", playerBasic)
	spawnmenu.AddToolMenuOption("Quake3Settings", "Quake III", "q3npc_q3_player", "Player advanced", "", "", playerSettings)
	spawnmenu.AddToolMenuOption("Quake3Settings", "Quake III", "q3npc_q3_items", "Items & Rules", "", "", itemSettings)
	spawnmenu.AddToolMenuOption("Quake3Settings", "Quake III", "q3npc_q3_effects", "Effects", "", "", effectSettings)
end)
-- pop-up when bots are spawned on a map without a navigation mesh
net.Receive("q3npc_nonavmesh", function()
	if IsValid(Q3NPC.NavPopup) then return end
	local f = vgui.Create("DFrame")
	Q3NPC.NavPopup = f
	f:SetTitle("Quake III NPCs")
	f:SetSize(480, 220)
	f:Center()
	f:MakePopup()
	f:SetDraggable(true)
	f:SetBackgroundBlur(false)

	local head = vgui.Create("DLabel", f)
	head:SetFont("DermaLarge")
	head:SetText("This map has no navigation mesh")
	head:SetTextColor(Color(255, 200, 60))
	head:SetContentAlignment(5)
	head:Dock(TOP)
	head:SetTall(40)

	local body = vgui.Create("DLabel", f)
	body:SetFont("DermaDefaultBold")
	body:SetWrap(true)
	body:SetContentAlignment(5)
	body:Dock(FILL)
	body:DockMargin(16, 4, 16, 4)
	local admin = LocalPlayer():IsAdmin()
	body:SetText("Bots need it to walk around. Without it they stand still or walk into walls.\n\n"
		.. (admin and "Generate it once for this map. It takes a minute and the map reloads when it's done."
			or "Ask an admin to generate it (console: sv_cheats 1, then nav_generate)."))

	local row = vgui.Create("DPanel", f)
	row:SetPaintBackground(false)
	row:Dock(BOTTOM)
	row:SetTall(30)
	row:DockMargin(16, 0, 16, 4)
	local later = vgui.Create("DButton", row)
	later:SetText(admin and "Later" or "OK")
	later:Dock(RIGHT)
	later:SetWide(120)
	later.DoClick = function() f:Close() end
	if admin then
		local gen = vgui.Create("DButton", row)
		gen:SetText("Generate it now")
		gen:SetFont("DermaDefaultBold")
		gen:Dock(LEFT)
		gen:SetWide(200)
		gen.DoClick = function()
			RunConsoleCommand("q3npc_navgenerate")
			f:Close()
		end
	end
end)