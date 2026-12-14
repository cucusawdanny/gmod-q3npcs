-- Quake III Arena NPCs for Garry's Mod
-- Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
-- Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856006824
-- Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
-- GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt.

-- Blue CTF base (see q3npc_ctf_base)
AddCSLuaFile()
ENT.Type = "anim"
ENT.Base = "q3npc_ctf_base"
ENT.PrintName = "Blue Base (CTF)"
ENT.Author = "q3npcs"
ENT.Category = "Quake III Arena Map Objects"
ENT.Spawnable = true
ENT.AdminOnly = false
ENT.BaseTeam = 3
ENT.FlagClass = "q3npc_flag_blue"
ENT.PadShader = "textures/ctf/blue_telep"
