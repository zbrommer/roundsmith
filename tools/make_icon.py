"""Render the Roundsmith app icon (design B3, hammer hand) as a 1024x1024 RGB PNG with no alpha."""
import sys
from PIL import Image, ImageDraw

N = 4096
S = N / 120.0
BG, INK, EMBER = (0xF4, 0xEF, 0xE6), (0x1E, 0x23, 0x29), (0xFF, 0x6A, 0x2B)

def box(x0, y0, x1, y1):
    return [round(x0 * S), round(y0 * S), round(x1 * S), round(y1 * S)]

img = Image.new("RGB", (N, N), BG)
d = ImageDraw.Draw(img)
# Ring: ember from 12 o'clock to the hammer (60 degrees), charcoal for the rest. Drawn as slices, then hollowed.
outer, inner = 45.5, 38.5
d.pieslice(box(60 - outer, 60 - outer, 60 + outer, 60 + outer), -30, 270, fill=INK)
d.pieslice(box(60 - outer, 60 - outer, 60 + outer, 60 + outer), -90, -30, fill=EMBER)
d.ellipse(box(60 - inner, 60 - inner, 60 + inner, 60 + inner), fill=BG)

# Hammer, drawn upright on its own layer, then turned 60 degrees clockwise about the centre.
layer = Image.new("RGBA", (N, N), (0, 0, 0, 0))
h = ImageDraw.Draw(layer)
h.rounded_rectangle(box(56.5, 38, 63.5, 72), radius=round(3.5 * S), fill=INK + (255,))
h.rounded_rectangle(box(47, 27, 69, 41), radius=round(3 * S), fill=EMBER + (255,))
h.rounded_rectangle(box(45, 25.5, 53, 42.5), radius=round(2.5 * S), fill=EMBER + (255,))
h.polygon([(round(x * S), round(y * S)) for x, y in [(69, 28.5), (77, 32), (77, 36), (69, 39.5)]], fill=EMBER + (255,))
layer = layer.rotate(-60, resample=Image.BICUBIC, center=(N / 2, N / 2))
img.paste(layer, (0, 0), layer)
ImageDraw.Draw(img).ellipse(box(57, 57, 63, 63), fill=BG)

out = img.resize((1024, 1024), Image.LANCZOS).convert("RGB")
out.save(sys.argv[1], "PNG", optimize=True)
print(out.size, out.mode)
