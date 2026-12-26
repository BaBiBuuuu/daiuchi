import CoreImage
import DaiuchiCore
import Foundation
import QuartzCore
import Vision

/// 自動モードの状態（デバッグ表示用）
struct AutoStatus {
    var handPresent = false
    var tileCount = 0
    var tracker = ""
    var detectMs = 0.0
    var classifyMs = 0.0
    var handMs = 0.0
    var interval = 0.0
    var thermal = ""
    var lastLabels = ""
    var rawInfo = ""
    /// デバッグ表示：このコマで読んだ牌（コマ全体の 0〜1 の座標、左上が原点）
    var liveTiles: [LiveTile] = []
}

struct LiveTile: Identifiable {
    var id: Int
    var label: String
    var score: Float
    var rect: CGRect
    var tile: Tile?
}

/// 自動モードの解析（spec 6章、architecture.md 6.3・8章）。
/// カメラから1コマずつもらい、手牌の領域で牌を見つけ、手の有無を見て、落ち着いたときだけ分類する。
/// 確定した手牌を onOutput で渡す。自分のキューの上で動く。
final class AutoProcessor {
    private let queue = DispatchQueue(label: "daiuchi.auto", qos: .userInitiated)
    private var tracker = HandTracker()
    private var running = false
    private var generation = 0
    private let startTime = CACurrentMediaTime()

    weak var capture: CaptureService?
    /// メインスレッドから設定する（読むのは自分のキュー）
    /// 画面の側で差し替え、解析の側で読むので、鍵で守る
    var recognizer: TileRecognizer? {
        get { recognizerLock.withLock { _recognizer } }
        set { recognizerLock.withLock { _recognizer = newValue } }
    }
    private let recognizerLock = NSLock()
    private var _recognizer: TileRecognizer?
    /// 手牌の領域（画面の左上を原点とした 0〜1 の矩形）
    var roi = CGRect(x: 0.05, y: 0.35, width: 0.9, height: 0.4)
    /// デバッグ表示：毎コマ分類して liveTiles に入れる（メインスレッドから設定する）
    var debugLive = false

    var onOutput: ((TrackerOutput) -> Void)?
    var onStatus: ((AutoStatus) -> Void)?

    func start() {
        queue.async {
            self.running = true
            self.generation += 1
            self.tracker = HandTracker()
            self.next(after: 0, generation: self.generation)
        }
    }

    func stop() {
        queue.async { self.running = false }
    }

    /// 局の切り替えなどで、確定の状態をやり直す
    func resetTracker() {
        queue.async { self.tracker = HandTracker() }
    }

    private func next(after delay: Double, generation g: Int) {
        queue.asyncAfter(deadline: .now() + delay) {
            guard self.running, g == self.generation else { return }
            self.capture?.requestFrame { image in
                self.queue.async { self.process(image, generation: g) }
            }
        }
    }

