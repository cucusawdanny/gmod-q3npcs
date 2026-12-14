-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

if CLIENT and jit and jit.off then jit.off(true, true) end -- no JIT for this file (client only): on 64-bit GMod (LuaJIT 2.1) its trace churn made the draw code allocate far more
-- Quake III pickup item (base class). Concrete classes "q3npc_item_<type>"
-- are registered in lua/q3npc/sh_items.lua.
AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "Quake III Item"
ENT.Spawnable = false
ENT.IsQ3Item = true
ENT.RenderGroup = RENDERGROUP_BOTH

local S = Q3NPC and Q3NPC.SCALE or 1.2

function ENT:SetupDataTables()
	self:NetworkVar("Bool", 0, "Available")
	self:NetworkVar("String", 0, "ItemKey")
end

function ENT:GetDef()
	return Q3NPC.Items[self:GetItemKey()]
end

if SERVER then
	function ENT:SpawnFunction(ply, tr, class)
		if not tr.Hit then return end
		local ent = ents.Create(class)
		ent:SetPos(tr.HitPos + tr.HitNormal * 8)
		ent:Spawn()
		ent:Activate()
		return ent
	end

	function ENT:Initialize()
		if not Q3NPC or not Q3NPC.Loaded then self:Remove() return end
		self:SetItemKey(self.ItemType or "health")
		self:SetModel("models/hunter/blocks/cube025x025x025.mdl")
		self:DrawShadow(false)
		self:SetMoveType(MOVETYPE_NONE)
		self:SetSolid(SOLID_BBOX)
		self:SetCollisionGroup(COLLISION_GROUP_WEAPON)
		self:SetCollisionBounds(Vector(-15, -15, -15) * S, Vector(15, 15, 15) * S)
		self:SetTrigger(true)
		-- Q3 items are triggers, not solid: bots' movement traces and shots pass through them
		-- (solid item boxes made bots next to an item think every strafe direction was blocked)
		self:SetSolidFlags(bit.bor(FSOLID_TRIGGER, FSOLID_NOT_SOLID))
		self:SetAvailable(true)
		if self.Dropped then
			self.removeAt = CurTime() + 30
		elseif not self.Q3Suspended then
			-- FinishSpawningItem: dropped to the floor up to 4096 below (the origin sits 15 above it); a
			-- map's "suspended" item (spawnflags 1) stays where it was put. Over the void there's no floor:
			-- the item falls away (Quake III moves it 4096 down), it doesn't hang in the air
			local p = self:GetPos()
			local tr = util.TraceLine(Q3NPC.WorldTr({ start = p + Vector(0, 0, 8), endpos = p - Vector(0, 0, 4096), filter = self, mask = MASK_SOLID_BRUSHONLY }))
			if tr.Hit then
				self:SetPos(tr.HitPos + Vector(0, 0, 15 * S))
			elseif Q3MAP and Q3MAP.IsLoaded and Q3MAP.IsLoaded() then
				SafeRemoveEntityDelayed(self, 0)
			end
		end
		self:NextThink(CurTime())
	end

	function ENT:Toss(vel)
		self.tossVel = vel
	end

	-- Pickup_Health / BG_CanItemBeGrabbed: health tops up to the taker's own maximum (a handicapped
	-- low-skill bot has 50 / 70 / 90), the 5 and mega health to twice it
	local function healthCap(it, ent)
		local mh = ent:GetMaxHealth()
		if not mh or mh <= 0 then mh = 100 end
		return it.max > 100 and mh * 2 or mh
	end

	function ENT:CanPickup(ent)
		local it = self:GetDef()
		if not it or not self:GetAvailable() then return false end
		if Q3NPC.IsBot(ent) then
			if ent:GetDead() then return false end
			if (it.kind == "weapon" or it.kind == "ammo") and ent:GauntletOnly() then return false end
			if it.kind == "health" then return ent:Health() < healthCap(it, ent) end
			if it.kind == "armor" then return ent:GetQ3Armor() < it.max end
			if it.kind == "ammo" then return ent:AmmoCount(it.weapon) < Q3NPC.MAX_AMMO end
			if it.kind == "holdable" then return ent:GetHoldable() == "" end
			return true
		elseif IsValid(ent) and ent:IsPlayer() and ent:Alive() then
			if it.kind == "health" then return ent:Health() < healthCap(it, ent) end
			if it.kind == "armor" then return ent:Armor() < it.max end
			if it.kind == "ammo" then
				local w = Q3NPC.Weapons[it.weapon]
				return ent:GetAmmoCount(w.ammoName) < Q3NPC.MAX_AMMO
			end
			if it.kind == "holdable" then return ent:GetNW2String("Q3Holdable", "") == "" end
			return it.kind == "weapon" or it.kind == "powerup"
		end
		return false
	end

	function ENT:TryPickup(ent)
		if not self:CanPickup(ent) then return end
		local it = self:GetDef()
		if Q3NPC.IsBot(ent) then
			if it.kind == "health" then
				ent:SetHealth(math.min(healthCap(it, ent), ent:Health() + it.amount))
			elseif it.kind == "armor" then
				ent:SetQ3Armor(math.min(it.max, ent:GetQ3Armor() + it.amount))
			elseif it.kind == "weapon" then
				ent:GiveWeapon(it.weapon, it.amount)
			elseif it.kind == "ammo" then
				ent:GiveAmmo(it.weapon, it.amount)
			elseif it.kind == "powerup" then
				ent:GivePowerup(it.powerup, self.PowerupSeconds or it.duration)
			elseif it.kind == "holdable" then
				ent:SetHoldable(it.holdable)
			end
		else
			if it.kind == "health" then
				ent:SetHealth(math.min(healthCap(it, ent), ent:Health() + it.amount))
			elseif it.kind == "armor" then
				ent:SetArmor(math.min(it.max, ent:Armor() + it.amount))
			elseif it.kind == "weapon" then
				local w = Q3NPC.Weapons[it.weapon]
				if ent:HasWeapon(w.class) then
					ent:GiveAmmo(math.min(it.amount, Q3NPC.MAX_AMMO - ent:GetAmmoCount(w.ammoName)), w.ammoName, true)
				else
					ent:Give(w.class)
				end
			elseif it.kind == "ammo" then
				local w = Q3NPC.Weapons[it.weapon]
				ent:GiveAmmo(math.min(it.amount, Q3NPC.MAX_AMMO - ent:GetAmmoCount(w.ammoName)), w.ammoName, true)
			elseif it.kind == "powerup" then
				Q3NPC.GivePlayerPowerup(ent, it.powerup, self.PowerupSeconds or it.duration)
			elseif it.kind == "holdable" then
				ent:SetNW2String("Q3Holdable", it.holdable)
			end
		end
		if it.kind == "powerup" then
			-- the powerup's sound from whoever took it, until it wears off (Q3NPC.PowerupSound)
			Q3NPC.PowerupSound(ent, it.powerup, it.sound)
		else
			sound.Play(Q3NPC.Sound(it.sound), self:GetPos(), 80, 100)
		end
		if self.Dropped then
			self:Remove()
			return
		end
		self:SetAvailable(false)
		self.respawnAt = Q3NPC.ItemRespawnAt(it)
	end

	function ENT:StartTouch(ent)
		if IsValid(ent) and ent:IsPlayer() then self:TryPickup(ent) end
	end

	-- Use_Target_Give (g_target.c): the map's target_give hands its items to whoever fired it, as if they
	-- had touched them (same rules, same sound). itemClass: a q3npc_item_* class. True if it was given.
	function Q3NPC.GiveItem(ent, itemClass)
		if not IsValid(ent) or not (ent:IsPlayer() or Q3NPC.IsBot(ent)) then return false end
		local it = ents.Create(itemClass)
		if not IsValid(it) then return false end
		it.Dropped = true
		it:SetPos(ent:GetPos())
		it:Spawn()
		local ok = it:CanPickup(ent)
		it:TryPickup(ent)
		if IsValid(it) then it:Remove() end
		return ok
	end

	function ENT:Touch(ent)
		if IsValid(ent) and ent:IsPlayer() then self:TryPickup(ent) end
	end

	function ENT:Think()
		local now = CurTime()
		if self.tossVel then
			local dt = FrameTime()
			self.tossVel.z = self.tossVel.z - 800 * dt
			local p = self:GetPos()
			local np = p + self.tossVel * dt
			local tr = util.TraceLine(Q3NPC.WorldTr({ start = p, endpos = np - Vector(0, 0, 15 * S), filter = self, mask = MASK_SOLID_BRUSHONLY }))
			if tr.Hit then
				self:SetPos(tr.HitPos + Vector(0, 0, 15 * S))
				self.tossVel = nil
			else
				self:SetPos(np)
			end
		end
		if self.removeAt and now > self.removeAt then
			self:Remove()
			return
		end
		-- respawn switched back on while this item was waiting
		if not self:GetAvailable() and not self.respawnAt then self.respawnAt = Q3NPC.ItemRespawnAt(self:GetDef()) end
		if not self:GetAvailable() and self.respawnAt and now >= self.respawnAt then
			self:SetAvailable(true)
			local it = self:GetDef()
			local snd = it.kind == "powerup" and "items/poweruprespawn.wav" or "items/respawn1.wav"
			sound.Play(Q3NPC.Sound(snd), self:GetPos(), 75, 100)
		end
		self:NextThink(now + (self.tossVel and 0 or 0.1))
		return true
	end
