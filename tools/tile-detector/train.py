"""牌の検出モデルを白紙から学習する（オーナーの PC の CPU で、休憩をはさむ）。

  python tools/tile-detector/train.py --split C:/mahjong_Daidakun/data/tile-split.json --out C:/mahjong_Daidakun/data/tile-runs/t01
同じコマンドをもう一度実行すると、last.pt から続ける。--minutes を過ぎたら、その回で止まる。
"""
import argparse
import ctypes
import json
import math
import os
import random
import sys
import time
from concurrent.futures import ThreadPoolExecutor

import cv2
import numpy as np
import psutil
import torch
import torch.nn.functional as F

from evaluate import evaluate, read_boxes
from model import LIMITS, STRIDES, TileDetector, centers

cv2.setNumThreads(1)


def sample(path, S, rng):
    """1枚を、拡大縮小・回転・切り出し・色・ぼけを変えて S×S にする。戻り値：画像（RGB）と枠"""
    im = cv2.imread(path)
    h, w = im.shape[:2]
    box = read_boxes(path, w, h)
    scale = S / max(w, h) * math.exp(rng.uniform(math.log(0.55), math.log(3.0)))
    ang = rng.gauss(0, 5) if rng.random() < 0.6 else 0.0
    M = cv2.getRotationMatrix2D((w / 2, h / 2), ang, scale)
    sx = rng.uniform(0.85, 1.18)
    M[0] *= sx
    if rng.random() < 0.5:   # 左右反転（枠だけを見つけるので、絵柄が裏返っても困らない）
        M[0] = -M[0]
    # 牌のどれかが写るように位置を決める
    if len(box):
        b = box[rng.randrange(len(box))]
        c = M @ np.array([(b[0] + b[2]) / 2, (b[1] + b[3]) / 2, 1])
        M[:, 2] += [rng.uniform(0.2, 0.8) * S - c[0], rng.uniform(0.2, 0.8) * S - c[1]]
    fill = 114 if rng.random() < 0.5 else rng.randrange(256)
    im = cv2.warpAffine(im, M, (S, S), flags=cv2.INTER_AREA if scale < 1 else cv2.INTER_LINEAR, borderValue=(fill,) * 3)
    out = []
    for x1, y1, x2, y2 in box:
        # 回転で枠がふくらみすぎないように、四隅でなく辺の中点と四隅の中間を使う
        cx, cy, hw, hh = (x1 + x2) / 2, (y1 + y2) / 2, (x2 - x1) / 2, (y2 - y1) / 2
        k = 0.93
        pts = np.array([[cx + a * hw, cy + b * hh, 1] for a, b in
                        ((-1, -k), (-1, k), (1, -k), (1, k), (-k, -1), (k, -1), (-k, 1), (k, 1))]) @ M.T
        q = np.concatenate([pts.min(0), pts.max(0)])
        full = (q[2] - q[0]) * (q[3] - q[1])
        q = np.clip(q, 0, S)
        if (q[2] - q[0]) * (q[3] - q[1]) > 0.35 * full and min(q[2] - q[0], q[3] - q[1]) > 5:
            out.append(q)
    f = im.astype(np.float32)
    f = f * rng.uniform(0.6, 1.4) + rng.uniform(-25, 25)
    g = f.mean(2, keepdims=True)
    f = g + (f - g) * rng.uniform(0.4, 1.5)
    f *= np.array([rng.uniform(0.88, 1.12) for _ in range(3)], np.float32)
    if rng.random() < 0.25:
        f = cv2.GaussianBlur(f, (0, 0), rng.uniform(0.4, 1.6))
    if rng.random() < 0.25:
        f += np.random.default_rng(rng.getrandbits(32)).normal(0, rng.uniform(3, 14), f.shape).astype(np.float32)
    return np.clip(f, 0, 255).astype(np.uint8)[:, :, ::-1].copy(), np.array(out, np.float32).reshape(-1, 4)


