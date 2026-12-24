"""試験の写真（Wikimedia Commons。2026-12-04 にオーナーが承認）を取得し、カメラと同じ 1920×1080 にそろえる。
写真はリポジトリに入れない。
  python tools/tile-detector/photos.py --out build/camera
"""
import argparse
import io
import os
import time
import urllib.parse
import urllib.request

from PIL import Image, ImageOps

NAMES = ["Mahjong_Tiles_(1).jpg", "Mahjong_Tiles_(2).jpg", "13yao.JPG", "Mahjong_tiles_on_angle.jpg"]


def fetch(name):
    url = ("https://commons.wikimedia.org/w/index.php?title=Special:Redirect/file/"
           + urllib.parse.quote(name) + "&width=2000")
    for wait in (2, 8, 0):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": "TileRecognitionTest/1.0"})
            return urllib.request.urlopen(req, timeout=30).read()
        except OSError as e:
            print("取得できない:", name, e)
            if not wait:
                raise
            time.sleep(wait)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    for n in NAMES:
        img = ImageOps.exif_transpose(Image.open(io.BytesIO(fetch(n)))).convert("RGB")
        w, h = img.size
        cw, ch = (w, round(w * 9 / 16)) if w * 9 / 16 <= h else (round(h * 16 / 9), h)
        img = img.crop(((w - cw) // 2, (h - ch) // 2, (w - cw) // 2 + cw, (h - ch) // 2 + ch))
        img.resize((1920, 1080), Image.LANCZOS).save(os.path.join(a.out, os.path.splitext(n)[0] + ".png"))
        print(n, (w, h))
        time.sleep(1)
