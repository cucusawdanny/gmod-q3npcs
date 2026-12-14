# Quake III Arena NPCs for Garry's Mod
# Copyright (C) 2026 cucusawdanny - https://github.com/cucusawdanny/gmod-q3npcs
# Workshop: https://steamcommunity.com/sharedfiles/filedetails/?id=3856019523
# Ported Quake III Arena code: Copyright (C) 1999-2005 id Software, Inc.
# Modified: translated from Quake III Arena's C source and changed by cucusawdanny, Nov-Dec 2026.
# GNU GPL version 2 or later, NO WARRANTY. See LICENSE and CREDITS.txt
# (in the addon package: data_static/q3npc/license.txt and credits.txt).

"""Port the Quake III bot chat files to Lua (lua/q3npc/sh_q3chat.lua).

    py -3 -I tools\\port_q3_chat.py "<Quake 3 Arena>\\baseq3" [addon root]

Reads botfiles/bots/*_t.c (initial chats), botfiles/rnd.c (random strings), botfiles/syn.c
(synonyms), botfiles/rchat.c (reply chats) and botfiles/match.c (match templates) from the pk3s
the way botlib does (l_precomp.c / be_ai_chat.c: #include, #define,
#ifdef, adjacent strings joined, chat messages stored with be_ai_chat.c's escapes
"\\1v<n>\\1" for a variable and "\\1r<name>\\1" for a random string). Only the chat types that
ai_chat.c / ai_cmd.c / ai_dmnet.c ask for are kept, and only the random strings those (and the reply
chats) reach. rchat.c is read like BotLoadReplyChat (be_ai_chat.c links the reply chats, their keys
and messages in front: they come out in reverse file order), match.c like BotLoadMatchTemplates /
BotLoadMatchPieces (file order).
Also writes the chat balloon sprite (sprites/balloon4.tga) as materials/q3npc/sprites/balloon4.png.
Separate from port_q3_assets.py on purpose; it writes only these two files.
"""
import os
import re
import struct
import sys
import zipfile
import zlib

# the initial chat types ai_chat.c uses (BotChat_*), plus the two team play ones it uses
TYPES = [
    "game_enter", "game_exit", "level_start", "level_end", "level_end_victory", "level_end_lose",
    "hit_talking", "hit_nodeath", "hit_nokill", "enemy_suicide",
    "death_drown", "death_slime", "death_lava", "death_cratered", "death_suicide", "death_telefrag",
    "death_gauntlet", "death_rail", "death_bfg", "death_insult", "death_praise", "death_teammate",
    "kill_gauntlet", "kill_rail", "kill_telefrag", "kill_insult", "kill_praise", "kill_teammate",
    "random_misc", "random_insult",
    # team play: ai_cmd.c (BotMatch_*), ai_dmnet.c (the order nodes), ai_team.c (the leader)
    "whois", "whereis", "whereareyou", "cannotfind", "location", "teamlocation",
    "help_start", "accompany_start", "accompany_stop", "accompany_cannotfind", "accompany_arrive",
    "defend_start", "defend_stop", "getitem_start", "getitem_notthere", "getitem_gotit",
    "kill_start", "kill_done", "camp_start", "camp_stop", "camp_arrive", "patrol_start", "patrol_stop",
    "captureflag_start", "returnflag_start", "attackenemybase_start", "harvest_start",
    "dismissed", "joinedteam", "leftteam", "inteam", "noteam", "followme", "lead_stop",
    "helping", "accompanying", "defending", "gettingitem", "killing", "camping", "patrolling",
    "capturingflag", "rushingbase", "returningflag", "attackingenemybase", "harvesting", "roaming",
    "wantoffence", "wantdefence", "keepinmind", "whoisteamleader", "iamteamleader",
    "cmd_defendbase", "cmd_getflag", "cmd_accompany", "cmd_accompanyme", "cmd_attackenemybase",
    "cmd_returnflag", "cmd_harvest",
]
CONTEXT_REPLY = 16