def assign(boxes, h, w, level):
    """マスごとの正解の枠（-1 はなし）と、どちらとも教えないマス。
    牌の中心のマスだけを「ある」とし、そのまわり（中ほど）と、大きさが境目に近い牌の隣の段では教えない。"""
    st = STRIDES[level]
    cx, cy = centers(h, w, st)
    pos = torch.full((h, w), -1, dtype=torch.long)
    ignore = torch.zeros((h, w), dtype=torch.bool)
    size = (boxes[:, 2:] - boxes[:, :2]).amax(1)
    for i in sorted(range(len(boxes)), key=lambda i: -float(size[i])):   # 大きい順に塗り、小さい牌を優先する
        lo, hi, z = LIMITS[level], LIMITS[level + 1], float(size[i])
        if not lo / 1.25 <= z < hi * 1.25:
            continue
        x1, y1, x2, y2 = boxes[i].tolist()
        mx, my, bw, bh = (x1 + x2) / 2, (y1 + y2) / 2, x2 - x1, y2 - y1
        ignore |= ((cx - mx).abs() < 0.2 * bw) & ((cy - my).abs() < 0.2 * bh)
        if lo <= z < hi:
            half = st / 2 + 0.01
            pos[((cx - mx).abs() <= max(half, 0.07 * bw)) & ((cy - my).abs() <= max(half, 0.07 * bh))] = i
        else:
            ignore |= ((cx - mx).abs() <= st * 0.75) & ((cy - my).abs() <= st * 0.75)
    return pos, ignore


