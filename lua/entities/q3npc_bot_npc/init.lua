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

Q3NPC.NPCBots = Q3NPC.NPCBots or {}

-- (the spawn menu's key value arrives before Initialize)
function ENT:KeyValue(k, v)
	if k == "q3bot" then self.ProfileKey = string.lower(v) end
end

function ENT:Initialize()
	if not Q3NPC.Loaded then self:Remove() return end
	local bot = self:BorrowBot()
	self.loco = Q3NPC.NewLoco(self)
	if self.SetHullType then
		self:SetHullType(HULL_HUMAN)
		self:SetHullSizeNormal()
		self:CapabilitiesClear()
	end
	self:SetSolid(SOLID_BBOX)
	-- (moved by SetPos; with no engine movement the velocity set for others to read doesn't move it)
	self:SetMoveType(MOVETYPE_NONE)
	self:SetCollisionGroup(COLLISION_GROUP_NPC)
	bot.Initialize(self)
	if not IsValid(self) then return end
	self.Path = Q3NPC.NewPath()
	self.botThink = bot.Think
	self.lastStep = CurTime()
	table.insert(Q3NPC.NPCBots, self)
end

-- the engine's schedules, senses and motor stay idle: the tick below runs the bot
function ENT:Think() end
function ENT:RunAI() end
function ENT:SelectSchedule() end

-- what the NextBot's engine side does with damage the Quake III hooks let through
function ENT:OnTakeDamage(dmg)
	if not self.botThink or self:GetDead() then return 0 end
	self:OnInjured(dmg)
	local n = math.floor(dmg:GetDamage())
	if n <= 0 then return 0 end
	self:SetHealth(self:Health() - n)
	if self:Health() <= 0 then self:OnKilled(dmg) end
	return n
end

local function resume(self)
	local co = self.brain
	if not co or coroutine.status(co) == "dead" then
		co = coroutine.create(self.RunBehaviour)
		self.brain = co
	end
	local ok, err = coroutine.resume(co, self)
	if not ok then ErrorNoHaltWithStack(err) end
end

local function stepBot(self, now)
	local dt = math.Clamp(now - self.lastStep, 0.001, 0.1)
	self.lastStep = now
	local alive = not self:GetDead()
	if alive then resume(self) end
	-- (the legs go on after death: like the NextBot's, the body still falls and sinks)
	self.loco:Update(now, dt)
	if alive then
		-- (the NextBot turns with its walk; the stand-in's hitboxes face where the bot looks)
		local y = self.view.y
		if not self.bodyYaw or math.abs(math.AngleDifference(self.bodyYaw, y)) > 2 then
			self.bodyYaw = y
			self:SetAngles(Angle(0, y, 0))
		end
	end
	self:botThink()
	-- the engine's own NPC think (senses, schedules, animation) does nothing for a bot, but costs time: off again
	-- after every step (a NextThink in the bot's think switches it back on). The switch is for measuring.
	if not Q3NPC.NPCEngineThink and IsValid(self) then self:AddEFlags(EFL_NO_THINK_FUNCTION) end
	if IsValid(self) then self:BodyUpdate() end
end

hook.Add("Tick", "Q3NPC_NPCBots", function()
	local list, now = Q3NPC.NPCBots, CurTime()
	for i = #list, 1, -1 do
		local e = list[i]
		if not IsValid(e) then
			table.remove(list, i)
		else
			ProtectedCall(stepBot, e, now)
		end
	end
end)
