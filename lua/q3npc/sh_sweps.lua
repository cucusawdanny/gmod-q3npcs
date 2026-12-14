-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Quake III weapons for players: ammo types and one SWEP class per weapon
-- ("weapon_q3a_<key>"), all deriving from weapon_q3a_base.

for i = 2, 9 do
	local w = Q3NPC.Weapons[i]
	game.AddAmmoType({ name = w.ammoName, dmgtype = DMG_BULLET, tracer = TRACER_NONE, maxcarry = Q3NPC.MAX_AMMO })
	if CLIENT then language.Add(w.ammoName .. "_ammo", w.ammoTitle) end
end

-- kill icons: Quake III's HUD weapon icons
local hudIcon = { "gauntlet", "machinegun", "shotgun", "grenade", "rocket", "lightning", "railgun", "plasma", "bfg" }
if CLIENT then
	for i = 1, 9 do
		killicon.Add(Q3NPC.Weapons[i].class, "q3npc/icons/kill/iconw_" .. hudIcon[i] .. ".png", color_white)
	end
	killicon.Add("q3npc_missile", "q3npc/icons/kill/iconw_rocket.png", color_white)
	killicon.Add("q3npc_bot", "q3npc/icons/kill/iconw_machinegun.png", color_white)
	killicon.Add("q3npc_bot_npc", "q3npc/icons/kill/iconw_machinegun.png", color_white)
end

for i = 1, 9 do
	local w = Q3NPC.Weapons[i]
	weapons.Register({
		Base = "weapon_q3a_base",
		PrintName = w.name,
		Category = "Quake III Arena",
		Spawnable = true,
		AdminOnly = false,
		Slot = w.slot,
		SlotPos = i,
		Q3Weapon = i,
		Q3Icon = "q3npc/icons/iconw_" .. hudIcon[i] .. ".png", -- weapon selection menu (DrawWeaponSelection)
		HoldType = w.holdType,
		Primary = {
			ClipSize = -1,
			DefaultClip = w.ammoName and w.pickupAmmo or -1,
			Automatic = true,
			Ammo = w.ammoName or "none",
		},
		Secondary = { ClipSize = -1, DefaultClip = -1, Automatic = false, Ammo = "none" },
	}, w.class)
end
