-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Spectator mode: watch the Quake III bots (console: q3npc_spectate, or the Bot Settings button)
-- Modes (NW2Int "Q3SpecMode"): 1 first person (the bot's eyes), 2 follow cam (orbits the bot, mouse pans
-- around it freely like Counter-Strike's chase camera), 3 free fly.
-- Keys while spectating: attack = next bot, attack2 = previous bot, jump = next mode, use = leave, reload = hide/show the HUD.
-- The player is an engine spectator (OBS_MODE_CHASE on the bot, so its origin, sound and PVS follow the
-- bot; OBS_MODE_ROAMING for free fly). The client draws the camera (cl_spectate.lua).
local MODE_FIRST, MODE_CHASE, MODE_FREE = 1, 2, 3

local function bots()
	local list = {}
	for _, e in ipairs(ents.FindByClass("q3npc_bot*")) do
		if IsValid(e) and not e:GetGibbed() then list[#list + 1] = e end
	end
	table.sort(list, function(a, b) return a:EntIndex() < b:EntIndex() end)
	return list
end

-- the bot after (dir 1) or before (dir -1) the current one; living bots first
local function cycle(ply, dir)
	local list = bots()
	if #list == 0 then return nil end
	local cur = ply:GetNW2Entity("Q3SpecTarget")
	local idx = 0
	for i, e in ipairs(list) do if e == cur then idx = i break end end
	for step = 1, #list do
		local e = list[(idx - 1 + dir * step) % #list + 1]
		if not e:GetDead() then return e end
	end
	return list[(idx - 1 + dir) % #list + 1]
end

local function apply(ply)
	local mode = ply:GetNW2Int("Q3SpecMode", MODE_CHASE)
	local t = ply:GetNW2Entity("Q3SpecTarget")
	if mode ~= MODE_FREE and IsValid(t) then
		ply:Spectate(OBS_MODE_CHASE)
		ply:SpectateEntity(t)
	else
		local pos = ply:EyePos()
		ply:Spectate(OBS_MODE_ROAMING)
		ply:SpectateEntity(NULL)
		ply:SetPos(pos)
	end
end

local function setTarget(ply, t)
	-- (remember who it is: a respawned bot is a new entity sharing the old one's Lineage table)
	ply.q3SpecLin = IsValid(t) and t.Lineage or nil
	ply.q3SpecLost = nil
	ply:SetNW2Entity("Q3SpecTarget", t or NULL)
	apply(ply)
end

function Q3NPC.StartSpectate(ply, target, mode)
	if ply.q3Spec then
		if IsValid(target) then
			if mode then ply:SetNW2Int("Q3SpecMode", mode) end
			setTarget(ply, target)
		end
		return
	end
	ply.q3Spec = { pos = ply:GetPos(), ang = ply:EyeAngles() }
	ply:SetNW2Bool("Q3Spec", true)
	if ply:GetNW2Int("Q3SpecMode", 0) == 0 then ply:SetNW2Int("Q3SpecMode", MODE_CHASE) end
	ply:SetNoTarget(true) -- (HL2 NPCs ignore you too)
	ply:StripWeapons()
	ply:SetNW2Bool("Q3SpecNoHUD", false)
	if IsValid(target) and mode then ply:SetNW2Int("Q3SpecMode", mode) end
	local t = IsValid(target) and target or cycle(ply, 1)
	if not t then ply:SetNW2Int("Q3SpecMode", MODE_FREE) end
	setTarget(ply, t)
	Q3NPC.Targets = nil -- (rebuilt without you, see sv_relations GetTargets)
end

function Q3NPC.StopSpectate(ply)
	local s = ply.q3Spec
	if not s then return end
	ply.q3Spec = nil
	ply:SetNW2Bool("Q3Spec", false)
	ply:SetNW2Entity("Q3SpecTarget", NULL)
	ply:UnSpectate()
	ply:SetNoTarget(false)
	ply:Spawn()
	ply:SetPos(s.pos)
	ply:SetEyeAngles(s.ang)
end

concommand.Add("q3npc_spectate", function(ply, _, args)
	if not IsValid(ply) then return end
	local a = args[1]
	if a == "0" or (a == nil and ply.q3Spec) then Q3NPC.StopSpectate(ply) return end
	Q3NPC.StartSpectate(ply)
	local m = tonumber(a or "")
	if m and m >= MODE_FIRST and m <= MODE_FREE then
		ply:SetNW2Int("Q3SpecMode", m)
		apply(ply)
	end
end, nil, "Spectate the Quake III bots: no argument toggles, 0 leaves, 1 first person, 2 follow cam, 3 free fly")

hook.Add("KeyPress", "Q3NPC_Spectate", function(ply, key)
	if not ply.q3Spec then return end
	if key == IN_ATTACK then
		setTarget(ply, cycle(ply, 1) or ply:GetNW2Entity("Q3SpecTarget"))
	elseif key == IN_ATTACK2 then
		setTarget(ply, cycle(ply, -1) or ply:GetNW2Entity("Q3SpecTarget"))
	elseif key == IN_JUMP then
		local m = ply:GetNW2Int("Q3SpecMode", MODE_CHASE) % 3 + 1
		-- (leaving free fly: follow the bot nearest to where you are looking from)
		if m == MODE_FIRST and not IsValid(ply:GetNW2Entity("Q3SpecTarget")) then
			ply:SetNW2Entity("Q3SpecTarget", cycle(ply, 1) or NULL)
		end
		ply:SetNW2Int("Q3SpecMode", m)
		apply(ply)
	elseif key == IN_RELOAD then
		ply:SetNW2Bool("Q3SpecNoHUD", not ply:GetNW2Bool("Q3SpecNoHUD", false))
	elseif key == IN_USE then
		Q3NPC.StopSpectate(ply)
	end
end)

-- a removed or gibbed target: go on to the next bot (a dead one stays watched until it respawns)
local LOST_WAIT = 5 -- s to wait for a removed corpse's bot to respawn before cycling on
timer.Create("Q3NPC_Spectate", 0.25, 0, function()
	for _, ply in ipairs(player.GetHumans()) do
		if ply.q3Spec then
			local t = ply:GetNW2Entity("Q3SpecTarget")
			local mode = ply:GetNW2Int("Q3SpecMode", MODE_CHASE)
			local lin = ply.q3SpecLin
			if IsValid(t) and t.Lineage then ply.q3SpecLin = t.Lineage lin = t.Lineage end
			local gone = not IsValid(t) or t:GetGibbed()
			-- the watched bot died or vanished: retarget to its respawn (same lineage), keeping the mode
			if mode ~= MODE_FREE and lin and (gone or t:GetDead()) then
				for _, e in ipairs(ents.FindByClass("q3npc_bot*")) do
					if e ~= t and e.Lineage == lin and not e:GetDead() and not e:GetGibbed() then
						setTarget(ply, e)
						t, gone = e, false
						break
					end
				end
			end
			if gone and mode ~= MODE_FREE and lin and not lin.cancelled then
				ply.q3SpecLost = ply.q3SpecLost or CurTime()
				if CurTime() - ply.q3SpecLost < LOST_WAIT then gone = false end -- (wait for the respawn)
			end
			if mode ~= MODE_FREE and gone then
				local n = cycle(ply, 1)
				if n then setTarget(ply, n) elseif mode ~= MODE_FREE then
					ply:SetNW2Int("Q3SpecMode", MODE_FREE) setTarget(ply, nil)
				end
			end
		end
	end
end)

-- no respawning, damage or weapons while spectating
hook.Add("PlayerDeathThink", "Q3NPC_Spectate", function(ply) if ply.q3Spec then return false end end)
hook.Add("EntityTakeDamage", "Q3NPC_Spectate", function(ent) if ent.q3Spec then return true end end)
hook.Add("PlayerCanPickupWeapon", "Q3NPC_Spectate", function(ply) if ply.q3Spec then return false end end)
hook.Add("PlayerCanPickupItem", "Q3NPC_Spectate", function(ply) if ply.q3Spec then return false end end)
hook.Add("PlayerDisconnected", "Q3NPC_Spectate", function(ply) ply.q3Spec = nil end)
