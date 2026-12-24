"""検出の成績を、アプリと同じ条件（自信度 0.35 以上、NMS 0.7、1024×576 の灰色の余白つき）で測る。

  python tools/tile-detector/evaluate.py --split C:/mahjong_Daidakun/data/tile-split.json --weights best.pt
正解の枠と IoU 0.5 以上で重なれば「見つけた」とする。
"""
import argparse
import collections
import json
import os

import cv2
import numpy as np
import torch

from model import ForApp, TileDetector, decode


def read_boxes(path, w, h):
    lp = path.replace("/images/", "/labels/").rsplit(".", 1)[0] + ".txt"
    rows = [list(map(float, line.split()[1:5])) for line in open(lp) if len(line.split()) == 5]
    b = np.array(rows, np.float32).reshape(-1, 4)
    return np.stack([(b[:, 0] - b[:, 2] / 2) * w, (b[:, 1] - b[:, 3] / 2) * h,
                     (b[:, 0] + b[:, 2] / 2) * w, (b[:, 1] + b[:, 3] / 2) * h], 1)


def letterbox(im, W, H):
    h, w = im.shape[:2]
    s = min(W / w, H / h)
    nw, nh = round(w * s), round(h * s)
    px, py = (W - nw) // 2, (H - nh) // 2
    out = np.full((H, W, 3), 114, np.uint8)
    out[py:py + nh, px:px + nw] = cv2.resize(im, (nw, nh), interpolation=cv2.INTER_AREA if s < 1 else cv2.INTER_LINEAR)
    return out, s, px, py


def matches(gt, pred, thr=0.5):
    """1対1で組にして、組になった数と、その重なりの平均の合計を返す（pred は自信度の高い順）"""
    if not len(gt) or not len(pred):
        return 0, 0.0
    lt = np.maximum(gt[:, None, :2], pred[None, :, :2])
    rb = np.minimum(gt[:, None, 2:], pred[None, :, 2:])
    inter = np.clip(rb - lt, 0, None).prod(2)
    area = lambda b: (b[:, 2] - b[:, 0]) * (b[:, 3] - b[:, 1])
    v = inter / (area(gt)[:, None] + area(pred)[None] - inter + 1e-9)
    n, total = 0, 0.0
    while True:
        i, j = np.unravel_index(v.argmax(), v.shape)
        if v[i, j] < thr:
            return n, total
        n, total = n + 1, total + v[i, j]
        v[i], v[:, j] = -1, -1


def evaluate(net, paths, W=1024, H=576, thr=0.35):
    app = ForApp(net, H, W).eval()
    st = collections.defaultdict(lambda: np.zeros(6))
    worst = []
    with torch.no_grad():
        for p in paths:
            im = cv2.imread(p)
            gt = read_boxes(p, im.shape[1], im.shape[0])
            x, s, px, py = letterbox(im, W, H)
            t = torch.from_numpy(x[:, :, ::-1].copy()).permute(2, 0, 1)[None].float() / 255
            b, _ = decode(app(t)[0], thr)
            b = (b.numpy() - [px, py, px, py]) / s
            n, tot = matches(gt, b)
            row = [len(gt), len(b), n, tot, n == len(gt) == len(b), 1]
            src = "tecky" if "mahjong-9xjry" in p else "yolo"
            st[src] += row
            st["全部"] += row
            if len(gt) - n + len(b) - n:
                worst.append((int(len(gt) - n), int(len(b) - n), os.path.basename(p)))
    res = {k: {"再現率": round(v[2] / max(1, v[0]), 4), "適合率": round(v[2] / max(1, v[1]), 4),
               "重なり": round(v[3] / max(1, v[2]), 3), "全部正しい画像": f"{int(v[4])}/{int(v[5])}", "牌": int(v[0])}
           for k, v in st.items()}
    return res, sorted(worst, key=lambda r: -r[0] - r[1])


def load(path):
    net = TileDetector()
    ck = torch.load(path, map_location="cpu", weights_only=True)
    net.load_state_dict(ck.get("ema", ck))
    return net.eval()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--split", required=True)
    ap.add_argument("--part", default="test")
    ap.add_argument("--weights", required=True)
    ap.add_argument("--threads", type=int, default=3)
    a = ap.parse_args()
    torch.set_num_threads(a.threads)
    r, worst = evaluate(load(a.weights), json.load(open(a.split))[a.part])
    print(json.dumps(r, ensure_ascii=False, indent=1))
    print("間違えた画像（見落とし, 余分, 名前）:", *worst[:12], sep="\n  ")