class Pak:
    def __init__(self, baseq3):
        self.files = {}
        paks = sorted(f for f in os.listdir(baseq3) if f.lower().endswith(".pk3"))
        for p in paks:  # later paks override earlier ones, like the engine
            z = zipfile.ZipFile(os.path.join(baseq3, p))
            for n in z.namelist():
                self.files[n.lower()] = (z, n)

    def read(self, path):
        z, n = self.files[path.lower().replace("\\", "/")]
        return z.read(n)

    def exists(self, path):
        return path.lower().replace("\\", "/") in self.files


# ---------------------------------------------------------------------------
# l_script.c / l_precomp.c subset
# ---------------------------------------------------------------------------
ESC = {"\\": "\\", "n": "\n", "r": "\r", "t": "\t", "v": "\v", "b": "\b", "f": "\f", "a": "\a",
       "'": "'", '"': '"', "?": "?"}
PUNCT = ["&&", "||", "<=", ">=", "==", "!=", "##", "{", "}", "[", "]", "(", ")", ",", ";", "=", "#",
         "<", ">", "+", "-", "*", "/", "!", "&", "|", ":", "?", ".", "$", "~", "%", "^", "@", "\\"]


def lex(text):
    """tokens: (kind, value, line_start) kind = str / num / name / punct"""
    toks = []
    i, n = 0, len(text)
    line_start = True
    while i < n:
        c = text[i]
        if c == "\n":
            line_start = True
            i += 1
            continue
        if c in " \t\r\f\v":
            i += 1
            continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        ls = line_start
        line_start = False
        if c == '"':
            # PS_ReadString: escapes; a following string (after white space / comments) is joined on
            out = []
            i += 1
            while True:
                if i >= n:
                    raise ValueError("missing trailing quote")
                c = text[i]
                if c == "\\":
                    e = text[i + 1]
                    if e == "x":
                        j = i + 2
                        while j < n and text[j] in "0123456789abcdefABCDEF":
                            j += 1
                        out.append(chr(min(int(text[i + 2:j] or "0", 16), 255)))
                        i = j
                    elif e.isdigit():
                        j = i + 1
                        while j < n and text[j].isdigit():
                            j += 1
                        out.append(chr(min(int(text[i + 1:j]), 255)))
                        i = j
                    else:
                        out.append(ESC.get(e, e))
                        i += 2
                    continue
                if c == '"':
                    i += 1
                    # look ahead past white space and comments for another string
                    j = i
                    while True:
                        while j < n and text[j] in " \t\r\n\f\v":
                            j += 1
                        if text.startswith("//", j):
                            k = text.find("\n", j)
                            j = n if k < 0 else k
                            continue
                        if text.startswith("/*", j):
                            k = text.find("*/", j + 2)
                            j = n if k < 0 else k + 2
                            continue
                        break
                    if j < n and text[j] == '"':
                        i = j + 1
                        continue
                    break
                if c == "\n":
                    raise ValueError("newline inside string")
                out.append(c)
                i += 1
            toks.append(("str", "".join(out), ls))
            continue
        if c.isdigit() or (c == "." and i + 1 < n and text[i + 1].isdigit()):
            m = re.compile(r"0[xX][0-9a-fA-F]+|\d*\.\d+|\d+").match(text, i)
            s = m.group(0)
            i = m.end()
            if s.lower().startswith("0x"):
                toks.append(("num", int(s, 16), ls))
            elif "." in s:
                toks.append(("num", float(s), ls))
            else:
                toks.append(("num", int(s), ls))
            continue
        if c.isalpha() or c == "_":
            m = re.compile(r"[A-Za-z_][A-Za-z0-9_]*").match(text, i)
            toks.append(("name", m.group(0), ls))
            i = m.end()
            continue
        for p in PUNCT:
            if text.startswith(p, i):
                toks.append(("punct", p, ls))
                i += len(p)
                break
        else:
            raise ValueError("unexpected character %r" % c)
    return toks


