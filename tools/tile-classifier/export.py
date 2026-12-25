"""白紙から学習した分類の重みを Core ML に変換し、検出（tools/tile-detector/export.py の出力）と組にして、アプリ用のフォルダを作る。
  python tools/tile-classifier/export.py --weights cls.pt --detector build/model/Tile --out build/package
--weights を省くと、学習していない重みで変換だけを確かめる。
"""
import argparse
import json
import os
import shutil

import coremltools as ct
import torch
import torch.nn as nn
import torchvision

MEAN, STD = [0.485, 0.456, 0.406], [0.229, 0.224, 0.225]   # 学習のときと同じ、色のそろえ方


class Deploy(nn.Module):
    """入力は 0〜1 の RGB。色のそろえ方と softmax を含める"""

    def __init__(self, net):
        super().__init__()
        self.net = net
        self.register_buffer("mean", torch.tensor(MEAN).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor(STD).view(1, 3, 1, 1))

    def forward(self, x):
        return torch.softmax(self.net((x - self.mean) / self.std), dim=1)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights")
    ap.add_argument("--detector", required=True)
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    ck = torch.load(a.weights, map_location="cpu", weights_only=True) if a.weights else None
    labels = ck["labels"] if ck else [f"t{i}" for i in range(38)]
    size = ck["cfg"]["size"] if ck else 96
    net = torchvision.models.mobilenet_v3_large(weights=None, num_classes=len(labels))
    if ck:
        assert ck["cfg"]["arch"] == "mobilenet_v3_large"
        net.load_state_dict(ck["state_dict"])
    app = Deploy(net.eval()).eval()
    ml = ct.convert(torch.jit.trace(app, torch.rand(1, 3, size, size)),
                    inputs=[ct.ImageType(name="image", shape=(1, 3, size, size), scale=1 / 255.0,
                                         color_layout=ct.colorlayout.RGB)],
                    outputs=[ct.TensorType(name="probs")],
                    convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                    minimum_deployment_target=ct.target.iOS17)
    os.makedirs(a.out, exist_ok=True)
    ml.save(os.path.join(a.out, "classifier.mlpackage"))
    shutil.copytree(os.path.join(a.detector, "detector.mlpackage"), os.path.join(a.out, "detector.mlpackage"), dirs_exist_ok=True)
    m = json.load(open(os.path.join(a.detector, "manifest.json"), encoding="utf-8"))
    m.update(name="自作の検出＋自作の分類", source="検出・分類とも白紙から学習", note="学習データのライセンスは確認中。配布しない。")
    m["stages"]["classifier"] = {"file": "classifier.mlpackage", "kind": "classifier", "inputSize": size, "labels": labels}
    json.dump(m, open(os.path.join(a.out, "manifest.json"), "w", encoding="utf-8"), ensure_ascii=False, indent=2)
    print("種類", len(labels), "入力", size)
