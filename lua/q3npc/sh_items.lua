-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Pickup items (bg_misc.c bg_itemlist). Each type becomes its own
-- spawnable entity class "q3npc_item_<key>" deriving from q3npc_item.

local P = "models/powerups/"

Q3NPC.Items = {
	health_small = { name = "5 Health", kind = "health", amount = 5, max = 200, respawn = 35,
		models = { P .. "health/small_cross.md3", P .. "health/small_sphere.md3" }, sound = "items/s_health.wav" },
	health = { name = "25 Health", kind = "health", amount = 25, max = 100, respawn = 35,
		models = { P .. "health/medium_cross.md3", P .. "health/medium_sphere.md3" }, sound = "items/n_health.wav" },
	health_large = { name = "50 Health", kind = "health", amount = 50, max = 100, respawn = 35,
		models = { P .. "health/large_cross.md3", P .. "health/large_sphere.md3" }, sound = "items/l_health.wav" },
	health_mega = { name = "Mega Health", kind = "health", amount = 100, max = 200, respawn = 35,
		models = { P .. "health/mega_cross.md3", P .. "health/mega_sphere.md3" }, sound = "items/m_health.wav" },
	armor_shard = { name = "Armor Shard", kind = "armor", amount = 5, max = 200, respawn = 25,
		models = { P .. "armor/shard.md3" }, sound = "misc/ar1_pkup.wav" },
	armor_combat = { name = "Combat Armor (yellow)", kind = "armor", amount = 50, max = 200, respawn = 25,
		models = { P .. "armor/armor_yel.md3" }, sound = "misc/ar2_pkup.wav" },
	armor_body = { name = "Body Armor (red)", kind = "armor", amount = 100, max = 200, respawn = 25,
		models = { P .. "armor/armor_red.md3" }, sound = "misc/ar3_pkup.wav" },
	quad = { name = "Quad Damage", kind = "powerup", powerup = "quad", duration = 30, respawn = 120,
		models = { P .. "instant/quad.md3", P .. "instant/quad_ring.md3" }, sound = "items/quaddamage.wav" },
	regen = { name = "Regeneration", kind = "powerup", powerup = "regen", duration = 30, respawn = 120,
		models = { P .. "instant/regen.md3", P .. "instant/regen_ring.md3" }, sound = "items/regeneration.wav" },
	haste = { name = "Haste", kind = "powerup", powerup = "haste", duration = 30, respawn = 120,
		models = { P .. "instant/haste.md3", P .. "instant/haste_ring.md3" }, sound = "items/haste.wav" },
	enviro = { name = "Battle Suit", kind = "powerup", powerup = "enviro", duration = 30, respawn = 120,
		models = { P .. "instant/enviro.md3", P .. "instant/enviro_ring.md3" }, sound = "items/protect.wav" },
	invis = { name = "Invisibility", kind = "powerup", powerup = "invis", duration = 30, respawn = 120,
		models = { P .. "instant/invis.md3", P .. "instant/invis_ring.md3" }, sound = "items/invisibility.wav" },
	flight = { name = "Flight", kind = "powerup", powerup = "flight", duration = 60, respawn = 120,
		models = { P .. "instant/flight.md3", P .. "instant/flight_ring.md3" }, sound = "items/flight.wav" },
	-- holdable items: carried until used (one at a time)
	holdable_teleporter = { name = "Personal Teleporter", kind = "holdable", holdable = "teleporter", respawn = 60,
		models = { P .. "holdable/teleporter.md3" }, sound = "items/holdable.wav" },
	holdable_medkit = { name = "Medkit", kind = "holdable", holdable = "medkit", respawn = 60,
		models = { P .. "holdable/medkit.md3" }, sound = "items/holdable.wav" },
}

-- every powerup: key, player NW2 float, bot NetworkVar flag, HUD icon
Q3NPC.Powerups = {
	{ key = "quad", nw = "Q3Quad", flag = "Quad", icon = "quad" },
	{ key = "enviro", nw = "Q3Enviro", flag = "Battle", icon = "envirosuit" },
	{ key = "haste", nw = "Q3Haste", flag = "Haste", icon = "haste" },
	{ key = "invis", nw = "Q3Invis", flag = "Invis", icon = "invis" },
	{ key = "regen", nw = "Q3Regen", flag = "Regen", icon = "regen" },
	{ key = "flight", nw = "Q3Flight", flag = "Flight", icon = "flight" },
}

-- is this player or bot invisible right now (powerup)?
function Q3NPC.IsInvisible(ent)
	if not IsValid(ent) then return false end
	if Q3NPC.IsBot(ent) then return ent:GetInvis() end
	if ent:IsPlayer() then return ent:GetNW2Float("Q3Invis", 0) > CurTime() end
	return false
end

function Q3NPC.HasBattleSuit(ent)
	if not IsValid(ent) then return false end
	if Q3NPC.IsBot(ent) then return ent:GetBattle() end
	if ent:IsPlayer() then return ent:GetNW2Float("Q3Enviro", 0) > CurTime() end
	return false
end

for i = 2, 9 do
	local w = Q3NPC.Weapons[i]
	Q3NPC.Items["weapon_" .. w.key] = { name = w.name, kind = "weapon", weapon = i, amount = w.pickupAmmo,
		respawn = 5, models = { w.model }, sound = "misc/w_pkup.wav", weaponModel = true }
	Q3NPC.Items["ammo_" .. w.key] = { name = w.name .. " Ammo", kind = "ammo", weapon = i, amount = w.boxAmmo,
		respawn = 40, models = { P .. "ammo/" .. w.boxModel .. ".md3" }, sound = "misc/am_pkup.wav" }
end

for key, it in pairs(Q3NPC.Items) do
	it.key = key
	scripted_ents.Register({
		Base = "q3npc_item",
		Type = "anim",
		PrintName = it.name,
		Category = "Quake III Arena Items",
		Spawnable = true,
		AdminOnly = false,
		ItemType = key,
	}, "q3npc_item_" .. key)
end
