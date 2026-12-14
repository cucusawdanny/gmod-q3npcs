# Quake III Arena NPCs for Garry's Mod

Quake III Arena bots as Garry's Mod NPCs. The models, animations, skins and sounds come from **your own Quake III install**. The AI is a Lua port of id Software's GPL bot code ([id-Software/Quake-III-Arena](https://github.com/id-Software/Quake-III-Arena)).

## Setup

1. Port the assets from your Quake III `baseq3` folder (needs Python 3):

   ```
   py -3 tools/port_q3_assets.py "E:/SteamLibrary/steamapps/common/Quake 3 Arena/baseq3"
   ```

   This writes `materials/q3npc`, `sound/q3npc`, `data_static/q3npc` (MD3 models) and `lua/q3npc/sh_assets.lua`.
2. Put this folder in `garrysmod/addons/`. A junction works too:

   ```
   mklink /J "D:\SteamLibrary\steamapps\common\GarrysMod\garrysmod\addons\q3npcs" "D:\gmod addons\quake 3 npcs"
   ```

3. Load a map that has a navmesh. If it doesn't, run `sv_cheats 1; nav_generate`.

## Using it

- **Spawn:** use the NPC tab, category *Quake III Arena*. It lists all 32 bots plus *Random Bot*.
- **Settings:** *Utilities > Quake III NPCs > Bot Settings* sets the team (Hostile / Friendly / Red / Blue), skill 1–5 and an extra starting weapon (or *Gauntlet only*: no other weapons, and weapon/ammo pickups are off). These apply to bots you spawn afterwards.
- **Your team:** the same panel has buttons to join red or blue, or run `q3npc_jointeam red|blue|none`.
- **Change a bot's team:** right-click it > *Quake III Team*, or look at it and run `q3npc_setteam ffa|friendly|red|blue`.
- **Items:** spawn them from the Entities tab, category *Quake III Arena Items*. Bots plan routes to items the way Q3 bots do.

- **Weapons for you:** all nine Q3 weapons are in the Weapons tab, category *Quake III Arena* (`weapon_q3a_*`). They use the original first-person models and hand animations, Q3 damage and fire rates, and their own ammo types (max 200). Rocket jumping works.
- **Pickups for you:** weapon pickups give the weapon (or ammo if you already have it). Ammo boxes, health, armor, Quad Damage, Regeneration and Haste all work for players too. Bots drop their weapon when they die.
- **Gibs:** bots gib when a hit takes them below -40 health, as in Q3. Corpses keep taking damage until they burst.

Commands: `q3npc_add <bot|random> [ffa|friendly|red|blue] [skill]`, `q3npc_removeall`.

| Team | Allies | Fights |
|---|---|---|
| Hostile | nobody | everything, including other hostile bots |
| Friendly | players and other friendly bots | every NPC / nextbot and all other bots |
| Red / Blue | its colour (bots and players who joined it) | the other colour, hostile and friendly bots, every NPC (`q3npc_team_attack_npcs`, on by default), teamless players optionally (`q3npc_team_attack_neutral_players`) |

Anyone who hurts a bot becomes its target for a while (Q3 "vengefulness"). Team mates are the exception.

**Other NPCs:** every NPC is fair game for Q3 bots, and NPCs fight back: HL2 NPCs (Combine, citizens, zombies...) are made to hate the bots, VJ Base NPCs attack them on their own, and any NPC a bot hurts fights back from then on.

**Map hazards:** bots die in `trigger_hurt` / `trigger_kill` volumes like players do (Source triggers don't touch NextBots on their own, so the addon checks them). Falls work like Q3: a scream when dropped from high up, and Quake III's fall damage, 5 for a medium and 10 for a hard landing (by impact speed; less in water). Players with Quake III movement take the same fall damage instead of GMod's.

**Capture the Flag:** spawn a *Red Base* and a *Blue Base* (Entities tab, *Quake III Arena Map Objects*: a red / blue CTF swirl pad that brings its flag) or the flags on their own. Red and blue bots play CTF like Q3 bots: half attack and bring the enemy flag home, half defend, everyone hunts an enemy flag carrier and returns a dropped flag. Carriers wear the flag behind them and glow. A dropped flag returns after 30 s; a returned or captured flag respawns at its base. Team scores and flag status show top right while a flag is on the map. Grab a flag with the physgun and put it anywhere: it stays there until a team mate touches it (back to its base, with Quake III's return sound and announcer) or an enemy takes it. Move a base with the physgun to move where its flag lives. Only your own team's capture plays the capture fanfare (no siren for the other team's). *Items & Rules* sets the capture limit (`q3npc_ctf_capturelimit`, Quake III's 8 by default, 0 = none): the first team to reach it wins, and a new match starts a few seconds later.

**Teleporters:** the *Teleporter* tool (Tools tab, *Quake III Arena*) places teleporters as pairs, in one of several looks (energy pad with an energy column, red / blue team pads, stone pad, upright portal ring): left click places the entrance, right click places its exit (where you come out, facing the way you looked; right click again to move it). The exit shows as a flat pad of the same look; its direction arrow shows while the Teleporter tool is selected. You come out facing the exit's direction at speed 400, anyone on the exit is telefragged, and bots take teleporters when that's quicker.

**Bot Commander tool:** Tools tab, *Quake III Arena*. Left click selects a bot (a yellow ring), right click orders the selected bots to attack what you aim at or walk to the spot and hold it, Reload turns their AI off or on (grey ring: they only follow orders). The panel also sets how the selected bots move: default, run only, slow walk only (Q3 walk speed), crouch only (a quarter speed, crouch hull and view, no jumping) or slow walk and crouch.

**Behavior:** Bot Settings > *Behavior* (`q3npc_cl_behavior`): *Default* (the Quake III bot AI), *Crazy gauntlet* (gauntlet only, charges its enemy without fear and never retreats) or *Warrior* (all weapons, never retreats, always fights an enemy it sees, then goes back to collecting items). The weapon choice *Gauntlet only* gives bots nothing but the gauntlet with normal behavior.

**HL2 NPC mode and movement:** Bot Settings > *HL2 NPC mode* (`q3npc_cl_hl2mode`) spawns bots that stand where they are like Half-Life 2 NPCs and only move to fight. *Movement* (`q3npc_cl_movemode`) gives new bots the Bot Commander's movement modes (run only, slow walk, crouch, slow walk and crouch). Respawned bots keep all their settings.

**Physics:** vehicles (HL2 jeep / airboat, simfphys, LVS...) and thrown or falling props hurt bots by speed and mass, credited to the driver / thrower, and knock them back; corpses gib from hard hits. Any damage that pushes knocks bots back the Q3 way, the gravity gun punts them, and the AR2's energy ball dissolves them like HL2 NPCs.

**Getting stuck:** bots don't jump into door frames or low ceilings, step out of snags instead of jumping, and are moved out if they end up inside geometry. Their collision hull is Quake III's (32 x 32 x 56, at the addon's scale), and shots hit them where you see them, also while they run. Like Quake III there are no headshots: every gun does the same damage wherever it hits.

**Quake III movement:** *Quake 3 Settings > Player > Quake III movement* (`q3npc_movement`, admin) gives players Q3's movement, scaled to the addon: run 320, ground acceleration 10, friction 6, air acceleration 1 with no speed cap (strafe and circle jumping), jump 270 under gravity 800, Q3's landing dip and no GMod landing kick.

**Edges:** bot routes never drop further than a fall that would hurt (250 Q3 units) and take stairs or ramps over higher ledges when they can; bots stop at the edge of a drop instead of walking or jumping off, and step round hurt / kill volumes.

**Scale:** everything runs at Quake III's numbers times the addon's world scale (1.2): bot run speed 320, gravity 800, jumps, projectile speeds (grenade 700, rocket 900, plasma / BFG 2000), knockback.

**FFA rails:** non-team bots fire purple rails by default (their gun's glow follows `q3npc_bot_color1`); red/blue bots use their team colour.

**Railgun colours:** like Quake III, the railgun glow and rail core use color1 (default `4`, red) and the rings use color2 (default `5`, magenta); in first person the railgun itself glows white at rest and magenta while it recharges, as in Quake III. Pick your own in Bot Settings (Quake Live style colour pickers), or set `q3npc_cl_color1` / `q3npc_cl_color2` to a Q3 index 1-7, `"r g b"` or `#RRGGBB`. Bots without a red/blue team use `q3npc_bot_color1` / `q3npc_bot_color2` (`random` gives each bot its own colour). In red/blue play the team colour is used.

**Undo:** a respawned bot gets its own undo entry. Undoing or removing a corpse that is waiting to respawn cancels the respawn.

**Quake 3 Settings tab:** besides Utilities > Quake III NPCs > Bot Settings, the spawn menu has a "Quake 3 Settings" tab with these pages:
- Bots
- Player: your team, railgun colours, hit sound, announcer, medals, name display
- Items & Rules: item respawn on/off, respawn time (`q3npc_item_respawn`, `q3npc_item_respawn_time`, 0 = Q3 times), dropping powerups on death (`q3npc_drop_powerups`), the CTF capture limit, the Quake III leaderboard on the Tab key (`q3npc_cl_leaderboard`: score, deaths, captures, ping for every player and bot) and a reset button for scores, medals and flags (`q3npc_resetscores`)
- Effects: marks, shadows, shells, rail style

**Feedback:** like Quake III, you get these (client convars `q3npc_cl_hitsound`, `q3npc_cl_announcer`, `q3npc_cl_medals`):
- the hit sound when you damage something
- "Excellent" (two kills within 3 s), "Impressive" (two railgun hits in a row) and "Humiliation" (gauntlet kill), with their medals
- lead announcements (taken / tied / lost, counted over every player and bot)

**All Quake III powerups and holdables** are in Entities > Quake III Arena Items:
- **Powerups:**
  - Battle Suit: no splash or fall damage, half of everything else
  - Invisibility: bots can't see you unless you shoot. Like Q3 you are not fully gone: others see a faint, see-through shimmer of your outline
  - Flight: hold jump to rise, crouch to sink
  - Quad Damage, Regeneration and Haste, as before
- **Holdables:** the Personal Teleporter and the Medkit. Use one with Reload while holding a Q3 weapon, or with `q3npc_useitem`. Bots use them in a fight when hurt, as in Q3.
- **Visuals:** active powerups show on the HUD and as shells on bots and your weapon.

**Jump pads:** the *Jump Pad* tool (Tools tab, *Quake III Arena*) places jump pads (an arc to their target), vertical jump pads and forward launch pads, each as a raised pad in one of Quake III's pad looks (or, with the tool's *Flat* box ticked, the pad's texture lying flat on the floor with its effects and no thickness; the Teleporter tool has the same option).
- A pad comes with its target. Right click aims your last pad at the spot you point to, or move the target with the physgun; the arc and target show only while the tool gun has the Jump Pad tool selected.
- Players and bots get launched, and bots route over pads when it's shorter.

**Powerups on death:** a dying bot or player drops quad, haste and regeneration with the seconds they had left.

**Kill feed:** bots show by name, with the Quake III weapon icon they killed with.

**Leaderboard:** a bot waiting to respawn stays listed with its name and score.

**Missiles:** like Quake III, a missile starts 50 ms along its path (MISSILE_PRESTEP_TIME), so a plasma ball or BFG shot never appears in your face; in first person your own missiles fly on their true path.

**Railgun glow:** Quake III's: color1 at rest, black on firing and back up over the 1.5 s recharge.

**Performance:** 20 bots fighting in view are measured every update (the "perf 20" autotest step). *Quake 3 Settings > Effects > GMod multicore rendering* (`q3npc_cl_mcore`, on by default) switches on Garry's Mod's multicore rendering (`gmod_mcore_test 1`) when you join a game, which raises the frame rate of big fights by about half; unchecking it turns multicore rendering off again.

**Names:** looking at a bot shows its name Quake III style, fading out above the crosshair. Bot Settings can switch this to the detailed tag (team, skill, health, armor) with `q3npc_cl_namestyle 1`.

## What's ported

- **Models:** the original MD3 lower/upper/head models with tags and per-part animation from `animation.cfg`. They're drawn with frame interpolation, Q3's leg/torso swing angles, lean and pain twitch, plus red/blue team skins.
- **Weapons:** all nine, with the damage, fire rates and spread from `g_weapon.c` and `bg_pmove.c`. Rockets, grenades, plasma and BFG are projectiles with splash damage and knockback. The rail spirals, the lightning beam, explosions, wall marks, gibs and muzzle flashes are all drawn.
- **Combat rules:** armor absorbs 66% of damage, self damage is halved, bodies gib below -40 health, health and armor above 100 count down, and quad, regen and haste work.
- **AI:** `ai_dmnet.c`'s node machine (Seek LTG/NBG, Battle Fight/Chase/Retreat/NBG, Stand) and `ai_dmq3.c`'s logic:
  - enemy search with distance-based field of view
  - aiming with skill-based error, lead prediction and splash at the feet
  - reaction time and fire throttle
  - strafing and jumping
  - aggression-based retreat and chase
  - item goals weighted by need over travel time
  - the over-reacting view model from `ai_main.c`

  The 32 bot personalities, their skill tables and weapon/item weights are read from `botfiles/`.

## Notes

- id's game data (models, textures, sounds, bot files) is still copyrighted, so only port from a copy you own. Uploading the generated files to the Workshop would redistribute it. The Lua code is derived from GPL code, so it's GPL as well.
- Every client needs the addon, including the ported files.