class Source:
    """PC_ReadToken: directives and macro expansion over a token stream"""

    def __init__(self, pak, path, defines=None):
        self.pak = pak
        self.defines = defines if defines is not None else {}
        self.join = False
        self.out = []
        self._load(path)
        self.pos = 0

    def _resolve(self, name, cur):
        for p in ("botfiles/" + name, os.path.dirname(cur) + "/" + name):
            if self.pak.exists(p):
                return p
        raise FileNotFoundError(name)

    def _load(self, path):
        toks = lex(self.pak.read(path).decode("latin1"))
        i = 0
        skip = []  # #if stack: True = skipping
        while i < len(toks):
            kind, val, ls = toks[i]
            if kind == "punct" and val == "#" and ls:
                d = toks[i + 1][1]
                # the directive's tokens: up to the next line start
                j = i + 2
                while j < len(toks) and not toks[j][2]:
                    j += 1
                args = toks[i + 2:j]
                i = j
                if d in ("ifdef", "ifndef"):
                    name = args[0][1]
                    on = (name in self.defines) == (d == "ifdef")
                    skip.append(not on or (skip and skip[-1]))
                elif d == "else":
                    outer = len(skip) > 1 and skip[-2]
                    skip[-1] = outer or not skip[-1]
                elif d == "endif":
                    skip.pop()
                elif skip and skip[-1]:
                    pass
                elif d == "include":
                    self._load(self._resolve(args[0][1], path))
                elif d == "define":
                    self.defines[args[0][1]] = args[1:]
                elif d == "undef":
                    self.defines.pop(args[0][1], None)
                continue
            i += 1
            if skip and skip[-1]:
                continue
            self._emit(kind, val, 0)

    def _emit(self, kind, val, depth):
        if kind == "name" and val in self.defines and depth < 32:
            for k, v, _ in self.defines[val]:
                self._emit(k, v, depth + 1)
            return
        self.out.append((kind, val))

    def next(self):
        t = self.out[self.pos]
        self.pos += 1
        if self.join and t[0] == "str":
            # (l_precomp.c PC_ReadToken: strings next to each other, also after a macro expanded to one
            # (EC"("), are one string)
            while self.pos < len(self.out) and self.out[self.pos][0] == "str":
                t = ("str", t[1] + self.out[self.pos][1])
                self.pos += 1
        return t

    def check_any(self, val):
        """PC_CheckTokenString: the next token is val (a quoted string keeps its quotes in botlib's tokens, so
        "it" is a string key and only a bare it is the gender key)"""
        if self.pos < len(self.out) and self.out[self.pos][1] == val and self.out[self.pos][0] != "str":
            self.next()
            return True
        return False

    def peek(self):
        return self.out[self.pos] if self.pos < len(self.out) else (None, None)

    def check(self, val):
        if self.peek()[1] == val and self.peek()[0] in ("punct",):
            self.pos += 1
            return True
        return False

    def expect(self, val):
        k, v = self.next()
        if v != val:
            raise ValueError("expected %s, found %s" % (val, v))

    def done(self):
        return self.pos >= len(self.out)


def read_message(src):
    """BotLoadChatMessage: strings, variables (integers) and random names up to ';'"""
    parts = []
    while True:
        k, v = src.next()
        if k == "str":
            parts.append(v)
        elif k == "num" and isinstance(v, int):
            parts.append("\x01v%d\x01" % v)
        elif k == "name":
            parts.append("\x01r%s\x01" % v)
        else:
            raise ValueError("unknown message component %r" % (v,))
        if src.check(";"):
            break
        src.expect(",")
    return "".join(parts)


def load_initial_chats(pak, path):
    """BotLoadInitialChat for every chat in the file: {chatname: {type: [messages]}}"""
    src = Source(pak, path)
    chats = {}
    while not src.done():
        k, v = src.next()
        if v != "chat":
            raise ValueError("unknown definition %s in %s" % (v, path))
        name = src.next()[1]
        src.expect("{")
        types = {}
        while True:
            k, v = src.next()
            if v == "}":
                break
            if v != "type":
                raise ValueError("expected type found %s" % v)
            tname = src.next()[1]
            src.expect("{")
            msgs = []
            while not src.check("}"):
                msgs.append(read_message(src))
            # (be_ai_chat.c links each new message in front: the list is in reverse file order)
            msgs.reverse()
            types.setdefault(tname.lower(), [])
            types[tname.lower()] = msgs + types[tname.lower()]
        chats[name.lower()] = types
    return chats


def load_random_strings(pak):
    src = Source(pak, "botfiles/rnd.c")
    rnd = {}
    while not src.done():
        k, name = src.next()
        if k != "name":
            raise ValueError("unknown random %s" % name)
        src.expect("=")
        src.expect("{")
        msgs = []
        while not src.check("}"):
            msgs.append(read_message(src))
        msgs.reverse()
        rnd[name] = msgs
    return rnd


