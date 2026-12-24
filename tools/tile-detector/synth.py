"""学習用の合成写真を作る。学習側の写真から正面の牌面を切り抜き、立体の牌に貼って、いろいろな向きの卓を描く。

  python repo/tools/tile-detector/synth.py --split data/tile-split.json --out data/synth --count 2500
枠は、描いた牌の見えている画素から決めるので正確。検証用と試験用の写真は使わない。
"""
import argparse
import json
import math
import os
import random
from concurrent.futures import ProcessPoolExecutor

import cv2
import numpy as np

from evaluate import read_boxes

TW, TH = 96, 128            # 牌面の絵の大きさ
W, H, D = 1.0, 1.34, 0.82   # 牌の幅、高さ、厚み


def faces(paths, limit=1500):
    """正面に近く、ごま塩の雑音がなく、縁が牌の地の色でそろっている牌面だけを集める"""
    out = []
    for p in paths:
        im = cv2.imread(p)
        for x1, y1, x2, y2 in read_boxes(p, im.shape[1], im.shape[0]).round().astype(int).clip(0):
            w, h = x2 - x1, y2 - y1
            c = im[y1 + round(h * .08):y2 - round(h * .08), x1 + round(w * .08):x2 - round(w * .08)]
            if w > h:                                              # 横向きの牌は起こす
                c, w, h = cv2.rotate(c, cv2.ROTATE_90_CLOCKWISE), h, w
            if w < 32 or not 1.15 < h / w < 1.6:
                continue
            noisy = np.mean(np.abs(c.astype(np.float32) - cv2.medianBlur(c, 3)).max(2) > 90)
            if noisy > .012:
                continue
            f = c.astype(np.float32)
            edge = np.concatenate([f[:3].reshape(-1, 3), f[-3:].reshape(-1, 3), f[:, :3].reshape(-1, 3), f[:, -3:].reshape(-1, 3)])
            med = np.median(edge, 0)
            if med.min() < 95 or med.max() - med.min() > 80 or np.mean(np.abs(edge - med).max(1) > 45) > .10:
                continue
            out.append(cv2.resize(np.clip(f / med * 235, 0, 255).astype(np.uint8), (TW, TH), interpolation=cv2.INTER_CUBIC))
    random.Random(1).shuffle(out)
    return out[:limit]


def rot(ax, t):
    c, s = math.cos(t), math.sin(t)
    return np.array({"x": [[1, 0, 0], [0, c, -s], [0, s, c]], "y": [[c, 0, s], [0, 1, 0], [-s, 0, c]],
                     "z": [[c, -s, 0], [s, c, 0], [0, 0, 1]]}[ax], np.float64)


def layout(r):
    """牌の置き方。戻り値：（中心、向き、伏せているか）の列。卓は z=0、上が +z、奥が +y"""
    kind = r.choices(["hand", "river", "loose", "grid"], [5, 2, 2, 1])[0]
    flat = lambda a: rot("z", a)                                  # 表が上
    stand = rot("x", math.radians(90 - r.uniform(0, 12)))          # 立てて表を手前に
    out, gap = [], r.choice([0, 0, r.uniform(0, .06)])
    if kind == "hand":
        n, x, lie = r.choice([4, 7, 10, 13, 13, 14, 14, 14]), 0.0, r.random() < .35
        for i in range(n):
            if i == n - 1 and r.random() < .5:
                x += r.uniform(.15, .8)
            R = flat(r.gauss(0, .02)) if lie else rot("z", r.gauss(0, .015)) @ stand
            out.append([np.array([x, r.gauss(0, .02), D / 2 if lie else H / 2]), R, False])
            x += W + gap
        if r.random() < .3:                                        # 鳴いた牌
            for j in range(3):
                out.append([np.array([x + 1 + j * 1.02, -.1, D / 2]), flat(r.gauss(0, .03)), r.random() < .08])
    elif kind == "loose":
        for _ in range(r.randint(3, 26)):
            for _ in range(20):
                c = np.array([r.uniform(-5, 5), r.uniform(-4, 4), D / 2])
                if all(np.hypot(*(c - o[0])[:2]) > 1.68 for o in out):
                    out.append([c, flat(r.uniform(-math.pi, math.pi)), r.random() < .08])
                    break
    else:
        cols, rows = (6, r.randint(1, 4)) if kind == "river" else (r.randint(3, 12), r.randint(2, 5))
        for i in range(rows):
            x = 0.0
            for j in range(cols if i < rows - 1 else r.randint(1, cols)):
                side = kind == "river" and r.random() < .06
                x += .17 if side else 0
                out.append([np.array([x, -i * (H + gap + r.uniform(0, .04)), D / 2]),
                            flat((math.pi / 2 if side else 0) + r.gauss(0, .03)), r.random() < .02])
                x += W + gap + (.17 if side else 0)
    return out, kind


