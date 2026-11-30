"""「昨日の自分が今朝の自分を起こす」スクショ6枚を、template.html から書き出す。
使い方: uv run --with pillow python scripts/appstore/story/render.py <生のスクショのフォルダ> <出力フォルダ>
生のスクショは UI テスト AppStoreScreenshots の ringing / lock / recorder / playback.png（名前を付け替えたもの）。
"""
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).parent
ICON = HERE.parents[2] / "Okimasho/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
SF = "/System/Library/Fonts/SFNS.ttf"
W, H = 1206, 2622
NAMES = ["01_hero", "02_night", "03_ringing", "04_voice", "05_lock", "06_howto"]
# ステータスバーの時刻を物語に合わせて差し替える（撮影時の時刻のままだと夜も朝も同じになる）
STATUS_TIME = {"recorder": "23:12", "ringing": "6:30", "playback": "6:31", "lock": None}


def retime(src: Path, dst: Path, text: str | None):
    im = Image.open(src).convert("RGB")
    if text:
        bg = im.getpixel((30, 60))
        d = ImageDraw.Draw(im)
        d.rectangle([130, 60, 320, 135], fill=bg)
        font = ImageFont.truetype(SF, 52)
        font.set_variation_by_axes([600])  # Semibold
        cx, cy = 222, 98
        d.text((cx, cy), text, font=font, fill=(0, 0, 0), anchor="mm")
    im.save(dst)


def main(raw: Path, out: Path):
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        shutil.copy(HERE / "template.html", work / "index.html")
        (work / "assets").mkdir()
        for name, t in STATUS_TIME.items():
            retime(raw / f"{name}.png", work / "assets" / f"{name}.png", t)
        Image.open(ICON).convert("RGB").resize((260, 260), Image.LANCZOS).save(work / "assets/icon.png")
        for i, name in enumerate(NAMES, 1):
            png = work / f"{i}.png"
            subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                            "--force-device-scale-factor=1", f"--window-size={W},{H}",
                            f"--screenshot={png}", f"file://{work}/index.html?n={i}"],
                           check=True, capture_output=True)
            # App Store はアルファ付きを受け付けないので RGB にする
            Image.open(png).convert("RGB").crop((0, 0, W, H)).save(out / f"{name}.png")
            print("wrote", out / f"{name}.png")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
