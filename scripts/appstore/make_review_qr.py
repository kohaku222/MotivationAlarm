"""審査用のテスト QR 画像を作る。
使い方: uv run --with "qrcode[pil]" python scripts/appstore/make_review_qr.py docs/appstore/review-test-qr.png
"""
import sys
import qrcode
from PIL import Image, ImageDraw, ImageFont

CONTENT = "OKIMASHO-REVIEW-TEST"
FONT = "/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc"

qr = qrcode.QRCode(box_size=24, border=4)
qr.add_data(CONTENT)
img = qr.make_image(fill_color="black", back_color="white").convert("RGB")
qw, h = img.size
w = max(qw, 1000)  # 下の説明文が収まる幅
canvas = Image.new("RGB", (w, h + 220), "white")
canvas.paste(img, ((w - qw) // 2, 0))
d = ImageDraw.Draw(canvas)
for i, (text, size) in enumerate([("Okimasho - Test code for App Review", 44), (CONTENT, 40)]):
    font = ImageFont.truetype(FONT, size)
    tw = d.textlength(text, font=font)
    d.text(((w - tw) / 2, h + 20 + i * 80), text, font=font, fill="black")
canvas.save(sys.argv[1])
print("wrote", sys.argv[1], canvas.size)
