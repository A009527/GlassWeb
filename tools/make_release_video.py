#!/usr/bin/env python3
"""Render the GlassWeb release video (1080x1920, 30 fps, ~35 s) with Pillow + numpy
and encode it with ffmpeg. Music is synthesised locally (numpy) and muxed in.

Usage:
    python3 tools/make_release_video.py                 # render full mp4
    python3 tools/make_release_video.py --preview 2 7 13  # save preview PNGs
    python3 tools/make_release_video.py --audio-only    # just write the music wav

Outputs:
    dist/glassweb-release-video.mp4
    build/video/audio.wav (intermediate)
"""
from __future__ import annotations

import argparse
import math
import os
import subprocess
import sys
import wave
from functools import lru_cache
from pathlib import Path

try:
    import numpy as np
except ImportError:
    np = None
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
W, H, FPS = 1080, 1920, 30
DURATION = 35.0
XFADE = 0.55

CJK_FONT = "/system/fonts/NotoSansCJK-Regular.ttc"
LATIN_BOLD = "/system/fonts/SourceSansPro-Bold.ttf"
MONO_FONT = "/system/fonts/DroidSansMono.ttf"
MARK = ROOT / "tools" / "preview" / "icon_foreground_512.png"
ICON = ROOT / "tools" / "preview" / "icon_legacy_512.png"

WHITE = (255, 255, 255)
INDIGO = (108, 92, 231)
CYAN = (34, 211, 238)
VIOLET = (167, 139, 250)
MINT = (52, 211, 153)
PINK = (244, 114, 182)
AMBER = (251, 191, 36)
BLUE = (59, 130, 246)


# ----------------------------------------------------------------- helpers
def clamp(x, lo=0.0, hi=1.0):
    return max(lo, min(hi, x))


def smooth(x):
    x = clamp(x)
    return x * x * (3 - 2 * x)


def ease_out_cubic(x):
    x = clamp(x)
    return 1 - (1 - x) ** 3


def ease_in_out(x):
    x = clamp(x)
    return 4 * x * x * x if x < 0.5 else 1 - (-2 * x + 2) ** 3 / 2


def ease_out_back(x):
    x = clamp(x)
    c1, c3 = 1.70158, 2.70158
    return 1 + c3 * (x - 1) ** 3 + c1 * (x - 1) ** 2


def lerp(a, b, t):
    return a + (b - a) * t


def fade_in(lt, start, dur=0.45):
    return ease_out_cubic((lt - start) / dur)


@lru_cache(maxsize=None)
def font_cjk(size):
    return ImageFont.truetype(CJK_FONT, size, index=2)


@lru_cache(maxsize=None)
def font_latin(size):
    return ImageFont.truetype(LATIN_BOLD, size)


@lru_cache(maxsize=None)
def font_mono(size):
    return ImageFont.truetype(MONO_FONT, size)


def draw_text(img, xy, text, font, fill=(255, 255, 255, 255), anchor="mm", stroke=0):
    d = ImageDraw.Draw(img)
    d.text(
        xy,
        text,
        font=font,
        fill=fill,
        anchor=anchor,
        stroke_width=stroke,
        stroke_fill=fill if stroke else None,
    )


def draw_tracked(img, xy, text, font, fill, spacing=3, anchor="mm"):
    """Text with letter spacing (used for the small kicker labels)."""
    d = ImageDraw.Draw(img)
    widths = [d.textlength(ch, font=font) for ch in text]
    total = sum(widths) + spacing * (len(text) - 1)
    x = xy[0] - total / 2 if anchor == "mm" else xy[0]
    for ch, w in zip(text, widths):
        d.text((x, xy[1]), ch, font=font, fill=fill, anchor="lm")
        x += w + spacing


def _is_cjk(ch):
    o = ord(ch)
    return (0x2E80 <= o <= 0x9FFF) or (0x3000 <= o <= 0x303F) or (0xFF00 <= o <= 0xFFEF)


def mixed_text(img, x, y, text, size, fill, mono=True):
    """Draw a left-anchored line, using the monospace font for ASCII runs and the
    CJK font for Chinese runs (the mono font has no CJK glyphs)."""
    d = ImageDraw.Draw(img)
    runs = []
    i = 0
    while i < len(text):
        c = _is_cjk(text[i])
        j = i
        while j < len(text) and _is_cjk(text[j]) == c:
            j += 1
        runs.append((text[i:j], c))
        i = j
    cx = x
    for run, cjk in runs:
        f = font_mono(size) if (mono and not cjk) else font_cjk(size)
        d.text((cx, y), run, font=f, fill=fill, anchor="lm")
        cx += d.textlength(run, font=f)


def put(layer, sprite, x, y, alpha=1.0):
    """Alpha-composite a sprite with its top-left at (x, y)."""
    if alpha <= 0:
        return
    if alpha < 1.0:
        s = sprite.copy()
        a = s.getchannel("A").point(lambda v: int(v * alpha))
        s.putalpha(a)
    else:
        s = sprite
    layer.alpha_composite(s, (int(x), int(y)))


# ------------------------------------------------------------- sprite cache
_card_cache = {}
_tile_cache = {}


