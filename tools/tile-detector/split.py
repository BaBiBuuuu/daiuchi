"""学習・検証・試験の分け直し。同じ元写真から作られた画像を、必ず同じ組に入れる。

配布データは、1枚の写真から何十枚もの加工違いを作ったうえで train / valid / test に散らしてある
（Tecky の test 752枚のうち 722枚は、元の写真が train にもある）。そのまま使うと成績が高く出すぎる。
  python tools/tile-detector/split.py --data C:/mahjong_Daidakun/data/det --out C:/mahjong_Daidakun/data/tile-split.json

まとめ方：元の写真の名前が同じもの、または見た目の指紋（dHash 256ビット）の差が小さいものを1つの組にする。
"""
import argparse
import collections
import glob
import hashlib
import json
import os
import re
from concurrent.futures import ThreadPoolExecutor

import cv2
import numpy as np

POP = np.array([bin(i).count("1") for i in range(256)], np.uint8)


def source_of(path):
    return "tecky" if os.path.basename(path).startswith("mahjong-9xjry") else "yolo"


def photo_of(path):
    """元の写真の名前。yolo は連番違い（同じ場面の続き撮り）もまとめる"""
    k = os.path.basename(path).split(".rf")[0].split("_jpg")[0]
    return re.sub(r"[-_ ]?\d+$", "", k) if k.startswith("yolo") and "2024" not in k else k


def dhash(path):
    im = cv2.imread(path, cv2.IMREAD_REDUCED_GRAYSCALE_8)
    im = cv2.resize(im, (17, 16), interpolation=cv2.INTER_AREA).astype(int)
    return np.packbits((im[:, 1:] > im[:, :-1]).ravel())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--data", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--near", type=int, default=12, help="指紋の差がこれ以下なら同じ写真とみなす")
    ap.add_argument("--per-photo", type=int, default=6, help="学習に使う、1つの写真あたりの枚数の上限")
    a = ap.parse_args()
    paths = sorted(p.replace("\\", "/") for p in glob.glob(os.path.join(a.data, "*", "images", "*")))
    with ThreadPoolExecutor(4) as ex:
        H = np.stack(list(ex.map(dhash, paths, chunksize=64)))

    parent = {}

    def find(x):
        parent.setdefault(x, x)
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    photos = [photo_of(p) for p in paths]
    # 絵がのっぺりした画像は指紋が似てしまうので、縦横の変化が少ないものは名前だけでまとめる
    first = {}
    for i, ph in enumerate(photos):
        find(ph)
        first.setdefault(ph, []).append(i)
    reps = np.array([i for v in first.values() for i in v[:: max(1, len(v) // 8)]])
    for i in reps:
        d = POP[H[reps] ^ H[i]].sum(1)
        for j in reps[d <= a.near]:
            x, y = find(photos[i]), find(photos[j])
            if x != y:
                parent[x] = y

    groups = collections.defaultdict(list)
    for p, ph in zip(paths, photos):
        groups[find(ph)].append(p)
    out = {"train": [], "valid": [], "test": []}
    count = collections.defaultdict(collections.Counter)
    for g, ps in sorted(groups.items()):
        h = int(hashlib.md5(g.encode()).hexdigest(), 16) % 100
        s = "test" if h < 12 else "valid" if h < 20 else "train"
        by_photo = collections.defaultdict(list)
        for p in ps:
            by_photo[photo_of(p)].append(p)
        for ph, q in by_photo.items():
            q.sort(key=lambda p: hashlib.md5(p.rsplit("/", 1)[1].encode()).hexdigest())
            q = q[: a.per_photo if s == "train" else 3]
            out[s] += q
            count[s][source_of(q[0]) + "の写真"] += 1
            count[s][source_of(q[0]) + "の画像"] += len(q)
    json.dump(out, open(a.out, "w"), indent=0)
    print("組の数", len(groups), "最大の組", sorted((len({photo_of(p) for p in v}) for v in groups.values()), reverse=True)[:5])
    print(json.dumps(count, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
