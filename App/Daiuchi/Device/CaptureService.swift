import AVFoundation
import CoreImage
import UIKit

/// カメラ（architecture.md 5.3節）。静止画の撮影は使わず、映像のコマだけを使う（シャッター音を鳴らさない。spec 5.5の注）。
/// 予備モードでは、音量ボタンを押したら次の数コマを取り出して渡す。
final class CaptureService: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "daiuchi.capture")
    private var device: AVCaptureDevice?

    /// 取り出し待ち（queue の上でだけ触る）
    private var pending: (count: Int, skip: Int, frames: [CIImage], done: ([CIImage]) -> Void)?
    private var skipCounter = 0
    /// 最新のコマ（デバッグのプレビュー用。queue の上でだけ触る）
    private var latest: CIImage?
    private(set) var isConfigured = false
    /// 背面ライトが光っているあいだは true（このあいだのコマは使わない。spec 9.3）
    private var torchBusyUntil = Date.distantPast

    static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    func configure() throws {
        guard !isConfigured else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // 予備モードは牌に近づけて撮るので 1080p で足りる。熱と記憶の量を抑える（自動モード M2 では 4K にする）
        session.sessionPreset = .hd1920x1080
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw NSError(domain: "Daiuchi", code: 1, userInfo: [NSLocalizedDescriptionKey: "背面カメラが見つかりません"])
        }
        let input = try AVCaptureDeviceInput(device: dev)
        guard session.canAddInput(input) else { throw NSError(domain: "Daiuchi", code: 2) }
        session.addInput(input)
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { throw NSError(domain: "Daiuchi", code: 3) }
        session.addOutput(output)
        if let conn = output.connection(with: .video), conn.isVideoRotationAngleSupported(0) {
            // 横向き（ホームインジケータが右）で正立する向き。写真の左 ＝ 上家側（spec 3.1）
            conn.videoRotationAngle = 0
        }
        try dev.lockForConfiguration()
        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
        if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
        // 熱を抑えるため 15fps にする（architecture.md 6.3節）
        dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 15)
        dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 15)
        dev.unlockForConfiguration()
        device = dev
        isConfigured = true
        let z = zoom
        queue.async { Self.applyZoom(dev, z) }
    }

    func start() {
        queue.async { [session] in if !session.isRunning { session.startRunning() } }
    }

    func stop() {
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    /// 次の count コマを（skip コマおきに）取り出す
    func grabFrames(count: Int, skip: Int = 2, done: @escaping ([CIImage]) -> Void) {
        queue.async {
            self.pending = (count, skip, [], done)
            self.skipCounter = 0
        }
    }

    func latestFrame(_ done: @escaping (CIImage?) -> Void) {
        queue.async { done(self.latest) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        // ピクセルバッファを早く返すため、コピーしてから持つ
        let image = CIImage(cvPixelBuffer: pb)
        makePreviewIfNeeded(image)
        // 自動モード：1コマの依頼（コピーせずに渡す。処理が終わるまで次の依頼は来ない）
        if let req = frameRequest, Date() >= torchBusyUntil {
            frameRequest = nil
            req(image)
        }
        guard var p = pending else {
            // 2秒に1回程度だけ最新のコマを残す（デバッグ表示用）
            skipCounter += 1
            if skipCounter % 30 == 0 { latest = Self.copy(image) }
            return
        }
        if Date() < torchBusyUntil { return }
        if skipCounter > 0 { skipCounter -= 1; return }
        p.frames.append(Self.copy(image))
        skipCounter = p.skip
        if p.frames.count >= p.count {
            pending = nil
            latest = p.frames.last
            let frames = p.frames
            DispatchQueue.main.async { p.done(frames) }
        } else {
            pending = p
        }
    }

    // MARK: - 自動モード

    private var frameRequest: ((CIImage) -> Void)?

    /// 次のコマを1つ渡す（自動モードの解析用。handler はカメラのキューの上で呼ばれる）
    func requestFrame(_ handler: @escaping (CIImage) -> Void) {
        queue.async { self.frameRequest = handler }
    }

    /// 解像度を切り替える。自動モードは 4K（手牌全体から牌を切り出すため。spec 5.4）、予備モードは 1080p。
    func setHighResolution(_ high: Bool) {
        queue.async {
            guard self.isConfigured, let dev = self.device else { return }
            let preset: AVCaptureSession.Preset = high && self.session.canSetSessionPreset(.hd4K3840x2160)
                ? .hd4K3840x2160 : .hd1920x1080
            guard self.session.sessionPreset != preset else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = preset
            self.session.commitConfiguration()
            Self.setFrameRate(dev, fps: 15)
            // 解像度を変えるとズームが戻るので、当て直す
            Self.applyZoom(dev, self.zoom)
        }
    }

    // MARK: - ズーム

    /// いまのズーム倍率（queue の上でだけ触る）
    private var zoom: CGFloat = 1
    /// 使えるズームの上限（デジタルズーム。画質が落ちすぎないよう 6 倍まで）
    static let maxZoom: Double = 6

    func setZoom(_ factor: Double) {
        queue.async {
            self.zoom = CGFloat(min(max(1, factor), Self.maxZoom))
            if let dev = self.device { Self.applyZoom(dev, self.zoom) }
        }
    }

    private static func applyZoom(_ dev: AVCaptureDevice, _ z: CGFloat) {
        let f = min(max(dev.minAvailableVideoZoomFactor, z), dev.maxAvailableVideoZoomFactor)
        do {
            try dev.lockForConfiguration()
            dev.videoZoomFactor = f
            dev.unlockForConfiguration()
        } catch {}
    }

    private static func setFrameRate(_ dev: AVCaptureDevice, fps: Int32) {
        do {
            try dev.lockForConfiguration()
            dev.activeVideoMinFrameDuration = CMTime(value: 1, timescale: fps)
            dev.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: fps)
            dev.unlockForConfiguration()
        } catch {}
    }

    // MARK: - モザイクの目安表示（オーナーの判断 2026-12-04。spec 7.2）

    /// 横のマス目の数。0 なら作らない。メインスレッドから設定する。
    var previewColumns = 0
    /// 小さく縮めた画像を渡す（画面で拡大して、ぼかさずに表示するとモザイクになる）
    var onPreview: ((CGImage) -> Void)?
    private var previewCounter = 0
    private let previewContext = CIContext(options: [.cacheIntermediates: false])

    private func makePreviewIfNeeded(_ image: CIImage) {
        let cols = previewColumns
        guard cols > 0, let deliver = onPreview else { return }
        previewCounter += 1
        guard previewCounter % 3 == 0 else { return }   // 15fps の3コマに1回（約5fps）
        let s = CGFloat(cols) / image.extent.width
        let small = image
            .transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: s, y: s))
        let rect = small.extent.integral
        guard rect.width >= 1, rect.height >= 1,
              let cg = previewContext.createCGImage(small, from: rect) else { return }
        deliver(cg)
    }

    private static let copyContext = CIContext(options: [.cacheIntermediates: false])

    /// CIImage をメモリ上の画像にしておく（元のピクセルバッファを早く返すため）
    private static func copy(_ image: CIImage) -> CIImage {
        guard let cg = copyContext.createCGImage(image, from: image.extent) else { return image }
        return CIImage(cgImage: cg)
    }

    // MARK: - 背面ライト（spec 9.3）

    /// pattern: (点灯秒, 消灯秒) の並び
    func flashTorch(_ pattern: [(Double, Double)]) {
        guard let dev = device, dev.hasTorch else { return }
        let total = pattern.reduce(0) { $0 + $1.0 + $1.1 } + 0.3
        queue.async { self.torchBusyUntil = Date().addingTimeInterval(total) }
        DispatchQueue.global(qos: .userInitiated).async {
            for (on, off) in pattern {
                Self.setTorch(dev, on: true)
                Thread.sleep(forTimeInterval: on)
                Self.setTorch(dev, on: false)
                Thread.sleep(forTimeInterval: off)
            }
        }
    }

    private static func setTorch(_ dev: AVCaptureDevice, on: Bool) {
        do {
            try dev.lockForConfiguration()
            if on { try dev.setTorchModeOn(level: 1.0) } else { dev.torchMode = .off }
            dev.unlockForConfiguration()
        } catch {}
    }
}
