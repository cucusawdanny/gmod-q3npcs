# Quake III Arena NPCs for Garry's Mod
# Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
# Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
# Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
# Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
# GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
# (in the addon package: data_static/q3npc/license.txt and credits.txt).

"""
Quake III Arena -> Garry's Mod asset porter for the q3npcs addon.

Reads the pk3 files of YOUR OWN Quake III Arena install (baseq3) and writes:
  materials/q3npc/...          textures (TGA converted to PNG, JPG copied)
  sound/q3npc/...              sounds (WAV copied)
  data_static/q3npc/...dat     MD3 models (raw, parsed by Lua at runtime)
  lua/q3npc/sh_assets.lua      generated tables: bots, characteristics,
                               animations, skins, shaders

Usage:
  py -3 tools/port_q3_assets.py "<Quake 3 Arena>/baseq3" [output addon folder]

Without an output folder the files go into this addon's folder (development checkout).
With the Workshop version, give a new folder in garrysmod/addons, for example
  py -3 port_q3_assets.py "C:/Games/Quake 3 Arena/baseq3" "C:/.../GarrysMod/garrysmod/addons/q3npc_assets"

The id Software game data stays copyrighted. Only port from a copy you own,
and don't redistribute the generated files.
"""
import os
import re
import struct
import sys
import zipfile
import zlib

ADDON = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# ---------------------------------------------------------------------------
# pk3 virtual filesystem
# ---------------------------------------------------------------------------


class PakFS:
    def __init__(self, baseq3):
        self.files = {}
        paks = sorted(f for f in os.listdir(baseq3) if re.match(r"pak\d+\.pk3$", f, re.I))
        if not paks:
            sys.exit("No pak*.pk3 found in " + baseq3)
        for p in paks:  # later paks override earlier ones, like the engine
            z = zipfile.ZipFile(os.path.join(baseq3, p))
            for info in z.infolist():
                if not info.is_dir():
                    self.files[info.filename.lower()] = (z, info)
        print("indexed %d files from %s" % (len(self.files), ", ".join(paks)))

    def exists(self, name):
        return name.lower() in self.files

    def read(self, name):
        z, info = self.files[name.lower()]
        return z.read(info)

    def text(self, name):
        return self.read(name).decode("latin-1")

    def glob(self, pattern):
        rx = re.compile(pattern)
        return sorted(n for n in self.files if rx.search(n))


# ---------------------------------------------------------------------------
# TGA -> PNG
# ---------------------------------------------------------------------------


def decode_tga(data):
    idlen, cmtype, itype = data[0], data[1], data[2]
    cmlen = struct.unpack_from("<H", data, 5)[0]
    cmdepth = data[7]
    w, h = struct.unpack_from("<HH", data, 12)
    bpp, desc = data[16], data[17]
    pos = 18 + idlen + (cmlen * ((cmdepth + 7) // 8) if cmtype else 0)
    if itype not in (2, 3, 10, 11):
        raise ValueError("unsupported tga type %d" % itype)
    px = bpp // 8
    n = w * h
    raw = bytearray()
    if itype in (2, 3):
        raw = data[pos:pos + n * px]
    else:
        while len(raw) < n * px:
            hdr = data[pos]
            pos += 1
            cnt = (hdr & 0x7F) + 1
            if hdr & 0x80:
                raw += data[pos:pos + px] * cnt
                pos += px
            else:
                raw += data[pos:pos + px * cnt]
                pos += px * cnt
        raw = bytes(raw[:n * px])
    rgba = bytearray(n * 4)
    has_alpha = False
    for i in range(n):
        o = i * px
        if px == 1:
            r = g = b = raw[o]
            a = 255
        elif px == 3:
            b, g, r = raw[o], raw[o + 1], raw[o + 2]
            a = 255
        else:
            b, g, r, a = raw[o], raw[o + 1], raw[o + 2], raw[o + 3]
        if a < 255:
            has_alpha = True
        rgba[i * 4:i * 4 + 4] = bytes((r, g, b, a))
    if not (desc & 0x20):  # bottom-left origin -> flip
        stride = w * 4
        rows = [rgba[y * stride:(y + 1) * stride] for y in range(h)]
        rgba = b"".join(reversed(rows))
    return w, h, bytes(rgba), has_alpha


def encode_png(w, h, rgba):
    stride = w * 4
    raw = b"".join(b"\x00" + rgba[y * stride:(y + 1) * stride] for y in range(h))

    def chunk(tag, body):
        c = struct.pack(">I", len(body)) + tag + body
        return c + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n"
            + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(raw, 9))
            + chunk(b"IEND", b""))


def resize_rgba(w, h, rgba, nw, nh):
    """bilinear resample of an RGBA byte buffer"""
    out = bytearray(nw * nh * 4)
    for y in range(nh):
        sy = (y + 0.5) * h / nh - 0.5
        y0 = max(0, min(h - 1, int(sy)))
        y1 = min(h - 1, y0 + 1)
        fy = min(1.0, max(0.0, sy - y0))
        for x in range(nw):
            sx = (x + 0.5) * w / nw - 0.5
            x0 = max(0, min(w - 1, int(sx)))
            x1 = min(w - 1, x0 + 1)
            fx = min(1.0, max(0.0, sx - x0))
            o = (y * nw + x) * 4
            for c in range(4):
                a = rgba[(y0 * w + x0) * 4 + c] * (1 - fx) + rgba[(y0 * w + x1) * 4 + c] * fx
                b = rgba[(y1 * w + x0) * 4 + c] * (1 - fx) + rgba[(y1 * w + x1) * 4 + c] * fx
                out[o + c] = int(a * (1 - fy) + b * fy + 0.5)
    return bytes(out)


