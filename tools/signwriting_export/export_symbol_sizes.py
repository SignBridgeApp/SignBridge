"""Rendered size of every SignWriting symbol (Sutton Line font at 30 px, as in signwriting.visualizer.visualize).

Writes packages/signwriting_mt/assets/symbol_sizes.bin: two bytes (width, height) per symbol id, ids starting at 1.
Needed because the model always emits box M500x500, so a sign's size must come from its symbols.
"""
import sys
from pathlib import Path

from PIL import ImageFont

ROOT = Path(__file__).resolve().parents[2]
FONT = ROOT / "ref" / "signwriting" / "signwriting" / "visualizer" / "SuttonSignWritingLine.ttf"
OUT = ROOT / "packages" / "signwriting_mt" / "assets" / "symbol_sizes.bin"
MAX_BASE = 0x38B  # S38c..S38f do not exist
MAX_ID = (MAX_BASE - 0x100) * 96 + 95 + 1

font = ImageFont.truetype(str(FONT), 30)
data = bytearray()
biggest = 0
for symbol_id in range(1, MAX_ID + 1):
    left, top, right, bottom = font.getbbox(chr(symbol_id + 0xF0000))
    w, h = right - left, bottom - top
    biggest = max(biggest, w, h)
    data += bytes([min(w, 255), min(h, 255)])
OUT.write_bytes(bytes(data))
print(f"{MAX_ID} symbols, {len(data) / 1024:.0f} KB, largest side {biggest}px", file=sys.stderr)
