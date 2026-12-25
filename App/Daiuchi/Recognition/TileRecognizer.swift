import CoreImage
import CoreML
import CoreVideo
import DaiuchiCore
import Foundation

/// 1枚の牌の認識結果
struct RecognizedTile {
    var box: CGRect          // 元の画像の座標（左上が原点、ピクセル）
    var detScore: Float
    var label: String        // "5p"、"0p"、"0z"、"back" など
    var labelScore: Float
    /// アプリ内部の牌（"back" は nil。"0z"（赤白）は白として扱う）
    var tile: Tile? {
        if label == "back" { return nil }
        if label == "0z" { return Tile(.white) }
        return TileNotation.parseTile(label)
    }
}

/// 1コマの認識結果
struct FrameRecognition {
    var imageSize: CGSize
    var tiles: [RecognizedTile]   // 左 → 右
    var detectMs: Double
    var classifyMs: Double
    /// 検出の生の出力の要約（デバッグ用）
    var rawInfo = ""
}

/// 認識の段をつなぐ（architecture.md 6章）。パターン A：牌の検出（YOLO26-seg）→ 分類（ResNet-50）。
/// 予備モードでは手牌の領域分け（regions）は使わず、写真全体から牌を探す。
final class TileRecognizer {
    let model: InstalledModel
    private let detector: MLModel
    private let classifier: MLModel
    private let detW: Int
    private let detH: Int
    private let clsSize: Int
    private let clsLabels: [String]
    private let numClasses: Int
    private let nmsIoU: CGFloat
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// 検出の自信度の下限
    var detThreshold: Float = 0.35
    /// 写真の中の大きな牌だけを残す（一番大きい牌の高さに対する割合）
    var minRelativeHeight: CGFloat = 0.6

    init(model: InstalledModel) throws {
        self.model = model
        let config = MLModelConfiguration()
        config.computeUnits = .all
        detector = try MLModel(contentsOf: model.folder.appendingPathComponent("detector.mlmodelc"),
                               configuration: config)
        classifier = try MLModel(contentsOf: model.folder.appendingPathComponent("classifier.mlmodelc"),
                                 configuration: config)
        let det = model.manifest.stages["detector"]
        detW = det?.inputWidth ?? det?.inputSize ?? 1024
        detH = det?.inputHeight ?? det?.inputSize ?? 1024
        clsSize = model.manifest.stages["classifier"]?.inputSize ?? 224
        clsLabels = model.manifest.stages["classifier"]?.labels ?? []
        numClasses = model.manifest.stages["detector"]?.labels.count ?? 1
        nmsIoU = CGFloat(model.manifest.stages["detector"]?.nmsIoU ?? 0.7)
    }

    func recognize(_ image: CIImage) throws -> FrameRecognition {
        let size = image.extent.size
        let t0 = CFAbsoluteTimeGetCurrent()
        let kept = try detectTiles(image)
        let t1 = CFAbsoluteTimeGetCurrent()
        let tiles = try classifyTiles(image, kept)
        let t2 = CFAbsoluteTimeGetCurrent()
        return FrameRecognition(imageSize: size, tiles: tiles,
                                detectMs: (t1 - t0) * 1000, classifyMs: (t2 - t1) * 1000,
                                rawInfo: lastRawInfo)
    }

    /// 検出した牌の枠（大きい牌だけ、左 → 右）
    struct DetectedBox {
        var box: CGRect
        var score: Float
    }

    /// 牌を見つける（分類はしない）。手前に写った大きい牌だけを、左から順に返す。
    func detectTiles(_ image: CIImage) throws -> [DetectedBox] {
        let boxes = try detect(image)
        let maxH = boxes.map(\.box.height).max() ?? 0
        return boxes.filter { $0.box.height >= maxH * minRelativeHeight }
            .sorted { $0.box.midX < $1.box.midX }
            .map { DetectedBox(box: $0.box, score: $0.score) }
    }

    /// 見つけた牌を分類する
    func classifyTiles(_ image: CIImage, _ boxes: [DetectedBox]) throws -> [RecognizedTile] {
        try boxes.map { b in
            let (label, score) = try classify(image, box: b.box)
            return RecognizedTile(box: b.box, detScore: b.score, label: label, labelScore: score)
        }
    }

    // MARK: - 検出

    private struct Box { var box: CGRect; var score: Float }