def make_icon(images, size=128, inner=104):
    """images: list of decoded (w, h, rgba). One image is centred; four make a 2x2 collage.
    Drawn over a dark vignette so white HUD line art stays readable in the spawn menu."""
    canvas = bytearray(size * size * 4)
    c = (size - 1) / 2
    for y in range(size):
        for x in range(size):
            d = ((x - c) ** 2 + (y - c) ** 2) ** 0.5 / (size * 0.72)
            v = int(46 - 30 * min(1.0, d))
            o = (y * size + x) * 4
            canvas[o:o + 4] = bytes((v, v, v + 4, 255))
    if len(images) >= 4:
        cells = [(0, 0), (1, 0), (0, 1), (1, 1)]
        cell = size // 2
        placed = [(img, cx * cell + 2, cy * cell + 2, cell - 4) for img, (cx, cy) in zip(images[:4], cells)]
    else:
        off = (size - inner) // 2
        placed = [(images[0], off, off, inner)]
    for (w, h, rgba, _alpha), ox, oy, s in placed:
        img = resize_rgba(w, h, rgba, s, s)
        for y in range(s):
            for x in range(s):
                si = (y * s + x) * 4
                a = img[si + 3] / 255.0
                if a <= 0:
                    continue
                di = ((oy + y) * size + ox + x) * 4
                for k in range(3):
                    canvas[di + k] = int(img[si + k] * a + canvas[di + k] * (1 - a))
    return encode_png(size, size, bytes(canvas))


# ---------------------------------------------------------------------------
# Shader scripts (only what model / effect rendering needs)
# ---------------------------------------------------------------------------


def tokenize(text):
    text = re.sub(r"//[^\n]*", "", text)
    return re.findall(r'"[^"]*"|[{}]|[^\s{}]+', text)


BLEND_SHORT = {"add": ("GL_ONE", "GL_ONE"), "filter": ("GL_DST_COLOR", "GL_ZERO"),
               "blend": ("GL_SRC_ALPHA", "GL_ONE_MINUS_SRC_ALPHA")}


def _num(t):
    try:
        return float(t)
    except ValueError:
        return 0.0


def _wave(args):
    # func base amp phase freq
    a = args + ["0"] * 5
    return [a[0].lower(), _num(a[1]), _num(a[2]), _num(a[3]), _num(a[4])]


def parse_shaders_full(fs):
    """Line based parser keeping every stage keyword the Q3 renderer uses (tr_shader.c ParseStage/ParseShader)."""
    shaders = {}
    for fname in fs.glob(r"^scripts/.*\.shader$"):
        text = re.sub(r"//[^\n]*", "", fs.text(fname))
        lines = []
        for raw in text.splitlines():
            toks = re.findall(r'"[^"]*"|[{}()]|[^\s{}()]+', raw)
            # split braces into their own "lines" so "{ map x" style still parses
            cur = []
            for t in toks:
                if t in "{}":
                    if cur:
                        lines.append(cur)
                        cur = []
                    lines.append([t])
                else:
                    cur.append(t.strip('"'))
            if cur:
                lines.append(cur)
        i = 0
        while i < len(lines):
            if lines[i] == ["{"] or lines[i] == ["}"]:
                i += 1
                continue
            name = lines[i][0].lower()
            i += 1
            if i >= len(lines) or lines[i] != ["{"]:
                continue
            i += 1
            sh = {"cull": "front", "stages": [], "deforms": []}
            depth = 1
            stage = None
            while i < len(lines) and depth > 0:
                ln = lines[i]
                i += 1
                if ln == ["{"]:
                    depth += 1
                    stage = {"maps": []}
                    continue
                if ln == ["}"]:
                    depth -= 1
                    if depth == 1 and stage is not None:
                        sh["stages"].append(stage)
                        stage = None
                    continue
                key = ln[0].lower()
                args = ln[1:]
                if depth == 1:
                    if key == "cull" and args:
                        v = args[0].lower()
                        sh["cull"] = "none" if v in ("none", "disable", "twosided") else ("back" if v in ("back", "backside", "backsided") else "front")
                    elif key == "sort" and args:
                        sh["sort"] = args[0].lower()
                    elif key == "polygonoffset":
                        sh["polygonOffset"] = True
                    elif key == "deformvertexes" and args:
                        sh["deforms"].append([a.lower() for a in args[:1]] + [_num(a) if re.match(r"^-?[\d.]+$", a) else a.lower() for a in args[1:]])
                elif depth == 2 and stage is not None:
                    if key in ("map", "clampmap") and args:
                        stage["maps"] = [args[0].lower()]
                        stage["clamp"] = key == "clampmap"
                    elif key == "animmap" and len(args) > 1:
                        stage["fps"] = _num(args[0])
                        stage["maps"] = [a.lower() for a in args[1:9]]
                    elif key == "blendfunc" and args:
                        a = args[0].lower()
                        if a in BLEND_SHORT:
                            stage["src"], stage["dst"] = BLEND_SHORT[a]
                        elif len(args) > 1:
                            stage["src"], stage["dst"] = args[0].upper(), args[1].upper()
                    elif key == "rgbgen" and args:
                        t = args[0].lower()
                        if t == "wave":
                            stage["rgbGen"] = ["wave"] + _wave(args[1:])
                        elif t == "const":
                            nums = [_num(a) for a in args[1:] if a not in "()"]
                            stage["rgbGen"] = ["const"] + (nums + [1, 1, 1])[:3]
                        else:
                            stage["rgbGen"] = [t]
                            if t == "vertex" and "alphaGen" not in stage:
                                stage["alphaGen"] = ["vertex"]
                    elif key == "alphagen" and args:
                        t = args[0].lower()
                        if t == "wave":
                            stage["alphaGen"] = ["wave"] + _wave(args[1:])
                        elif t == "const":
                            stage["alphaGen"] = ["const", _num(args[1]) if len(args) > 1 else 1]
                        else:
                            stage["alphaGen"] = [t]
                    elif key == "tcgen" and args:
                        stage["tcGen"] = args[0].lower()
                    elif key == "tcmod" and args:
                        t = args[0].lower()
                        rest = args[1:]
                        if t in ("stretch", "turb"):
                            if t == "turb":
                                stage.setdefault("tcMods", []).append(["turb", _num(rest[0]) if rest else 0,
                                                                       _num(rest[1]) if len(rest) > 1 else 0,
                                                                       _num(rest[2]) if len(rest) > 2 else 0,
                                                                       _num(rest[3]) if len(rest) > 3 else 0])
                            else:
                                stage.setdefault("tcMods", []).append(["stretch"] + _wave(rest))
                        else:
                            stage.setdefault("tcMods", []).append([t] + [_num(a) for a in rest])
                    elif key == "alphafunc" and args:
                        stage["alphaFunc"] = args[0].upper()
                    elif key == "depthwrite":
                        stage["depthWrite"] = True
                    elif key == "depthfunc" and args:
                        stage["depthEqual"] = args[0].lower() == "equal"
            if name not in shaders:  # first definition wins, like the engine
                shaders[name] = sh
    return shaders


