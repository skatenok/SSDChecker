"""Generates assets/ssdchecker.ico (multi-size) for SSD Checker."""
import os
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "assets")
os.makedirs(ASSETS, exist_ok=True)

S = 256
img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
d = ImageDraw.Draw(img)

# Background rounded square with vertical gradient
bg = Image.new("RGBA", (S, S), (0, 0, 0, 0))
bd = ImageDraw.Draw(bg)
for y in range(S):
    t = y / (S - 1)
    r = int(18 + (10 - 18) * t)
    g = int(30 + (17 - 30) * t)
    b = int(54 + (34 - 54) * t)
    bd.line([(0, y), (S, y)], fill=(r, g, b, 255))
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).rounded_rectangle([4, 4, S - 5, S - 5], radius=52, fill=255)
img.paste(bg, (0, 0), mask)
d = ImageDraw.Draw(img)

# Drive body
body = [42, 78, 214, 186]
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle([body[0] + 3, body[1] + 6, body[2] + 3, body[3] + 6], radius=24, fill=(0, 0, 0, 120))
shadow = shadow.filter(ImageFilter.GaussianBlur(6))
img.alpha_composite(shadow)
d = ImageDraw.Draw(img)
d.rounded_rectangle(body, radius=24, fill=(37, 52, 76, 255), outline=(88, 156, 255, 255), width=7)

# Drive inner panel
d.rounded_rectangle([60, 96, 196, 168], radius=12, fill=(23, 34, 53, 255))

# Text SSD
font = None
for name in ("segoeuib.ttf", "arialbd.ttf", "DejaVuSans-Bold.ttf"):
    try:
        font = ImageFont.truetype(os.path.join("C:/Windows/Fonts", name), 46)
        break
    except Exception:
        continue
if font is None:
    font = ImageFont.load_default()
text = "SSD"
bbox = d.textbbox((0, 0), text, font=font)
tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
d.text(((S - tw) / 2 - bbox[0], 132 - th / 2 - bbox[1]), text, font=font, fill=(238, 246, 255, 255))

# Activity LED
d.ellipse([170, 148, 184, 162], fill=(72, 224, 150, 255))

# Top highlight line
d.line([(58, 90), (198, 90)], fill=(58, 82, 120, 160), width=4)

sizes = [16, 20, 24, 32, 40, 48, 64, 128]
frames = []
for sz in sizes:
    frames.append(img.resize((sz, sz), Image.LANCZOS))
out = os.path.join(ASSETS, "ssdchecker.ico")
frames[-1].save(out, format="ICO", sizes=[(s, s) for s in sizes], append_images=frames[:-1])
print("written", out, os.path.getsize(out))
