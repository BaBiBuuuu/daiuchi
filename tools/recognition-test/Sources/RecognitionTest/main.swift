// 認識の試験：アプリと同じ TileRecognizer で画像を読み、見つけた牌と読んだ種類を出す。
//   RecognitionTest <モデルのフォルダ（manifest.json と *.mlmodelc）> <画像のフォルダ> <基準の枚数の JSON>
// 各画像を、そのままの大きさと、カメラと同じ 1920×1080 に縮めた大きさの2通りで読む。
// 検出した枠の数が、元のモデル（PyTorch、reference.py）の 8 割に届かない画像があれば、終了コード1で終わる。
import CoreImage
import DaiuchiCore
import Foundation

let args = CommandLine.arguments
guard args.count >= 3 else {
    print("使い方: RecognitionTest <モデルのフォルダ> <画像のフォルダ> [最低の枚数]")
    exit(2)
}
let modelDir = URL(fileURLWithPath: args[1])
let imageDir = URL(fileURLWithPath: args[2])
let expected: [String: Int] = args.count >= 4
    ? ((try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: URL(fileURLWithPath: args[3])))) ?? [:])
    : [:]

let manifest = try JSONDecoder().decode(ModelManifest.self,
                                        from: Data(contentsOf: modelDir.appendingPathComponent("manifest.json")))
let model = InstalledModel(id: "test", folder: modelDir, manifest: manifest)
let rec = try TileRecognizer(model: model)

/// カメラのコマと同じ 1920×1080 に収まるように縮める
func cameraSized(_ img: CIImage) -> CIImage {
    let s = min(1920 / img.extent.width, 1080 / img.extent.height, 1)
    return img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        .transformed(by: CGAffineTransform(translationX: -img.extent.minX * s, y: -img.extent.minY * s))
}

let files = try FileManager.default.contentsOfDirectory(at: imageDir, includingPropertiesForKeys: nil)
    .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }

var failed: [String] = []
for f in files {
    guard let original = CIImage(contentsOf: f, options: [.applyOrientationProperty: true]) else {
        print("× \(f.lastPathComponent): 画像を開けません")
        failed.append(f.lastPathComponent)
        continue
    }
    for (name, img) in [("原寸", original), ("1080p", cameraSized(original))] {
        let r = try rec.recognize(img)
        let labels = r.tiles.map { "\($0.label)(\(Int($0.labelScore * 100)))" }.joined(separator: " ")
        let want = expected[f.lastPathComponent] ?? 1
        let boxes = rec.lastBoxCount
        let ok = Double(boxes) >= Double(want) * 0.8 && boxes > 0
        print("\(ok ? "○" : "×") \(f.lastPathComponent) [\(name) \(Int(r.imageSize.width))×\(Int(r.imageSize.height))] "
              + "枠 \(boxes)個（基準 \(want)個）・手前の牌 \(r.tiles.count)枚  検出 \(Int(r.detectMs))ms 分類 \(Int(r.classifyMs))ms")
        print("   \(labels)")
        if f.lastPathComponent.contains("13yao") {
            // 国士無双の手牌：写っている牌は1・9・字牌のはず。分類の目安として割合を出す
            let yaochu: Set<String> = ["1m", "9m", "1p", "9p", "1s", "9s", "1z", "2z", "3z", "4z", "5z", "6z", "7z", "0z"]
            let read = r.tiles.filter { $0.label != "back" }
            let n = read.filter { yaochu.contains($0.label) }.count
            print("   么九牌と読めた割合：\(n)/\(read.count)")
        }
        print("   \(r.rawInfo.replacingOccurrences(of: "\n", with: "\n   "))")
        if !ok { failed.append("\(f.lastPathComponent) [\(name)]") }
    }
}
if failed.isEmpty {
    print("すべての画像で、元のモデルの 8 割以上の牌を見つけた")
} else {
    print("牌を見つけられなかった：\(failed.joined(separator: ", "))")
    exit(1)
}