def parse_shaders(fs):
    shaders = {}
    for name in fs.glob(r"^scripts/.*\.shader$"):
        toks = tokenize(fs.text(name))
        i = 0
        while i < len(toks):
            sname = toks[i].strip('"').lower()
            i += 1
            if i >= len(toks) or toks[i] != "{":
                continue
            i += 1
            sh = {"stages": [], "cull": True}
            depth = 1
            stage = None
            line = []
            while i < len(toks) and depth > 0:
                t = toks[i]
                i += 1
                if t == "{":
                    depth += 1
                    stage = {}
                    continue
                if t == "}":
                    depth -= 1
                    if depth == 1 and stage is not None:
                        sh["stages"].append(stage)
                        stage = None
                    continue
                tl = t.lower()
                if depth == 1 and tl == "cull" and i < len(toks):
                    if toks[i].lower() in ("none", "disable", "twosided"):
                        sh["cull"] = False
                elif depth == 2 and stage is not None:
                    if tl in ("map", "clampmap") and i < len(toks):
                        stage["map"] = toks[i].lower()
                    elif tl == "animmap" and i < len(toks):
                        fps = float(toks[i])
                        frames = []
                        j = i + 1
                        while j < len(toks) and re.search(r"\.(tga|jpg)$", toks[j], re.I):
                            frames.append(toks[j].lower())
                            j += 1
                        stage["anim"] = (fps, frames)
                    elif tl == "blendfunc" and i < len(toks):
                        a = toks[i].lower()
                        if a == "add":
                            stage["blend"] = "add"
                        elif a == "blend":
                            stage["blend"] = "blend"
                        elif a == "filter":
                            stage["blend"] = "filter"
                        elif a == "gl_one" and i + 1 < len(toks) and toks[i + 1].lower() == "gl_one":
                            stage["blend"] = "add"
                        elif a == "gl_src_alpha":
                            stage["blend"] = "blend"
                        elif a in ("gl_dst_color", "gl_zero"):
                            stage["blend"] = "filter"
                    elif tl == "alphafunc":
                        stage["alphatest"] = True
                    elif tl == "tcgen" and i < len(toks) and toks[i].lower() == "environment":
                        stage["env"] = True
            shaders[sname] = sh
    return shaders


# ---------------------------------------------------------------------------
# MD3 shader names
# ---------------------------------------------------------------------------


def md3_info(data):
    if data[:4] != b"IDP3":
        raise ValueError("not md3")
    (ver, _name, _flags, nframes, ntags, nsurf, _nskins,
     _ofsframes, _ofstags, ofssurf, _ofsend) = struct.unpack_from("<i64siiiiiiiii", data, 4)
    surfaces = []
    o = ofssurf
    for _ in range(nsurf):
        sname = data[o + 4:o + 68].split(b"\0")[0].decode("latin-1").lower()
        (_flags, _nf, nshaders, _nv, _nt, _ot, ofsshaders, _ost, _oxyz, ofsend) = struct.unpack_from("<10i", data, o + 68)
        shaders = []
        for k in range(nshaders):
            so = o + ofsshaders + k * 68
            shaders.append(data[so:so + 64].split(b"\0")[0].decode("latin-1").lower())
        surfaces.append((sname, shaders))
        o += ofsend
    return nframes, surfaces


# ---------------------------------------------------------------------------
# Bot character files
# ---------------------------------------------------------------------------


def parse_defines(text):
    d = {}
    for m in re.finditer(r"#define\s+(\w+)\s+([-\d.]+)", text):
        d[m.group(1)] = float(m.group(2))
    return d


def parse_character(text, charnames):
    skills = {}
    for m in re.finditer(r"skill\s+(\d+)\s*\{(.*?)\}", text, re.S):
        vals = {}
        for line in m.group(2).splitlines():
            line = line.split("//")[0].strip()
            mm = re.match(r"(CHARACTERISTIC_\w+)\s+(.+)$", line)
            if mm:
                key, v = mm.group(1), mm.group(2).strip()
                if key not in charnames:
                    continue
                if v.startswith('"'):
                    vals[key[15:].lower()] = v.strip('"')
                else:
                    try:
                        vals[key[15:].lower()] = float(v)
                    except ValueError:
                        pass
        skills[int(m.group(1))] = vals
    return skills


# ---------------------------------------------------------------------------
# Lua serialisation
# ---------------------------------------------------------------------------


def lua(v, ind=0):
    pad = "\t" * ind
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        if isinstance(v, float) and v.is_integer():
            return str(int(v))
        return repr(v)
    if isinstance(v, str):
        return '"' + v.replace("\\", "/").replace('"', '\\"') + '"'
    if isinstance(v, (list, tuple)):
        if all(not isinstance(x, (dict, list, tuple)) for x in v):
            return "{" + ", ".join(lua(x) for x in v) + "}"
        return "{\n" + "".join(pad + "\t" + lua(x, ind + 1) + ",\n" for x in v) + pad + "}"
    if isinstance(v, dict):
        out = "{\n"
        for k in sorted(v, key=lambda x: (isinstance(x, str), str(x))):
            key = "[%d]" % k if isinstance(k, int) else (k if re.match(r"^[A-Za-z_]\w*$", k) else "[%s]" % lua(k))
            out += pad + "\t" + key + " = " + lua(v[k], ind + 1) + ",\n"
        return out + pad + "}"
    raise TypeError(type(v))


# ---------------------------------------------------------------------------
# Main port
# ---------------------------------------------------------------------------