def load_synonyms(pak):
    src = Source(pak, "botfiles/syn.c")
    lists = []
    context, stack = 0, []
    while not src.done():
        k, v = src.next()
        if k == "num":
            context |= v
            stack.append(v)
            src.expect("{")
        elif v == "}":
            context &= ~stack.pop()
        elif v == "[":
            syn = []
            while True:
                src.expect("(")
                s = src.next()[1]
                src.expect(",")
                w = src.next()[1]
                src.expect(")")
                syn.append((s, float(w)))
                if src.check("]"):
                    break
                src.expect(",")
            lists.append((context, syn))
        else:
            raise ValueError("unexpected %s" % v)
    return lists


def read_pieces(src, endtoken):
    """BotLoadMatchPieces: variables (integers) and strings with | alternatives, separated by commas;
    a variable is an int, a string piece a list of strings"""
    pieces = []
    lastwasvariable = False
    while True:
        k, v = src.next()
        if k == "num" and isinstance(v, int):
            if v < 0 or v >= 8:
                raise ValueError("can't have more than 8 match variables")
            if lastwasvariable:
                raise ValueError("not allowed to have adjacent variables")
            lastwasvariable = True
            pieces.append(v)
        elif k == "str":
            alts = [v]
            while src.check("|"):
                k2, v2 = src.next()
                if k2 != "str":
                    raise ValueError("expected a string after |")
                alts.append(v2)
            if "" not in alts:
                lastwasvariable = False
            pieces.append(alts)
        else:
            raise ValueError("invalid token %r" % (v,))
        if src.check(endtoken):
            break
        src.expect(",")
    return pieces


def read_int_expr(src):
    """a match template's sub type: an integer or $evalint(a|b|...)"""
    k, v = src.next()
    if k == "num":
        return int(v)
    if v != "$":
        raise ValueError("bad sub type %r" % (v,))
    src.next()  # evalint
    src.expect("(")
    val = 0
    while True:
        k, v = src.next()
        val |= int(v)
        if src.check(")"):
            return val
        src.expect("|")


def load_match_templates(pak):
    """BotLoadMatchTemplates: [(context, type, subtype, pieces)] in file order"""
    src = Source(pak, "botfiles/match.c")
    src.join = True
    out = []
    while not src.done():
        k, ctx = src.next()
        if k != "num":
            raise ValueError("expected integer, found %r" % (ctx,))
        src.expect("{")
        while not src.check("}"):
            pieces = read_pieces(src, "=")
            src.expect("(")
            k, mtype = src.next()
            src.expect(",")
            sub = read_int_expr(src)
            src.expect(")")
            src.expect(";")
            out.append((ctx, mtype, sub, pieces))
    return out


RCKFL_AND, RCKFL_NOT, RCKFL_NAME, RCKFL_BOTNAMES = 1, 2, 4, 8
RCKFL_GENDERFEMALE, RCKFL_GENDERMALE, RCKFL_GENDERLESS = 16, 32, 64
RCKFL_VARIABLES, RCKFL_STRING = 128, 256


def load_reply_chats(pak):
    """BotLoadReplyChat: [(priority, [(flags, string | pieces)], [message])] in botlib's order (the
    reply chats, their keys and their messages are linked in front: reverse file order)"""
    src = Source(pak, "botfiles/rchat.c")
    src.join = True
    out = []
    while not src.done():
        src.expect("[")
        keys = []
        while True:
            flags = 0
            data = None
            if src.check_any("&"):
                flags |= RCKFL_AND
            elif src.check_any("!"):
                flags |= RCKFL_NOT
            if src.check_any("name"):
                flags |= RCKFL_NAME
            elif src.check_any("female"):
                flags |= RCKFL_GENDERFEMALE
            elif src.check_any("male"):
                flags |= RCKFL_GENDERMALE
            elif src.check_any("it"):
                flags |= RCKFL_GENDERLESS
            elif src.check_any("("):
                flags |= RCKFL_VARIABLES
                data = read_pieces(src, ")")
            elif src.check_any("<"):
                flags |= RCKFL_BOTNAMES
                names = []
                while True:
                    k, v = src.next()
                    if k != "str":
                        raise ValueError("expected a bot name string")
                    names.append(v)
                    if not src.check(","):
                        break
                src.expect(">")
                data = "\\".join(names)
            else:
                flags |= RCKFL_STRING
                k, v = src.next()
                if k != "str":
                    raise ValueError("expected a key string, found %r" % (v,))
                data = v
            keys.append((flags, data))
            src.check(",")
            if src.check("]"):
                break
        src.expect("=")
        k, pri = src.next()
        if k != "num":
            raise ValueError("expected a priority")
        src.expect("{")
        msgs = []
        while not src.check("}"):
            msgs.append(read_message(src))
        keys.reverse()
        msgs.reverse()
        out.append((float(pri), keys, msgs))
    out.reverse()
    return out


