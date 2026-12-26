import CoreImage
import ImageIO
import DaiuchiCore
import SwiftUI

/// 進行役（architecture.md 5.4節）。局の状態を持つのはここだけ。
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var state: GameState
    @Published var settings: AppSettings {
        didSet {
            Store.saveSettings(settings)
            applySettings()
        }
    }
    @Published private(set) var models: [InstalledModel] = []
    @Published private(set) var modelError: String?
    /// 認識モデルを裏で読み込んでいるあいだ true
    @Published private(set) var modelLoading = false
    @Published private(set) var cameraError: String?
    @Published private(set) var busy = false
    /// デバッグ用：直前の撮影の認識結果と画像
    @Published private(set) var lastFrames: [FrameRecognition] = []
    @Published private(set) var lastImage: CIImage?
    @Published private(set) var lastTotalMs: Double = 0
    @Published private(set) var eventLog: [String] = []
    /// モザイクの目安表示（縮めた画像。画面で拡大して表示する）
    @Published private(set) var preview: CGImage?
    /// いまのズーム倍率（ピンチ中も含む）
    @Published private(set) var zoom: Double = 1
    /// 自動モードの解析の状態（デバッグ用）
    @Published private(set) var autoStatus = AutoStatus()
    /// 手牌の領域を決めているあいだは、映像をモザイクにせず細かく出す（手牌を並べる前だけ使う。spec 6.1）
    @Published var regionSetupActive = false {
        didSet { applySettings() }
    }
    /// デバッグ表示：対局画面に、読み取った牌を常に出す（本人確認のあとデバッグ画面で入れる。起動し直すと切れる）
    @Published var debugLive = false {
        didSet { auto.debugLive = debugLive }
    }
    /// テンキーの入力の状態（画面の表示用。公開の情報だけ）
    @Published private(set) var keypadMode: KeypadMode = .discard
    @Published private(set) var keypadPending = ""
    @Published private(set) var keypadLast = ""
    /// 最後に届いたキーの番号（デバッグ・UI の試験用）
    @Published private(set) var lastKeyCode = 0
    let keyboard = KeyboardMonitor()
    private var keypad = KeypadInterpreter()

    let announcer = Announcer()
    let capture = CaptureService()
    private var recognizer: TileRecognizer?
    private var history: [GameState] = []
    private let auto = AutoProcessor()
    private var repeatToken = 0
    private var modelLoadToken = 0
    private var lastAutoMode: Bool?
    private let recognitionQueue = DispatchQueue(label: "daiuchi.recognize", qos: .userInitiated)

    init() {
        _ = BundledBrain.shared   // スマートモードの AI があれば、起動のときに読んでおく
        state = Store.loadState() ?? GameState()
        settings = Store.loadSettings()
        models = ModelStore.list()
        let cap = capture
        announcer.onTorch = { pattern in cap.flashTorch(pattern) }
        cap.onPreview = { [weak self] image in
            Task { @MainActor in self?.preview = image }
        }
        auto.capture = cap
        auto.onStatus = { [weak self] st in
            Task { @MainActor in self?.autoStatus = st }
        }
        auto.onOutput = { [weak self] out in
            Task { @MainActor in self?.handleAuto(out) }
        }
        keyboard.onChange = { [weak self] connected in
            guard let self, self.settings.keypadEnabled else { return }
            if connected {
                self.announcer.speakInfo("テンキーがつながりました")
            } else {
                self.announcer.beep(.error)
                self.announcer.speakInfo("テンキーが切れました")
            }
            self.log(connected ? "テンキーがつながった" : "テンキーが切れた")
        }
        applySettings()
        loadRecognizer()
        #if DEBUG
        // UI の試験用：デバッグ表示を入れた状態で起動する（本人確認はシミュレータでできないため）
        if ProcessInfo.processInfo.arguments.contains("-uiTestDebugLive") { debugLive = true }
        // UI の試験用：シミュレータの試験では Backspace・Return が届かないので、取り消しを U、確定を E にも割り当てる
        if ProcessInfo.processInfo.arguments.contains("-uiTestKeys") {
            keypad.keyMap.assign(.undo, to: 0x18)
            keypad.keyMap.assign(.enter, to: 0x08)
        }
        #endif
    }

    var activeModel: InstalledModel? { recognizer?.model }
    var hasRecognizer: Bool { recognizer != nil }

    private var engine: Engine { Engine.make(EngineSettings(autoRiichi: settings.autoRiichi, mode: settings.playMode),
                                              brain: BundledBrain.shared) }

    private func applySettings() {
        announcer.speechRate = settings.speechRate
        announcer.torchEnabled = settings.torchSignal
        recognizer?.detThreshold = Float(settings.detThreshold)
        keypad.keyMap = settings.keyMap
        if regionSetupActive {
            capture.previewColumns = 640
        } else {
            capture.previewColumns = settings.mosaicPreview ? max(8, settings.mosaicColumns) : 0
            if !settings.mosaicPreview { preview = nil }
        }
        auto.roi = settings.roi
        zoom = settings.zoom
        capture.setZoom(settings.zoom)
        if lastAutoMode != settings.autoMode {
            let wasAuto = lastAutoMode ?? false
            lastAutoMode = settings.autoMode
            // 自動モードも 1080p にする（4K から大きく縮めると見落としが増えるため。手牌が小さければズームする）
            capture.setHighResolution(false)
            if settings.autoMode {
                auto.start()
            } else {
                auto.stop()
                if wasAuto { finishPendingDiscardForFallback() }
            }
        }
    }

    /// 自動モードから予備モードに切り替えたとき、指示した打牌が済んだものとして扱う（spec 7.3）
    private func finishPendingDiscardForFallback() {
        guard state.phase == .waitingDiscard, let p = state.pendingDiscard,
              state.hand.indices.contains(p.index) else { return }
        var rest = state.hand
        rest.remove(at: p.index)
        dispatch(.autoStable(rest), note: "予備モードへ切り替え（指示した打牌を済んだものとする）")
    }

    // MARK: - 自動モード

    private func handleAuto(_ out: TrackerOutput) {
        guard settings.autoMode else { return }
        switch out {
        case let .stable(tiles):
            dispatch(.autoStable(tiles), note: "自動：確定 \(tiles.count)枚")
        case let .unreadable(count):
            dispatch(.autoUnreadable, note: "自動：読めない（\(count)枚）")
        }
    }

    /// 指示のあと8秒たっても捨てられなければ、同じ指示をもう一度言う（最大2回。spec 6.5）
    private func scheduleRepeatIfNeeded(_ effects: [GameEffect]) {
        repeatToken += 1
        guard settings.autoMode, state.phase == .waitingDiscard,
              effects.contains(where: { if case .announce(.discard) = $0 { return true } else { return false } })
        else { return }
        let token = repeatToken
        Task { @MainActor in
            for _ in 0..<2 {
                try? await Task.sleep(for: .seconds(8))
                guard token == repeatToken, state.phase == .waitingDiscard, let i = state.lastInstruction else { return }
                announcer.announce(i)
                log("聞き直し（8秒）")
            }
        }
    }

    // MARK: - カメラ

    func startCamera() async {
        guard await CaptureService.requestAccess() else {
            cameraError = "カメラの使用が許可されていません。「設定」アプリで許可してください。"
            return
        }
        do {
            try capture.configure()
            // 設定した解像度を、カメラを用意したあとで当てる
            capture.setHighResolution(false)
            capture.start()
            cameraError = nil
        } catch {
            cameraError = error.localizedDescription
        }
    }

    // MARK: - 認識モデル

    /// 読み込みは裏で行い、画面を先に出す。入れた直後の初回は端末向けの準備で時間がかかり、
    /// 起動の途中で待つと、応答がないとみなされて iOS に止められることがある（2026-12-27 の試験で起きた）。
    func loadRecognizer() {
        modelLoadToken += 1
        let token = modelLoadToken
        models = ModelStore.list()
        // 新しい同梱のモデルが入っていたら、一度だけそちらに切り替える（その後は選んだものを使う）
        if let b = models.first(where: \.isBundled) {
            let key = "\(b.manifest.name)|\(b.manifest.obtained)"
            if settings.bundledModelSeen != key {
                settings.bundledModelSeen = key
                settings.selectedModelID = b.id
            }
        }
        let pick = models.first { $0.id == settings.selectedModelID } ?? models.first(where: \.isBundled) ?? models.last
        guard let m = pick else {
            recognizer = nil
            auto.recognizer = nil
            modelError = nil
            modelLoading = false
            return
        }
        modelLoading = true
        recognitionQueue.async { [weak self] in
            let result = Result { try TileRecognizer(model: m) }
            Task { @MainActor in self?.finishLoading(result, m, token) }
        }
    }

    private func finishLoading(_ result: Result<TileRecognizer, Error>, _ m: InstalledModel, _ token: Int) {
        guard token == modelLoadToken else { return }   // 待つあいだに別のモデルが選ばれた
        modelLoading = false
        switch result {
        case let .success(r):
            r.detThreshold = Float(settings.detThreshold)
            recognizer = r
            auto.recognizer = r
            modelError = nil
            if settings.selectedModelID != m.id { settings.selectedModelID = m.id }
        case let .failure(error):
            recognizer = nil
            auto.recognizer = nil
            modelError = "モデルを読み込めません：\(error.localizedDescription)"
        }
    }

    func importModel(from url: URL) async {
        do {
            let m = try await ModelStore.importFolder(url)
            settings.selectedModelID = m.id
            loadRecognizer()
            log("モデルを読み込み：\(m.title)")
        } catch {
            modelError = "読み込みに失敗：\(error.localizedDescription)"
        }
    }

    func selectModel(_ m: InstalledModel) {
        settings.selectedModelID = m.id
        loadRecognizer()
    }

    func deleteModel(_ m: InstalledModel) {
        try? ModelStore.delete(m)
        if settings.selectedModelID == m.id { settings.selectedModelID = nil }
        loadRecognizer()
    }

    // MARK: - 出来事

    private func dispatch(_ e: GameEvent, note: String) {
        let before = state
        var s = state
        let effects = GameReducer.reduce(&s, e, engine: engine)
        if s != before {
            history.append(before)
            if history.count > 40 { history.removeFirst() }
        }
        state = s
        Store.saveState(s)
        for f in effects {
            switch f {
            case let .announce(i):
                announcer.announce(i)
            case let .publicAccepted(input, seat):
                keypadLast = KeypadPhrase.accepted(input, seat: seat)
                readback(keypadLast)
            case let .publicRejected(e):
                announcer.beep(.error)
                announcer.speakInfo(KeypadPhrase.rejected(e))
            case let .publicUndone(input):
                keypadLast = KeypadPhrase.undone(input)
                readback(keypadLast)
            }
        }
        if !effects.isEmpty || s.phase != before.phase { scheduleRepeatIfNeeded(effects) }
        var entry = ["event": note, "phase": s.phase.rawValue, "hand": TileNotation.format(s.hand)]
        if case let .announce(i)? = effects.first, let text = Phrase.spoken(i) { entry["said"] = text }
        Store.appendLog(entry)
        let said = effects.map { (f: GameEffect) -> String in
            switch f {
            case let .announce(i): return Phrase.spoken(i) ?? "（効果音）"
            case let .publicAccepted(input, seat): return "記録：" + KeypadPhrase.accepted(input, seat: seat)
            case let .publicRejected(e): return "受け付けない：" + KeypadPhrase.rejected(e)
            case let .publicUndone(input): return KeypadPhrase.undone(input)
            }
        }.joined(separator: " / ")
        log("\(note) → \(said)")
    }

    private func log(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        eventLog.insert("\(f.string(from: Date())) \(s)", at: 0)
        if eventLog.count > 60 { eventLog.removeLast() }
    }

    /// 音量ボタン：撮影して読み取る（予備モード。spec 7.2）
    func shutter() {
        // 自動モードでは、音量ボタンは「もう一度言って」（画面を見ずにできる）
        if settings.autoMode {
            repeatLast()
            return
        }
        guard !busy else { return }
        guard state.phase != .finished else {
            announcer.speak("局が終わっています。新しい局を始めてください")
            return
        }
        guard let rec = recognizer else {
            announcer.announce(.notReady)
            return
        }
        busy = true
        let t0 = CFAbsoluteTimeGetCurrent()
        let queue = recognitionQueue
        capture.grabFrames(count: 3) { [weak self] frames in
            queue.async {
                var results: [FrameRecognition] = []
                for f in frames {
                    if let r = try? rec.recognize(f) { results.append(r) }
                }
                let outcome = FrameVote.vote(results)
                let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                Task { @MainActor in
                    self?.finishCapture(outcome, results, frames.last, ms: ms)
                }
            }
        }
    }

    private func finishCapture(_ outcome: FrameVote.Outcome, _ results: [FrameRecognition], _ image: CIImage?, ms: Double) {
        busy = false
        lastFrames = results
        lastImage = image
        lastTotalMs = ms
        switch outcome {
        case let .tiles(t):
            dispatch(.fallbackCapture(t), note: "撮影 \(t.count)枚")
        case let .count(n):
            dispatch(.captureFailed, note: "撮影 \(n)枚（読み取りが割れた）")
        case .unreadable:
            dispatch(.captureFailed, note: "撮影（読み取れない）")
        }
    }

    /// 直前に撮ったコマと認識の結果を、書類フォルダの Captures/ に保存する（「ファイル」アプリから取り出せる）。
    /// 読み違えた写真を集めて、原因の調査やモデルの学習（spec 5.2 の 2.）に使う。
    @discardableResult
    func saveLastCapture() -> String {
        guard let img = lastImage else { return "保存できるコマがありません" }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let dir = docs.appendingPathComponent("Captures", isDirectory: true)
        let stem = f.string(from: Date())
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ctx = CIContext()
            guard let jpg = ctx.jpegRepresentation(of: img, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                   options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92])
            else { return "画像にできませんでした" }
            try jpg.write(to: dir.appendingPathComponent("\(stem).jpg"))
            let info: [String: Any] = [
                "model": activeModel?.id ?? "",
                "mode": settings.autoMode ? "auto" : "fallback",
                "zoom": settings.zoom,
                "frames": lastFrames.map { fr in
                    [
                        "imageSize": [fr.imageSize.width, fr.imageSize.height],
                        "raw": fr.rawInfo,
                        "tiles": fr.tiles.map { t in
                            ["label": t.label, "score": t.labelScore, "det": t.detScore,
                             "box": [t.box.minX, t.box.minY, t.box.width, t.box.height]] as [String: Any]
                        },
                    ] as [String: Any]
                },
            ]
            let json = try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys])
            try json.write(to: dir.appendingPathComponent("\(stem).json"))
            log("コマを保存：Captures/\(stem).jpg")
            return "保存しました：Captures/\(stem).jpg"
        } catch {
            return "保存に失敗：\(error.localizedDescription)"
        }
    }

    /// ズームを変える。commit が true なら設定に保存する（ピンチの途中は保存しない）
    func setZoom(_ z: Double, commit: Bool) {
        let c = min(max(1, z), CaptureService.maxZoom)
        zoom = c
        capture.setZoom(c)
        if commit && settings.zoom != c { settings.zoom = c }
    }

    /// デバッグ：いまのコマで認識だけを試す（局の状態は変えない）。
    /// 自動モードでは手牌の領域を切り出して、予備モードではコマ全体で読む。
    func testRecognition() {
        guard !busy, let rec = recognizer else {
            modelError = recognizer == nil ? (modelLoading ? "認識モデルを準備しています" : "認識モデルが読み込まれていません") : modelError
            return
        }
        busy = true
        let auto = settings.autoMode, roi = settings.roi
        let queue = recognitionQueue
        let t0 = CFAbsoluteTimeGetCurrent()
        capture.grabFrames(count: 1, skip: 0) { [weak self] frames in
            queue.async {
                var img: CIImage?
                var results: [FrameRecognition] = []
                var errorText: String?
                if let f = frames.first {
                    if auto {
                        // 自動モードと同じ読み方：手牌の領域を含む 16:9 の範囲で検出し、領域の中の牌を分類する
                        let t1 = CFAbsoluteTimeGetCurrent()
                        let found = AutoProcessor.detectInROI(rec, f, roi)
                        let t2 = CFAbsoluteTimeGetCurrent()
                        let tiles = (try? rec.classifyTiles(found.regionImage, found.boxes)) ?? []
                        img = found.regionImage
                        results.append(FrameRecognition(imageSize: found.regionImage.extent.size, tiles: tiles,
                                                        detectMs: (t2 - t1) * 1000,
                                                        classifyMs: (CFAbsoluteTimeGetCurrent() - t2) * 1000,
                                                        rawInfo: rec.lastRawInfo + "・手牌の領域の中 \(found.boxes.count)個"))
                    } else {
                        img = f
                        do { results.append(try rec.recognize(f)) } catch { errorText = error.localizedDescription }
                    }
                }
                let ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000
                Task { @MainActor in
                    guard let self else { return }
                    self.busy = false
                    self.lastFrames = results
                    self.lastImage = img
                    self.lastTotalMs = ms
                    self.log("認識テスト：\(results.first?.tiles.count ?? 0)枚" + (errorText.map { "（エラー：\($0)）" } ?? ""))
                }
            }
        }
    }

    // MARK: - テンキー（design/keypad-input.md）

    /// テンキーのキーを1つ受け取る（キーの番号は USB HID の Usage）
    func keyPressed(_ code: Int) {
        lastKeyCode = code
        guard settings.keypadEnabled else { return }
        let outs = keypad.press(code, time: CACurrentMediaTime(), play: settings.playMode)
        for o in outs {
            switch o {
            case let .input(p):
                dispatch(.publicInput(p), note: "テンキー")
            case .undo:
                dispatch(.undoPublicInput, note: "テンキー：取り消し")
            case .repeatLast:
                repeatLast()
            case .readback:
                announcer.speakInfo(keypadLast.isEmpty ? "まだ入力がありません" : "直前、" + keypadLast)
            case .newRound:
                newRound()
            case let .mode(m):
                announcer.speakInfo(m.title + "モード")
            case .pending:
                if settings.keypadReadback != .none { announcer.beep(.tick) }
            case let .error(e):
                announcer.beep(.error)
                if let text = KeypadPhrase.keypadError(e) { announcer.speakInfo(text) }
            case .numLockOff:
                announcer.speakInfo("Num Lock が切れています。Num キーを押してください")
            }
        }
        keypadMode = keypad.mode
        keypadPending = keypad.pendingText
    }

    private func readback(_ text: String) {
        switch settings.keypadReadback {
        case .speak: announcer.speakInfo(text)
        case .beep: announcer.beep(.ok)
        case .none: break
        }
    }

    func opponentDiscard(_ k: TileKind) {
        dispatch(.opponentDiscard(k), note: "他家の捨て牌")
    }

    func newRound() {
        history.removeAll()
        auto.resetTracker()
        dispatch(.newRound(state.round), note: "新しい局")
    }

    func updateRound(_ r: RoundSettings) {
        dispatch(.updateRound(r), note: "局の設定")
    }

    func repeatLast() {
        dispatch(.repeatLast, note: "聞き直し")
    }

    func undo() {
        guard let prev = history.popLast() else {
            announcer.speak("戻せる手がありません")
            return
        }
        state = prev
        Store.saveState(prev)
        announcer.announce(.undone)
        log("一手戻す")
    }

    /// デバッグ：手牌を手で直す（UR-802）
    func replaceHand(_ text: String) -> Bool {
        guard let tiles = TileNotation.parseHand(text), tiles.count == 13 || tiles.count == 14 else { return false }
        dispatch(.replaceHand(tiles), note: "手牌を手で修正")
        return true
    }
}
