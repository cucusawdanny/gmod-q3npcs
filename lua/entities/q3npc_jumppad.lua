-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III jump pad: trigger_push aimed at a target_position (g_trigger.c AimAtTarget / trigger_push_touch).
-- The target (q3npc_jumppad_target) is the apex of the arc; move it with the physgun to aim the pad.
-- Players and bots that step on the pad are launched; bots also route over pads when that's shorter.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Jump Pad"
ENT.Author = "q3npcs"
ENT.Category = "Quake III Arena Map Objects"
ENT.Spawnable = false -- placed with the Quake III Jump Pad tool (Tools > Quake III)
ENT.AdminOnly = false
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.PadStyleKind = "jump"
ENT.DefaultStyle = "bounce"

local S = Q3NPC and Q3NPC.SCALE or 1.2

-- pad types (subclasses below override these):
--   "arc"  trigger_push -> target_position: the target is the apex of the jump (AimAtTarget)
--   "push" target_push: a straight push towards the target at PushSpeed (Q3 default 1000)
ENT.PadKind = "arc"
ENT.PadShader = "textures/sfx/bouncepad01block18b"
ENT.PadHalf = 32             -- half size in Q3 units (64 square)
ENT.PushSpeed = 1000
-- where a new pad's target goes (Q3 units, relative to the pad facing): forward, up
ENT.AimForward, ENT.AimUp = 400, 300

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

-- AimAtTarget: the target is the apex; time to climb there under gravity g, horizontal speed to
-- cover the distance in that time, vertical speed = time * g
function Q3NPC.JumpPadVelocity(origin, apex, g)
	local height = math.max(16 * S, apex.z - origin.z)
	local time = math.sqrt(height / (0.5 * g))
	local flat = Vector(apex.x - origin.x, apex.y - origin.y, 0)
	local dist = flat:Length()
	if dist > 0 then flat:Normalize() end
	local v = flat * (dist / time)
	v.z = time * g
	return v
end

