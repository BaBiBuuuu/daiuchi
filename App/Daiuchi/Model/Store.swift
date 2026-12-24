import CoreGraphics
import DaiuchiCore
import Foundation

/// 設定（spec 10.3節、UR-774）。次回の起動でも残す。
struct AppSettings: Codable, Equatable {
    var autoRiichi = true
    var speechRate = 0.9
    var torchSignal = true
    var selectedModelID: String? = nil
    /// 前回の起動までに見た同梱のモデル（名前と日付）。新しい同梱のモデルが入ったら、一度だけそちらに切り替える
    var bundledModelSeen: String? = nil
    /// 検出の自信度の下限（デバッグで調整）
    var detThreshold = 0.35
    /// 撮影の目安として、カメラの映像をモザイクで背景に出す
    var mosaicPreview = true
    /// モザイクの横のマス目の数（多いほど細かい。牌の絵柄が読めない粗さにしておく）
    var mosaicColumns = 40
    /// 自動モード（カメラが常に見る）か、予備モード（音量ボタンで撮る）か。spec 10.3：初期値は自動
    var autoMode = true
    /// 自動モードの手牌の領域（画面の左上を原点とした 0〜1。spec 6.1）
    var roiX = 0.05, roiY = 0.35, roiW = 0.9, roiH = 0.4
    /// カメラのズーム倍率（1〜6）
    var zoom = 1.0
    /// 判断のモード：牌効率（河・ドラ・風は見ない）か、スマート（テンキーで入れた場の情報を使う）
    var playMode: PlayMode = .efficiency
    /// テンキーで場の情報を入れる
    var keypadEnabled = true
    /// テンキーの入力の読み返し
    var keypadReadback: KeypadReadback = .speak
    /// テンキーのキーの割り当て
    var keyMap: KeyMap = .standard

    var roi: CGRect {
        get { CGRect(x: roiX, y: roiY, width: roiW, height: roiH) }
        set { roiX = newValue.minX; roiY = newValue.minY; roiW = newValue.width; roiH = newValue.height }
    }

    init() {}

    /// 項目が足りない古い設定ファイルでも、ある項目だけ読む
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        autoRiichi = try c.decodeIfPresent(Bool.self, forKey: .autoRiichi) ?? d.autoRiichi
        speechRate = try c.decodeIfPresent(Double.self, forKey: .speechRate) ?? d.speechRate
        torchSignal = try c.decodeIfPresent(Bool.self, forKey: .torchSignal) ?? d.torchSignal
        selectedModelID = try c.decodeIfPresent(String.self, forKey: .selectedModelID)
        bundledModelSeen = try c.decodeIfPresent(String.self, forKey: .bundledModelSeen)
        detThreshold = try c.decodeIfPresent(Double.self, forKey: .detThreshold) ?? d.detThreshold
        mosaicPreview = try c.decodeIfPresent(Bool.self, forKey: .mosaicPreview) ?? d.mosaicPreview
        mosaicColumns = try c.decodeIfPresent(Int.self, forKey: .mosaicColumns) ?? d.mosaicColumns
        autoMode = try c.decodeIfPresent(Bool.self, forKey: .autoMode) ?? d.autoMode
        roiX = try c.decodeIfPresent(Double.self, forKey: .roiX) ?? d.roiX
        roiY = try c.decodeIfPresent(Double.self, forKey: .roiY) ?? d.roiY
        roiW = try c.decodeIfPresent(Double.self, forKey: .roiW) ?? d.roiW
        roiH = try c.decodeIfPresent(Double.self, forKey: .roiH) ?? d.roiH
        zoom = try c.decodeIfPresent(Double.self, forKey: .zoom) ?? d.zoom
        playMode = (try? c.decodeIfPresent(PlayMode.self, forKey: .playMode)) ?? d.playMode
        keypadEnabled = try c.decodeIfPresent(Bool.self, forKey: .keypadEnabled) ?? d.keypadEnabled
        keypadReadback = (try? c.decodeIfPresent(KeypadReadback.self, forKey: .keypadReadback)) ?? d.keypadReadback
        keyMap = (try? c.decodeIfPresent(KeyMap.self, forKey: .keyMap)) ?? d.keyMap
    }
}

/// テンキーの入力を受け付けたときの知らせ方
enum KeypadReadback: String, Codable, CaseIterable {
    case speak, beep, none

    var title: String {
        switch self {
        case .speak: return "読み返す"
        case .beep: return "短い音だけ"
        case .none: return "なし"
        }
    }
}

/// 保存（spec 10.1節・10.4節、UR-753）。書類フォルダの中に JSON で置く。
enum Store {
    private static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private static var stateURL: URL { docs.appendingPathComponent("state.json") }
    private static var settingsURL: URL { docs.appendingPathComponent("settings.json") }
    private static var logDir: URL { docs.appendingPathComponent("Kifu", isDirectory: true) }

    static func loadState() -> GameState? { load(GameState.self, from: stateURL) }
    static func saveState(_ s: GameState) { save(s, to: stateURL) }
    static func loadSettings() -> AppSettings { load(AppSettings.self, from: settingsURL) ?? AppSettings() }
    static func saveSettings(_ s: AppSettings) { save(s, to: settingsURL) }

    private static func load<T: Decodable>(_ t: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func save<T: Encodable>(_ v: T, to url: URL) {
        guard let data = try? JSONEncoder().encode(v) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// 牌譜（1行に1つの出来事。UR-805）。日ごとのファイルに追記する。
    static func appendLog(_ entry: [String: String]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let url = logDir.appendingPathComponent("\(day).jsonl")
        var e = entry
        e["time"] = ISO8601DateFormatter().string(from: Date())
        guard var data = try? JSONSerialization.data(withJSONObject: e, options: [.sortedKeys]) else { return }
        data.append(0x0A)
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: url, options: [.completeFileProtection])
        }
    }
}
