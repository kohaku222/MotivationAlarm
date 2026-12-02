"""「昨日の自分が今朝の自分を起こす」スクショ6枚を、template.html から書き出す。
使い方: uv run --with pillow python scripts/appstore/story/render.py <iphone|ipad> <生のスクショのフォルダ> <出力フォルダ>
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
HIRA = "/System/Library/Fonts/ヒラギノ角ゴシック W6.ttc"
NAMES = ["01_hero", "02_night", "03_ringing", "04_voice", "05_lock", "06_howto"]
SIZE = {"iphone": (1206, 2622), "ipad": (2064, 2752)}

# 撮影時の時刻のままだと夜も朝も同じになるので、物語に合わせて書き換える。
# 1件 = (塗りつぶす矩形, [(位置, フォント, 文字, anchor), ...])。lock は撮影時刻と画面内の時刻がそろっているので触らない
def sf(size, weight):
    f = ImageFont.truetype(SF, size)
    # 軸の順は 幅・オプティカルサイズ・GRAD・太さ
    f.set_variation_by_axes([100, min(max(size / 2, 17), 96), 400, weight])
    return f


def patches(device):
    if device == "iphone":
        status = lambda t: [((130, 60, 320, 135), [((222, 98), sf(52, 600), t, "mm")])]
        return {"recorder": status("23:12"), "ringing": status("6:30"), "playback": status("6:31")}
    hira = ImageFont.truetype(HIRA, 30)
    tf = sf(32, 600)
    status = lambda t, day: [((40, 8, 340, 60), [((52, 34), tf, t, "lm"),
                                                 ((52 + tf.getlength(t) + 20, 34), hira, day, "lm")])]
    return {
        "recorder": status("23:12", "12月1日 (火)") + [
            # 後ろに透けて見えるホームの大きな時計と「次のアラーム」
            ((760, 210, 1320, 395), [((1040, 300), sf(196, 300), "23:12", "mm")]),
            ((930, 512, 1350, 562), [((942, 535), ImageFont.truetype(HIRA, 31), "明日 06:30 (あと7時間18分)", "lm")]),
        ],
        "ringing": status("6:30", "12月2日 (水)"),
        "playback": status("6:31", "12月2日 (水)"),
    }


def retouch(src: Path, dst: Path, items):
    im = Image.open(src).convert("RGB")
    d = ImageDraw.Draw(im)
    for rect, texts in items:
        x0, y0, x1, y1 = rect
        # 文字色は矩形の中でいちばん濃い色。背景は行ごとに左端の色で塗る（上下のグラデーションを残す）
        px = [im.getpixel((x, y)) for x in range(x0, x1, 3) for y in range(y0, y1, 3)]
        ink = min(px, key=sum)
        for y in range(y0, y1 + 1):
            d.line([(x0, y), (x1, y)], fill=im.getpixel((x0, y)))
        for xy, font, text, anchor in texts:
            d.text(xy, text, font=font, fill=ink, anchor=anchor)
    im.save(dst)


def main(device: str, raw: Path, out: Path):
    W, H = SIZE[device]
    out.mkdir(parents=True, exist_ok=True)
    fixes = patches(device)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        shutil.copy(HERE / "template.html", work / "index.html")
        (work / "assets").mkdir()
        for name in ["recorder", "ringing", "playback", "lock"]:
            retouch(raw / f"{name}.png", work / "assets" / f"{name}.png", fixes.get(name, []))
        Image.open(ICON).convert("RGB").resize((260, 260), Image.LANCZOS).save(work / "assets/icon.png")
        for i, name in enumerate(NAMES, 1):
            png = work / f"{i}.png"
            subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                            "--force-device-scale-factor=1", f"--window-size={W},{H}",
                            f"--screenshot={png}", f"file://{work}/index.html?n={i}&d={device}"],
                           check=True, capture_output=True)
            # App Store はアルファ付きを受け付けないので RGB にする
            Image.open(png).convert("RGB").crop((0, 0, W, H)).save(out / f"{name}.png")
            print("wrote", out / f"{name}.png")


if __name__ == "__main__":
    main(sys.argv[1], Path(sys.argv[2]), Path(sys.argv[3]))
