"""検出の道具の試験（データも学習済みの重みも使わない）。python tools/tile-detector/test_detector.py"""
import unittest

import numpy as np
import torch

from evaluate import letterbox, matches
from synth import scene
from model import STRIDES, ForApp, TileDetector, centers, decode, nms
from train import assign, loss_fn


class DetectorTests(unittest.TestCase):
    def test_app_output_shape_and_order(self):
        """アプリが読む形 [1, 5, マス] で、枠が入力の画素の座標になっている"""
        class Fixed(torch.nn.Module):
            def forward(self, x):
                outs = [(torch.full((1, 1, 576 // s, 1024 // s), -9.0), torch.ones(1, 4, 576 // s, 1024 // s)) for s in STRIDES]
                s, d = outs[1]
                s[0, 0, 10, 20], s[0, 0, 10, 21] = 9.0, 2.0      # 隣の弱い山は消える
                d[0, :] = torch.tensor([30.0, 40.0, 50.0, 60.0])[:, None, None]
                return outs
        out = ForApp(Fixed(), 576, 1024)(torch.zeros(1, 3, 576, 1024))
        self.assertEqual(list(out.shape), [1, 5, 72 * 128 + 36 * 64 + 18 * 32])
        b, c = decode(out[0])
        x, y = 20.5 * 16, 10.5 * 16
        self.assertEqual([[round(v, 3) for v in r] for r in b.tolist()], [[x - 30, y - 40, x + 50, y + 60]])

    def test_nms_keeps_neighbours_and_drops_duplicates(self):
        b = torch.tensor([[0, 0, 40, 60], [2, 0, 42, 60], [40, 0, 80, 60.]])
        self.assertEqual(sorted(nms(b, torch.tensor([.9, .8, .7])).tolist()), [0, 2])

    def test_every_tile_gets_exactly_one_level(self):
        """小さい牌から大きい牌まで、必ずどれか1つの段のマスが受け持つ"""
        for w, h in [(8, 12), (14, 20), (40, 60), (50, 71), (60, 90), (120, 167), (130, 180), (250, 330)]:
            boxes = torch.tensor([[10 + w * i, 30, 10 + w * (i + 1), 30 + h] for i in range(min(14, 480 // w))], dtype=torch.float32)
            used = []
            for lv, s in enumerate(STRIDES):
                pos, _ = assign(boxes, 512 // s, 512 // s, lv)
                got = set(pos[pos >= 0].tolist())
                if got:
                    used.append(lv)
                    self.assertEqual(got, set(range(len(boxes))), (w, h))
            self.assertEqual(len(used), 1, (w, h))

    def test_perfect_boxes_have_no_box_loss(self):
        bx = torch.tensor([[80., 80., 160., 200.]])
        outs = []
        for s in STRIDES:
            cx, cy = centers(512 // s, 512 // s, s)
            outs.append((torch.zeros(1, 1, 512 // s, 512 // s), torch.stack([cx - 80, cy - 80, 160 - cx, 200 - cy])[None]))
        self.assertLess(loss_fn(outs, [bx])[1].item(), 1e-4)

    def test_letterbox_and_matching(self):
        x, s, px, py = letterbox(np.zeros((640, 640, 3), np.uint8), 1024, 576)
        self.assertEqual((x.shape, s, px, py), ((576, 1024, 3), 0.9, 224, 0))
        gt = np.array([[0, 0, 10, 10], [20, 0, 30, 10.]])
        self.assertEqual(matches(gt, np.array([[0, 0, 10, 9.], [0, 0, 10, 10.]]))[0], 1)

    def test_net_learns_one_picture(self):
        torch.manual_seed(0)
        x = torch.zeros(1, 3, 128, 128)
        x[:, :, 40:90, 30:70] = 1
        net, bx = TileDetector(), [torch.tensor([[30., 40., 70., 90.]])]
        opt = torch.optim.AdamW(net.parameters(), 3e-3)
        for _ in range(80):
            a, b = loss_fn(net(x), bx)
            opt.zero_grad(); (a + 2 * b).backward(); opt.step()
        self.assertLess(2 * b.item() + a.item(), 0.4)

    def test_synthetic_photo(self):
        art = np.full((2, 128, 96, 3), 235, np.uint8)
        seen = 0
        for seed in range(6):
            im, b = scene(seed, art)
            h, w = im.shape[:2]
            self.assertTrue(np.array_equal(im, scene(seed, art)[0]))   # 同じ種なら同じ写真
            self.assertTrue((b[:, :2] >= 0).all() and (b[:, 2:] <= [w, h]).all() and (b[:, 2:] > b[:, :2]).all())
            seen += len(b)
        self.assertGreater(seen, 20)

    def test_duplicate_boxes_are_removed(self):
        # 同じ牌に付いた大小の枠（重なり 0.64）は1つにし、斜めに並んだ隣の牌（重なり 0.33）は残す
        raw = torch.tensor([[50, 50, 100, 100, .9], [50, 50, 80, 80, .6], [100, 50, 100, 100, .8]], dtype=torch.float32).T
        self.assertEqual([round(v, 1) for v in decode(raw)[1].tolist()], [.9, .8])


if __name__ == "__main__":
    unittest.main()
