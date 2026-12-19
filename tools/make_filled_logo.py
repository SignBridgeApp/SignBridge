"""Builds the filled version of the SignBridge logo from the outline artwork: silver hands on black.

The outline logo is black strokes around two hands. Everything the strokes enclose becomes solid black; the strokes
themselves become thin gaps, so the fingers stay separate. Every logo asset is regenerated from one high-resolution
mask, in the position and size of the file it replaces.

    uv run --with scipy --with pillow --with numpy make_filled_logo.py
"""
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

assets = Path(__file__).resolve().parent.parent / "assets"
source = assets / "outline" / "signbridge.png"  # the v1 outline artwork on silver, 1563 px

img = np.asarray(Image.open(source).convert("L"))
strokes = img < 110
empty = ~strokes
labels, _ = ndimage.label(empty)
background = labels == labels[0, 0]
interior = empty & ~background
# Grow by a few pixels so the hands are as bold as the outline was, but not so much that the finger gaps close.
filled = ndimage.binary_dilation(interior, structure=np.ones((3, 3)), iterations=3)
filled = ndimage.binary_closing(filled, iterations=1)

ys, xs = np.where(filled)
box = (xs.min(), ys.min(), xs.max() + 1, ys.max() + 1)
mask = Image.fromarray((filled * 255).astype(np.uint8)).crop(box)  # hands only, tight crop
SILVER = (224, 231, 241)  # SignBridge silver
BLACK = (0, 0, 0)


def coloured(colour):
    out = Image.new("RGBA", mask.size, colour + (0,))
    out.putalpha(mask)
    return out


hands = coloured(SILVER)


def like(old: Image.Image, art: Image.Image | None = None) -> Image.Image:
    """Hands in the same place and size as the opaque part of [old]."""
    x0, y0, x1, y1 = old.getchannel("A").getbbox()
    out = Image.new("RGBA", old.size, (0, 0, 0, 0))
    h = (art or hands).resize((x1 - x0, y1 - y0), Image.LANCZOS)
    out.paste(h, (x0, y0), h)
    return out


# Every logo file except the launcher icon has a transparent background, so it suits whatever it is drawn on.
old = Image.open(assets / "outline" / "logo.png").convert("RGBA")
like(old, coloured(BLACK)).save(assets / "logo.png")  # for light backgrounds
like(old, coloured(SILVER)).save(assets / "logo_silver.png")  # for dark backgrounds
old = Image.open(assets / "outline" / "icon_foreground.png").convert("RGBA")
like(old).save(assets / "icon_foreground.png")  # adaptive icon layer: silver, on the black background colour

# The empty-state mark in the app, pre-tinted per theme (a tint applied at draw time showed a box around the image).
# Colours are Palette.tertiary: white-ish at 30% on dark, dark grey at 30% on light.
old = Image.open(assets / "outline" / "logo_mark.png").convert("RGBA")
for suffix, colour in [("dark", (235, 235, 245)), ("light", (60, 60, 67))]:
    mark = like(old)
    tinted = Image.new("RGBA", mark.size, colour + (0,))
    tinted.putalpha(mark.getchannel("A").point(lambda v: int(v * 0.3)))
    padded = Image.new("RGBA", (tinted.width + 24, tinted.height + 24), (0, 0, 0, 0))
    padded.paste(tinted, (12, 12))
    padded.save(assets / f"logo_mark_{suffix}.png")
(assets / "logo_mark.png").unlink(missing_ok=True)

# The launcher icon: silver hands on black, same placement as before.
full = Image.open(source).convert("RGB")
silver = SILVER
sig = Image.new("RGBA", full.size, (0, 0, 0, 255))
placed = Image.new("RGBA", full.size, (0, 0, 0, 0))
placed.paste(hands, (box[0], box[1]), hands)
sig.alpha_composite(placed)
sig.convert("RGB").save(assets / "signbridge.png")

# Android widget: transparent hands nearly filling the square, black by day and silver by night.
side = 512
for folder, colour in [("drawable-nodpi", BLACK), ("drawable-night-nodpi", SILVER)]:
    art = coloured(colour)
    w = int(side * 0.9)
    h = art.resize((w, int(art.height * w / art.width)), Image.LANCZOS)
    widget = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    widget.paste(h, ((side - h.width) // 2, (side - h.height) // 2), h)
    out = assets.parent / "android/app/src/main/res" / folder
    out.mkdir(exist_ok=True)
    widget.save(out / "widget_logo.png")
print("hands", hands.size)