def glass_card(w, h, radius=32, fill=(255, 255, 255, 16), border=(255, 255, 255, 52), pad=26, shadow=True):
    key = (w, h, radius, fill, border, pad, shadow)
    if key in _card_cache:
        return _card_cache[key]
    S = 2
    img = Image.new("RGBA", ((w + 2 * pad) * S, (h + 2 * pad) * S), (0, 0, 0, 0))
    if shadow:
        sh = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(sh).rounded_rectangle(
            [pad * S, (pad + 12) * S, (pad + w) * S, (pad + h + 12) * S],
            radius * S,
            fill=(0, 0, 0, 130),
        )
        sh = sh.filter(ImageFilter.GaussianBlur(16 * S))
        img.alpha_composite(sh)
    cw, ch = w * S, h * S
    body = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
    d = ImageDraw.Draw(body)
    d.rounded_rectangle([0, 0, cw - 1, ch - 1], radius * S, fill=fill)
    # vertical frosted sheen
    sheen = Image.new("L", (1, ch))
    for y in range(ch):
        t = y / max(1, ch - 1)
        sheen.putpixel((0, y), int(26 * (1 - t) + 4 * t))
    sheen = sheen.resize((cw, ch))
    mask = Image.new("L", (cw, ch), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, cw - 1, ch - 1], radius * S, fill=255)
    sheen = ImageChops.multiply(sheen, mask)
    sheen_rgba = Image.new("RGBA", (cw, ch), (255, 255, 255, 255))
    sheen_rgba.putalpha(sheen)
    body.alpha_composite(sheen_rgba)
    d = ImageDraw.Draw(body)
    d.rounded_rectangle([S, S, cw - 1 - S, ch - 1 - S], radius * S, outline=border, width=2 * S)
    d.line([radius * S, 2 * S, (w - radius) * S, 2 * S], fill=(255, 255, 255, 100), width=2 * S)
    img.alpha_composite(body, (pad * S, pad * S))
    img = img.resize((w + 2 * pad, h + 2 * pad), Image.LANCZOS)
    _card_cache[key] = img
    return img


def tile(size, color, glyph, font_size=None, radius=None):
    key = (size, color, glyph, font_size, radius)
    if key in _tile_cache:
        return _tile_cache[key]
    S = 2
    radius = radius if radius is not None else int(size * 0.27)
    img = Image.new("RGBA", (size * S, size * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, size * S - 1, size * S - 1], radius * S, fill=color + (255,))
    # top sheen
    sheen = Image.new("RGBA", (size * S, size * S), (255, 255, 255, 0))
    sd = ImageDraw.Draw(sheen)
    sd.rounded_rectangle([0, 0, size * S - 1, int(size * S * 0.55)], int(size * 0.26) * S, fill=(255, 255, 255, 46))
    mask = Image.new("L", (size * S, size * S), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size * S - 1, size * S - 1], radius * S, fill=255)
    sheen.putalpha(ImageChops.multiply(sheen.getchannel("A"), mask))
    img.alpha_composite(sheen)
    d = ImageDraw.Draw(img)
    fs = font_size or int(size * 0.42)
    f = font_latin(fs) if glyph.isascii() else font_cjk(fs)
    d.text((size * S / 2, size * S / 2 - 1 * S), glyph, font=f, fill=(255, 255, 255, 240), anchor="mm", stroke_width=1 * S, stroke_fill=(255, 255, 255, 240))
    img = img.resize((size, size), Image.LANCZOS)
    _tile_cache[key] = img
    return img


