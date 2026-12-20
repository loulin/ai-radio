#!/usr/bin/env python3
"""
Midnight FM — Editorial Serif App Store Screenshot Generator (1290x2796, iPhone 6.7"/6.9").

Renders a cohesive 5-card magazine-style App Store screenshot set alternating between
Midnight FM's signature Night Pine (#111B18) and Warm Archival Paper (#E9DFD2) surfaces,
using Didot Regular/Italic display typography, Avenir Next tracked editorial folios,
subtle atmospheric imagery, archival grain, and precision iPhone bezels.

Usage:
  python3 scripts/release/render-appstore-screenshots.py [media_dir]
  Default media_dir: products/ai-radio/dist/appstore-media/latest
"""

import os
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

W, H = 1290, 2796

# Midnight FM design tokens (docs/design/midnight-fm-visual-system.md)
PALETTES = {
    "night": {
        "bg": (17, 27, 24),             # #111B18
        "bg_bottom": (10, 17, 15),      # deeper pine vignette
        "text": (241, 231, 214),        # #F1E7D6 ivory
        "accent_word": (229, 198, 152), # warm champagne italic
        "muted": (173, 166, 151),       # #ADA697
        "line": (241, 231, 214, 58),    # 22% ivory
        "signal": (196, 106, 60),       # #C46A3C copper
        "shadow_alpha": 140,
        "rim": (241, 231, 214, 72),
        "bezel": (12, 16, 15),
        "atmo_alpha": 0.22,
    },
    "paper": {
        "bg": (233, 223, 210),          # #E9DFD2 warm paper
        "bg_bottom": (221, 209, 193),   # deeper warm archival tone
        "text": (23, 34, 31),           # #17221F ink
        "accent_word": (151, 76, 37),   # #974C25 warm copper italic
        "muted": (98, 93, 83),          # #625D53
        "line": (23, 34, 31, 48),       # 18% ink
        "signal": (196, 106, 60),       # #C46A3C copper
        "shadow_alpha": 95,
        "rim": (255, 250, 242, 140),
        "bezel": (20, 26, 24),
        "atmo_alpha": 0.18,
    },
}

CARDS = [
    {
        "out": "01_live_radio.png",
        "src": "02_onair.png",
        "surface": "night",
        "atmo": "atmosphere_on_air.jpg",
        "folio_left": "ON AIR  ·  MIDNIGHT FM",
        "folio_right": "NO. 01",
        "line1": [("A live station", False)],
        "line2": [("for the ", False), ("quiet hours.", True)],
        "sub": "One shared AI-generated broadcast — press play and tune in.",
    },
    {
        "out": "02_one_tap.png",
        "src": "01_welcome.png",
        "surface": "paper",
        "atmo": "atmosphere_paper.jpg",
        "folio_left": "NO ACCOUNT  ·  MIDNIGHT FM",
        "folio_right": "NO. 02",
        "line1": [("Press play.", False)],
        "line2": [("Nothing", True), (" in the way.", False)],
        "sub": "No sign-in, no playlists, no name or email required.",
    },
    {
        "out": "03_request.png",
        "src": "04_request_result.png",
        "surface": "night",
        "atmo": "atmosphere_on_air.jpg",
        "folio_left": "REQUESTS  ·  MIDNIGHT FM",
        "folio_right": "NO. 03",
        "line1": [("Ask for a mood.", False)],
        "line2": [("Hear it ", False), ("up next.", True)],
        "sub": "Type a feeling, a scene, or a line to shape the broadcast.",
    },
    {
        "out": "04_songbook.png",
        "src": "05_library.png",
        "surface": "paper",
        "atmo": "atmosphere_paper.jpg",
        "folio_left": "SONGBOOK  ·  MIDNIGHT FM",
        "folio_right": "NO. 04",
        "line1": [("Curated tracks,", False)],
        "line2": [("ready to ", False), ("request.", True)],
        "sub": "Browse the live rotation, save favorites, and revisit recent plays.",
    },
    {
        "out": "05_transparent.png",
        "src": "07_settings.png",
        "surface": "night",
        "atmo": "atmosphere_library.jpg",
        "folio_left": "CRAFTED FOR NIGHT  ·  MIDNIGHT FM",
        "folio_right": "NO. 05",
        "line1": [("Built for calm,", False)],
        "line2": [("honest ", False), ("by design.", True)],
        "sub": "Ten languages, transparent AI disclosure, and sleep timer.",
    },
]

DIDOT_PATH = "/System/Library/Fonts/Supplemental/Didot.ttc"
AVENIR_PATH = "/System/Library/Fonts/Avenir Next.ttc"