-- ballistic path from origin with velocity v under gravity g until it hits something (landing spot)
function Q3NPC.JumpPadArc(origin, v, g, filter, points)
	local p, vel = Vector(origin), Vector(v)
	for _ = 1, 100 do
		local dt = 0.04
		local np = p + vel * dt
		vel.z = vel.z - g * dt
		local tr = util.TraceLine(Q3NPC.WorldTr({ start = p, endpos = np, filter = filter, mask = MASK_PLAYERSOLID_BRUSHONLY }))
		if points then points[#points + 1] = tr.HitPos end
		if tr.Hit then return tr.HitPos end
		p = np
	end
	return p
end

-- launch velocity for an entity under gravity g
function ENT:LaunchVelocity(g)
	local t = self:GetTarget()
	if not IsValid(t) then return nil end
	local top = self:PadTop()
	if self.PadKind == "push" then
		return (t:GetPos() - top):GetNormalized() * self.PushSpeed * S
	end
	return Q3NPC.JumpPadVelocity(top, t:GetPos(), g)
end

function ENT:PadTop()
	return self:LocalToWorld(Vector(0, 0, self:OBBMaxs().z))
end

if SERVER then
	Q3NPC.JumpPads = Q3NPC.JumpPads or {}

	-- a pad of this class with its target, standing on pos and facing yaw (the tool, saves, the autotest)
	function Q3NPC.CreateJumpPad(class, pos, yaw, style, flat)
		local pad = ents.Create(class)
		if not IsValid(pad) then return nil end
		pad:SetPos(pos)
		pad:SetAngles(Angle(0, yaw, 0))
		pad.PadStyleKey = style
		pad.PadFlat = flat
		pad:Spawn()
		pad:Activate()
		-- default aim per pad type (a typical Q3 pad of that kind)
		local t = ents.Create("q3npc_jumppad_target")
		t:SetPos(pad:GetPos() + Angle(0, yaw, 0):Forward() * pad.AimForward * S + Vector(0, 0, pad.AimUp * S))
		t:Spawn()
		t:Activate()
		t:SetPad(pad)
		pad:SetTarget(t)
		return pad
	end

	function ENT:SpawnFunction(ply, tr, class)
		if not tr.Hit then return end
		return Q3NPC.CreateJumpPad(class, tr.HitPos, IsValid(ply) and ply:EyeAngles().y or 0)
	end

	-- the plinth of the chosen look: something to stand on (and grab with the physgun)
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

	-- stays level when dropped by the physgun (only its yaw matters)
	function ENT:PhysicsUpdate()
		local a = self:GetAngles()
		if a.p ~= 0 or a.r ~= 0 then self:SetAngles(Angle(0, a.y, 0)) end
	end

	function ENT:Initialize()
		self:SetModel("models/hunter/plates/plate1x1.mdl")
		local key = self.PadStyleKey or (self:GetStyle() ~= "" and self:GetStyle()) or self.DefaultStyle
		self:ApplyStyle(key, self.PadFlat)
		self:DrawShadow(false)
		local phys = self:GetPhysicsObject()
		if IsValid(phys) then phys:EnableMotion(false) end
		Q3NPC.JumpPads[self] = true
		self.cooldown = setmetatable({}, { __mode = "k" })
		self:NextThink(CurTime())
	end

	-- the arc as a bot would fly it (gravity 800), for route planning
	function ENT:UpdateLanding()
		local t = self:GetTarget()
		if not IsValid(t) then self.LandPos = nil return end
		local top = self:PadTop()
		local g = 800 * S -- the bots' gravity (g_gravity 800, scaled)
		local v = self:LaunchVelocity(g)
		self.LandPos = Q3NPC.JumpPadArc(top + Vector(0, 0, 8), v, g, { self, t })
	end

	-- Half-Life 2 NPCs, VJ Base ones and other scripted or NextBot ones (not this addon's bots)
	function Q3NPC.IsOtherNPC(e)
		return IsValid(e) and (e:IsNPC() or e:IsNextBot()) and not Q3NPC.IsBot(e) and e:Health() > 0
	end

	-- the throw of a jump pad / trigger_push for any NPC (the map pack can call this too)
	function Q3NPC.LaunchOther(ent, v)
		if not IsValid(ent) then return end
		if ent.JumpPadLaunch then ent:JumpPadLaunch(v) return end
		-- off the pad's surface first (standing on it, the locomotion / ground move would swallow the throw)
		ent:SetPos(ent:GetPos() + Vector(0, 0, 4))
		if ent:IsNextBot() then
			if ent.loco then
				ent.loco:Jump()
				ent.loco:SetVelocity(v)
			else
				ent:SetVelocity(v)
			end
		else
			-- an engine NPC ignores velocity while it stands: take it off the ground, then throw it
			ent:SetGroundEntity(NULL)
			ent:SetLocalVelocity(v)
		end
	end

	local function gravityOf(ent)
		if ent:IsPlayer() then
			local gs = ent:GetGravity()
			return GetConVar("sv_gravity"):GetFloat() * (gs ~= 0 and gs or 1)
		end
		if ent:IsNPC() and not ent.loco then return GetConVar("sv_gravity"):GetFloat() end
		-- (a swimming bot's walker has gravity 0: AimAtTarget aims with g_gravity, never 0)
		local g = ent.loco and ent.loco:GetGravity() or 0
		return g > 0 and g or 800 * S
	end

	function ENT:Launch(ent)
		local t = self:GetTarget()
		if not IsValid(t) then return end
		local now = CurTime()
		if (self.cooldown[ent] or 0) > now then return end
		-- a bot in its first moments is still settling and can lose the throw: keep throwing it
		-- every tick until it's off the pad, then the usual cooldown
		if not (Q3NPC.IsBot(ent) and now - ent:GetCreationTime() < 0.3) then self.cooldown[ent] = now + 0.3 end
		local v = self:LaunchVelocity(gravityOf(ent))
		if ent:IsPlayer() then
			ent:SetGroundEntity(NULL)
			ent:SetVelocity(v - ent:GetVelocity())
		else
			Q3NPC.LaunchOther(ent, v)
		end
		-- EV_JUMP_PAD
		sound.Play(Q3NPC.Sound("world/jumppad.wav"), self:GetPos(), 80, 100)
		if Q3NPC.JumpPadGrunt then Q3NPC.JumpPadGrunt(ent) end
	end

	function ENT:Think()
		local now = CurTime()
		if now > (self.nextLanding or 0) then
			self.nextLanding = now + 0.5
			self:UpdateLanding()
		end
		-- trigger_push_touch: anything standing in the box above the pad
		local top = self:PadTop()
		local half = self.PadHalf * S
		for _, e in ipairs(ents.FindInBox(top - Vector(half, half, 4), top + Vector(half, half, 24 * S))) do
			if (e:IsPlayer() and e:Alive() and e:GetMoveType() == MOVETYPE_WALK) or (Q3NPC.IsBot(e) and not e:GetDead()) or Q3NPC.IsOtherNPC(e) then
				self:Launch(e)
			end
		end
		self:NextThink(now)
		return true
	end

	function ENT:OnRemove()
		Q3NPC.JumpPads[self] = nil
		local t = self:GetTarget()
		if IsValid(t) then t:Remove() end
	end
else
	-- the aiming helpers (arc + target cube, a teleporter's exit) show while the tool gun has the
	-- matching tool selected (Jump Pad / Teleporter), for every pad at once, and stay hidden with any
	-- other weapon; q3npc_cl_padaim shows them always
	local cvAim = CreateClientConVar("q3npc_cl_padaim", "0", true, false, "Always show jump pad arcs and targets")
	local cvMode = GetConVar("gmod_toolmode")
	function Q3NPC.JumpPadEditing(ent)
		if cvAim:GetBool() then return true end
		local w = LocalPlayer():GetActiveWeapon()
		if not (IsValid(w) and w:GetClass() == "gmod_tool") then return false end
		cvMode = cvMode or GetConVar("gmod_toolmode")
		local mode = cvMode and cvMode:GetString() or ""
		local pad = IsValid(ent) and (ent.GetPad and ent:GetPad() or ent) or nil
		local kind = IsValid(pad) and pad.PadStyleKind
		if kind == "jump" then return mode == "q3npc_jumppad" end
		if kind == "tele" then return mode == "q3npc_teleporter" end
		return false
	end

	local arcColor = Color(255, 200, 40)
	local function drawPad(self, pass)
		if not Q3NPC or not Q3NPC.Loaded then return end
		local top = self:PadTop()
		-- the texture's "up" (the arrows) points where the pad throws you: towards the target
		local fwd = self:GetAngles():Forward()
		local t = self:GetTarget()
		if IsValid(t) then
			local d = t:GetPos() - top
			d.z = 0
			if d:LengthSqr() > 64 then fwd = d:GetNormalized() end
		end
		Q3NPC.DrawPadModel(self:Style(), self:GetPos(), fwd, pass)
		if pass == "translucent" and Q3NPC.JumpPadEditing(self) then
			local t = self:GetTarget()
			if IsValid(t) then
				local g = GetConVar("sv_gravity"):GetFloat()
				local pts = { top }
				Q3NPC.JumpPadArc(top + Vector(0, 0, 8), self:LaunchVelocity(g), g, { self, t, LocalPlayer() }, pts)
				render.SetColorMaterial()
				for i = 2, #pts do render.DrawLine(pts[i - 1], pts[i], arcColor, true) end
			end
		end
	end
	function ENT:Draw() drawPad(self, "opaque") end
	function ENT:DrawTranslucent() drawPad(self, "translucent") end
end

-- the other Quake III pad types
scripted_ents.Register({
	Base = "q3npc_jumppad", Type = "anim", PrintName = "Vertical Jump Pad", Category = "Quake III Arena Map Objects",
	Spawnable = false, AdminOnly = false, DefaultStyle = "diamond",
	-- straight up: the apex sits right above the pad (q3dm17-style small diamond pads)
	PadShader = "textures/sfx/diamond2cjumppad", PadHalf = 24, AimForward = 0, AimUp = 384,
}, "q3npc_jumppad_vertical")

scripted_ents.Register({
	Base = "q3npc_jumppad", Type = "anim", PrintName = "Launch Pad (forward)", Category = "Quake III Arena Map Objects",
	Spawnable = false, AdminOnly = false, DefaultStyle = "launch_diamond",
	-- target_push accelerator: 1000 units/s towards the target, aimed forward and a bit up
	PadKind = "push", PadShader = "textures/sfx/launchpad_diamond", PadHalf = 32, PushSpeed = 1000,
	AimForward = 400, AimUp = 110,
}, "q3npc_jumppad_launch")