"""アプリアイコン（目覚まし時計の線画）を、左右対称の図形から描き直す。

手描きのデザイン（生成りの無地に黒い線、7時を指す時計、ベル2つと持ち手、脚2本）はそのまま、
線の太さをそろえ、左右対称にし、曲線をなめらかにする。

使い方:
    uv run --with pillow python scripts/icon/make_app_icon.py <出力PNG>
"""

import math
import sys

from PIL import Image, ImageDraw

SIZE = 1024
SCALE = 4  # 大きく描いてから縮め、線のふちをなめらかにする
BACKGROUND = (247, 246, 232)  # 今のアイコンと同じ生成り
INK = (0, 0, 0)
STROKE = 26  # 線の太さ（1024px のとき）

CENTER_X = SIZE / 2
FACE_Y = 572  # 文字盤の中心
FACE_R = 290  # 文字盤の半径


def s(v: float) -> float:
    return v * SCALE


def polyline(draw: ImageDraw.ImageDraw, points, closed: bool = False) -> None:
    """太さのそろった線。曲線の両側に半分ずつ太さをとった帯を塗りつぶす（太い線でもふちがギザギザにならない）。
    閉じていない線の端は丸くする"""
    n = len(points)
    half = STROKE / 2
    left, right = [], []
    for i, (x, y) in enumerate(points):
        if closed:
            px, py = points[i - 1]
            nx, ny = points[(i + 1) % n]
        else:
            px, py = points[max(i - 1, 0)]
            nx, ny = points[min(i + 1, n - 1)]
        dx, dy = nx - px, ny - py
        length = math.hypot(dx, dy) or 1
        ox, oy = -dy / length * half, dx / length * half  # 進む向きに直角
        left.append((s(x + ox), s(y + oy)))
        right.append((s(x - ox), s(y - oy)))
    if closed:
        # 外側を塗ってから内側を背景色で抜く（輪）
        outer, inner = (left, right) if _area(left) > _area(right) else (right, left)
        draw.polygon(outer, fill=INK)
        draw.polygon(inner, fill=BACKGROUND)
    else:
        draw.polygon(left + right[::-1], fill=INK)
        r = s(half)
        for x, y in (points[0], points[-1]):
            draw.ellipse([s(x) - r, s(y) - r, s(x) + r, s(y) + r], fill=INK)


def _area(poly) -> float:
    return abs(sum(x1 * y2 - x2 * y1 for (x1, y1), (x2, y2) in zip(poly, poly[1:] + poly[:1]))) / 2


def ellipse_points(cx, cy, a, b, angle_deg, n=360):
    t = math.radians(angle_deg)
    return [
        (cx + a * math.cos(u) * math.cos(t) - b * math.sin(u) * math.sin(t),
         cy + a * math.cos(u) * math.sin(t) + b * math.sin(u) * math.cos(t))
        for u in (2 * math.pi * i / n for i in range(n))
    ]


def bezier(p0, p1, p2, p3, n=200):
    return [
        tuple((1 - t) ** 3 * a + 3 * (1 - t) ** 2 * t * b + 3 * (1 - t) * t ** 2 * c + t ** 3 * d
              for a, b, c, d in zip(p0, p1, p2, p3))
        for t in (i / n for i in range(n + 1))
    ]


def mirror(points):
    """左右反転（左側の部品から右側を作る）"""
    return [(SIZE - x, y) for x, y in points]


def main() -> None:
    out = sys.argv[1] if len(sys.argv) > 1 else "AppIcon.png"
    img = Image.new("RGB", (SIZE * SCALE, SIZE * SCALE), BACKGROUND)
    draw = ImageDraw.Draw(img)

    # ベル（左を描いて、右は左右反転）。文字盤より先に描き、文字盤の後ろに置く
    left_bell = ellipse_points(278, 262, 132, 84, -35)
    polyline(draw, left_bell, closed=True)
    polyline(draw, mirror(left_bell), closed=True)

    # 文字盤
    polyline(draw, ellipse_points(CENTER_X, FACE_Y, FACE_R, FACE_R, 0), closed=True)

    # 持ち手: 左のベルの上から右のベルの上へ、なめらかな弧
    handle = bezier((222, 178), (196, 38), (SIZE - 196, 38), (SIZE - 222, 178))
    polyline(draw, handle)

    # 針: 7時（長針は12、短針は7の方向）
    polyline(draw, [(CENTER_X, FACE_Y - FACE_R + 8), (CENTER_X, FACE_Y)])  # 長針は文字盤のふちまで
    hour = math.radians(210)  # 12時から時計回りに210度
    polyline(draw, [(CENTER_X, FACE_Y),
                    (CENTER_X + 190 * math.sin(hour), FACE_Y - 190 * math.cos(hour))])

    # 脚: 文字盤の下から外側へ（左右対称）
    foot = math.radians(38)
    start = (CENTER_X - FACE_R * math.sin(foot), FACE_Y + FACE_R * math.cos(foot))
    left_leg = [start, (start[0] - 62, start[1] + 84)]
    polyline(draw, left_leg)
    polyline(draw, mirror(left_leg))

    img.resize((SIZE, SIZE), Image.LANCZOS).save(out)
    print(f"✅ アイコンを書き出し: {out}")


if __name__ == "__main__":
    main()