def background(r, g, w, h):
    base = np.array(r.choice([(90, 110, 20), (60, 100, 30), (120, 80, 25), (140, 130, 30), (60, 60, 60), (200, 205, 210),
                              (70, 110, 160), (40, 30, 90), (35, 35, 35)]), np.float32) * r.uniform(.6, 1.3)
    im = np.tile(base, (h, w, 1))
    for cells, amp in ((r.randint(2, 6), r.uniform(5, 30)), (r.randint(20, 90), r.uniform(0, 10))):
        im += cv2.resize(g.normal(0, 1, (cells, cells)).astype(np.float32), (w, h), interpolation=cv2.INTER_CUBIC)[..., None] * amp
    im += g.normal(0, r.uniform(1, 9), (h, w, 1))
    for _ in range(r.choice([0, 0, 1, 2, 4])):                     # 点棒・スマホ・卓の縁に似た、牌でない物
        c = (r.uniform(0, w), r.uniform(0, h))
        q = cv2.boxPoints((c, (r.uniform(60, 500), r.uniform(5, 90)), r.uniform(0, 180))).astype(np.int32)
        cv2.fillPoly(im, [q], [r.uniform(10, 245)] * 3 if r.random() < .6 else [r.uniform(20, 230) for _ in range(3)], cv2.LINE_AA)
    return im


def scene(seed, art):
    r, g = random.Random(seed), np.random.default_rng(seed)
    tiles, kind = layout(r)
    w, h = r.choice([(960, 720), (960, 540), (800, 800)])
    # カメラ：卓の中心を、見下ろす角度 elev、向き yaw、画面の傾き roll で見る
    pts = np.array([t[0] for t in tiles])
    mid = (pts.min(0) + pts.max(0)) / 2
    standing = kind == "hand" and abs(tiles[0][1][2, 2]) < .5
    elev = math.radians(r.uniform(3, 50) if standing else r.uniform(35, 90))
    yaw = r.gauss(0, .35) if kind != "loose" else r.uniform(-math.pi, math.pi)
    span = max(np.ptp(pts[:, 0]), np.ptp(pts[:, 1])) + 1.5
    dist = span * r.uniform(1.1, 3.0) + 2
    focal = w * r.uniform(.55, 1.05) * dist / span
    fwd = rot("z", yaw) @ np.array([0, math.cos(elev), -math.sin(elev)])
    right = rot("z", yaw) @ np.array([1., 0, 0])
    R = np.stack([right, np.cross(fwd, right), fwd])                # 右、下、奥
    R = rot("z", r.gauss(0, .1)) @ R
    eye = mid - fwd * dist
    ctr = np.array([w / 2 + r.gauss(0, .05) * w, h / 2 + r.gauss(0, .1) * h])

    def proj(p):
        q = (p - eye) @ R.T
        return q[:, :2] / q[:, 2:] * focal + ctr
    im = background(r, g, w, h)
    ids = np.full((h, w), -1, np.int16)
    white = np.array([r.uniform(205, 250), r.uniform(215, 250), r.uniform(220, 252)], np.float32)
    back = np.array(r.choice([(20, 170, 240), (30, 140, 230), (90, 130, 20), (150, 80, 20), (40, 40, 40), (30, 30, 170)]), np.float32)
    light = np.array([r.gauss(0, .6), r.gauss(-.3, .6), 1.2]); light /= np.linalg.norm(light)
    split = r.uniform(.2, .5)
    draw = []                                                      # （奥行き、牌、面の四隅、色、牌面の絵）
    shadow = np.zeros((h, w), np.float32)
    x, y, z = W / 2, H / 2, D / 2
    zb = -z + D * split                                            # 牌の白い部分と背の色の境
    quads = [((0, 0, 1), [(-x, y, z), (x, y, z), (x, -y, z), (-x, -y, z)], "face"),
             ((0, 0, -1), [(x, y, -z), (-x, y, -z), (-x, -y, -z), (x, -y, -z)], "back")]
    for n, a, b in (((1, 0, 0), (x, y), (x, -y)), ((-1, 0, 0), (-x, -y), (-x, y)),
                    ((0, 1, 0), (-x, y), (x, y)), ((0, -1, 0), (x, -y), (-x, -y))):
        quads += [(n, [(*a, z), (*b, z), (*b, zb), (*a, zb)], "white"), (n, [(*a, zb), (*b, zb), (*b, -z), (*a, -z)], "back")]
    for i, (c, Rt, down) in enumerate(tiles):
        Rt = Rt @ rot("y", math.pi) if down else Rt
        if r.random() < .5 and not down:
            Rt = Rt @ rot("z", math.pi)                            # 上下逆さ
        base = np.array([Rt @ np.array(v) + c for v in ((-x, -y, -z), (x, -y, -z), (x, y, -z), (-x, y, -z),
                                                       (-x, -y, z), (x, -y, z), (x, y, z), (-x, y, z))])
        base = base + (light * -1 / light[2]) * base[:, 2:]
        cv2.fillConvexPoly(shadow, cv2.convexHull(np.clip(proj(base), -4000, 4000).astype(np.int32)), 1.0)
        tone, pic = r.uniform(.94, 1.04), art[r.randrange(len(art))] if r.random() > .03 else None
        for n, q, what in quads:
            nn, q3 = Rt @ np.array(n, float), np.array([Rt @ np.array(v) + c for v in q])
            if nn @ (q3.mean(0) - eye) >= 0:
                continue
            shade = tone * (.62 + .42 * max(0, nn @ light))
            draw.append((np.linalg.norm(c - eye), i, np.linalg.norm(q3.mean(0) - eye), proj(q3), what, shade, pic))
    im *= 1 - cv2.GaussianBlur(shadow, (0, 0), r.uniform(1, 7))[..., None] * r.uniform(.1, .55)
    full = np.zeros(len(tiles))
    for _, i, _, q, what, shade, pic in sorted(draw, key=lambda d: (-d[0], -d[2])):
        col = (back if what == "back" else white) * shade
        qi = np.clip(q, -4000, 4000)
        full[i] += abs(cv2.contourArea(qi.astype(np.float32)))
        x0, y0 = np.floor(qi.min(0) - 2).astype(int).clip(0)        # 牌のまわりだけを描く
        x1, y1 = np.minimum(np.ceil(qi.max(0) + 3).astype(int), [w, h])
        if x1 <= x0 or y1 <= y0:
            continue
        part, size, qi = im[y0:y1, x0:x1], (int(x1 - x0), int(y1 - y0)), qi - [x0, y0]
        m = np.zeros(part.shape[:2], np.uint8)
        fixed = (qi * 16).astype(np.int32)
        cv2.fillConvexPoly(m, fixed, 255, cv2.LINE_AA, 4)
        al = m[..., None].astype(np.float32) / 255
        layer = np.broadcast_to(col, part.shape)
        if what == "face" and pic is not None:
            s = np.array([[-.09, -.08], [1.09, -.08], [1.09, 1.08], [-.09, 1.08]], np.float32) * [TW, TH]   # 縁の余白
            M = cv2.getPerspectiveTransform(s.astype(np.float32), qi.astype(np.float32))
            tex = cv2.warpPerspective(pic, M, size, flags=cv2.INTER_AREA, borderValue=(235, 235, 235)).astype(np.float32)
            layer = tex / 235 * col
        part = np.ascontiguousarray(part * (1 - al) + layer * al, np.float32)
        cv2.polylines(part, [fixed], True, (col * .8).tolist(), 1, cv2.LINE_AA, 4)
        im[y0:y1, x0:x1] = part
        ids[y0:y1, x0:x1][m > 127] = i
    for _ in range(r.choice([0, 1, 1, 2])):                          # 明るさのむら
        a = r.uniform(0, 2 * math.pi)
        gx, gy = np.meshgrid(np.linspace(-1, 1, w), np.linspace(-1, 1, h))
        im *= (1 + r.uniform(0, .35) * (gx * math.cos(a) + gy * math.sin(a)))[..., None]
    im = cv2.GaussianBlur(im.astype(np.float32), (0, 0), r.uniform(.3, 1.5))
    boxes = []
    for i in range(len(tiles)):
        ys, xs = np.nonzero(ids == i)
        if len(xs) < max(60, .5 * full[i]):
            continue
        b = [xs.min(), ys.min(), xs.max() + 1, ys.max() + 1]
        if min(b[2] - b[0], b[3] - b[1]) >= 8:
            boxes.append(b)
    return np.clip(im, 0, 255).astype(np.uint8), np.array(boxes, np.float32).reshape(-1, 4)