def chip(text, fg=(255, 255, 255, 220), bg=(255, 255, 255, 16), border=(255, 255, 255, 50), size=24, pad_x=20, pad_y=12, mono=False, bold=False):
    f = font_mono(size) if mono else font_cjk(size)
    tmp = Image.new("RGBA", (10, 10))
    tw = ImageDraw.Draw(tmp).textlength(text, font=f)
    w = int(tw + pad_x * 2)
    h = int(size * 1.35 + pad_y * 2)
    card = glass_card(w, h, radius=h // 2, fill=bg, border=border, pad=10, shadow=False)
    card = card.copy()
    d = ImageDraw.Draw(card)
    d.text((10 + pad_x, 10 + h / 2), text, font=f, fill=fg, anchor="lm", stroke_width=1 if bold else 0, stroke_fill=fg)
    return card, 10


def paste_chip(layer, cx, cy, text, alpha=1.0, **kw):
    sprite, pad = chip(text, **kw)
    w = sprite.width - 2 * pad
    put(layer, sprite, cx - w / 2 - pad, cy - sprite.height / 2, alpha)


# --------------------------------------------------------------- background
def _blob(x, y, cx, cy, r, strength):
    """Radial glow mask on the normalized mesh."""
    dx = x - cx
    dy = (y - cy) * 1.8
    d2 = (dx * dx + dy * dy) / (r * r)
    return np.exp(-d2 * 2.4) * strength


_bg_vignette = None


def make_background(t):
    global _bg_vignette
    if np is None:
        base = Image.new("RGB", (W, H), (8, 11, 30))
        return base.convert("RGBA")
    bw, bh = 270, 480
    ys = np.linspace(0, 1, bh, dtype=np.float32)[:, None]
    xs = np.linspace(0, 1, bw, dtype=np.float32)[None, :]
    base = np.zeros((bh, bw, 3), dtype=np.float32)
    base[..., 0] = 6 + 10 * ys
    base[..., 1] = 9 + 12 * ys
    base[..., 2] = 26 + 40 * ys
    blobs = [
        (0.16 + 0.07 * math.sin(0.24 * t), 0.24 + 0.05 * math.cos(0.20 * t), 0.62, INDIGO, 0.62),
        (0.86 + 0.05 * math.cos(0.19 * t), 0.58 + 0.07 * math.sin(0.26 * t), 0.50, CYAN, 0.30),
        (0.22 + 0.08 * math.sin(0.17 * t + 1.3), 0.86 + 0.04 * math.cos(0.21 * t), 0.58, PINK, 0.20),
        (0.74 + 0.06 * math.sin(0.22 * t + 2.0), 0.12 + 0.04 * math.cos(0.18 * t), 0.46, VIOLET, 0.24),
    ]
    for cx, cy, r, col, strength in blobs:
        a = _blob(xs, ys, cx, cy, r, strength)
        for c in range(3):
            base[..., c] += col[c] * a
    base = np.clip(base, 0, 255).astype(np.uint8)
    img = Image.fromarray(base, "RGB").resize((W, H), Image.BICUBIC).convert("RGBA")
    if _bg_vignette is None:
        tx = np.linspace(-1, 1, W, dtype=np.float32)[None, :]
        ty = np.linspace(-1, 1, H, dtype=np.float32)[:, None]
        r2 = tx * tx + ty * ty
        _bg_vignette = Image.fromarray(
            (np.clip(1.0 - 0.28 * r2, 0.55, 1.0) * 255).astype(np.uint8), "L"
        )
    v = _bg_vignette.convert("RGBA")
    v.putalpha(0)
    img_rgb = ImageChops.multiply(img.convert("RGB"), v.convert("RGB"))
    return img_rgb.convert("RGBA")


# -------------------------------------------------------------- small parts
_mark_cache = {}


def mark(size):
    if size not in _mark_cache:
        _mark_cache[size] = Image.open(ICON).convert("RGBA").resize((size, size), Image.LANCZOS)
    return _mark_cache[size]


def halo(diameter, color, alpha=0.55):
    """Soft radial glow sprite."""
    key = ("halo", diameter, color, alpha)
    if key in _card_cache:
        return _card_cache[key]
    s = diameter
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    steps = 36
    for i in range(steps, 0, -1):
        r = s / 2 * i / steps
        a = int(alpha * 255 * (1 - i / steps) ** 2 / 3)
        d.ellipse([s / 2 - r, s / 2 - r, s / 2 + r, s / 2 + r], fill=color + (a,))
    img = img.filter(ImageFilter.GaussianBlur(s / 12))
    _card_cache[key] = img
    return img


def orbit_sprite(size=640):
    """Arc + mint dot that we rotate to echo the app's splash animation."""
    key = ("orbit", size)
    if key in _card_cache:
        return _card_cache[key]
    S = 2
    img = Image.new("RGBA", (size * S, size * S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    R = size * 0.42 * S
    cx = cy = size * S / 2
    box = [cx - R, cy - R, cx + R, cy + R]
    d.arc(box, start=-40, end=240, fill=(255, 255, 255, 190), width=int(size * 0.014 * S))
    ang = math.radians(240)
    px, py = cx + R * math.cos(ang), cy + R * math.sin(ang)
    dr = size * 0.030 * S
    for k in range(5):
        rr = dr * (2.6 - k * 0.35)
        d.ellipse([px - rr, py - rr, px + rr, py + rr], fill=(52, 211, 153, 18 + k * 10))
    d.ellipse([px - dr, py - dr, px + dr, py + dr], fill=(52, 211, 153, 255))
    d.ellipse([px - dr, py - dr, px + dr, py + dr], outline=(255, 255, 255, 255), width=max(2, int(dr * 0.25)))
    img = img.resize((size, size), Image.LANCZOS)
    _card_cache[key] = img
    return img


def header(layer, index, total=5, alpha=1.0):
    if alpha <= 0:
        return
    put(layer, mark(46), 84, 126, alpha)
    draw_text(layer, (146, 149), "GlassWeb", font_latin(31), (255, 255, 255, int(215 * alpha)), anchor="lm")
    draw_text(layer, (996, 149), f"{index:02d} / {total:02d}", font_mono(24), (255, 255, 255, int(120 * alpha)), anchor="rm")


def kicker(layer, text, color, y=292, alpha=1.0):
    draw_tracked(layer, (540, y), text, font_cjk(29), color + (int(255 * alpha),), spacing=5)


def headline(layer, text, y=432, size=74, alpha=1.0, color=(255, 255, 255)):
    d = ImageDraw.Draw(layer)
    d.multiline_text(
        (540, y),
        text,
        font=font_cjk(size),
        fill=color + (int(255 * alpha),),
        anchor="mm",
        align="center",
        spacing=18,
        stroke_width=2,
        stroke_fill=color + (int(255 * alpha),),
    )


def subtitle(layer, text, y, alpha=1.0):
    draw_text(layer, (540, y), text, font_cjk(30), (255, 255, 255, int(195 * alpha)))


# ------------------------------------------------------------------ scenes
def scene_intro(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    a_mark = fade_in(lt, 0.05, 0.95)
    scale = 0.58 + 0.42 * ease_out_back((lt - 0.05) / 1.0)
    ms = int(430 * clamp(scale, 0.5, 1.15))
    # halo
    ha = fade_in(lt, 0.0, 1.0)
    put(layer, halo(860, INDIGO, 0.5), 540 - 430, 760 - 430, ha * 0.9)
    put(layer, halo(560, CYAN, 0.35), 540 - 280, 760 - 280, ha * 0.8)
    put(layer, mark(ms), 540 - ms / 2, 760 - ms / 2, a_mark)
    # title
    ta = fade_in(lt, 0.35, 0.6)
    dy = 26 * (1 - ta)
    draw_text(layer, (540, 1040 + dy), "GlassWeb", font_latin(108), (255, 255, 255, int(255 * ta)))
    sa = fade_in(lt, 0.6, 0.6)
    draw_text(layer, (540, 1146 + 14 * (1 - sa)), "本地 Web 服务器套件", font_cjk(43), (255, 255, 255, int(225 * sa)))
    # accent line grows from centre
    ga = fade_in(lt, 0.85, 0.5)
    lw = int(190 * ga)
    if lw > 2:
        d = ImageDraw.Draw(layer)
        d.rounded_rectangle([540 - lw, 1226, 540 + lw, 1231], 3, fill=CYAN + (200,))
    ba = fade_in(lt, 1.05, 0.7)
    draw_text(layer, (540, 1290), "nginx  ·  PHP-FPM  ·  MariaDB  ·  Apache", font_mono(26), (255, 255, 255, int(150 * ba)))
    fa = fade_in(lt, 1.6, 0.8)
    draw_text(layer, (540, 1780), "Android  ·  免 Root  ·  离线可用", font_cjk(24), (255, 255, 255, int(105 * fa)))
    return layer


_SERVICES = [
    ("Nginx", "nginx 1.31", ":8080", "N", CYAN),
    ("Apache", "httpd 2.4", ":8081", "A", INDIGO),
    ("PHP-FPM", "php 8.5 · mysqli 内建", ":9000", "PHP", VIOLET),
    ("MariaDB", "mariadb 13.1", ":3306", "DB", PINK),
    ("FTP", "站点文件传输", ":2121", "FTP", AMBER),
]


def scene_deploy(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    header(layer, 1, 5, fade_in(lt, 0.0, 0.4))
    kicker(layer, "一键部署", CYAN, alpha=fade_in(lt, 0.15, 0.5))
    headline(layer, "把 Web 服务器\n装进口袋", y=438, size=76, alpha=fade_in(lt, 0.25, 0.55))
    subtitle(layer, "免 Root · 离线运行 · 数据都在自己手机里", y=606, alpha=fade_in(lt, 0.45, 0.5))

    # dashboard panel
    px, py, pw, ph = 130, 690, 820, 780
    pa = fade_in(lt, 0.55, 0.5)
    card = glass_card(pw, ph, radius=40, fill=(255, 255, 255, 14), border=(255, 255, 255, 46))
    card = card.copy()
    pad = 26
    put(layer, card, px - pad, py - pad + int(24 * (1 - pa)), pa)

    d = ImageDraw.Draw(layer)
    d.text((px + 38, py + 50), "服务状态", font=font_cjk(34), fill=(255, 255, 255, int(240 * pa)), anchor="lm", stroke_width=1, stroke_fill=(255, 255, 255, int(240 * pa)))
    pulse = 0.65 + 0.35 * math.sin(lt * 4.2)
    paste_chip(layer, px + pw - 130, py + 50, "● 5 个运行中", fg=MINT + (int(240 * pa * pulse + 40 * pa),), bg=MINT + (26,), border=MINT + (110,), size=23, alpha=pa)
    mixed_text(layer, px + 38, py + 92, "CPU 3.2%   内存 148 MB   MariaDB 13.1", 21, (255, 255, 250, int(120 * pa)))

    row_h, row_gap = 106, 12
    for i, (name, sub, port, glyph, color) in enumerate(_SERVICES):
        ra = fade_in(lt, 0.75 + i * 0.16, 0.42)
        if ra <= 0:
            continue
        rx, ry = px + 34, py + 122 + i * (row_h + row_gap) + int(26 * (1 - ra))
        rw = pw - 68
        bp = 18  # row sprite padding
        rcard = glass_card(rw, row_h, radius=26, fill=(255, 255, 255, 12), border=(255, 255, 255, 36), pad=bp, shadow=False).copy()
        # draw content on the row sprite itself so it shares its alpha
        t = tile(64, color, glyph, font_size=26)
        rcard.alpha_composite(t, (bp + 24, bp + 21))
        ImageDraw.Draw(rcard).text((bp + 108, bp + 32), name, font=font_cjk(31), fill=(255, 255, 255, 245), anchor="lm", stroke_width=1, stroke_fill=(255, 255, 255, 245))
        mixed_text(rcard, bp + 108, bp + 70, sub, 21, (255, 255, 255, 140))
        # status dot + text on the right
        dd = ImageDraw.Draw(rcard)
        dot = int(8 + 2 * pulse)
        dd.ellipse([bp + rw - 128 - dot, bp + row_h / 2 - dot, bp + rw - 128 + dot, bp + row_h / 2 + dot], fill=MINT + (255,))
        dd.text((bp + rw - 100, bp + row_h / 2), "运行中", font=font_cjk(25), fill=(255, 255, 255, 225), anchor="lm")
        dd.text((bp + rw - 30, bp + row_h / 2), port, font=font_mono(21), fill=(255, 255, 255, 120), anchor="rm")
        put(layer, rcard, rx - bp, ry - bp, ra)

    ca = fade_in(lt, 1.8, 0.6)
    paste_chip(layer, 540, 1552, "全部启动  ·  全部停止  ·  独立启停", fg=(255, 255, 255, 210), size=25, alpha=ca)
    return layer


_STACK = [
    ("Nginx", "1.31", "静态托管 · 反向代理", "N", CYAN),
    ("Apache", "2.4", "多站点虚拟主机", "A", INDIGO),
    ("PHP-FPM", "8.5", "mysqli / pdo_mysql 内建", "PHP", VIOLET),
    ("MariaDB", "13.1", "InnoDB 内建 · root 随机密码", "DB", PINK),
    ("BusyBox", "1.38", "终端与初始化脚本", ">_", MINT),
    ("FTP", "1.0", "网站文件传输管理", "FTP", AMBER),
]


def scene_stack(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    header(layer, 2, 5, fade_in(lt, 0.0, 0.4))
    kicker(layer, "完整开发栈", VIOLET, alpha=fade_in(lt, 0.15, 0.5))
    headline(layer, "从静态页面到数据库\n一套全部搞定", y=438, size=72, alpha=fade_in(lt, 0.25, 0.55))
    subtitle(layer, "离线可用的完整运行时，首次启动自动安装数据包", y=606, alpha=fade_in(lt, 0.45, 0.5))

    cw, chh, gx, gy = 400, 200, 40, 30
    x0, y0 = 120, 700
    for i, (name, ver, desc, glyph, color) in enumerate(_STACK):
        col, row = i % 2, i // 2
        a = fade_in(lt, 0.55 + i * 0.13, 0.45)
        if a <= 0:
            continue
        x = x0 + col * (cw + gx)
        y = y0 + row * (chh + gy) + int(24 * (1 - a))
        bp = 22
        card = glass_card(cw, chh, radius=32, fill=(255, 255, 255, 14), border=(255, 255, 255, 44), pad=bp).copy()
        card.alpha_composite(tile(74, color, glyph, font_size=27), (bp + 24, bp + 30))
        d = ImageDraw.Draw(card)
        d.text((bp + 116, bp + 62), name, font=font_latin(36) if name.isascii() else font_cjk(36), fill=(255, 255, 255, 245), anchor="lm", stroke_width=1, stroke_fill=(255, 255, 255, 245))
        d.text((bp + 116, bp + 100), "v" + ver, font=font_mono(22), fill=(255, 255, 255, 150), anchor="lm")
        d.text((bp + 26, bp + 158), desc, font=font_cjk(24), fill=(255, 255, 255, 190), anchor="lm")
        put(layer, card, x - bp, y - bp, a)

    paste_chip(layer, 540, 1460, "APK 内置数据包  ·  断点续传  ·  支持自定义镜像", fg=(255, 255, 255, 205), size=25, alpha=fade_in(lt, 1.55, 0.6))
    return layer


_TERM_LINES = [
    ("$ ls sites/", (255, 255, 255, 230)),
    ("adminer.php   index.php   phpmyadmin/", (255, 255, 255, 160)),
    ("$ tail -f logs/nginx-access.log", (255, 255, 255, 230)),
    ("127.0.0.1  200 GET /index.php        12ms", (120, 235, 210, 210)),
    ("127.0.0.1  200 GET /assets/app.css    3ms", (120, 235, 210, 210)),
    ("[php-fpm]  PHP 8.5 · mysqli ready", (167, 139, 250, 220)),
]


def scene_ops(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    header(layer, 3, 5, fade_in(lt, 0.0, 0.4))
    kicker(layer, "站点运营", CYAN, alpha=fade_in(lt, 0.15, 0.5))
    headline(layer, "多站点、文件与日志\n一个界面全搞定", y=438, size=70, alpha=fade_in(lt, 0.25, 0.55))
    subtitle(layer, "实时日志 · 内置终端 · 网站目录管理，手机上也能高效调试", y=606, alpha=fade_in(lt, 0.45, 0.5))

    # sites panel
    a1 = fade_in(lt, 0.55, 0.5)
    px, py, pw, ph = 120, 690, 840, 190
    bp = 26
    p1 = glass_card(pw, ph, radius=34, fill=(255, 255, 255, 14), border=(255, 255, 255, 44)).copy()
    d = ImageDraw.Draw(p1)
    d.text((bp + 36, bp + 44), "网站", font=font_cjk(30), fill=(255, 255, 255, 235), anchor="lm", stroke_width=1, stroke_fill=(255, 255, 255, 235))
    d.text((bp + 36, bp + 96), "默认站点", font=font_cjk(26), fill=(255, 255, 255, 225), anchor="lm")
    d.text((bp + 190, bp + 96), "sites/  ·  Nginx :8080  ·  Apache :8081", font=font_mono(20), fill=(255, 255, 255, 140), anchor="lm")
    d.text((bp + 36, bp + 142), "blog", font=font_cjk(26), fill=(255, 255, 255, 225), anchor="lm")
    d.text((bp + 190, bp + 142), "sites/blog  ·  Nginx :8082", font=font_mono(20), fill=(255, 255, 255, 140), anchor="lm")
    add_chip = chip("新增网站 +", fg=(255, 255, 255, 220), bg=(255, 255, 255, 14), size=21, pad_x=14, pad_y=8)[0]
    p1.alpha_composite(add_chip, (bp + pw - 30 - (add_chip.width - 10), bp + 26))
    put(layer, p1, px - bp, py - bp + int(20 * (1 - a1)), a1)

    # terminal panel
    a2 = fade_in(lt, 0.8, 0.5)
    tx, ty, tw, th = 120, 920, 840, 560
    term = glass_card(tw, th, radius=34, fill=(9, 13, 32, 232), border=(255, 255, 255, 44)).copy()
    td = ImageDraw.Draw(term)
    for k, col in enumerate([(255, 95, 86), (255, 189, 46), (39, 201, 63)]):
        td.ellipse([34 + k * 30, 34, 34 + k * 30 + 16, 50], fill=col + (235,))
    mixed_text(term, 150, 42, "glassweb — 终端 / 日志", 21, (255, 255, 255, 120))
    td.line([30, 72, tw - 30, 72], fill=(255, 255, 255, 26), width=1)
    line_y = 108
    for i, (text, col) in enumerate(_TERM_LINES):
        start = 1.05 + i * 0.33
        la = fade_in(lt, start, 0.35)
        if la <= 0:
            continue
        if i == 0:
            # type the first command character by character
            n = int(clamp((lt - start) / 0.55) * len(text))
            shown = text[:n]
            if shown:
                td.text((36, line_y), shown, font=font_mono(25), fill=col, anchor="lm")
            if int(lt * 2.2) % 2 == 0:
                wdt = td.textlength(shown, font=font_mono(25))
                td.rectangle([40 + wdt, line_y - 15, 40 + wdt + 12, line_y + 15], fill=(255, 255, 255, 190))
        else:
            td.text((36, line_y), text, font=font_mono(25), fill=(col[0], col[1], col[2], int(col[3] * la)), anchor="lm")
        line_y += 66
    put(layer, term, tx - 26, ty - 26 + int(20 * (1 - a2)), a2)

    paste_chip(layer, 540, 1600, "文件管理 · 语法高亮编辑 · 压缩与导入导出", fg=(255, 255, 255, 200), size=24, alpha=fade_in(lt, 2.0, 0.6))
    return layer


def _db_card(glyph, color, title, desc, url, alpha):
    w, h = 400, 430
    bp = 24
    card = glass_card(w, h, radius=34, fill=(255, 255, 255, 14), border=(255, 255, 255, 44), pad=bp).copy()
    card.alpha_composite(tile(86, color, glyph, font_size=30), (bp + 30, bp + 30))
    d = ImageDraw.Draw(card)
    d.text((bp + 30, bp + 156), title, font=font_latin(40), fill=(255, 255, 255, 245), anchor="lm", stroke_width=1, stroke_fill=(255, 255, 255, 245))
    d.text((bp + 30, bp + 202), desc, font=font_cjk(24), fill=(255, 255, 255, 190), anchor="lm")
    # URL pill
    pill = chip(url, fg=(255, 255, 255, 210), bg=(255, 255, 255, 12), size=19, pad_x=14, pad_y=8, mono=True)[0]
    card.alpha_composite(pill, (bp + 20, bp + 240))
    # fake table rows
    row_y = 300
    for i in range(3):
        bw = [w - 70, w - 120, w - 90][i]
        d.rounded_rectangle([bp + 30, bp + row_y, bp + 30 + bw, bp + row_y + 18], 9, fill=(255, 255, 255, 34 if i else 54))
        row_y += 36
    return card


def scene_db(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    header(layer, 4, 5, fade_in(lt, 0.0, 0.4))
    kicker(layer, "数据库管理", MINT, alpha=fade_in(lt, 0.15, 0.5))
    headline(layer, "自带 Adminer\n与 phpMyAdmin", y=438, size=76, alpha=fade_in(lt, 0.25, 0.55))
    subtitle(layer, "浏览器里管理 MariaDB，零配置开箱即用", y=606, alpha=fade_in(lt, 0.45, 0.5))

    a1 = fade_in(lt, 0.6, 0.5)
    a2 = fade_in(lt, 0.82, 0.5)
    c1 = _db_card("A", CYAN, "Adminer", "单文件 · 轻量快速", "sites/adminer.php", a1)
    c2 = _db_card("PMA", INDIGO, "phpMyAdmin", "经典 · 功能全面", "sites/phpmyadmin/", a2)
    put(layer, c1, 100, 700 - 24 + int(28 * (1 - a1)), a1)
    put(layer, c2, 580, 700 - 24 + int(28 * (1 - a2)), a2)

    a3 = fade_in(lt, 1.2, 0.5)
    paste_chip(layer, 540, 1240, "MariaDB 13.1  ·  127.0.0.1:3306", fg=(255, 255, 255, 220), size=27, mono=True, alpha=a3)
    a4 = fade_in(lt, 1.45, 0.5)
    paste_chip(layer, 540, 1330, "mysqli 已内建  ·  root 随机密码  ·  仅本地访问", fg=(255, 255, 255, 200), size=24, alpha=a4)

    a5 = fade_in(lt, 1.8, 0.6)
    draw_text(layer, (540, 1450), "打开站点即可使用，无需额外安装扩展", font_cjk(29), (255, 255, 255, int(160 * a5)))
    # subtle connecting glow behind chips
    return layer


def scene_glass(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    header(layer, 5, 5, fade_in(lt, 0.0, 0.4))
    kicker(layer, "液态玻璃", CYAN, alpha=fade_in(lt, 0.15, 0.5))
    headline(layer, "液态玻璃界面\n好看也好用", y=438, size=72, alpha=fade_in(lt, 0.25, 0.55))
    subtitle(layer, "开屏动画 · 自适应图标 · 深色 / 浅色 · 减弱动态效果", y=606, alpha=fade_in(lt, 0.45, 0.5))

    a = fade_in(lt, 0.55, 0.7)
    cy = 1030
    put(layer, halo(760, INDIGO, 0.45), 540 - 380, cy - 380, a * 0.9)
    put(layer, halo(520, CYAN, 0.3), 540 - 260, cy - 260, a * 0.8)
    orbit = orbit_sprite(620)
    rot = orbit.rotate(-(lt * 42) % 360, resample=Image.BICUBIC)
    put(layer, rot, 540 - 310, cy - 310, a)
    put(layer, mark(300), 540 - 150, cy - 150, a)

    a2 = fade_in(lt, 1.1, 0.6)
    paste_chip(layer, 222, 1430, "60 / 90 / 120Hz", fg=(255, 255, 255, 200), size=23, mono=True, alpha=a2)
    paste_chip(layer, 540, 1430, "深色 / 浅色 / 跟随系统", fg=(255, 255, 255, 200), size=23, alpha=a2)
    paste_chip(layer, 846, 1430, "减弱动态效果", fg=(255, 255, 255, 200), size=23, alpha=a2)
    a3 = fade_in(lt, 1.5, 0.6)
    draw_text(layer, (540, 1540), "从开屏到操作，每一帧都丝滑", font_cjk(29), (255, 255, 255, int(160 * a3)))
    return layer


def scene_outro(lt):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    a = fade_in(lt, 0.0, 0.7)
    put(layer, halo(820, INDIGO, 0.45), 540 - 410, 700 - 410, a * 0.9)
    put(layer, halo(540, CYAN, 0.3), 540 - 270, 700 - 270, a * 0.8)
    put(layer, mark(330), 540 - 165, 700 - 165, a)
    t = fade_in(lt, 0.25, 0.6)
    draw_text(layer, (540, 990 + 20 * (1 - t)), "GlassWeb", font_latin(110), (255, 255, 255, int(255 * t)))
    s = fade_in(lt, 0.5, 0.6)
    draw_text(layer, (540, 1100 + 12 * (1 - s)), "在手机上，开始你的 Web 开发", font_cjk(40), (255, 255, 255, int(225 * s)))
    u = fade_in(lt, 0.75, 0.6)
    draw_text(layer, (540, 1185), "Android  ·  免 Root  ·  离线可用  ·  内置数据包", font_cjk(26), (255, 255, 255, int(145 * u)))

    # gradient "released" pill
    pa = fade_in(lt, 1.0, 0.55)
    if pa > 0:
        pw, ph = 360, 92
        pill = Image.new("RGBA", (pw * 2, ph * 2), (0, 0, 0, 0))
        pd = ImageDraw.Draw(pill)
        for x in range(pw * 2):
            tcol = x / (pw * 2 - 1)
            c1 = (96, 86, 232)
            c2 = (14, 165, 233)
            col = tuple(int(lerp(c1[k], c2[k], tcol)) for k in range(3))
            pd.line([x, 0, x, ph * 2], fill=col + (255,))
        mask = Image.new("L", (pw * 2, ph * 2), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, pw * 2 - 1, ph * 2 - 1], (ph * 2) // 2, fill=255)
        pill.putalpha(mask)
        pill = pill.resize((pw, ph), Image.LANCZOS)
        # glow
        glow = Image.new("RGBA", (pw + 120, ph + 120), (0, 0, 0, 0))
        ImageDraw.Draw(glow).rounded_rectangle([60, 60, pw + 60, ph + 60], ph // 2, fill=INDIGO + (120,))
        glow = glow.filter(ImageFilter.GaussianBlur(26))
        put(layer, glow, 540 - (pw + 120) / 2, 1320 - (ph + 120) / 2, pa * 0.9)
        put(layer, pill, 540 - pw / 2, 1320 - ph / 2, pa)
        draw_text(layer, (540, 1320), "现已发布", font_cjk(36), (255, 255, 255, int(245 * pa)), anchor="mm", stroke=1)
    fa = fade_in(lt, 1.5, 0.8)
    draw_text(layer, (540, 1780), "GlassWeb 1.0.4  ·  2026", font_mono(23), (255, 255, 255, int(95 * fa)))
    return layer


SCENES = [
    (0.0, scene_intro),
    (4.4, scene_deploy),
    (10.2, scene_stack),
    (15.8, scene_ops),
    (21.4, scene_db),
    (26.6, scene_glass),
    (31.4, scene_outro),
]


def render_frame(t):
    bg = make_background(t)
    idx = 0
    for i, (start, _) in enumerate(SCENES):
        if t >= start:
            idx = i
    layers = []
    start, fn = SCENES[idx]
    if idx > 0 and t < start + XFADE:
        u = ease_in_out((t - start) / XFADE)
        prev_start, prev_fn = SCENES[idx - 1]
        layers.append((prev_fn(t - prev_start), 1 - u))
        layers.append((fn(t - start), u))
    else:
        layers.append((fn(t - start), 1.0))
    frame = bg
    for layer, weight in layers:
        if weight >= 0.999:
            frame.alpha_composite(layer)
        else:
            lay = layer.copy()
            lay.putalpha(lay.getchannel("A").point(lambda v: int(v * weight)))
            frame.alpha_composite(lay)

    # bottom progress line (draw on an overlay so its alpha blends with the frame;
    # ImageDraw on the RGBA frame would replace alpha and turn the base line white)
    p = clamp(t / DURATION)
    overlay = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    od = ImageDraw.Draw(overlay)
    x1, x2, y = 90, 990, 1850
    od.rounded_rectangle([x1, y, x2, y + 4], 2, fill=(255, 255, 255, 30))
    fill_w = int((x2 - x1) * p)
    if fill_w > 2:
        od.rounded_rectangle([x1, y, x1 + fill_w, y + 4], 2, fill=(255, 255, 255, 185))
    frame.alpha_composite(overlay)
    # global fade out
    if t > DURATION - 0.7:
        k = int(255 * clamp((DURATION - t) / 0.7))
        fade = Image.new("RGBA", (W, H), (0, 0, 0, 255 - k))
        frame.alpha_composite(fade)
    return frame.convert("RGB")


# --------------------------------------------------------------------- audio
def build_audio(wav_path, duration=DURATION, sr=44100):
    """A soft ambient/tech track: pads, plucked arpeggio, sub bass and light hats."""
    if np is None:
        return False
    n = int(duration * sr)
    t = np.arange(n, dtype=np.float64) / sr
    left = np.zeros(n, dtype=np.float64)
    right = np.zeros(n, dtype=np.float64)

    bpm = 96.0
    beat = 60.0 / bpm
    # chord progression (root, third, fifth, seventh) in MIDI notes; 4-beat bars
    chords = [
        (48, 55, 60, 64),  # Cmaj7
        (43, 50, 55, 59),  # G6
        (45, 52, 57, 60),  # Am7
        (41, 48, 53, 57),  # Fmaj7
    ]
    midi = lambda m: 440.0 * 2 ** ((m - 69) / 12.0)

    def envelope(length, attack, release, curve=1.0):
        env = np.ones(length)
        a = int(attack * sr)
        r = int(release * sr)
        if a > 0:
            env[:a] = np.linspace(0, 1, a) ** curve
        if r > 0:
            env[-r:] = np.linspace(1, 0, r) ** curve
        return env

    # --- pads ---
    bar = beat * 4
    nbars = int(math.ceil(duration / bar))
    for b in range(nbars):
        root, third, fifth, seventh = chords[b % 4]
        start = int(b * bar * sr)
        length = int((bar + 1.2) * sr)
        end = min(n, start + length)
        seg_t = np.arange(end - start) / sr
        env = envelope(end - start, 0.9, 1.4)
        seg = np.zeros(end - start)
        for m, amp in [(root, 0.34), (third, 0.22), (fifth, 0.20), (seventh, 0.16)]:
            f = midi(m)
            seg += amp * (
                np.sin(2 * np.pi * f * seg_t)
                + 0.35 * np.sin(2 * np.pi * f * 2 * seg_t + 0.3)
                + 0.14 * np.sin(2 * np.pi * f * 0.5 * seg_t)
            )
        seg *= env * 0.15
        pan = 0.5 + 0.18 * math.sin(b * 0.7)
        left[start:end] += seg * (1 - pan) * 1.15
        right[start:end] += seg * pan * 1.15

    # --- plucked arpeggio ---
    arp_pattern = [0, 2, 1, 3, 2, 1, 3, 2]
    step = beat / 2
    nsteps = int(duration / step)
    for i in range(nsteps):
        b = i // 8
        root, third, fifth, seventh = chords[b % 4]
        tones = [root + 12, third + 12, fifth + 12, seventh + 12]
        m = tones[arp_pattern[i % 8]] + 12
        f = midi(m)
        start = int(i * step * sr)
        length = int(0.55 * sr)
        end = min(n, start + length)
        if end <= start:
            continue
        st = np.arange(end - start) / sr
        env = np.exp(-st * 9.0) * np.minimum(st / 0.004, 1.0)
        pluck = (np.sin(2 * np.pi * f * st) + 0.45 * np.sin(2 * np.pi * f * 2 * st) + 0.18 * np.sin(2 * np.pi * f * 3 * st)) * env
        amp = 0.10 * (0.65 + 0.35 * math.sin(i * 0.8))
        pan = 0.5 + 0.3 * math.sin(i * 0.9)
        left[start:end] += pluck * amp * (1 - pan)
        right[start:end] += pluck * amp * pan

    # --- sub bass: root on every beat ---
    for i in range(int(duration / beat)):
        b = i // 4
        root = chords[b % 4][0] - 12
        f = midi(root)
        start = int(i * beat * sr)
        length = int(beat * 0.92 * sr)
        end = min(n, start + length)
        if end <= start:
            continue
        st = np.arange(end - start) / sr
        env = np.minimum(st / 0.03, 1.0) * np.exp(-st * 2.2)
        seg = np.sin(2 * np.pi * f * st) * env * 0.16
        left[start:end] += seg
        right[start:end] += seg

    # --- soft kick on 1 and 3 (from 4.4s) + hats on off-beats ---
    rng = np.random.default_rng(7)
    for i in range(int(duration / beat)):
        t0 = i * beat
        if t0 < 4.3:
            continue
        if i % 4 in (0, 2):
            start = int(t0 * sr)
            length = int(0.32 * sr)
            end = min(n, start + length)
            st = np.arange(end - start) / sr
            f = 120 * np.exp(-st * 16) + 46
            env = np.exp(-st * 12) * np.minimum(st / 0.004, 1.0)
            kick = np.sin(2 * np.pi * np.cumsum(f) / sr) * env * 0.28
            left[start:end] += kick
            right[start:end] += kick
        # hi-hat on off-beats
        start = int((t0 + beat / 2) * sr)
        length = int(0.09 * sr)
        end = min(n, start + length)
        if end <= start:
            continue
        st = np.arange(end - start) / sr
        noise = rng.standard_normal(end - start)
        noise = np.diff(noise, prepend=0.0)
        env = np.exp(-st * 55) * np.minimum(st / 0.002, 1.0)
        hat = noise * env * 0.035 * (0.6 + 0.4 * math.sin(i * 1.7))
        left[start:end] += hat
        right[start:end] += hat

    # gentle noise swell at scene boundaries
    for tb in [4.4, 10.2, 15.8, 21.4, 26.6, 31.4]:
        length = int(0.9 * sr)
        start = int((tb - 0.45) * sr)
        end = min(n, start + length)
        if start < 0 or end <= start:
            continue
        st = np.arange(end - start) / sr
        env = np.sin(np.pi * st / (length / sr)) ** 2
        noise = rng.standard_normal(end - start)
        # cheap low-pass
        kernel = np.ones(48) / 48
        smooth_noise = np.convolve(noise, kernel, mode="same")
        swell = smooth_noise * env * 0.045
        left[start:end] += swell
        right[start:end] += swell

    # master fades + soft clip
    fade = np.ones(n)
    fi = int(0.8 * sr)
    fo = int(2.2 * sr)
    fade[:fi] = np.linspace(0, 1, fi) ** 1.5
    fade[-fo:] = np.linspace(1, 0, fo) ** 1.5
    left *= fade
    right *= fade
    peak = max(np.max(np.abs(left)), np.max(np.abs(right)), 1e-9)
    gain = 0.95 / peak
    left = np.tanh(left * gain * 1.6) * 0.9
    right = np.tanh(right * gain * 1.6) * 0.9
    peak2 = max(np.max(np.abs(left)), np.max(np.abs(right)), 1e-9)
    boost = 0.92 / peak2
    left *= boost
    right *= boost
    stereo = np.stack([left, right], axis=1)
    pcm = (np.clip(stereo, -1, 1) * 32767).astype(np.int16)

    wav_path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(wav_path), "wb") as wf:
        wf.setnchannels(2)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(pcm.tobytes())
    return True


# --------------------------------------------------------------------- main
def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--preview", nargs="*", type=float, default=None)
    parser.add_argument("--out", default=str(ROOT / "dist" / "glassweb-release-video.mp4"))
    parser.add_argument("--audio-only", action="store_true")
    args = parser.parse_args()

    build = ROOT / "build" / "video"
    build.mkdir(parents=True, exist_ok=True)
    audio = build / "audio.wav"

    if args.audio_only:
        ok = build_audio(audio)
        print("audio written" if ok else "numpy missing, skipped audio")
        return

    if args.preview is not None:
        preview_dir = build / "preview"
        preview_dir.mkdir(parents=True, exist_ok=True)
        for t in args.preview:
            img = render_frame(float(t))
            p = preview_dir / f"frame_{t:05.2f}.png"
            img.save(p)
            print("preview ->", p)
        return

    from PIL import Image as _Image  # noqa

    if not build_audio(audio):
        print("WARNING: numpy missing; rendering silent video", file=sys.stderr)

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    total_frames = int(round(DURATION * FPS))
    cmd = [
        "ffmpeg", "-y", "-hide_banner", "-loglevel", "error",
        "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{W}x{H}", "-r", str(FPS), "-i", "-",
    ]
    if audio.is_file():
        cmd += ["-i", str(audio)]
    cmd += ["-c:v", "libx264", "-preset", "medium", "-crf", "20", "-pix_fmt", "yuv420p", "-movflags", "+faststart"]
    if audio.is_file():
        cmd += ["-c:a", "aac", "-b:a", "160k", "-shortest"]
    cmd += [str(out)]
    proc = subprocess.Popen(cmd, stdin=subprocess.PIPE)
    try:
        for i in range(total_frames):
            frame = render_frame(i / FPS)
            proc.stdin.write(frame.tobytes())
            if i % 90 == 0:
                print(f"frame {i + 1}/{total_frames}", flush=True)
    finally:
        proc.stdin.close()
        rc = proc.wait()
    if rc != 0:
        raise SystemExit(f"ffmpeg failed with exit code {rc}")
    print("video ->", out, f"({out.stat().st_size / 1048576:.1f} MB)")


if __name__ == "__main__":
    main()