# ---------------------------------------------------------------------------
# Lua output
# ---------------------------------------------------------------------------
def lua_str(s):
    out = ['"']
    for ch in s:
        o = ord(ch)
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif o < 32 or o >= 127:
            out.append("\\%03d" % o)  # (three digits: a digit after the escape isn't part of it)
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def lua_num(w):
    return ("%g" % w)


def randoms_in(msg):
    return re.findall(r"\x01r([^\x01]*)\x01", msg)


def tga_to_png(data):
    """uncompressed / RLE 24 / 32 bit TGA -> RGBA PNG bytes"""
    idlen, cmtype, itype = data[0], data[1], data[2]
    w, h = struct.unpack("<HH", data[12:16])
    bpp, desc = data[16], data[17]
    if itype not in (2, 10) or bpp not in (24, 32) or cmtype:
        raise ValueError("unsupported TGA")
    bp = bpp // 8
    p = 18 + idlen
    px = []
    total = w * h
    if itype == 2:
        for k in range(total):
            px.append(data[p + k * bp:p + k * bp + bp])
    else:
        while len(px) < total:
            c = data[p]
            p += 1
            cnt = (c & 0x7F) + 1
            if c & 0x80:
                px.extend([data[p:p + bp]] * cnt)
                p += bp
            else:
                for _ in range(cnt):
                    px.append(data[p:p + bp])
                    p += bp
    rows = []
    for y in range(h):
        sy = y if desc & 0x20 else h - 1 - y  # bottom-up unless the origin bit is set
        row = bytearray(b"\x00")
        for x in range(w):
            q = px[sy * w + x]
            row += bytes((q[2], q[1], q[0], q[3] if bp == 4 else 255))
        rows.append(bytes(row))

    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(1)
    baseq3 = sys.argv[1]
    root = sys.argv[2] if len(sys.argv) > 2 else os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    pak = Pak(baseq3)

    chatfiles = {}
    for f in sorted(pak.files):
        if f.startswith("botfiles/bots/") and f.endswith("_t.c"):
            try:
                chatfiles["bots/" + f[len("botfiles/bots/"):]] = load_initial_chats(pak, f)
            except ValueError as e:
                # (botlib can't load it either: cadaver_t.c, a leftover no bot uses, misses a ';')
                print("skipped %s: %s" % (f, e))
    rnd = load_random_strings(pak)
    syn = load_synonyms(pak)
    rchat = load_reply_chats(pak)
    match = load_match_templates(pak)

    # only the chats the addon's bot characters name (chat_file / chat_name in sh_assets.lua, read
    # only: port_q3_assets.py writes it); all of them when it isn't there
    used_files, used_names = None, None
    assets = os.path.join(root, "lua", "q3npc", "sh_assets.lua")
    if os.path.exists(assets):
        a = open(assets, encoding="latin1").read()
        used_files = set(x.lower() for x in re.findall(r'chat_file = "([^"]*)"', a))
        used_names = set(x.lower() for x in re.findall(r'chat_name = "([^"]*)"', a))
    # keep only the chat types ai_chat.c uses, and the random strings they reach
    need, todo = set(), []
    out_chats = {}
    for fn, chats in chatfiles.items():
        if used_files is not None and fn not in used_files:
            continue
        for cname, types in chats.items():
            if used_names is not None and cname not in used_names:
                continue
            kept = {}
            for t in TYPES:
                if t in types:
                    kept[t] = types[t]
                    for m in types[t]:
                        todo.extend(randoms_in(m))
            out_chats[fn + "|" + cname] = kept
    for _, _, msgs in rchat:
        for m in msgs:
            todo.extend(randoms_in(m))
    missing = set()
    while todo:
        r = todo.pop()
        if r in need:
            continue
        if r not in rnd:
            missing.add(r)
            continue
        need.add(r)
        for m in rnd[r]:
            todo.extend(randoms_in(m))

    L = []
    L.append("-- GENERATED by tools/port_q3_chat.py from the Quake III botfiles (bots/*_t.c, rnd.c, syn.c).")
    L.append("-- Do not edit: re-run the generator. Server only (loaded by q3npc_init.lua's server()).")
    L.append("-- Messages keep be_ai_chat.c's escapes: \\1v<n>\\1 = variable n, \\1r<name>\\1 = random string.")
    L.append("Q3NPC.ChatData = {")
    L.append("chats = {")
    for key in sorted(out_chats):
        L.append("[%s] = {" % lua_str(key))
        for t in TYPES:
            if t in out_chats[key]:
                L.append("%s = {%s}," % (t, ",".join(lua_str(m) for m in out_chats[key][t])))
        L.append("},")
    L.append("},")
    L.append("rnd = {")
    for r in sorted(need):
        L.append("[%s] = {%s}," % (lua_str(r), ",".join(lua_str(m) for m in rnd[r])))
    L.append("},")
    # synonyms for the message contexts (BotSynonymContext: normal, nearby item, names, CTF, and the
    # reply context CONTEXT_REPLY = 16 BotReplyChat uses); flat lists: context, string, weight, string, ...
    L.append("syn = {")
    for ctx, s in syn:
        L.append("{%d,%s}," % (ctx, ",".join("%s,%s" % (lua_str(a), lua_num(b)) for a, b in s)))
    L.append("},")

    def lua_pieces(pieces):
        return "{" + ",".join(str(p) if isinstance(p, int) else "{" + ",".join(lua_str(a) for a in p) + "}"
                              for p in pieces) + "}"
    # match templates (match.c): {context, type, sub type, pieces}; a piece is a variable number or a
    # table of alternative strings
    L.append("match = {")
    for ctx, mtype, sub, pieces in match:
        L.append("{%d,%d,%d,%s}," % (ctx, mtype, sub, lua_pieces(pieces)))
    L.append("},")
    # reply chats (rchat.c): {priority, {{flags, string | pieces}, ...}, {message, ...}}, in botlib's order;
    # key flags: 1 & (must be present), 2 ! (must be absent), 4 name, 8 bot names, 16 female, 32 male,
    # 64 it, 128 match pieces, 256 string
    L.append("rchat = {")
    for pri, keys, msgs in rchat:
        ks = ",".join("{%d%s}" % (f, "" if d is None else "," + (lua_pieces(d) if isinstance(d, list) else lua_str(d)))
                      for f, d in keys)
        L.append("{%s,{%s},{%s}}," % (lua_num(pri), ks, ",".join(lua_str(m) for m in msgs)))
    L.append("},")
    L.append("}")
    text = "\n".join(L) + "\n"
    dst = os.path.join(root, "lua", "q3npc", "sh_q3chat.lua")
    with open(dst, "w", encoding="latin1", newline="\n") as f:
        f.write(text)
    print("wrote %s (%d bytes, %d chats, %d random strings, %d synonym lists, %d match templates, %d reply chats)" % (
        dst, len(text.encode("latin1")), len(out_chats), len(need), len(syn), len(match), len(rchat)))
    if missing:
        print("unknown random strings (be_ai_chat.c drops those messages too):", ", ".join(sorted(missing)))

    png = tga_to_png(pak.read("sprites/balloon4.tga"))
    pdir = os.path.join(root, "materials", "q3npc", "sprites")
    os.makedirs(pdir, exist_ok=True)
    with open(os.path.join(pdir, "balloon4.png"), "wb") as f:
        f.write(png)
    print("wrote materials/q3npc/sprites/balloon4.png (%d bytes)" % len(png))


if __name__ == "__main__":
    main()