ART = None


def job(a):
    global ART
    seed, out = a
    cv2.setNumThreads(1)
    if ART is None:
        ART = np.load(os.path.join(out, "faces.npy"))
    im, b = scene(seed, ART)
    h, w = im.shape[:2]
    cv2.imwrite(f"{out}/images/s{seed:05d}.jpg", im, [cv2.IMWRITE_JPEG_QUALITY, 88])
    with open(f"{out}/labels/s{seed:05d}.txt", "w") as f:
        for x1, y1, x2, y2 in b:
            f.write(f"0 {(x1 + x2) / 2 / w:.6f} {(y1 + y2) / 2 / h:.6f} {(x2 - x1) / w:.6f} {(y2 - y1) / h:.6f}\n")
    return len(b)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--split", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--count", type=int, default=2500)
    ap.add_argument("--workers", type=int, default=3)
    a = ap.parse_args()
    for d in ("images", "labels"):
        os.makedirs(os.path.join(a.out, d), exist_ok=True)
    fp = os.path.join(a.out, "faces.npy")
    if not os.path.exists(fp):
        np.save(fp, np.array(faces(json.load(open(a.split))["train"])))
    print("牌面", len(np.load(fp, mmap_mode="r")), flush=True)
    with ProcessPoolExecutor(a.workers) as ex:
        n = list(ex.map(job, [(s, a.out) for s in range(a.count)], chunksize=10))
    print("合成", len(n), "枚、牌", sum(n), "枚、牌のない写真", n.count(0))