    private func detect(_ image: CIImage) throws -> [Box] {
        let w = image.extent.width, h = image.extent.height
        let sw = CGFloat(detW), sh = CGFloat(detH)
        // ultralytics と同じレターボックス（縦横比を保って縮小し、灰色 114 で埋める）。
        // 入力が 16:9 で、カメラの映像も 16:9 なら余白はできない（余白は見落としを増やすため）
        let scale = min(sw / w, sh / h)
        let nw = (w * scale).rounded(), nh = (h * scale).rounded()
        let padX = ((sw - nw) / 2).rounded(.down), padY = ((sh - nh) / 2).rounded(.down)
        let gray = CIImage(color: CIColor(red: 114 / 255, green: 114 / 255, blue: 114 / 255))
            .cropped(to: CGRect(x: 0, y: 0, width: sw, height: sh))
        // CIImage は左下が原点
        let scaled = image
            .transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: nw / w, y: nh / h))
            .transformed(by: CGAffineTransform(translationX: padX, y: sh - nh - padY))
            .composited(over: gray)
        let pb = try makePixelBuffer(width: detW, height: detH)
        ciContext.render(scaled, to: pb)

        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)])
        let out = try detector.prediction(from: input)
        // 出力は2つの形式のどちらか（manifest.json の outputFormat。古いモデルは e2e）
        //   raw-xywh：[1, 4+種類数+32, 候補数]。中心x, 中心y, 幅, 高さ, 種類ごとの自信度, マスク係数。NMS はここで行う
        //   e2e    ：[1, 300, 38]。x1, y1, x2, y2, 自信度, 種類, マスク係数（モデルの中で上位を選び済み）
        guard let arr = out.featureNames.compactMap({ out.featureValue(for: $0)?.multiArrayValue })
            .first(where: { $0.shape.count == 3 }) else { return [] }
        let d1 = arr.shape[1].intValue, d2 = arr.shape[2].intValue
        let read = MultiArrayReader(arr)
        let raw = d1 < d2   // 候補数（数万）が最後の次元なら生の出力

        // 入力の座標（xyxy）→ 元の画像の座標（左上原点）
        func toImage(_ x1: Float, _ y1: Float, _ x2: Float, _ y2: Float) -> CGRect {
            let a = (CGFloat(x1) - padX) / scale, b = (CGFloat(y1) - padY) / scale
            let c = (CGFloat(x2) - padX) / scale, d = (CGFloat(y2) - padY) / scale
            return CGRect(x: max(0, a), y: max(0, b), width: min(w, c) - max(0, a), height: min(h, d) - max(0, b))
        }

        var cands: [Box] = []
        var over01 = 0
        var bestScore: Float = 0
        if raw {
            let nc = max(1, min(d1 - 4, numClasses))
            for j in 0..<d2 {
                var sc: Float = 0
                for c in 0..<nc { sc = max(sc, read[0, 4 + c, j]) }
                if sc > 0.1 { over01 += 1 }
                bestScore = max(bestScore, sc)
                guard sc >= detThreshold else { continue }
                let cx = read[0, 0, j], cy = read[0, 1, j], bw = read[0, 2, j], bh = read[0, 3, j]
                let r = toImage(cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2)
                if r.width > 4 && r.height > 4 { cands.append(Box(box: r, score: sc)) }
            }
            cands = Self.nms(cands, iou: nmsIoU)
        } else {
            guard d2 >= 6 else {
                lastRawInfo = "出力の形が想定外：\(arr.shape)"
                return []
            }
            for i in 0..<d1 {
                let sc = read[0, i, 4]
                if sc > 0.1 { over01 += 1 }
                bestScore = max(bestScore, sc)
                guard sc >= detThreshold else { continue }
                let r = toImage(read[0, i, 0], read[0, i, 1], read[0, i, 2], read[0, i, 3])
                if r.width > 4 && r.height > 4 { cands.append(Box(box: r, score: sc)) }
            }
        }
        lastBoxCount = cands.count
        lastRawInfo = "形式 \(raw ? "生の出力＋NMS" : "選び済み")・出力 \(arr.shape.map(\.intValue))・自信度0.1超 \(over01)・"
            + "下限(\(String(format: "%.2f", detThreshold)))以上の枠 \(cands.count)個・最高の自信度 \(String(format: "%.2f", bestScore))・"
            + "入力 \(Int(w))×\(Int(h))"
        return cands
    }

    /// 重複した枠を除く（自信度の高い順に残し、重なりが iou を超える枠を捨てる）
    private static func nms(_ boxes: [Box], iou: CGFloat) -> [Box] {
        var kept: [Box] = []
        for b in boxes.sorted(by: { $0.score > $1.score }) {
            let overlaps = kept.contains { k in
                let inter = k.box.intersection(b.box)
                guard !inter.isNull else { return false }
                let ia = inter.width * inter.height
                let ua = k.box.width * k.box.height + b.box.width * b.box.height - ia
                return ua > 0 && ia / ua > iou
            }
            if !overlaps { kept.append(b) }
        }
        return kept
    }

    /// 直前の検出の生の出力の要約（デバッグ表示用）
    private(set) var lastRawInfo = ""
    /// 直前の検出で、自信度が下限以上だった枠の数（大きさで絞る前。試験用）
    private(set) var lastBoxCount = 0

    // MARK: - 分類

    private func classify(_ image: CIImage, box: CGRect) throws -> (String, Float) {
        let H = image.extent.height
        // 左上原点の矩形 → CIImage（左下原点）の矩形。少し余白を付ける
        let m = box.width * 0.04
        var r = CGRect(x: box.minX - m, y: H - box.maxY - m, width: box.width + 2 * m, height: box.height + 2 * m)
            .offsetBy(dx: image.extent.minX, dy: image.extent.minY)
        r = r.intersection(image.extent)
        let s = CGFloat(clsSize)
        // 四角形に引き伸ばす（HaseLab の透視変換で正方形にするのに近い）
        let crop = image.cropped(to: r)
            .transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
            .transformed(by: CGAffineTransform(scaleX: s / r.width, y: s / r.height))
        let pb = try makePixelBuffer(width: clsSize, height: clsSize)
        ciContext.render(crop, to: pb)
        let input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: pb)])
        let out = try classifier.prediction(from: input)
        guard let probs = out.featureValue(for: "probs")?.multiArrayValue else { return ("back", 0) }
        var best = 0
        var bestP: Float = -1
        for i in 0..<probs.count {
            let p = probs[i].floatValue
            if p > bestP { bestP = p; best = i }
        }
        let label = clsLabels.indices.contains(best) ? clsLabels[best] : "back"
        return (label, bestP)
    }

    private func makePixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferIOSurfacePropertiesKey: [:],
                                      kCVPixelBufferCGImageCompatibilityKey: true]
        let st = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                                     attrs as CFDictionary, &pb)
        guard st == kCVReturnSuccess, let buf = pb else {
            throw NSError(domain: "Daiuchi", code: Int(st), userInfo: [NSLocalizedDescriptionKey: "画素バッファを作れません"])
        }
        return buf
    }
}

