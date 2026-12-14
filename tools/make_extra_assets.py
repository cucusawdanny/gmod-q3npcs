# Quake III Arena NPCs for Garry's Mod
# Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
# Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
# Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
# Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
# GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
# (in the addon package: data_static/q3npc/license.txt and credits.txt).

"""Extra generated art that is not a straight port (run after port_q3_assets.py):
   py -3 -I tools/make_extra_assets.py "<Quake 3 Arena>/baseq3"
 - menu/art/banner_*.png: Quake III banner strings (UI_DrawBannerString2: font2_prop glyphs, 3 px gap, 15 px space)
 - entities/q3npc_bonesw.png: the icon of Bones' original bone skin
"""
import io, os, sys, zipfile
from PIL import Image

baseq3 = sys.argv[1]
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "materials", "q3npc")
pk = zipfile.ZipFile(os.path.join(baseq3, "pak0.pk3"))

def tga(name):
    return Image.open(io.BytesIO(pk.read(name))).convert("RGBA")

# font2_prop glyph cells (x, row top, width); rows A-G, H-N, O-U, V-Z
ROWS = [12, 54, 96, 138]
GLYPHS = {}
def put(letters, y, cells):
    for ch, (x, w) in zip(letters, cells):
        GLYPHS[ch] = (x, y, w)
put("ABCDEFG", ROWS[0], [(11, 33), (49, 31), (85, 31), (119, 31), (156, 21), (182, 22), (207, 32)])
put("HIJKLMN", ROWS[1], [(13, 31), (49, 14), (66, 29), (101, 31), (135, 21), (158, 40), (204, 32)])
put("OPQRSTU", ROWS[2], [(12, 31), (48, 31), (82, 30), (117, 31), (153, 30), (185, 25), (212, 31)])
put("VWXYZ", ROWS[3], [(12, 30), (43, 41), (84, 41), (126, 31), (158, 25)])

def banner(text, slug):
    font = tga("menu/art/font2_prop.tga")
    W = sum((GLYPHS[c][2] if c in GLYPHS else 15) + 3 for c in text)
    out = Image.new("RGBA", (W + 4, 40), (255, 255, 255, 0))
    x = 2
    for c in text:
        if c in GLYPHS:
            gx, gy, gw = GLYPHS[c]
            cell = font.crop((gx, gy, gx + gw, gy + 36))
            out.alpha_composite(cell, (x, 2))
            x += gw + 3
        else:
            x += 18
    out.save(os.path.join(root, "menu", "art", "banner_%s.png" % slug))

for text in ("GAME SERVER", "CHOOSE LEVEL", "PLAYER SETTINGS"):
    banner(text, text.lower().replace(" ", "_"))

print("wrote banners")

# invisibility: the same environment map at 10x, so the body reads as a glassy shimmer (cl_shader.lua)
src = os.path.join(root, "textures", "effects", "invismap.jpg")
os.makedirs(os.path.join(root, "static"), exist_ok=True)
Image.open(src).convert("RGB").point(lambda v: min(255, v * 10)).save(os.path.join(root, "static", "invismap_bright.png"))
print("wrote static/invismap_bright.png")