ANIM_NAMES = [
    "BOTH_DEATH1", "BOTH_DEAD1", "BOTH_DEATH2", "BOTH_DEAD2", "BOTH_DEATH3", "BOTH_DEAD3",
    "TORSO_GESTURE", "TORSO_ATTACK", "TORSO_ATTACK2", "TORSO_DROP", "TORSO_RAISE",
    "TORSO_STAND", "TORSO_STAND2", "LEGS_WALKCR", "LEGS_WALK", "LEGS_RUN", "LEGS_BACK",
    "LEGS_SWIM", "LEGS_JUMP", "LEGS_LAND", "LEGS_JUMPB", "LEGS_LANDB", "LEGS_IDLE",
    "LEGS_IDLECR", "LEGS_TURN",
]

WEAPON_DIRS = ["gauntlet", "machinegun", "shotgun", "grenadel", "rocketl",
               "lightning", "railgun", "plasma", "bfg"]

EXTRA_MODELS = [
    "models/ammo/rocket/rocket.md3",
    "models/ammo/grenade1.md3",
    "models/weaphits/bfg.md3",
    "models/weaphits/boom01.md3",
    "models/weaphits/ring02.md3",
    "models/weaphits/bullet.md3",
    "models/powerups/armor/armor_red.md3",
    "models/powerups/armor/armor_yel.md3",
    "models/powerups/armor/shard.md3",
    "models/powerups/armor/shard_sphere.md3",
    "models/powerups/instant/quad.md3",
    "models/powerups/instant/quad_ring.md3",
    "models/powerups/instant/regen.md3",
    "models/powerups/instant/regen_ring.md3",
    "models/powerups/instant/haste.md3",
    "models/powerups/instant/haste_ring.md3",
    "models/powerups/instant/enviro.md3",
    "models/powerups/instant/enviro_ring.md3",
    "models/powerups/instant/invis.md3",
    "models/powerups/instant/invis_ring.md3",
    "models/powerups/instant/flight.md3",
    "models/powerups/instant/flight_ring.md3",
    "models/powerups/holdable/medkit.md3",
    "models/powerups/holdable/teleporter.md3",
    "models/weaphits/crackle.md3",
    "models/misc/telep.md3",
    "models/weapons2/shells/m_shell.md3",
    "models/weapons2/shells/s_shell.md3",
    # CTF flags for the spawnable q3npc_flag_red / q3npc_flag_blue
    "models/flags/r_flag.md3",
    "models/flags/b_flag.md3",
]

# shaders cgame registers by name (cg_main.c CG_RegisterGraphics, cg_weapons.c CG_RegisterWeapon)
EFFECT_SHADERS = [
    "railcore", "raildisc", "lightningboltnew", "lightningbolt", "rocketexplosion", "grenadeexplosion",
    "plasmaexplosion", "bfgexplosion", "bulletexplosion", "railexplosion", "sprites/plasma1",
    "gfx/damage/bullet_mrk", "gfx/damage/burn_med_mrk", "gfx/damage/hole_lg_mrk",
    "gfx/damage/plasma_mrk", "bloodmark", "markshadow", "smokepuff", "shotgunsmokepuff", "bloodexplosion",
    "bloodtrail", "gfx/misc/tracer", "teleporteffect", "powerups/quad", "powerups/quadweapon",
    "powerups/regen", "hastesmokepuff", "waterbubble",
    "powerups/battlesuit", "powerups/battleweapon", "powerups/invisibility",
    # jump pad surface for the spawnable q3npc_jumppad
    "textures/sfx/bouncepad01block18b", "textures/sfx/diamond2cjumppad", "textures/sfx/launchpad_diamond",
    "textures/sfx/launchpad_arrow", "textures/sfx/jumppadsmall",
    # CTF base pads (q3npc_ctf_base_red / _blue) and the spawnable teleporter (q3npc_teleporter)
    "textures/ctf/red_telep", "textures/ctf/blue_telep",
    "models/mapobjects/teleporter/energy", "models/mapobjects/teleporter/widget",
    # the jump pad / teleporter tools' looks (lua/q3npc/sh_pads.lua): tops, side trims, portal ring
    "textures/sfx/bouncepad01_block17", "textures/sfx/bounce_concrete", "textures/sfx/launchpad_blocks18d",
    "textures/sfx/spawnpad", "textures/sfx/portal_sfx_ring", "textures/base_trim/border11b",
    "textures/base_trim/pewter_shiney", "textures/gothic_trim/metalsupport4",
]

SOUND_DIRS = [r"^sound/player/", r"^sound/weapons/", r"^sound/items/", r"^sound/misc/",
              r"^sound/feedback/", r"^sound/world/(telein|teleout|jumppad)\.wav$", r"^sound/teamplay/"]


# sounds Quake III loops in code (firing sounds, missile flight, the flight powerup): Source only loops
# a wav that has a cue point, so these get one at sample 0
LOOP_SOUNDS = {"weapons/lightning/lg_hum.wav", "weapons/melee/fstrun.wav", "items/flight.wav",
               "weapons/rocket/rockfly.wav", "weapons/plasma/lasfly.wav"}


def add_wav_loop(data):
    """Append a 'cue ' chunk with one cue point at sample 0 (Source: loop the whole sound)."""
    data = strip_wav_loops(data)
    point = (1).to_bytes(4, "little") + (0).to_bytes(4, "little") + b"data" + bytes(12)
    chunk = b"cue " + (4 + len(point)).to_bytes(4, "little") + (1).to_bytes(4, "little") + point
    body = data[8:] + chunk
    return b"RIFF" + len(body).to_bytes(4, "little") + body


def strip_wav_loops(data):
    """Drop 'cue ' / 'smpl' chunks: Source loops any wav that has a cue point (Quake III's
    flagcapture_opponent.wav does, so it played forever); Q3 itself never looped on them."""
    if data[:4] != b"RIFF" or data[8:12] != b"WAVE":
        return data
    out, i = [], 12
    while i + 8 <= len(data):
        cid = data[i:i + 4]
        size = int.from_bytes(data[i + 4:i + 8], "little")
        end = min(len(data), i + 8 + size + (size & 1))
        if cid not in (b"cue ", b"smpl"):
            out.append(data[i:end])
        i = end
    body = b"WAVE" + b"".join(out)
    return b"RIFF" + len(body).to_bytes(4, "little") + body


