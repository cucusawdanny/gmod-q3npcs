-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III teleporter: trigger_teleport + misc_teleporter_dest (g_misc.c TeleportPlayer). Step on the
-- pad and you come out at the destination, facing its direction at speed 400, with the teleport
-- effects at both ends; anyone standing on the exit is telefragged. The destination
-- (q3npc_teleporter_dest) is spawned with the pad; move and turn it with the physgun. Bots route
-- through teleporters when that's quicker than walking (like jump pads).
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Teleporter"
ENT.Author = "q3npcs"
ENT.Category = "Quake III Arena Map Objects"
ENT.Spawnable = false -- placed with the Quake III Teleporter tool (Tools > Quake III)
ENT.AdminOnly = false
ENT.PadStyleKind = "tele"
ENT.DefaultStyle = "energy"
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.PadShader = "models/mapobjects/teleporter/energy"
ENT.PadHalf = 32

local S = Q3NPC and Q3NPC.SCALE or 1.2

function ENT:SetupDataTables()
	self:NetworkVar("Entity", 0, "Target")
	self:NetworkVar("String", 0, "Style")
	self:NetworkVar("Bool", 0, "Flat")
end

function ENT:Style()
	local st = Q3NPC.PadStyle(self.PadStyleKind, self:GetStyle())
	if self:GetFlat() then st = Q3NPC.FlatStyle(st) end
	return st
end

function ENT:PadTop()
	return self:LocalToWorld(Vector(0, 0, self:OBBMaxs().z))
end