/// 複数コマの結果の多数決（spec 7.2：3コマ分を読み、多数決をとる）
enum FrameVote {
    enum Outcome {
        case tiles([Tile])
        case count(Int)       // 枚数は決まったが、牌が決まらない
        case unreadable
    }

    static func vote(_ frames: [FrameRecognition]) -> Outcome {
        guard !frames.isEmpty else { return .unreadable }
        // 最も多い枚数
        var byCount: [Int: [FrameRecognition]] = [:]
        for f in frames { byCount[f.tiles.count, default: []].append(f) }
        guard let (n, group) = byCount.max(by: { $0.value.count < $1.value.count }) else { return .unreadable }
        if n == 0 { return .tiles([]) }
        var result: [Tile] = []
        for i in 0..<n {
            var votes: [Tile: Int] = [:]
            for f in group { if let t = f.tiles[i].tile { votes[t, default: 0] += 1 } }
            guard let (t, c) = votes.max(by: { $0.value < $1.value }), c * 2 > group.count else {
                return .count(n)
            }
            result.append(t)
        }
        return .tiles(result)
    }
}

/// MLMultiArray を添字で速く読む（32ビット・16ビットの浮動小数点に対応）
private struct MultiArrayReader {
    let base: UnsafeMutableRawPointer
    let strides: [Int]
    let isHalf: Bool

    init(_ a: MLMultiArray) {
        base = a.dataPointer
        strides = a.strides.map(\.intValue)
        isHalf = a.dataType == .float16
    }

    subscript(_ i: Int, _ j: Int, _ k: Int) -> Float {
        let off = i * strides[0] + j * strides[1] + k * strides[2]
        if isHalf {
            #if os(macOS) && arch(x86_64)
            // Intel の Mac には Float16 がない。CI の試験だけで通る道で、試験のモデルの出力は32ビット
            fatalError("Intel の Mac では16ビットの出力を読めません")
            #else
            return Float(base.assumingMemoryBound(to: Float16.self)[off])
            #endif
        }
        return base.assumingMemoryBound(to: Float.self)[off]
    }
}
