"""牌の検出モデルを Core ML に変換する（アプリの入力と同じ 1024×576、出力は [1, 5, マスの数]）。
  python tools/tile-detector/export.py --weights best.pt --out build/model/Tile
--weights を省くと、学習していない重みで変換だけを確かめる。
"""
import argparse
import datetime
import json
import os

import coremltools as ct
import torch

from model import NMS_IOU, STRIDES, ForApp, TileDetector

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights")
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    H, W = 576, 1024
    net = TileDetector()
    if a.weights:
        ck = torch.load(a.weights, map_location="cpu", weights_only=True)
        net.load_state_dict(ck.get("ema", ck))
    app = ForApp(net.eval(), H, W).eval()
    ml = ct.convert(torch.jit.trace(app, torch.rand(1, 3, H, W)),
                    inputs=[ct.ImageType(name="image", shape=(1, 3, H, W), scale=1 / 255.0,
                                         color_layout=ct.colorlayout.RGB)],
                    outputs=[ct.TensorType(name="boxes")],
                    convert_to="mlprogram", compute_precision=ct.precision.FLOAT32,
                    minimum_deployment_target=ct.target.iOS17)
    os.makedirs(a.out, exist_ok=True)
    ml.save(os.path.join(a.out, "detector.mlpackage"))
    shape = list(ml.get_spec().description.output[0].type.multiArrayType.shape)
    assert shape == [1, 5, sum((H // s) * (W // s) for s in STRIDES)], shape
    det = {"file": "detector.mlpackage", "kind": "detector", "inputSize": W, "inputWidth": W, "inputHeight": H,
           "outputFormat": "raw-xywh", "nmsIoU": NMS_IOU, "labels": ["tile"], "source": "自作の検出（白紙から学習）"}
    json.dump({"formatVersion": 1, "name": "自作の検出", "pattern": "own", "note": "検出は自作の型を白紙から学習。",
               "obtained": datetime.date.today().isoformat(),
               "stages": {"detector": det}}, open(os.path.join(a.out, "manifest.json"), "w", encoding="utf-8"),
              ensure_ascii=False, indent=2)
    print("出力の形", shape)
