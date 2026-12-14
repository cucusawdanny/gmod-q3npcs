# Quake III Arena NPCs for Garry's Mod

Based on id Software's Quake III Arena source code:
https://github.com/id-Software/Quake-III-Arena  
Copyright (C) 1999-2005 id Software, Inc. Released under the GNU GPL v2 or later.

Quake III Arena bots, weapons, items, jump pads, teleporters and Capture the Flag for Garry's Mod.
The AI and game rules are a Lua port of that source code: cucusawdanny translated it from C to
Lua and changed it to run in Garry's Mod, November-December 2026.

**Steam Workshop:** https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523  
**Source:** https://github.com/cucusawdanny/gmod-q3npcs

This repository holds code only. It contains no id Software game data: you build the models,
textures, sounds and bot data from your own copy of Quake III Arena.

## Requirements

Garry's Mod, Quake III Arena (its `baseq3` folder), Python 3 with Pillow (`pip install pillow`).

## Setup

1. Clone or copy this folder into `garrysmod/addons/` (for example as `addons/q3npcs`).
2. From the addon folder, run the three converters with the path to your `baseq3` folder:

   ```
   py -3 tools/port_q3_assets.py "C:/Games/Quake 3 Arena/baseq3"
   py -3 tools/make_extra_assets.py "C:/Games/Quake 3 Arena/baseq3"
   py -3 tools/port_q3_chat.py "C:/Games/Quake 3 Arena/baseq3"
   ```

   They write `materials/`, `sound/`, `data_static/` and two Lua files (`lua/q3npc/sh_assets.lua` and
   `sh_q3chat.lua`). The addon does not load without them.
3. Start a map that has a navmesh (or make one: `sv_cheats 1; nav_generate`).

## Using it

- **Bots:** spawn menu, NPC tab, "Quake III Arena".
- **Weapons:** Weapons tab. **Items and map objects:** Entities tab.
- **Settings:** Utilities > Quake III NPCs, or the "Quake 3 Settings" tab.
- **Commands:** `q3npc_add <bot|random> [ffa|friendly|red|blue] [skill]`, `q3npc_removeall`.

"NPC bots (experimental)" spawns bots as engine NPCs. It is off by default and was not faster
than the normal bots in our tests.

## Credit

If you build on this, a credit to cucusawdanny and a link to this repository are appreciated.
Keep the copyright and license notices in the files (the GPL requires it).

## License

GNU General Public License version 2 or later; see [LICENSE](LICENSE). Credits: [CREDITS.txt](CREDITS.txt).  
Copyright (C) 2026 cucusawdanny; ported portions Copyright (C) 1999-2005 id Software, Inc.  
This program comes with ABSOLUTELY NO WARRANTY.

Quake, Quake III Arena and id are trademarks of their owners. This is an unofficial, free,
non-commercial fan project, not affiliated with or endorsed by id Software or ZeniMax.
