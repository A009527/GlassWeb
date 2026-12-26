#!/usr/bin/env python3
"""Generate GlassWeb brand assets (launcher icons, adaptive foreground, splash mark).

Requires Pillow (`pip install pillow`). Re-run after design tweaks:

    python3 tools/generate_brand_assets.py

Outputs (relative to the project root):
  android/app/src/main/res/mipmap-*/ic_launcher.png            legacy icon
  android/app/src/main/res/mipmap-*/ic_launcher_round.png      legacy round icon
  android/app/src/main/res/mipmap-*/ic_launcher_foreground.png adaptive foreground (108dp canvas)
  android/app/src/main/res/drawable-xxxhdpi/launch_logo.png    native launch screen logo (96dp)
  assets/brand/glassweb_mark.png                               mark used by the Flutter splash
"""
from __future__ import annotations

import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
RES = ROOT / "android" / "app" / "src" / "main" / "res"
DENSITIES = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}
CANVAS = 1024


def lerp(a, b, t):
    return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))


def gradient_tile(size: int) -> Image.Image:
    """Diagonal indigo -> blue -> cyan tile with a soft top-left sheen."""
    img = Image.new("RGBA", (size, size))
    px = img.load()
    c1, c2, c3 = (91, 76, 232), (37, 99, 235), (6, 182, 212)
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            c = lerp(c1, c2, t / 0.55) if t < 0.55 else lerp(c2, c3, (t - 0.55) / 0.45)
            px[x, y] = (*c, 255)
    # soft sheen top-left
    sheen_size = int(size * 1.1)
    sheen = Image.new("RGBA", (sheen_size, sheen_size), (255, 255, 255, 0))
    sheen_mask = Image.radial_gradient("L").resize((sheen_size, sheen_size))
    sheen_mask = sheen_mask.point(lambda v: int(max(0, 255 - v) ** 2 / 255 * 0.30))
    sheen.putalpha(sheen_mask)
    img.alpha_composite(sheen, (-int(size * 0.25), -int(size * 0.25)))
    return img


def add_glow(img: Image.Image, cx: float, cy: float, radius: float, color, strength: float) -> None:
    d = int(radius * 2.6)
    grad = Image.radial_gradient("L").resize((d, d))
    alpha = grad.point(lambda v: int(max(0, 255 - v) ** 2 / 255 * strength))
    layer = Image.new("RGBA", (d, d), (*color, 0))
    layer.putalpha(alpha)
    img.alpha_composite(layer, (int(cx - d / 2), int(cy - d / 2)))


def make_mark(canvas: int, cx: float, cy: float, r: float) -> Image.Image:
    """Frosted glass orb with a wireframe globe and a mint 'live' dot."""
    img = Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    add_glow(img, cx, cy, r * 1.9, (34, 211, 238), 0.42)

    # frosted glass fill: white alpha brighter at the top-left, fading to bottom-right
    d = int(r * 2)
    orb = Image.new("RGBA", (d, d), (0, 0, 0, 0))
    op = orb.load()
    for y in range(d):
        for x in range(d):
            dx = (x - d / 2) / r
            dy = (y - d / 2) / r
            if math.hypot(dx, dy) <= 1.0:
                t = max(0.0, min(1.0, (-(dx + dy) / 2 + 1) / 2))
                alpha = 0.12 + 0.30 * t
                op[x, y] = (255, 255, 255, int(255 * alpha))
    img.alpha_composite(orb, (int(cx - r), int(cy - r)))

    draw = ImageDraw.Draw(img)
    rim = max(2, int(r * 0.055))
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(255, 255, 255, 195), width=rim)
    # top-left glass highlight arc
    draw.arc(
        [cx - r * 0.82, cy - r * 0.82, cx + r * 0.82, cy + r * 0.82],
        start=195,
        end=262,
        fill=(255, 255, 255, 215),
        width=max(2, int(r * 0.06)),
    )

    # globe wireframe
    gr = r * 0.62
    glw = max(2, int(gr * 0.085))
    draw.ellipse([cx - gr, cy - gr, cx + gr, cy + gr], outline=(255, 255, 255, 240), width=glw)
    draw.ellipse(
        [cx - gr * 0.46, cy - gr, cx + gr * 0.46, cy + gr],
        outline=(255, 255, 255, 220),
        width=glw,
    )
    for dy_frac in (-0.5, 0.5):
        yy = cy + dy_frac * gr
        half = math.sqrt(max(0.0, gr * gr - (dy_frac * gr) ** 2))
        draw.line([cx - half, yy, cx + half, yy], fill=(255, 255, 255, 220), width=glw)

    # mint "server is live" dot on the rim (bottom-right)
    dx = dy = r * 0.70
    px_, py_ = cx + dx, cy + dy
    dr = r * 0.165
    add_glow(img, px_, py_, dr * 2.2, (52, 211, 153), 0.75)
    draw = ImageDraw.Draw(img)
    draw.ellipse(
        [px_ - dr, py_ - dr, px_ + dr, py_ + dr],
        fill=(52, 211, 153, 255),
        outline=(255, 255, 255, 255),
        width=max(2, int(dr * 0.24)),
    )
    return img


