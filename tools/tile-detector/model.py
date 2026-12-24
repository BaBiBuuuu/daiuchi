"""牌の検出モデル（種類は「牌」1つ）。このプロジェクトで書いたもの。学習済みの重みは使わず、白紙から学習する。

8・16・32画素ごとの3つのマス目で「ここに牌の中心があるか」と「上下左右の端までの距離」を答える。
書き出しの形は [1, 5, マスの数]（中心x, 中心y, 幅, 高さ, 自信度）。アプリの TileRecognizer がそのまま読める。
"""
import torch
import torch.nn as nn
import torch.nn.functional as F

STRIDES = (8, 16, 32)          # 小さい牌・中くらい・大きい牌を、別々の粗さのマス目で答える
LIMITS = (0, 72, 168, 10 ** 9)  # 枠の長いほうの辺（画素）で、どのマス目が受け持つかを決める


def conv(i, o, k=3, s=1, g=1):
    return nn.Sequential(nn.Conv2d(i, o, k, s, k // 2, groups=g, bias=False), nn.BatchNorm2d(o), nn.ReLU(inplace=True))


class Block(nn.Module):
    def __init__(self, c):
        super().__init__()
        self.f = nn.Sequential(conv(c, c // 2, 1), conv(c // 2, c // 2, 3),
                               nn.Conv2d(c // 2, c, 1, bias=False), nn.BatchNorm2d(c))

    def forward(self, x):
        return F.relu(x + self.f(x))


def stage(i, o, n):
    return nn.Sequential(conv(i, o, 3, 2), *[Block(o) for _ in range(n)])


class TileDetector(nn.Module):
    def __init__(self, w=(16, 32, 64, 128, 192), n=(1, 2, 3, 2), neck=64):
        super().__init__()
        self.stem = conv(3, w[0], 3, 2)
        self.s4 = stage(w[0], w[1], n[0])
        self.s8 = stage(w[1], w[2], n[1])
        self.s16 = stage(w[2], w[3], n[2])
        self.s32 = nn.Sequential(stage(w[3], w[4], n[3]), conv(w[4], w[4], 5, 1, w[4]), Block(w[4]))
        self.l8, self.l16, self.l32 = conv(w[2], neck, 1), conv(w[3], neck, 1), conv(w[4], neck, 1)
        self.m32, self.m16, self.m8 = conv(neck, neck), conv(neck, neck), conv(neck, neck)
        self.d16, self.d32 = conv(neck, neck, 3, 2), conv(neck, neck, 3, 2)
        self.score = nn.ModuleList(nn.Sequential(conv(neck, neck), conv(neck, neck), nn.Conv2d(neck, 1, 1)) for _ in STRIDES)
        self.box = nn.ModuleList(nn.Sequential(conv(neck, neck), conv(neck, neck), nn.Conv2d(neck, 4, 1)) for _ in STRIDES)
        for m in self.score:
            nn.init.constant_(m[-1].bias, -4.0)
        for m in self.box:
            nn.init.constant_(m[-1].bias, 1.0)

    def forward(self, x):
        """x：RGB、0〜1。戻り値：マス目ごとの（自信度（シグモイド前）[B,1,h,w]、端までの距離（画素）[B,4,h,w]（左上右下））"""
        a = self.s8(self.s4(self.stem((x - 0.45) / 0.25)))
        b = self.s16(a)
        c = self.s32(b)
        up = lambda t: F.interpolate(t, scale_factor=2.0, mode="nearest")
        p32 = self.m32(self.l32(c))
        p16 = self.m16(self.l16(b) + up(p32))
        p8 = self.m8(self.l8(a) + up(p16))
        p16 = p16 + self.d16(p8)      # 細かい位置の情報を、粗いマス目にも戻す
        p32 = p32 + self.d32(p16)
        return [(self.score[i](p), torch.exp(self.box[i](p).clamp(-4, 4)) * STRIDES[i])
                for i, p in enumerate((p8, p16, p32))]


def centers(h, w, stride):
    y, x = torch.meshgrid(torch.arange(h), torch.arange(w), indexing="ij")
    return (x.float() + 0.5) * stride, (y.float() + 0.5) * stride


class ForApp(nn.Module):
    """アプリ用の出力 [1, 5, マスの数]（中心x, 中心y, 幅, 高さ, 自信度）。入力の大きさは固定。
    まわり8マスより自信度の低いマスは 0 にして、1枚の牌に枠が重なって付くのを防ぐ"""

    def __init__(self, net, h, w, peak=True):
        super().__init__()
        self.net, self.peak = net, peak
        for s in STRIDES:
            cx, cy = centers(h // s, w // s, s)
            self.register_buffer(f"cx{s}", cx[None, None])
            self.register_buffer(f"cy{s}", cy[None, None])

    def forward(self, x):
        out = []
        for st, (s, d) in zip(STRIDES, self.net(x)):
            l, t, r, b = d[:, 0:1], d[:, 1:2], d[:, 2:3], d[:, 3:4]
            p = torch.sigmoid(s)
            if self.peak:
                p = p * (p >= F.max_pool2d(p, 3, 1, 1)).float()
            out.append(torch.cat([getattr(self, f"cx{st}") + (r - l) / 2, getattr(self, f"cy{st}") + (b - t) / 2,
                                  l + r, t + b, p], 1).flatten(2))
        return torch.cat(out, 2)


NMS_IOU = 0.5   # これより大きく重なる枠は同じ牌とみなす。検証用の写真で決めた（隣り合う牌どうしは、まずここまで重ならない）


def nms(boxes, scores, iou=NMS_IOU):
    """アプリの TileRecognizer.nms と同じ手順。boxes は xyxy"""
    order = scores.argsort(descending=True)
    boxes, keep = boxes[order], []
    area = (boxes[:, 2] - boxes[:, 0]) * (boxes[:, 3] - boxes[:, 1])
    alive = torch.ones(len(boxes), dtype=torch.bool)
    for i in range(len(boxes)):
        if not alive[i]:
            continue
        keep.append(i)
        lt, rb = torch.maximum(boxes[i, :2], boxes[:, :2]), torch.minimum(boxes[i, 2:], boxes[:, 2:])
        inter = (rb - lt).clamp(min=0).prod(1)
        alive &= inter / (area[i] + area - inter) <= iou
    return order[keep]


def decode(raw, thr=0.35, iou=NMS_IOU):
    """ForApp の出力1枚分 [5, N] → 枠（xyxy）と自信度"""
    r = raw[:, raw[4] >= thr]
    b = torch.stack([r[0] - r[2] / 2, r[1] - r[3] / 2, r[0] + r[2] / 2, r[1] + r[3] / 2], 1)
    k = nms(b, r[4], iou)
    return b[k], r[4][k]