def load_fonts():
    return {
        "display_reg": ImageFont.truetype(DIDOT_PATH, 122, index=0),
        "display_ital": ImageFont.truetype(DIDOT_PATH, 122, index=1),
        "folio": ImageFont.truetype(AVENIR_PATH, 26, index=2),     # Demi Bold
        "sub": ImageFont.truetype(AVENIR_PATH, 36, index=5),       # Medium
    }


def make_background(surface: str, atmo_path: Path | None, seed: int) -> Image.Image:
    pal = PALETTES[surface]
    # Vertical subtle editorial gradient
    y = np.linspace(0.0, 1.0, H, dtype=np.float32)[:, None]
    c0 = np.array(pal["bg"], dtype=np.float32)
    c1 = np.array(pal["bg_bottom"], dtype=np.float32)
    grad = (c0 * (1.0 - y) + c1 * y)
    arr = np.broadcast_to(grad[:, None, :], (H, W, 3)).copy()

    # Subtle radial warm glow behind the headline / top area
    yy, xx = np.ogrid[:H, :W]
    cx, cy = W * 0.5, H * 0.28
    dist = np.sqrt(((xx - cx) / (W * 0.65)) ** 2 + ((yy - cy) / (H * 0.35)) ** 2)
    glow = np.clip(1.0 - dist, 0.0, 1.0) ** 2.2
    if surface == "night":
        arr[:, :, 0] += glow * 16.0
        arr[:, :, 1] += glow * 22.0
        arr[:, :, 2] += glow * 18.0
    else:
        arr[:, :, 0] += glow * 10.0
        arr[:, :, 1] += glow * 8.0
        arr[:, :, 2] += glow * 4.0

    base = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGB")

    # Blend subtle atmospheric photo texture from Midnight FM assets
    if atmo_path and atmo_path.exists():
        atmo = Image.open(atmo_path).convert("RGB")
        # Cover-fit to W x H
        scale = max(W / atmo.width, H / atmo.height)
        nw, nh = int(atmo.width * scale), int(atmo.height * scale)
        atmo = atmo.resize((nw, nh), Image.Resampling.LANCZOS)
        left, top = (nw - W) // 2, (nh - H) // 2
        atmo = atmo.crop((left, top, left + W, top + H))
        atmo = atmo.filter(ImageFilter.GaussianBlur(radius=18))
        base = Image.blend(base, atmo, alpha=pal["atmo_alpha"])

    # Add fine archival film grain
    rng = np.random.default_rng(seed)
    grain = rng.normal(0.0, 4.2, (H, W, 1)).astype(np.float32)
    noisy = np.clip(np.array(base, dtype=np.float32) + grain, 0, 255).astype(np.uint8)
    return Image.fromarray(noisy, "RGB").convert("RGBA")


def draw_tracked_text(draw: ImageDraw.ImageDraw, xy, text: str, font, fill, tracking: float = 3.0):
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=font, fill=fill)
        x += draw.textlength(ch, font=font) + tracking
    return x


def measure_tracked_text(draw: ImageDraw.ImageDraw, text: str, font, tracking: float = 3.0) -> float:
    if not text:
        return 0.0
    return sum(draw.textlength(ch, font=font) for ch in text) + tracking * (len(text) - 1)


def draw_mixed_serif_line(draw, x, y, segments, fonts, pal):
    cur_x = x
    for text, is_italic in segments:
        f = fonts["display_ital"] if is_italic else fonts["display_reg"]
        color = pal["accent_word"] if is_italic else pal["text"]
        draw.text((cur_x, y), text, font=f, fill=color)
        cur_x += draw.textlength(text, font=f)