def rounded_mask(size: int, radius: float) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], radius=int(radius), fill=255)
    return mask


def circle_mask(size: int) -> Image.Image:
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).ellipse([0, 0, size - 1, size - 1], fill=255)
    return mask


def render_legacy(target: int, round_shape: bool = False) -> Image.Image:
    tile = gradient_tile(CANVAS)
    mark = make_mark(CANVAS, CANVAS * 0.5, CANVAS * 0.47, CANVAS * 0.255)
    tile.alpha_composite(mark)
    tile.putalpha(circle_mask(CANVAS) if round_shape else rounded_mask(CANVAS, CANVAS * 0.225))
    return tile.resize((target, target), Image.LANCZOS)


def render_foreground(target: int) -> Image.Image:
    mark = make_mark(CANVAS, CANVAS / 2, CANVAS / 2, CANVAS * 0.26)
    return mark.resize((target, target), Image.LANCZOS)


def main() -> int:
    for bucket, scale in DENSITIES.items():
        d = RES / f"mipmap-{bucket}"
        d.mkdir(parents=True, exist_ok=True)
        legacy = int(48 * scale)
        fg = int(108 * scale)
        render_legacy(legacy).save(d / "ic_launcher.png")
        render_legacy(legacy, round_shape=True).save(d / "ic_launcher_round.png")
        render_foreground(fg).save(d / "ic_launcher_foreground.png")
        print(f"mipmap-{bucket}: legacy {legacy}px, foreground {fg}px")

    # Native launch screen logo: Android 12+ draws the splash icon at 288dp, so
    # render at 288dp * 4 (xxxhdpi) = 1152px from a larger supersampled canvas
    # instead of upscaling a 384px bitmap (which looked blurry).
    hi = CANVAS * 3 // 2  # 1536px working canvas
    full = make_mark(hi, hi / 2, hi / 2, hi * 0.36)
    half = int(hi * 0.44)
    cropped = full.crop((hi // 2 - half, hi // 2 - half, hi // 2 + half, hi // 2 + half))
    launch_dir = RES / "drawable-xxxhdpi"
    launch_dir.mkdir(parents=True, exist_ok=True)
    cropped.resize((1152, 1152), Image.LANCZOS).save(launch_dir / "launch_logo.png")
    brand_dir = ROOT / "assets" / "brand"
    brand_dir.mkdir(parents=True, exist_ok=True)
    cropped.resize((512, 512), Image.LANCZOS).save(brand_dir / "glassweb_mark.png")
    # convenience previews for review
    preview_dir = ROOT / "tools" / "preview"
    preview_dir.mkdir(parents=True, exist_ok=True)
    render_legacy(512).save(preview_dir / "icon_legacy_512.png")
    render_foreground(512).save(preview_dir / "icon_foreground_512.png")
    print("brand mark + launch logo + previews written")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
