"""写真のフォルダを読み、見つけた枠を描いた画像と、枚数の一覧（expected.json）を書く。
  python tools/tile-detector/look.py --weights best.pt --images build/camera --out build/look
"""
import argparse
import glob
import json
import os

import cv2
import torch

from evaluate import letterbox, load
from model import ForApp, decode

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights", required=True)
    ap.add_argument("--images", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    torch.set_num_threads(3)
    os.makedirs(a.out, exist_ok=True)
    app, counts = ForApp(load(a.weights), 576, 1024).eval(), {}
    for p in sorted(glob.glob(os.path.join(a.images, "*.png"))):
        im = cv2.imread(p)
        x, s, px, py = letterbox(im, 1024, 576)
        with torch.no_grad():
            b, c = decode(app(torch.from_numpy(x[:, :, ::-1].copy()).permute(2, 0, 1)[None].float() / 255)[0])
        counts[os.path.basename(p)] = len(b)
        for r, v in zip(b.tolist(), c.tolist()):
            cv2.rectangle(x, (int(r[0]), int(r[1])), (int(r[2]), int(r[3])), (0, 0, 255), 2)
            cv2.putText(x, f"{v:.2f}", (int(r[0]), int(r[1]) + 10), 0, 0.35, (255, 0, 0), 1)
        cv2.imwrite(os.path.join(a.out, os.path.basename(p)[:-4] + ".jpg"), x)
    json.dump(counts, open(os.path.join(a.out, "expected.json"), "w"), ensure_ascii=False, indent=1)
    print(counts)