else
	function ENT:Initialize()
		self:SetRenderBounds(Vector(-24, -24, -24) * S, Vector(24, 24, 32) * S)
	end

	local function itemMatrices(self)
		local it = self:GetDef()
		if not it then return end
		local t = CurTime()
		local yaw = ((t * 1000) % 2048) * 360 / 2048
		local scale = 0.005 + self:EntIndex() * 0.00001
		local pos = self:GetPos() + Vector(0, 0, (4 + math.cos((t * 1000 + 1000) * scale) * 4) * S)
		local m = Q3NPC.AngleMatrix(Angle(0, yaw, 0), pos)
		if it.weaponModel then
			local sc = Matrix()
			sc:Scale(Vector(1.5, 1.5, 1.5))
			m = m * sc
		end
		return it, m
	end

	local function drawItem(self, translucent)
		if not Q3NPC or not Q3NPC.Loaded or not self:GetAvailable() then return end
		local it, m = itemMatrices(self)
		if not it then return end
		-- light sample every 250 ms (items hardly move)
		local now = CurTime()
		if not self.q3light or now > (self.q3lightAt or 0) then
			self.q3lightAt = now + 0.25
			self.q3light = { Q3NPC.AmbientAt(self:GetPos()) }
		end
		for _, path in ipairs(it.models) do
			local md3 = Q3NPC.LoadMD3(path)
			if md3 then
				Q3NPC.DrawMD3(md3, 0, 0, 0, nil, m, { pass = translucent and "translucent" or "opaque", lightColor = self.q3light })
			end
		end
	end

	function ENT:Draw() drawItem(self, false) end
	function ENT:DrawTranslucent() drawItem(self, true) end
end