if SERVER then
	-- a teleporter standing on pos, facing yaw, with its exit at exitPos (default 500 ahead, facing on)
	-- the exit of a teleporter (created on first use): where you come out, facing exitYaw
	function Q3NPC.SetTeleporterExit(pad, exitPos, exitYaw)
		local d = pad:GetTarget()
		if not IsValid(d) then
			d = ents.Create("q3npc_teleporter_dest")
			d:SetPos(exitPos)
			d:SetAngles(Angle(0, exitYaw, 0))
			d:Spawn()
			d:Activate()
			d:SetPad(pad)
			pad:SetTarget(d)
		else
			d:SetPos(exitPos)
			d:SetAngles(Angle(0, exitYaw, 0))
		end
		return d
	end

	-- a teleporter standing on pos, facing yaw; its exit at exitPos (default 500 ahead, facing on),
	-- or none yet with noExit (the Teleporter tool places it with a right click)
	function Q3NPC.CreateTeleporter(pos, yaw, style, exitPos, exitYaw, noExit, flat)
		local pad = ents.Create("q3npc_teleporter")
		if not IsValid(pad) then return nil end
		pad:SetPos(pos)
		pad:SetAngles(Angle(0, yaw, 0))
		pad.PadStyleKey = style
		pad.PadFlat = flat
		pad:Spawn()
		pad:Activate()
		if not noExit then
			Q3NPC.SetTeleporterExit(pad, exitPos or (pad:GetPos() + Angle(0, yaw, 0):Forward() * 500 * S + Vector(0, 0, 4)), exitYaw or yaw)
		end
		return pad
	end

	function ENT:SpawnFunction(ply, tr, class)
		if not tr.Hit then return end
		return Q3NPC.CreateTeleporter(tr.HitPos, IsValid(ply) and ply:EyeAngles().y or 0)
	end

	-- key: the look; flat: true / false for the flat option (nil keeps the current one)
	function ENT:ApplyStyle(key, flat)
		if flat ~= nil then self:SetFlat(flat and true or false) end
		local st = Q3NPC.PadStyle(self.PadStyleKind, key)
		self:SetStyle(st.key)
		st = self:Style()
		self.PadHalf = st.half
		local mins, maxs = Q3NPC.PadBounds(st)
		self:PhysicsInitBox(mins, maxs)
		self:SetCollisionBounds(mins, maxs)
		self:EnableCustomCollisions(true) -- traces hit the plinth, not the placeholder model
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
	end

	function ENT:PhysicsUpdate()
		local a = self:GetAngles()
		if a.p ~= 0 or a.r ~= 0 then self:SetAngles(Angle(0, a.y, 0)) end
	end

	function ENT:Initialize()
		self:SetModel("models/hunter/plates/plate1x1.mdl")
		self:ApplyStyle(self.PadStyleKey or (self:GetStyle() ~= "" and self:GetStyle()) or self.DefaultStyle, self.PadFlat)
		self:DrawShadow(false)
		-- bots plan through it like a jump pad whose "landing" is the exit
		Q3NPC.JumpPads = Q3NPC.JumpPads or {}
		Q3NPC.JumpPads[self] = true
		self.cooldown = setmetatable({}, { __mode = "k" })
		self:NextThink(CurTime())
	end

	-- TeleportPlayer
	function Q3NPC.TeleportTo(ent, pos, ang)
		Q3NPC.FXTeleport(ent:GetPos())
		sound.Play(Q3NPC.Sound("world/teleout.wav"), ent:GetPos(), 80, 100)
		-- G_KillBox: telefrag whatever stands on the exit
		Q3NPC.KillBox(ent, pos)
		local vel = ang:Forward() * 400 * S
		ent:SetPos(pos + Vector(0, 0, 1))
		if ent:IsPlayer() then
			ent:SetEyeAngles(Angle(0, ang.y, 0))
			ent:SetVelocity(vel - ent:GetVelocity())
		elseif Q3NPC.IsBot(ent) and ent.loco then
			ent.view = Angle(0, ang.y, 0)
			ent.ideal = Angle(ent.view)
			ent:SetAngles(Angle(0, ang.y, 0))
			ent.loco:SetVelocity(vel)
			-- arrived: plan again from here (don't head back for the entrance)
			ent.padVia, ent.padCheck, ent.stallPos, ent.pathGoal = nil, CurTime() + 0.5, nil, nil
			ent.padFlight, ent.jumpFlight, ent.linkTravel = nil, nil, nil -- (whatever flight it was on ended here)
			ent.teleport_time = CurTime() -- (a bot waits its reaction time after a teleport before it fires)
			Q3NPC.LastTeleportIn = { pos = ent:GetPos(), t = CurTime() } -- (EV_PLAYER_TELEPORT_IN)
			-- (the exit's throw isn't a walk off the edge: the ledge guard stays out of it)
			ent.throwUntil = CurTime() + 0.6
		elseif IsValid(ent) then
			-- another addon's or the game's NPC / NextBot: faces the exit, velocity reset
			ent:SetAngles(Angle(0, ang.y, 0))
			if ent.loco and not ent:IsPlayer() then ent.loco:SetVelocity(vel) else ent:SetLocalVelocity(vector_origin) end
			if ent:IsNPC() and not ent.loco then ent:SetGroundEntity(NULL) end
		end
		Q3NPC.FXTeleport(pos)
		sound.Play(Q3NPC.Sound("world/telein.wav"), pos, 80, 100)
	end

	function ENT:Think()
		local now = CurTime()
		local d = self:GetTarget()
		if IsValid(d) then
			self.LandPos = d:GetPos()
			local top = self:PadTop()
			local half = self.PadHalf * S
			for _, e in ipairs(ents.FindInBox(top - Vector(half, half, 4), top + Vector(half, half, 32 * S))) do
				if ((e:IsPlayer() and e:Alive() and e:GetMoveType() == MOVETYPE_WALK) or (Q3NPC.IsBot(e) and not e:GetDead()) or (Q3NPC.IsOtherNPC and Q3NPC.IsOtherNPC(e)))
					and (self.cooldown[e] or 0) <= now then
					self.cooldown[e] = now + 0.5
					Q3NPC.TeleportTo(e, d:GetPos(), d:GetAngles())
				end
			end
		else
			self.LandPos = nil
		end
		self:NextThink(now)
		return true
	end

	function ENT:OnRemove()
		if Q3NPC.JumpPads then Q3NPC.JumpPads[self] = nil end
		local d = self:GetTarget()
		if IsValid(d) then d:Remove() end
	end
else
	local function drawPad(self, pass)
		if not Q3NPC or not Q3NPC.Loaded then return end
		local top = self:PadTop()
		Q3NPC.DrawPadModel(self:Style(), self:GetPos(), self:GetAngles():Forward(), pass)
		if pass == "translucent" and Q3NPC.JumpPadEditing and Q3NPC.JumpPadEditing(self) then
			local d = self:GetTarget()
			if IsValid(d) then
				render.SetColorMaterial()
				render.DrawLine(top, d:GetPos(), Color(120, 200, 255, 120), true)
			end
		end
	end
	function ENT:Draw() drawPad(self, "opaque") end
	function ENT:DrawTranslucent() drawPad(self, "translucent") end
end