def loss_fn(outs, boxes):
    score_loss, box_loss, npos = 0.0, 0.0, 0
    for level, (score, dist) in enumerate(outs):
        B, _, h, w = score.shape
        cx, cy = centers(h, w, STRIDES[level])
        target, weight = torch.zeros(B, h, w), torch.ones(B, h, w)
        box_loss = box_loss + dist.sum() * 0
        for i, bx in enumerate(boxes):
            if not len(bx):
                continue
            pos, ig = assign(bx, h, w, level)
            m = pos >= 0
            weight[i][ig & ~m] = 0
            if not m.any():
                continue
            g = bx[pos[m]]
            l, t, r, b = dist[i][:, m]
            X, Y = cx[m], cy[m]
            px1, py1, px2, py2 = X - l, Y - t, X + r, Y + b
            inter = (torch.minimum(px2, g[:, 2]) - torch.maximum(px1, g[:, 0])).clamp(min=0) * \
                    (torch.minimum(py2, g[:, 3]) - torch.maximum(py1, g[:, 1])).clamp(min=0)
            ga = (g[:, 2] - g[:, 0]) * (g[:, 3] - g[:, 1])
            union = (l + r) * (t + b) + ga - inter
            iou = inter / union
            hull = (torch.maximum(px2, g[:, 2]) - torch.minimum(px1, g[:, 0])) * \
                   (torch.maximum(py2, g[:, 3]) - torch.minimum(py1, g[:, 1]))
            n = torch.bincount(pos[m], minlength=len(bx)).clamp(min=1)[pos[m]].float()   # 牌ごとに同じ重さ
            box_loss = box_loss + ((1 - iou + (hull - union) / hull) / n).sum()
            npos += len(pos[m].unique())
            target[i][m] = iou.detach().clamp(0, 1)
        s = score[:, 0]
        ce = F.binary_cross_entropy_with_logits(s, target, reduction="none")
        score_loss = score_loss + (ce * (torch.sigmoid(s) - target).abs().pow(2) * weight).sum()
    k = max(1, npos)
    return score_loss / k, box_loss / k


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--split", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--epochs", type=int, default=30)
    ap.add_argument("--batch", type=int, default=8)
    ap.add_argument("--size", type=int, default=512)
    ap.add_argument("--lr", type=float, default=2e-3)
    ap.add_argument("--init", help="自作の前の重みから、形の合う層だけを写して始める")
    ap.add_argument("--limit", type=int, default=0, help="1周の枚数の上限（試運転用）")
    ap.add_argument("--threads", type=int, default=3)
    ap.add_argument("--work", type=float, default=50)
    ap.add_argument("--rest", type=float, default=10)
    ap.add_argument("--minutes", type=float, default=1e9)
    a = ap.parse_args()
    torch.set_num_threads(a.threads)
    if sys.platform == "win32":
        psutil.Process().nice(psutil.BELOW_NORMAL_PRIORITY_CLASS)
        # 学習の間だけスリープを止める（プログラムが終われば自動で元に戻る）
        ctypes.windll.kernel32.SetThreadExecutionState(0x80000000 | 0x00000001)
    os.makedirs(a.out, exist_ok=True)
    data = json.load(open(a.split))
    per = a.limit or len(data["train"])
    steps = per // a.batch
    total = steps * a.epochs
    torch.manual_seed(1)
    net, ema = TileDetector(), TileDetector()
    if a.init:
        old, new = torch.load(a.init, weights_only=True)["ema"], net.state_dict()
        same = {k: v for k, v in old.items() if k in new and new[k].shape == v.shape}
        net.load_state_dict({**new, **same})
        print(f"写した層 {len(same)}/{len(new)}", flush=True)
    ema.load_state_dict(net.state_dict())
    decay = [p for p in net.parameters() if p.ndim > 1]
    rest_p = [p for p in net.parameters() if p.ndim <= 1]
    opt = torch.optim.AdamW([{"params": decay, "weight_decay": 0.02}, {"params": rest_p, "weight_decay": 0}], lr=a.lr)
    start, best = 0, -1.0
    last = os.path.join(a.out, "last.pt")
    if os.path.exists(last):
        ck = torch.load(last, weights_only=True)
        net.load_state_dict(ck["net"]); ema.load_state_dict(ck["ema"]); opt.load_state_dict(ck["opt"])
        start, best = ck["epoch"], ck["best"]
        print("続きから", start, flush=True)
    t0 = since = time.time()
    pool = ThreadPoolExecutor(2)
    for ep in range(start, a.epochs):
        rng = random.Random(1000 + ep)
        order = rng.sample(data["train"], len(data["train"]))[: steps * a.batch]
        jobs = lambda k: [pool.submit(sample, p, a.size, random.Random(ep * 1000003 + k * a.batch + i))
                          for i, p in enumerate(order[k * a.batch:(k + 1) * a.batch])]
        ahead = [jobs(0), jobs(1)] if steps > 1 else [jobs(0)]
        net.train()
        sums, te = np.zeros(2), time.time()
        for k in range(steps):
            if k + 2 < steps:
                ahead.append(jobs(k + 2))
            got = [f.result() for f in ahead.pop(0)]
            x = torch.from_numpy(np.stack([g[0] for g in got])).permute(0, 3, 1, 2).float() / 255
            it = ep * steps + k
            lr = a.lr * min(1, (it + 1) / 300) * (0.02 + 0.98 * 0.5 * (1 + math.cos(math.pi * it / total)))
            for g in opt.param_groups:
                g["lr"] = lr
            ls, lb = loss_fn(net(x), [torch.from_numpy(g[1]) for g in got])
            opt.zero_grad()
            (ls + 2 * lb).backward()
            torch.nn.utils.clip_grad_norm_(net.parameters(), 10)
            opt.step()
            d = min(0.998, (it + 1) / (it + 10))
            with torch.no_grad():
                for e, n in zip(ema.state_dict().values(), net.state_dict().values()):
                    e.lerp_(n, 1 - d) if e.dtype.is_floating_point else e.copy_(n)
            sums += [ls.item(), lb.item()]
            if not math.isfinite(sums.sum()):
                raise SystemExit("損失が発散した")
            if k % 100 == 99:
                print(f"  {ep + 1}周 {k + 1}/{steps} 自信度 {sums[0] / (k + 1):.3f} 枠 {sums[1] / (k + 1):.3f} "
                      f"{(time.time() - te) / (k + 1):.2f}秒/回", flush=True)
            if time.time() - since > a.work * 60:
                time.sleep(a.rest * 60)
                since = time.time()
        r, _ = evaluate(ema, data["valid"])
        f1 = 2 * r["全部"]["再現率"] * r["全部"]["適合率"] / max(1e-9, r["全部"]["再現率"] + r["全部"]["適合率"])
        rec = {"周": ep + 1, "分": round((time.time() - t0) / 60, 1), "自信度": round(sums[0] / steps, 3),
               "枠": round(sums[1] / steps, 3), **{k: v for k, v in r.items()}}
        print(json.dumps(rec, ensure_ascii=False), flush=True)
        with open(os.path.join(a.out, "progress.jsonl"), "a", encoding="utf-8") as fo:
            fo.write(json.dumps(rec, ensure_ascii=False) + "\n")
        if f1 > best:
            best = f1
            torch.save({"ema": ema.state_dict()}, os.path.join(a.out, "best.pt"))
        torch.save({"net": net.state_dict(), "ema": ema.state_dict(), "opt": opt.state_dict(),
                    "epoch": ep + 1, "best": best}, last + ".tmp")
        os.replace(last + ".tmp", last)
        if (time.time() - t0) / 60 > a.minutes:
            print("時間なので止める", flush=True)
            break


if __name__ == "__main__":
    main()