def place_framed_phone(canvas: Image.Image, shot_path: Path, pal: dict):
    shot = Image.open(shot_path).convert("RGBA")

    # Phone screen geometry: full unclipped iPhone with balanced gallery bottom margin
    screen_w = 886
    screen_h = int(round(screen_w * (shot.height / shot.width)))  # ~1926
    bezel = 20
    outer_w = screen_w + bezel * 2
    outer_h = screen_h + bezel * 2

    phone_x = (W - outer_w) // 2
    phone_y = 742  # Full phone visible with ~88px bottom gallery margin

    # Soft multi-layer editorial drop shadow
    shadow_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    sdraw = ImageDraw.Draw(shadow_layer)
    outer_r = 136
    sdraw.rounded_rectangle(
        [phone_x - 8, phone_y + 34, phone_x + outer_w + 8, phone_y + outer_h + 34],
        radius=outer_r,
        fill=(0, 0, 0, pal["shadow_alpha"]),
    )
    shadow_layer = shadow_layer.filter(ImageFilter.GaussianBlur(radius=46))
    canvas.alpha_composite(shadow_layer)

    # Outer titanium/obsidian body + crisp 1px editorial rim
    body_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    bdraw = ImageDraw.Draw(body_layer)
    bdraw.rounded_rectangle(
        [phone_x, phone_y, phone_x + outer_w, phone_y + outer_h],
        radius=outer_r,
        fill=pal["bezel"] + (255,),
        outline=pal["rim"],
        width=3,
    )
    canvas.alpha_composite(body_layer)

    # Resize screenshot with Lanczos and mask with rounded screen corners
    resized = shot.resize((screen_w, screen_h), Image.Resampling.LANCZOS)
    inner_r = 116
    mask = Image.new("L", (screen_w, screen_h), 0)
    mdraw = ImageDraw.Draw(mask)
    mdraw.rounded_rectangle([0, 0, screen_w, screen_h], radius=inner_r, fill=255)

    screen_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    screen_layer.paste(resized, (phone_x + bezel, phone_y + bezel), mask)
    canvas.alpha_composite(screen_layer)

    # Subtle inner glass hairline around screen
    rim_layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    rdraw = ImageDraw.Draw(rim_layer)
    rdraw.rounded_rectangle(
        [phone_x + bezel, phone_y + bezel, phone_x + bezel + screen_w, phone_y + bezel + screen_h],
        radius=inner_r,
        outline=(255, 255, 255, 28),
        width=2,
    )
    canvas.alpha_composite(rim_layer)


def render_all(media_dir: Path, product_root: Path):
    shots_dir = media_dir / "screenshots"
    out_dir = media_dir / "store_screenshots"
    out_dir.mkdir(parents=True, exist_ok=True)
    atmo_dir = product_root / "app" / "assets" / "images"

    fonts = load_fonts()
    rendered_paths = []

    margin_x = 112

    for idx, card in enumerate(CARDS, start=1):
        src_path = shots_dir / card["src"]
        if not src_path.exists():
            raise FileNotFoundError(f"Missing source screenshot: {src_path}")

        pal = PALETTES[card["surface"]]
        canvas = make_background(card["surface"], atmo_dir / card["atmo"], seed=100 + idx)
        draw = ImageDraw.Draw(canvas, "RGBA")

        # 1. Editorial Folio Header (left live copper dot + tracked label, right issue number)
        folio_y = 116
        dot_r = 7
        draw.ellipse(
            [margin_x, folio_y + 9, margin_x + dot_r * 2, folio_y + 9 + dot_r * 2],
            fill=pal["signal"] + (255,),
        )
        draw_tracked_text(
            draw,
            (margin_x + dot_r * 2 + 18, folio_y),
            card["folio_left"],
            fonts["folio"],
            pal["muted"] + (255,),
            tracking=4.0,
        )
        right_w = measure_tracked_text(draw, card["folio_right"], fonts["folio"], tracking=4.0)
        draw_tracked_text(
            draw,
            (W - margin_x - right_w, folio_y),
            card["folio_right"],
            fonts["folio"],
            pal["muted"] + (255,),
            tracking=4.0,
        )

        # Crisp 1px editorial hairline rule
        rule_y = folio_y + 58
        draw.line([(margin_x, rule_y), (W - margin_x, rule_y)], fill=pal["line"], width=2)

        # 2. Magazine Display Serif Headline (Didot Regular + Italic)
        head_y1 = rule_y + 62
        head_y2 = head_y1 + 138
        draw_mixed_serif_line(draw, margin_x, head_y1, card["line1"], fonts, pal)
        draw_mixed_serif_line(draw, margin_x, head_y2, card["line2"], fonts, pal)

        # 3. Poetic Subhead
        sub_y = head_y2 + 168
        draw.text((margin_x, sub_y), card["sub"], font=fonts["sub"], fill=pal["muted"] + (255,))

        # 4. Framed real app screenshot
        place_framed_phone(canvas, src_path, pal)

        out_path = out_dir / card["out"]
        canvas.convert("RGB").save(out_path, "PNG", optimize=True)
        rendered_paths.append(out_path)
        print(f"[render] {out_path} ({W}x{H})")

    return rendered_paths


def main():
    script_path = Path(__file__).resolve()
    product_root = script_path.parents[2]
    media_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else (product_root / "dist" / "appstore-media" / "latest")
    media_dir = media_dir.resolve()
    render_all(media_dir, product_root)


if __name__ == "__main__":
    main()
