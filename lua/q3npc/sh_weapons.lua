-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
-- (in the addon package: data_static/q3npc/license.txt and credits.txt).

-- Weapon definitions. Numbers follow Quake III's game code (g_weapon.c,
-- bg_pmove.c, bg_misc.c, cg_weapons.c) and botfiles/weapons.c.

local S = Q3NPC.SCALE

Q3NPC.WP_GAUNTLET = 1
Q3NPC.WP_MACHINEGUN = 2
Q3NPC.WP_SHOTGUN = 3
Q3NPC.WP_GRENADE_LAUNCHER = 4
Q3NPC.WP_ROCKET_LAUNCHER = 5
Q3NPC.WP_LIGHTNING = 6
Q3NPC.WP_RAILGUN = 7
Q3NPC.WP_PLASMAGUN = 8
Q3NPC.WP_BFG = 9

Q3NPC.MAX_AMMO = 200

Q3NPC.Weapons = {
	[1] = {
		key = "gauntlet", name = "Gauntlet", dir = "gauntlet",
		fireTime = 0.4, damage = 50, range = 32 * S, melee = true,
		ammo = -1,
		weightKey = "gauntlet",
		flashColor = Color(153, 153, 255),
		sounds = { fire = "weapons/melee/fstatck.wav", firing = "weapons/melee/fstrun.wav", ready = "weapons/melee/fsthum.wav" },
		barrelSpin = true,
	},
	[2] = {
		key = "machinegun", name = "Machinegun", dir = "machinegun",
		fireTime = 0.1, damage = 7, spread = 200, hitscan = true,
		startAmmo = 100, pickupAmmo = 40, boxAmmo = 50, boxModel = "machinegunam",
		weightKey = "machinegun", itemKey = "machinegun", accKey = "aim_accuracy_machinegun",
		flashColor = Color(255, 255, 0),
		sounds = { fire = { "weapons/machinegun/machgf1b.wav", "weapons/machinegun/machgf2b.wav", "weapons/machinegun/machgf3b.wav", "weapons/machinegun/machgf4b.wav" } },
		barrelSpin = true,
	},
	[3] = {
		key = "shotgun", name = "Shotgun", dir = "shotgun",
		fireTime = 1.0, damage = 10, pellets = 11, spread = 700, hitscan = true,
		startAmmo = 10, pickupAmmo = 10, boxAmmo = 10, boxModel = "shotgunam",
		weightKey = "shotgun", itemKey = "shotgun", accKey = "aim_accuracy_shotgun",
		flashColor = Color(255, 255, 0),
		sounds = { fire = "weapons/shotgun/sshotf1b.wav" },
	},
	[4] = {
		key = "grenadelauncher", name = "Grenade Launcher", dir = "grenadel",
		fireTime = 0.8, damage = 100, splashDamage = 100, splashRadius = 150 * S,
		projectile = "grenade", speed = 700,
		startAmmo = 10, pickupAmmo = 10, boxAmmo = 5, boxModel = "grenadeam",
		weightKey = "grenadelauncher", itemKey = "grenadelauncher",
		accKey = "aim_accuracy_grenadelauncher", skillKey = "aim_skill_grenadelauncher",
		-- botfiles/weapons.c projectile info used by the AI
		botSpeed = 700, botRadial = true, botDamage = 120, botRadius = 160,
		flashColor = Color(255, 179, 0),
		sounds = { fire = "weapons/grenade/grenlf1a.wav" },
	},
	[5] = {
		key = "rocketlauncher", name = "Rocket Launcher", dir = "rocketl",
		fireTime = 0.8, damage = 100, splashDamage = 100, splashRadius = 120 * S,
		projectile = "rocket", speed = 900,
		startAmmo = 10, pickupAmmo = 10, boxAmmo = 5, boxModel = "rocketam",
		weightKey = "rocketlauncher", itemKey = "rocketlauncher",
		accKey = "aim_accuracy_rocketlauncher", skillKey = "aim_skill_rocketlauncher",
		botSpeed = 900, botRadial = true, botDamage = 100, botRadius = 120,
		flashColor = Color(255, 191, 0),
		sounds = { fire = "weapons/rocket/rocklf1a.wav" },
	},
	[6] = {
		key = "lightning", name = "Lightning Gun", dir = "lightning",
		fireTime = 0.05, damage = 8, range = 768, beam = true,
		startAmmo = 100, pickupAmmo = 100, boxAmmo = 60, boxModel = "lightningam",
		weightKey = "lightning", itemKey = "lightning", accKey = "aim_accuracy_lightning",
		flashColor = Color(153, 153, 255),
		sounds = { fire = "weapons/lightning/lg_fire.wav", firing = "weapons/lightning/lg_hum.wav", ready = "weapons/melee/fsthum.wav",
			hit = { "weapons/lightning/lg_hit.wav", "weapons/lightning/lg_hit2.wav", "weapons/lightning/lg_hit3.wav" } },
	},
	[7] = {
		key = "railgun", name = "Railgun", dir = "railgun",
		fireTime = 1.5, damage = 100, hitscan = true, rail = true,
		startAmmo = 10, pickupAmmo = 10, boxAmmo = 10, boxModel = "railgunam",
		weightKey = "railgun", itemKey = "railgun", accKey = "aim_accuracy_railgun",
		flashColor = Color(255, 128, 0),
		sounds = { fire = "weapons/railgun/railgf1a.wav", ready = "weapons/railgun/rg_hum.wav" },
	},
	[8] = {
		key = "plasmagun", name = "Plasma Gun", dir = "plasma",
		fireTime = 0.1, damage = 20, splashDamage = 15, splashRadius = 20 * S,
		projectile = "plasma", speed = 2000,
		startAmmo = 50, pickupAmmo = 50, boxAmmo = 30, boxModel = "plasmaam",
		weightKey = "plasmagun", itemKey = "plasmagun",
		accKey = "aim_accuracy_plasmagun", skillKey = "aim_skill_plasmagun",
		botSpeed = 2000, botRadial = true, botDamage = 20, botRadius = 20,
		flashColor = Color(153, 153, 255),
		sounds = { fire = "weapons/plasma/hyprbf1a.wav" },
	},
	[9] = {
		key = "bfg10k", name = "BFG10K", dir = "bfg",
		fireTime = 0.2, damage = 100, splashDamage = 100, splashRadius = 120 * S,
		projectile = "bfg", speed = 2000,
		startAmmo = 20, pickupAmmo = 20, boxAmmo = 15, boxModel = "bfgam",
		weightKey = "bfg10k", itemKey = "bfg10k",
		accKey = "aim_accuracy_bfg10k", skillKey = "aim_skill_bfg10k",
		botSpeed = 2000, botRadial = true, botDamage = 100, botRadius = 100, -- (botfiles/weapons.c: speed 2000, so bots lead their BFG shots)
		flashColor = Color(255, 179, 255),
		sounds = { fire = "weapons/bfg/bfg_fire.wav", ready = "weapons/bfg/bfg_hum.wav" },
	},
}

