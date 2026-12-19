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

# The two hands, split at the widest empty column between them.
cols = filled.any(axis=0)
xs_on = np.where(cols)[0]
gaps = np.diff(xs_on)
i = int(gaps.argmax())
split = (xs_on[i] + xs_on[i + 1]) // 2


def tight(part):
    ys, xs = np.where(part)
    return Image.fromarray((part[ys.min():ys.max() + 1, xs.min():xs.max() + 1] * 255).astype(np.uint8))


left = tight(filled[:, :split])
right = tight(filled[:, split:])
gap = int(gaps.max())
# The open hand is narrower and taller than the fist. Scale it so both cover the same area; the boxes are then as
# close in size as two different shapes get.
s = ((left.width * left.height) / (right.width * right.height)) ** 0.5
right = right.resize((round(right.width * s), round(right.height * s)), Image.LANCZOS)
height = max(left.height, right.height)
mask = Image.new("L", (left.width + gap + right.width, height), 0)
mask.paste(left, (0, (height - left.height) // 2))
mask.paste(right, (left.width + gap, (height - right.height) // 2))
print("fist", left.size, "open hand", right.size, "scale", round(s, 3))
cy, cx = np.mean(np.where(filled), axis=1)  # where the hands were, to keep the icon composition
box = (int(cx - mask.width / 2), int(cy - mask.height / 2))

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
    art = art or hands
    # Fit inside the old artwork's box without stretching: the hands changed shape slightly.
    k = min((x1 - x0) / art.width, (y1 - y0) / art.height)
    h = art.resize((round(art.width * k), round(art.height * k)), Image.LANCZOS)
    out.paste(h, (x0 + (x1 - x0 - h.width) // 2, y0 + (y1 - y0 - h.height) // 2), h)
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
placed.paste(hands, box, hands)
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