    /// 熱の状態に合わせて解析の間隔を変える（architecture.md 6.3節）
    private func interval() -> (Double, String) {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return (0.15, "正常")
        case .fair: return (0.3, "やや高い")
        case .serious: return (0.8, "高い")
        case .critical: return (2.0, "危険")
        @unknown default: return (0.5, "?")
        }
    }

    private func process(_ image: CIImage, generation g: Int) {
        guard running, g == generation else { return }
        let (wait, thermal) = interval()
        defer { next(after: wait, generation: g) }
        guard let rec = recognizer else { return }

        let now = CACurrentMediaTime() - startTime
        var status = AutoStatus()
        status.interval = wait
        status.thermal = thermal

        let t0 = CACurrentMediaTime()
        let found = Self.detectInROI(rec, image, roi)
        let roiImage = found.regionImage
        let boxes = found.boxes
        let t1 = CACurrentMediaTime()
        let hand = Self.handPresent(in: Self.crop(image, roi.insetBy(dx: -roi.width * 0.1, dy: -roi.height * 0.6)))
        let t2 = CACurrentMediaTime()
        status.detectMs = (t1 - t0) * 1000
        status.handMs = (t2 - t1) * 1000
        status.handPresent = hand
        status.tileCount = boxes.count
        status.rawInfo = rec.lastRawInfo

        let positions = found.positions
        var observed = positions.map { ObservedTile(x: $0) }
        var classified = false
        let live = debugLive
        let should = tracker.shouldClassify(time: now, handPresent: hand, positions: positions)
        if should || live, let tiles = try? rec.classifyTiles(roiImage, boxes) {
            if should {
                observed = zip(positions, tiles).map { ObservedTile(x: $0, tile: $1.tile) }
                classified = true
                status.lastLabels = tiles.map(\.label).joined(separator: " ")
            }
            status.classifyMs = (CACurrentMediaTime() - t2) * 1000
            if live {
                let region = Self.region(for: roi)
                let W = max(1, roiImage.extent.width), H = max(1, roiImage.extent.height)
                status.liveTiles = tiles.enumerated().map { i, t in
                    LiveTile(id: i, label: t.label, score: t.labelScore,
                             rect: CGRect(x: region.minX + t.box.minX / W * region.width,
                                          y: region.minY + t.box.minY / H * region.height,
                                          width: t.box.width / W * region.width,
                                          height: t.box.height / H * region.height),
                             tile: t.tile)
                }
            }
        }
        let out = tracker.feed(FrameObservation(time: now, handPresent: hand, tiles: observed, classified: classified))
        status.tracker = tracker.status(at: now)

        let onStatus = self.onStatus, onOutput = self.onOutput
        DispatchQueue.main.async {
            onStatus?(status)
            if let o = out { onOutput?(o) }
        }
    }

    /// 画面の左上を原点とした 0〜1 の矩形で切り出し、原点を (0, 0) にそろえる
    /// 手牌の領域を含む 16:9 の範囲（0〜1 の座標。コマと同じ縦横比なので、0〜1 では正方形）。
    /// 検出モデルは余白を付けると見落としが増えるので、余白の代わりにまわりの映像ごと読ませる。
    static func region(for roi: CGRect) -> CGRect {
        let side = min(1, max(roi.width, roi.height))
        let x = min(max(0, roi.midX - side / 2), 1 - side)
        let y = min(max(0, roi.midY - side / 2), 1 - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }

    struct ROIDetection {
        var regionImage: CIImage
        /// 手牌の領域の中の牌（左 → 右）。座標は regionImage の中
        var boxes: [TileRecognizer.DetectedBox]
        /// 手牌の領域の中の横位置（0〜1）
        var positions: [Double]
    }

    /// 手牌の領域の牌を見つける：16:9 の範囲で検出し、中心が手牌の領域に入る牌だけを残す
    static func detectInROI(_ rec: TileRecognizer, _ image: CIImage, _ roi: CGRect) -> ROIDetection {
        let region = Self.region(for: roi)
        let img = crop(image, region)
        let W = max(1, img.extent.width), H = max(1, img.extent.height)
        let r = CGRect(x: (roi.minX - region.minX) / region.width, y: (roi.minY - region.minY) / region.height,
                       width: roi.width / region.width, height: roi.height / region.height)
        let inside = r.insetBy(dx: -r.width * 0.03, dy: -r.height * 0.15)
        let boxes = ((try? rec.detectTiles(img)) ?? []).filter {
            inside.contains(CGPoint(x: $0.box.midX / W, y: $0.box.midY / H))
        }
        let positions = boxes.map { (Double($0.box.midX / W) - Double(r.minX)) / Double(r.width) }
        return ROIDetection(regionImage: img, boxes: boxes, positions: positions)
    }

    static func crop(_ image: CIImage, _ r: CGRect) -> CIImage {
        let e = image.extent
        let clipped = r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let rect = CGRect(x: e.minX + clipped.minX * e.width,
                          y: e.minY + (1 - clipped.maxY) * e.height,
                          width: clipped.width * e.width,
                          height: clipped.height * e.height).integral
        return image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
    }

    private static let handRequest: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 2
        return r
    }()

    /// 手牌のまわりに手が映っているか（spec 6.2、UR-207）。速さのため縮めてから見る。
    static func handPresent(in image: CIImage) -> Bool {
        let w = image.extent.width
        guard w > 0 else { return false }
        let s = min(1, 640 / w)
        let small = image.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let handler = VNImageRequestHandler(ciImage: small, options: [:])
        do {
            try handler.perform([handRequest])
            return (handRequest.results ?? []).contains { $0.confidence > 0.3 }
        } catch {
            return false
        }
    }
}