-- player (SWEP) data: ammo type, hold type, weapon slot
local swep = {
	[1] = { ammo = nil, hold = "knife", slot = 0, ammoTitle = nil }, -- CS:S knife poses: no fist sway
	[2] = { ammo = "q3a_bullets", hold = "smg", slot = 1, ammoTitle = "Bullets" },
	[3] = { ammo = "q3a_shells", hold = "shotgun", slot = 2, ammoTitle = "Shells" },
	[4] = { ammo = "q3a_grenades", hold = "ar2", slot = 3, ammoTitle = "Grenades" },
	[5] = { ammo = "q3a_rockets", hold = "rpg", slot = 3, ammoTitle = "Rockets" },
	[6] = { ammo = "q3a_lightning", hold = "ar2", slot = 4, ammoTitle = "Lightning" }, -- (the physgun stance held it at the hip, pointing down)
	[7] = { ammo = "q3a_slugs", hold = "crossbow", slot = 4, ammoTitle = "Slugs" },
	[8] = { ammo = "q3a_cells", hold = "ar2", slot = 5, ammoTitle = "Cells" },
	[9] = { ammo = "q3a_bfgammo", hold = "physgun", slot = 5, ammoTitle = "BFG Ammo" },
}

Q3NPC.WeaponByKey = {}
-- q3npc_cl_weapon value for bots that only ever use the gauntlet
Q3NPC.GAUNTLET_ONLY = "gauntlet_only"
for i, w in pairs(Q3NPC.Weapons) do
	w.index = i
	Q3NPC.WeaponByKey[w.key] = w
	local m = Q3NPC.WeaponModels and Q3NPC.WeaponModels[w.dir] or {}
	w.model, w.barrelModel, w.flashModel, w.handModel = m.model, m.barrel, m.flash, m.hand
	w.ammoName, w.holdType, w.slot, w.ammoTitle = swep[i].ammo, swep[i].hold, swep[i].slot, swep[i].ammoTitle
	w.class = "weapon_q3a_" .. w.key
end

-- projectile kinds (q3npc_missile)
Q3NPC.Missiles = {
	rocket = { id = 1, model = "models/ammo/rocket/rocket.md3", light = Color(255, 191, 0), lightRadius = 200,
		flySound = "weapons/rocket/rockfly.wav", boomSound = "weapons/rocket/rocklx1a.wav", fx = "rocket", trail = true },
	grenade = { id = 2, model = "models/ammo/grenade1.md3", gravity = true, fuse = 2.5,
		boomSound = "weapons/rocket/rocklx1a.wav", fx = "grenade", trail = true,
		bounceSounds = { "weapons/grenade/hgrenb1a.wav", "weapons/grenade/hgrenb2a.wav" } },
	plasma = { id = 3, sprite = "sprites/plasma1", light = Color(51, 51, 255), lightRadius = 150,
		flySound = "weapons/plasma/lasfly.wav", boomSound = "weapons/plasma/plasmx1a.wav", fx = "plasma" },
	bfg = { id = 4, model = "models/weaphits/bfg.md3", light = Color(51, 255, 51), lightRadius = 200,
		flySound = "weapons/rocket/rockfly.wav", boomSound = "weapons/rocket/rocklx1a.wav", fx = "bfg" },
}
Q3NPC.MissileById = {}
for k, m in pairs(Q3NPC.Missiles) do
	m.key = k
	Q3NPC.MissileById[m.id] = m
end
