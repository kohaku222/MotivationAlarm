"""App Store 用のスクショに見出しを付けて仕上げる。
使い方: uv run --with pillow python compose.py <生のスクショのフォルダ> <出力フォルダ>
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFilter, ImageFont

FONT_BOLD = "/System/Library/Fonts/ヒラギノ角ゴシック W7.ttc"
FONT_REG = "/System/Library/Fonts/ヒラギノ角ゴシック W4.ttc"
SHOTS = [
    ("1_home", "どのアラームが鳴るか、", "ひと目でわかる"),
    ("2_ringing", "QR・バーコードを読むまで", "止まらない"),
    ("3_lock", "早く目が覚めても", "鳴る前には切れない"),
    ("4_escape", "コードがない日は", "60文字の緊急脱出"),
    ("5_editor", "曜日もくり返しも", "自由に設定"),
    ("6_settings", "きびしさは", "自分で決められる"),
]
TOP, BOTTOM = (226, 236, 255), (248, 250, 255)
INK, ACCENT = (24, 32, 56), (37, 99, 235)

def gradient(size):
    w, h = size
    img = Image.new("RGB", size)
    d = ImageDraw.Draw(img)
    for y in range(h):
        t = y / h
        d.line([(0, y), (w, y)], fill=tuple(int(a + (b - a) * t) for a, b in zip(TOP, BOTTOM)))
    return img

def rounded(im, radius):
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, *im.size], radius=radius, fill=255)
    return mask

def compose(src: Path, line1: str, line2: str, dst: Path):
    shot = Image.open(src).convert("RGB")
    W, H = shot.size
    canvas = gradient((W, H))
    d = ImageDraw.Draw(canvas)
    unit = min(W, H)
    f1 = ImageFont.truetype(FONT_REG, int(unit * 0.052))
    f2 = ImageFont.truetype(FONT_BOLD, int(unit * 0.075))
    y = int(H * 0.045)
    for text, font, color in [(line1, f1, INK), (line2, f2, ACCENT)]:
        tw = d.textlength(text, font=font)
        d.text(((W - tw) / 2, y), text, font=font, fill=color)
        y += int(font.size * 1.35)
    # 端末の画面を縮めて下に置く（下は画面外に少しはみ出させる）
    top = y + int(H * 0.03)
    scale = min(0.84, (H - top + H * 0.06) / H)
    sw, sh = int(W * scale), int(H * scale)
    small = shot.resize((sw, sh), Image.LANCZOS)
    x = (W - sw) // 2
    radius = int(sw * 0.07)
    shadow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(shadow).rounded_rectangle([x, top + 12, x + sw, top + sh + 12], radius=radius, fill=90)
    shadow = shadow.filter(ImageFilter.GaussianBlur(unit * 0.02))
    canvas.paste((150, 160, 190), (0, 0), shadow)
    canvas.paste(small, (x, top), rounded(small, radius))
    canvas.save(dst, "PNG")  # アルファなしの RGB（App Store はアルファ付きを受け付けない）

src_dir, out_dir = Path(sys.argv[1]), Path(sys.argv[2])
for i, (name, l1, l2) in enumerate(SHOTS, 1):
    compose(src_dir / f"{name}.png", l1, l2, out_dir / f"{i:02d}_{name.split('_', 1)[1]}.png")
    print("wrote", out_dir / f"{i:02d}_{name.split('_', 1)[1]}.png")