def main():
    global ADDON
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    if len(sys.argv) >= 3:
        # Workshop installs are read-only .gma files: write a separate local addon folder instead
        ADDON = os.path.abspath(sys.argv[2])
        os.makedirs(ADDON, exist_ok=True)
        with open(os.path.join(ADDON, "addon.json"), "w") as f:
            f.write('{\n\t"title": "Quake III Arena NPCs - ported assets (local only, do not upload)",\n'
                    '\t"type": "npc",\n\t"tags": ["fun"],\n\t"ignore": []\n}\n')
    print("writing to", ADDON)
    fs = PakFS(sys.argv[1])
    shaders = parse_shaders_full(fs)
    print("parsed %d shaders" % len(shaders))

    written_images = {}   # image path without ext -> material path (relative to materials/)
    out_shaders = {}
    missing = set()

    def write(rel, data):
        dst = os.path.join(ADDON, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        with open(dst, "wb") as f:
            f.write(data)

    def port_image(path):
        """path may have any/no extension; returns (matpath, has_alpha) or None"""
        base = re.sub(r"\.(tga|jpg)$", "", path.lower())
        if base in written_images:
            return written_images[base]
        res = None
        if fs.exists(base + ".tga"):
            try:
                w, h, rgba, alpha = decode_tga(fs.read(base + ".tga"))
                write("materials/q3npc/" + base + ".png", encode_png(w, h, rgba))
                res = ("q3npc/" + base + ".png", alpha)
            except Exception as e:  # noqa
                print("  tga failed", base, e)
        if res is None and fs.exists(base + ".jpg"):
            write("materials/q3npc/" + base + ".jpg", fs.read(base + ".jpg"))
            res = ("q3npc/" + base + ".jpg", False)
        written_images[base] = res
        if res is None:
            missing.add(base)
        return res

    def port_image_ob(path):
        """overbright copy (rgb * 2, clamped) of a .tga texture; returns the material path or None"""
        base = re.sub(r"\.(tga|jpg)$", "", path.lower())
        if not fs.exists(base + ".tga"):
            return None
        try:
            w, h, rgba, _ = decode_tga(fs.read(base + ".tga"))
        except Exception:  # noqa
            return None
        px = bytearray(rgba)
        for i in range(0, len(px), 4):
            px[i] = min(255, px[i] * 2)
            px[i + 1] = min(255, px[i + 1] * 2)
            px[i + 2] = min(255, px[i + 2] * 2)
        write("materials/q3npc/" + base + "_ob.png", encode_png(w, h, bytes(px)))
        return "q3npc/" + base + "_ob.png"

    def port_image_modulate(path, add_alpha):
        """texture + alpha (clamped), opaque: the result of Q3's white-base + DST_COLOR/SRC_ALPHA skins"""
        base = re.sub(r"\.(tga|jpg)$", "", path.lower())
        if not fs.exists(base + ".tga"):
            return None
        try:
            w, h, rgba, _ = decode_tga(fs.read(base + ".tga"))
        except Exception:  # noqa
            return None
        px = bytearray(rgba)
        # the alpha is Q3's specular mask times alphaGen lightingSpecular (well under 1 on most of a model): a skin whose
        # mask is large (Wrack's armour plates) went white with the whole mask added; those get half of it
        n = max(1, len(px) // 4)
        mean_a = sum(px[3::4]) / n
        k = 1.0 if mean_a <= 24 else 0.5
        for i in range(0, len(px), 4):
            a = int(px[i + 3] * k) if add_alpha else 0
            px[i] = min(255, px[i] + a)
            px[i + 1] = min(255, px[i + 1] + a)
            px[i + 2] = min(255, px[i + 2] + a)
            px[i + 3] = 255
        write("materials/q3npc/" + base + "_mod.png", encode_png(w, h, bytes(px)))
        return "q3npc/" + base + "_mod.png"

    def port_shader(name):
        """Exports the complete Q3 shader (every stage) with the engine's implicit defaults filled in."""
        name = re.sub(r"\.(tga|jpg)$", "", name.lower())
        if not name or name in out_shaders:
            return
        sh = shaders.get(name)
        if sh is None:
            # implicit shader: one opaque stage, lit like a model surface (R_FindShader for LIGHTMAP_NONE)
            img = port_image(name)
            if img:
                out_shaders[name] = {"cull": "front", "implicit": True,
                                     "stages": [{"maps": [img[0]], "rgbGen": ["lightingdiffuse"],
                                                 "depthWrite": True, "blended": False}]}
            return
        stages = []
        srcmaps = []   # original Q3 image names of each kept stage
        dropped_lightmap = False
        for st in sh["stages"]:
            maps = []
            for m in st.get("maps", []):
                if m == "$whiteimage" or m == "*white":
                    maps.append("$white")
                elif m.startswith("$") or m.startswith("*"):
                    maps = None  # $lightmap etc: no lightmaps on models/effects
                    dropped_lightmap = True
                    break
                else:
                    img = port_image(m)
                    if img:
                        maps.append(img[0])
            if not maps:
                continue
            out = {"maps": maps}
            # the texture stage that multiplied onto a dropped $lightmap (blendFunc filter) becomes the
            # opaque base: multiplying onto whatever GMod drew underneath (in HDR) washed it out
            st = dict(st)
            if dropped_lightmap and not stages and st.get("src") == "GL_DST_COLOR" and st.get("dst") == "GL_ZERO":
                st.pop("src"); st.pop("dst")
                st["rgbGen"] = ["identity"]
            for k in ("fps", "clamp", "src", "dst", "rgbGen", "alphaGen", "tcGen", "tcMods", "alphaFunc", "depthWrite", "depthEqual"):
                if k in st:
                    out[k] = st[k]
            blended = "src" in out and not (out["src"] == "GL_ONE" and out["dst"] == "GL_ZERO")
            if "rgbGen" not in out:
                src = out.get("src", "GL_ONE")
                out["rgbGen"] = ["identitylighting"] if src in ("GL_ONE", "GL_SRC_ALPHA") or not blended else ["identity"]
            if "depthWrite" not in out:
                out["depthWrite"] = not blended
            out["blended"] = blended
            # r_overBrightBits 1 doubles the picture on display; only identityLighting/lightingDiffuse
            # are pre-halved. Vertex coloured blends (blood trail, smoke) need a doubled texture here.
            if out["rgbGen"][0] in ("vertex", "exactvertex") and out.get("src", "GL_ONE") in ("GL_ONE", "GL_SRC_ALPHA"):
                obmaps = [port_image_ob(m) for m in st.get("maps", [])]
                if all(obmaps):
                    out["maps"] = obmaps
                    out["overbright"] = True
            stages.append(out)
            srcmaps.append(st.get("maps", []))
        # Player skins with a white lit base and the texture modulated onto the framebuffer
        # ({$whiteimage rgbGen lightingDiffuse} {map skin blendFunc GL_DST_COLOR GL_SRC_ALPHA}):
        # light * (texture + alpha). GMod draws the world in HDR, where the white base is stored
        # brighter than 1 and the multiply washed these characters out white, so bake the sum into
        # one texture and draw a single lit stage - identical to Q3, no framebuffer read.
        if (len(stages) >= 2 and stages[0]["maps"] == ["$white"] and stages[0]["rgbGen"][0] == "lightingdiffuse"
                and stages[1].get("src") == "GL_DST_COLOR" and stages[1].get("dst") in ("GL_SRC_ALPHA", "GL_ZERO")
                and stages[1]["rgbGen"][0] in ("identity", "identitylighting") and srcmaps[1]):
            baked = port_image_modulate(srcmaps[1][0], stages[1]["dst"] == "GL_SRC_ALPHA")
            if baked:
                stages = [{"maps": [baked], "rgbGen": ["lightingdiffuse"], "depthWrite": True, "blended": False,
                           "baked": True}] + stages[2:]
        if not stages:
            img = port_image(name)
            if img:
                stages = [{"maps": [img[0]], "rgbGen": ["lightingdiffuse"], "depthWrite": True, "blended": False}]
        if not stages:
            return
        entry = {"cull": sh["cull"], "stages": stages}
        if sh.get("sort"):
            entry["sort"] = sh["sort"]
        if sh.get("polygonOffset"):
            entry["polygonOffset"] = True
        if sh["deforms"]:
            entry["deforms"] = sh["deforms"]
        entry["translucent"] = stages[0]["blended"]
        out_shaders[name] = entry

    def port_md3(path):
        if not fs.exists(path):
            missing.add(path)
            return None
        data = fs.read(path)
        write("data_static/q3npc/" + path + ".dat", data)
        nframes, surfaces = md3_info(data)
        for _sname, shs in surfaces:
            for s in shs:
                port_shader(s)
        return nframes, surfaces

    # ---------------- players ----------------
    used_models = set(m.split("/")[0].lower() for m in
                      re.findall(r"^\s*model\s+\"?([^\s\"]+)", fs.text("scripts/bots.txt"), re.M))
    models = {}
    for cfg in fs.glob(r"^models/players/[^/]+/animation\.cfg$"):
        mname = cfg.split("/")[2]
        if mname not in used_models:
            continue
        base = "models/players/%s/" % mname
        if not all(fs.exists(base + p + ".md3") for p in ("lower", "upper", "head")):
            continue
        info = {"anims": [], "sex": "m", "footsteps": "normal", "skins": {}}
        nums = []
        for line in fs.text(cfg).splitlines():
            line = line.split("//")[0].strip()
            if not line:
                continue
            parts = line.split()
            if parts[0].lower() == "sex":
                info["sex"] = parts[1].lower()
            elif parts[0].lower() == "footsteps":
                info["footsteps"] = parts[1].lower()
            elif re.match(r"^-?\d+$", parts[0]) and len(parts) >= 4:
                nums.append([int(parts[0]), int(parts[1]), int(parts[2]), float(parts[3])])
        if len(nums) < len(ANIM_NAMES):
            print("  skipping", mname, "- bad animation.cfg")
            continue
        nums = nums[:len(ANIM_NAMES)]
        # legs frames are numbered after the torso frames; rebase them (CG_ParseAnimationFile)
        skip = nums[ANIM_NAMES.index("LEGS_WALKCR")][0] - nums[ANIM_NAMES.index("TORSO_GESTURE")][0]
        for i in range(ANIM_NAMES.index("LEGS_WALKCR"), len(ANIM_NAMES)):
            nums[i][0] -= skip
        info["anims"] = nums
        for part in ("lower", "upper", "head"):
            port_md3(base + part + ".md3")
        # level of detail models (lower_1.md3 ... head_2.md3), used by distance like Quake III's
        # R_ComputeLOD; "lods" is how many complete levels there are (the full model counts as one)
        info["lods"] = 1
        for lod in (1, 2):
            if not all(fs.exists(base + p + "_%d.md3" % lod) for p in ("lower", "upper", "head")):
                break
            for part in ("lower", "upper", "head"):
                port_md3(base + part + "_%d.md3" % lod)
            info["lods"] = lod + 1
        for skin in fs.glob(r"^" + re.escape(base) + r"(lower|upper|head)_[^/]+\.skin$"):
            fn = skin.split("/")[-1][:-5]
            part, sk = fn.split("_", 1)
            surf = {}
            for line in fs.text(skin).splitlines():
                if "," in line:
                    s, t = line.split(",", 1)
                    s, t = s.strip().lower(), t.strip()
                    if s and t and not s.startswith("tag_"):
                        port_shader(t)
                        surf[s] = re.sub(r"\.(tga|jpg)$", "", t.lower())
            info["skins"].setdefault(sk, {})[part] = surf
        icon = port_image(base + "icon_default")
        if icon:
            info["icon"] = icon[0]
        models[mname] = info
    print("ported %d player models" % len(models))

    # ---------------- weapons & misc models ----------------
    weapons = {}
    for w in WEAPON_DIRS:
        d = "models/weapons2/%s/" % w
        entry = {}
        for suffix, key in (("", "model"), ("_barrel", "barrel"), ("_flash", "flash"), ("_hand", "hand")):
            p = d + w + suffix + ".md3"
            if fs.exists(p):
                port_md3(p)
                entry[key] = p
        weapons[w] = entry
    for p in EXTRA_MODELS:
        port_md3(p)
    for p in fs.glob(r"^models/gibs/[^/]+\.md3$"):
        port_md3(p)
    for p in fs.glob(r"^models/powerups/health/[^/_]+_(cross|sphere)\.md3$"):
        port_md3(p)
    for p in fs.glob(r"^models/powerups/ammo/[^/_]+\.md3$"):
        port_md3(p)
    for s in EFFECT_SHADERS:
        port_shader(s)
        if s not in out_shaders:
            print("  effect shader not found:", s)

    # ---------------- sounds ----------------
    nsnd = 0
    for rx in SOUND_DIRS:
        for p in fs.glob(rx):
            if p.endswith(".wav"):
                rel = p[6:]
                write("sound/q3npc/" + rel, add_wav_loop(fs.read(p)) if rel in LOOP_SOUNDS else strip_wav_loops(fs.read(p)))
                nsnd += 1
    print("ported %d sounds" % nsnd)

    # ---------------- bots ----------------
    charnames = set(re.findall(r"#define\s+(CHARACTERISTIC_\w+)", fs.text("botfiles/chars.h")))
    default_char = parse_character(fs.text("botfiles/bots/default_c.c"), charnames)
    bots = {}
    for block in re.findall(r"\{(.*?)\}", fs.text("scripts/bots.txt"), re.S):
        kv = {}
        for line in block.splitlines():
            parts = line.strip().split(None, 1)
            if len(parts) == 2:
                kv[parts[0].lower()] = parts[1].strip().strip('"')
        if "name" not in kv or "model" not in kv:
            continue
        model, _, skin = kv["model"].lower().partition("/")
        if model not in models:
            print("  bot", kv["name"], "uses missing model", model)
            continue
        aifile = "botfiles/" + kv.get("aifile", "bots/default_c.c")
        if not fs.exists(aifile):
            aifile = "botfiles/bots/default_c.c"
        chars = parse_character(fs.text(aifile), charnames)
        stem = aifile[:-2]  # "botfiles/bots/name_c"
        ww = parse_defines(fs.text(stem[:-1] + "w.c")) if fs.exists(stem[:-1] + "w.c") else {}
        iw = parse_defines(fs.text(stem[:-1] + "i.c")) if fs.exists(stem[:-1] + "i.c") else {}
        key = kv["name"].lower()
        # g_bot.c G_AddBot: the display name is the bot's funname when it has one (Anarki's colour-coded
        # one), else its name; headmodel defaults to the model, gender to male (the character's gender
        # replaces it once the bot is set up), color1 / color2 to 4 / 5. No bots.txt entry sets the rest.
        extra = {"aifile": kv.get("aifile", "bots/default_c.c")}
        if kv.get("funname"):
            extra["funname"] = kv["funname"]
        if kv.get("arenalord", "0") == "1":
            extra["arenalord"] = True
        for opt in ("headmodel", "gender", "color1", "color2"):
            if kv.get(opt):
                extra[opt] = kv[opt]
        bots[key] = {
            "name": kv["name"],
            **extra,
            "model": model,
            "skin": skin or "default",
            "skills": chars,
            "weaponweights": {k[2:].lower(): v for k, v in ww.items() if k.startswith("W_")},
            "itemweights": {k.lower(): v for k, v in iw.items() if k.startswith(("W_", "GWW_", "FS_", "FLAG_"))},
        }
    print("ported %d bot characters" % len(bots))

    # ---------------- spawn menu icons (materials/entities/<class>.png) ----------------
    def tga(path):
        try:
            return decode_tga(fs.read(path)) if fs.exists(path) else None
        except Exception:  # noqa
            return None

    def icon(cls, paths):
        imgs = [i for i in (tga(p) for p in paths) if i]
        if not imgs:
            print("  no icon art for", cls)
            return
        write("materials/entities/%s.png" % cls, make_icon(imgs))

    portraits = []
    for key, bot in sorted(bots.items()):
        base = "models/players/%s/" % bot["model"]
        icon("q3npc_" + key, [base + "icon_%s.tga" % bot["skin"]] if fs.exists(base + "icon_%s.tga" % bot["skin"])
             else [base + "icon_default.tga"])
        if key in ("sarge", "visor", "klesk", "xaero"):
            portraits.append(base + "icon_default.tga")
    # White Bones (lua/q3npc/sh_extra.lua): Bones in his original bone skin, portrait made like every other character's
    icon("q3npc_bonesw", ["models/players/bones/icon_bones.tga"])
    icon("q3npc_random", portraits)

    wicons = {"gauntlet": "gauntlet", "machinegun": "machinegun", "shotgun": "shotgun", "grenadelauncher": "grenade",
              "rocketlauncher": "rocket", "lightning": "lightning", "railgun": "railgun", "plasmagun": "plasma", "bfg10k": "bfg"}
    for key, ic in wicons.items():
        icon("weapon_q3a_" + key, ["icons/iconw_%s.tga" % ic])
        if key != "gauntlet":
            icon("q3npc_item_weapon_" + key, ["icons/iconw_%s.tga" % ic])
            icon("q3npc_item_ammo_" + key, ["icons/icona_%s.tga" % ic])
    for cls, ic in {"health_small": "iconh_green", "health": "iconh_yellow", "health_large": "iconh_red",
                    "health_mega": "iconh_mega", "armor_shard": "iconr_shard", "armor_combat": "iconr_yellow",
                    "armor_body": "iconr_red", "quad": "quad", "regen": "regen", "haste": "haste",
                    "enviro": "envirosuit", "invis": "invis", "flight": "flight",
                    "holdable_teleporter": "teleporter", "holdable_medkit": "medkit"}.items():
        icon("q3npc_item_" + cls, ["icons/%s.tga" % ic])
    for cls in ("q3npc_jumppad", "q3npc_jumppad_vertical", "q3npc_jumppad_launch"):
        icon(cls, ["textures/sfx/launchpad_arrow.tga"])
    icon("q3npc_flag_red", ["icons/iconf_red.tga"])
    icon("q3npc_flag_blue", ["icons/iconf_blu.tga"])
    icon("q3npc_ctf_base_red", ["icons/iconf_red.tga"])
    icon("q3npc_ctf_base_blue", ["icons/iconf_blu.tga"])
    icon("q3npc_teleporter", ["icons/teleporter.tga"])
    for ic in ("iconf_red", "iconf_blu", "iconf_red1", "iconf_red2", "iconf_red3", "iconf_blu1", "iconf_blu2", "iconf_blu3"):
        port_image("icons/" + ic)
    print("wrote spawn menu icons")

    # skirmish difficulty icons (ui menu art) for the bot settings panel
    for i in range(1, 6):
        port_image("menu/art/skill%d" % i)
    # HUD weapon icons (weapon selection); kill feed copies on a larger transparent square: GMod scales
    # every image kill icon to a fixed height, which made the bare 32x32 icons much taller than the
    # names next to them. With the margin the icon itself shows at ~60% of that height.
    for ic in wicons.values():
        port_image("icons/iconw_%s" % ic)
        p = "icons/iconw_%s.tga" % ic
        if fs.exists(p):
            w, h, rgba, _ = decode_tga(fs.read(p))
            cw = ch = max(w, h) * 13 // 8
            out = bytearray(cw * ch * 4)
            ox, oy = (cw - w) // 2, (ch - h) // 2
            for y in range(h):
                o = (y * w) * 4
                d = ((y + oy) * cw + ox) * 4
                out[d:d + w * 4] = rgba[o:o + w * 4]
            write("materials/q3npc/icons/kill/iconw_%s.png" % ic, encode_png(cw, ch, bytes(out)))
    # 16x16 spawn menu category icon: the red Quake III logo of the skirmish skill menu
    if fs.exists("menu/art/skill4.tga"):
        w, h, rgba, _ = decode_tga(fs.read("menu/art/skill4.tga"))
        out16 = bytearray(16 * 16 * 4)
        fx, fy = w // 16, h // 16
        for y in range(16):
            for x in range(16):
                acc = [0, 0, 0, 0]
                for yy in range(y * fy, (y + 1) * fy):
                    for xx in range(x * fx, (x + 1) * fx):
                        o = (yy * w + xx) * 4
                        a = rgba[o + 3]
                        for c in range(3):
                            acc[c] += rgba[o + c] * a   # alpha weighted, no dark fringes
                        acc[3] += a
                o = (y * 16 + x) * 4
                n = fx * fy
                for c in range(3):
                    out16[o + c] = acc[c] // acc[3] if acc[3] else 0
                out16[o + 3] = acc[3] // n
        write("materials/q3npc/icon16/q3.png", encode_png(16, 16, bytes(out16)))
    # powerup HUD (CG_DrawPowerups): item icons and the big status-bar digits
    for ic in ("quad", "regen", "haste", "envirosuit", "invis", "flight", "teleporter", "medkit"):
        port_image("icons/%s" % ic)
    for d in ("zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "minus"):
        port_image("gfx/2d/numbers/%s_32b" % d)
    # award medals drawn by CG_DrawReward
    for m in ("excellent", "impressive", "gauntlet", "accuracy", "frags", "victory", "assist", "defend", "capture"):
        port_image("menu/medals/medal_%s" % m)
    # console/HUD charset for the crosshair names (CG_DrawBigString)
    port_image("gfx/2d/bigchars")
    port_image("gfx/2d/select")
    # the Game Server lobby (ui_startserver.c): proportional fonts, the BACK / FIGHT buttons, the map frames, arrows
    for m in ("font1_prop", "font1_prop_glo", "font2_prop", "back_0", "back_1", "fight_0", "fight_1", "maps_select",
              "maps_selected", "arrows_horz_0", "arrows_horz_left", "arrows_horz_right", "gs_arrows_0", "gs_arrows_l",
              "gs_arrows_r", "accept_0", "accept_1", "switch_on", "switch_off", "player_models_ports"):
        port_image("menu/art/" + m)
    # the ten crosshairs (CG_DrawCrosshair)
    for c in "abcdefghij":
        # the circles touch the image edge (a chopped ring): 4 clear pixels all round; the HUD draws it 40/32 larger
        base = "gfx/2d/crosshair%s" % c
        if fs.exists(base + ".tga"):
            w, h, rgba, _ = decode_tga(fs.read(base + ".tga"))
            pad = 4
            nw, nh = w + 2 * pad, h + 2 * pad
            out_px = bytearray(nw * nh * 4)
            for y in range(h):
                o = ((y + pad) * nw + pad) * 4
                out_px[o:o + w * 4] = rgba[y * w * 4:(y + 1) * w * 4]
            write("materials/q3npc/" + base + ".png", encode_png(nw, nh, bytes(out_px)))

    out = ("-- GENERATED by tools/port_q3_assets.py from your Quake III Arena install.\n"
           "-- Do not edit by hand; re-run the porter instead.\n"
           "Q3NPC = Q3NPC or {}\n"
           "Q3NPC.AnimNames = " + lua(ANIM_NAMES) + "\n"
           "Q3NPC.PlayerModels = " + lua(models) + "\n"
           "Q3NPC.WeaponModels = " + lua(weapons) + "\n"
           "Q3NPC.Shaders = " + lua(out_shaders) + "\n"
           "Q3NPC.DefaultCharacter = " + lua(default_char) + "\n"
           "Q3NPC.BotProfiles = " + lua(bots) + "\n")
    write("lua/q3npc/sh_assets.lua", out.encode("utf-8"))
    print("wrote lua/q3npc/sh_assets.lua (%d shaders)" % len(out_shaders))
    if missing:
        print("missing (%d):" % len(missing), ", ".join(sorted(missing)[:60]))


if __name__ == "__main__":
    main()
