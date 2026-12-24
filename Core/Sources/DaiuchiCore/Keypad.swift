// テンキーのキーの解釈（design/keypad-input.md 3章・5.2節）
// キーの番号（USB HID の Usage）を受け取り、場の情報（PublicInput）や操作に直す。
// UIKit に依存しないので、Windows・Linux でも単体試験できる。

/// キーの働き
public enum KeyAction: String, Sendable, Codable, CaseIterable {
    case d0 = "0", d1 = "1", d2 = "2", d3 = "3", d4 = "4", d5 = "5", d6 = "6", d7 = "7", d8 = "8", d9 = "9"
    case man, pin, sou, honor
    /// 読み返し・確定（Enter）
    case enter
    /// 取り消し（BS）
    case undo
    /// モードの切り替え（Tab）
    case mode
    /// 直前の指示をもう一度（=）
    case repeatLast
    /// 捨て牌のモードに戻る（.）
    case home

    public var digit: Int? { Int(rawValue) }

    /// 登録の画面で案内する名前
    public var title: String {
        switch self {
        case .man: return "萬子"
        case .pin: return "筒子"
        case .sou: return "索子"
        case .honor: return "字牌"
        case .enter: return "確定・読み返し"
        case .undo: return "取り消し"
        case .mode: return "モードの切り替え"
        case .repeatLast: return "指示をもう一度"
        case .home: return "捨て牌のモードに戻る"
        default: return rawValue
        }
    }

    /// 登録の画面で順に聞く働き（数字はテンキーの数字キーのまま）
    public static let registrable: [KeyAction] = [.man, .pin, .sou, .honor, .enter, .undo, .mode, .repeatLast, .home]

    static func digit(_ n: Int) -> KeyAction { KeyAction(rawValue: String(n))! }
}

/// キーの番号 → 働き
public struct KeyMap: Sendable, Codable, Equatable {
    public var actions: [Int: KeyAction]

    public init(actions: [Int: KeyAction]) {
        self.actions = actions
    }

    /// 初期の割り当て（IC-KP08 など、ふつうのテンキー。3章）
    public static let standard: KeyMap = {
        var a: [Int: KeyAction] = [:]
        for n in 1...9 {
            a[0x58 + n] = .digit(n)     // テンキーの 1〜9（0x59〜0x61）
            a[0x1D + n] = .digit(n)     // 文字の列の 1〜9（0x1E〜0x26）
        }
        a[0x62] = .d0
        a[0x27] = .d0
        a[0x38] = .man      // 文字の列の /（ふつうのキーボード用）
        a[0x2D] = .sou      // 文字の列の -
        a[0x54] = .man      // テンキーの /
        a[0x55] = .pin      // テンキーの *
        a[0x56] = .sou      // テンキーの -
        a[0x57] = .honor    // テンキーの +
        a[0x58] = .enter    // テンキーの Enter
        a[0x28] = .enter    // Return
        a[0x2A] = .undo     // Backspace
        a[0x2B] = .mode     // Tab
        a[0x67] = .repeatLast   // テンキーの =
        a[0x2E] = .repeatLast   // =
        a[0x29] = .repeatLast   // Esc（IC-KP08 Pro には = がないため）
        a[0x63] = .home     // テンキーの .
        return KeyMap(actions: a)
    }()

    /// Num Lock が切れたテンキーが送るキー → 数字・点（3.4節）
    static let numLockOff: [Int: KeyAction] = [
        0x4D: .d1, 0x51: .d2, 0x4E: .d3,   // End ↓ PageDown
        0x50: .d4, 0x4F: .d6,              // ← →
        0x4A: .d7, 0x52: .d8, 0x4B: .d9,   // Home ↑ PageUp
        0x49: .d0, 0x4C: .home,            // Insert Delete
    ]

    /// 働きを1つのキーに割り当てる（同じ働きの前のキーは外す。数字は文字の列のキーも残す）
    public mutating func assign(_ action: KeyAction, to key: Int) {
        if action.digit == nil {
            for (k, v) in actions where v == action { actions[k] = nil }
        }
        actions[key] = action
    }
}

/// テンキーの入力のモード（3.3節）
public enum KeypadMode: String, Sendable, Codable, CaseIterable {
    case discard, call, riichi, seat, dora, bakaze, jikaze, score, round

    public var title: String {
        switch self {
        case .discard: return "捨て牌"
        case .call: return "鳴き"
        case .riichi: return "リーチ"
        case .seat: return "席の直し"
        case .dora: return "ドラ"
        case .bakaze: return "場風"
        case .jikaze: return "自風"
        case .score: return "点数"
        case .round: return "局"
        }
    }

    /// Tab で回る順。牌効率モードでは河・ドラ・風を使わないので、捨て牌（ロンの判定）と局だけ
    public static func cycle(_ play: PlayMode) -> [KeypadMode] {
        play == .smart ? allCases : [.discard, .round]
    }
}

/// 解釈の結果
public enum KeypadOutput: Sendable, Equatable {
    /// 場の情報を記録する
    case input(PublicInput)
    /// 直前の記録を取り消す
    case undo
    /// 直前の指示をもう一度
    case repeatLast
    /// 直前の入力を読み返す
    case readback
    /// 新しい局を始める
    case newRound
    /// モードが変わった
    case mode(KeypadMode)
    /// 途中の入力（読み上げ・表示用の短い文）
    case pending(String)
    /// 受け付けなかった
    case error(KeypadError)
    /// Num Lock が切れている（最初の1回だけ知らせる）
    case numLockOff
}

public enum KeypadError: Sendable, Equatable {
    /// 数字の前に種類のキーを押した
    case suitWithoutNumber
    /// ありえない牌（8字・0字など）
    case impossibleTile
    /// 席（1〜3）が要る
    case seatNeeded
    /// このモードでは使えないキー
    case notInThisMode
    /// 数字を押してから時間がたった
    case timeout
}

/// テンキーの解釈（状態を持つ）
public struct KeypadInterpreter: Sendable {
    public var keyMap: KeyMap
    public private(set) var mode: KeypadMode = .discard
    public private(set) var pendingDigit: Int?
    private var pendingTime = 0.0
    private var callSeat: Seat?
    private var callTiles: [Tile] = []
    private var scorePlayer: Int?
    private var scoreDigits = ""
    private var roundDigits: [Int] = []
    /// 直前に捨て牌を入れた種類のキー（続けて同じキーでツモ切り）
    private var lastDiscardSuit: KeyAction?
    private var warnedNumLock = false

    /// 数字を押してから種類のキーを待つ秒数
    public static let digitTimeout = 5.0

    public init(keyMap: KeyMap = .standard) {
        self.keyMap = keyMap
    }

    /// 表示用：途中の入力
    public var pendingText: String {
        switch mode {
        case .call:
            let who = callSeat.map { $0.name } ?? "席？"
            return "鳴き \(who) " + callTiles.map(Phrase.displayName).joined() + (pendingDigit.map { " \($0)" } ?? "")
        case .score:
            let who = scorePlayer.map { ["自分", "下家", "対面", "上家"][$0] } ?? "誰？"
            return "点数 \(who) \(scoreDigits.isEmpty ? "" : scoreDigits + "00")"
        case .round:
            let names = ["局", "本場", "供託"]
            return roundDigits.enumerated().map { "\($0.element)\(names[$0.offset])" }.joined(separator: " ")
        default:
            return pendingDigit.map(String.init) ?? ""
        }
    }

    /// キーを1つ受け取る
    /// - Parameters:
    ///   - key: キーの番号（USB HID の Usage）
    ///   - time: 押した時刻（秒。単調に増えればよい）
    ///   - play: 判断のモード（Tab で回るモードが変わる）
    public mutating func press(_ key: Int, time: Double, play: PlayMode) -> [KeypadOutput] {
        var out: [KeypadOutput] = []
        var action = keyMap.actions[key]
        if action == nil, let a = KeyMap.numLockOff[key] {
            action = a
            if !warnedNumLock {
                warnedNumLock = true
                out.append(.numLockOff)
            }
        }
        guard let action else { return out }   // 電卓キーなど、知らないキーは無視する

        if pendingDigit != nil, time - pendingTime > Self.digitTimeout {
            pendingDigit = nil
            out.append(.error(.timeout))
        }
        if !KeypadMode.cycle(play).contains(mode) { resetMode() }

        switch action {
        case .mode:
            let cycle = KeypadMode.cycle(play)
            let i = cycle.firstIndex(of: mode) ?? 0
            setMode(cycle[(i + 1) % cycle.count])
            out.append(.mode(mode))

        case .home:
            setMode(.discard)
            out.append(.mode(.discard))

        case .repeatLast:
            out.append(.repeatLast)

        case .undo:
            if pendingDigit != nil {
                pendingDigit = nil
                out.append(.pending(pendingText))
            } else if mode == .call, !callTiles.isEmpty {
                callTiles.removeLast()
                out.append(.pending(pendingText))
            } else if mode == .score, !scoreDigits.isEmpty {
                scoreDigits.removeLast()
                out.append(.pending(pendingText))
            } else if mode == .round, !roundDigits.isEmpty {
                roundDigits.removeLast()
                out.append(.pending(pendingText))
            } else {
                out.append(.undo)
            }

        case .enter:
            out += enter()

        case .man, .pin, .sou, .honor:
            out += suit(action)

        default:
            lastDiscardSuit = nil
            out += digit(action.digit!, time: time)
        }
        return out
    }

    // MARK: - 中身

    private mutating func setMode(_ m: KeypadMode) {
        mode = m
        pendingDigit = nil
        callSeat = nil
        callTiles = []
        scorePlayer = nil
        scoreDigits = ""
        roundDigits = []
        lastDiscardSuit = nil
    }

    private mutating func resetMode() { setMode(.discard) }

    private mutating func enter() -> [KeypadOutput] {
        switch mode {
        case .call:
            guard let seat = callSeat else { return [.error(.seatNeeded)] }
            let tiles = callTiles
            resetMode()
            return [.input(.call(seat, exposed: tiles)), .mode(.discard)]
        case .score:
            guard let p = scorePlayer, let v = Int(scoreDigits) else { return [.error(.seatNeeded)] }
            resetMode()
            return [.input(.score(player: p, points: v * 100)), .mode(.discard)]
        case .round:
            // 数字なし：新しい局だけ。数字あり（局・本場・供託の順に1桁ずつ）：新しい局と、その局の情報
            let d = roundDigits
            resetMode()
            guard let kyoku = d.first else { return [.newRound, .mode(.discard)] }
            guard (1...4).contains(kyoku) else { return [.error(.impossibleTile)] }
            let info = PublicInput.roundInfo(kyoku: kyoku, honba: d.count > 1 ? d[1] : 0, kyotaku: d.count > 2 ? d[2] : 0)
            return [.newRound, .input(info), .mode(.discard)]
        default:
            return [.readback]
        }
    }

    private mutating func digit(_ d: Int, time: Double) -> [KeypadOutput] {
        switch mode {
        case .riichi, .seat:
            guard let seat = Seat(rawValue: d) else { return [.error(.seatNeeded)] }
            let input: PublicInput = mode == .riichi ? .riichi(seat) : .fixLastSeat(seat)
            resetMode()
            return [.input(input), .mode(.discard)]
        case .call where callSeat == nil:
            guard let seat = Seat(rawValue: d) else { return [.error(.seatNeeded)] }
            callSeat = seat
            return [.pending(pendingText)]
        case .score:
            if scorePlayer == nil {
                guard (0...3).contains(d) else { return [.error(.seatNeeded)] }
                scorePlayer = d
            } else if scoreDigits.count < 4 {
                scoreDigits.append(String(d))
            }
            return [.pending(pendingText)]
        case .round:
            guard roundDigits.count < 3 else { return [.error(.notInThisMode)] }
            if roundDigits.isEmpty && !(1...4).contains(d) { return [.error(.notInThisMode)] }
            roundDigits.append(d)
            return [.pending(pendingText)]
        default:
            pendingDigit = d   // 続けて押したら後の数字にする
            pendingTime = time
            return [.pending(pendingText)]
        }
    }

    private mutating func suit(_ a: KeyAction) -> [KeypadOutput] {
        guard let d = pendingDigit else {
            // 捨て牌の直後に同じ種類のキーをもう一度：その捨て牌はツモ切り
            if mode == .discard, lastDiscardSuit == a {
                lastDiscardSuit = nil
                return [.input(.tsumogiri)]
            }
            return [.error(.suitWithoutNumber)]
        }
        pendingDigit = nil
        guard let tile = Self.tile(digit: d, suit: a) else { return [.error(.impossibleTile)] }
        switch mode {
        case .discard:
            lastDiscardSuit = a
            return [.input(.discard(tile, seat: nil))]
        case .call:
            callTiles.append(tile)
            return [.pending(pendingText)]
        case .dora, .bakaze, .jikaze:
            let input: PublicInput = mode == .dora ? (tile.isRed ? .redDora(tile.kind) : .dora(tile.kind))
                : mode == .bakaze ? .bakaze(tile.kind) : .jikaze(tile.kind)
            resetMode()
            return [.input(input), .mode(.discard)]
        default:
            return [.error(.notInThisMode)]
        }
    }

    /// 数字と種類から牌を作る。0 は赤五。字牌は 1〜7（東南西北白發中）
    public static func tile(digit d: Int, suit: KeyAction) -> Tile? {
        let base: Int
        switch suit {
        case .man: base = 0
        case .pin: base = 9
        case .sou: base = 18
        case .honor:
            guard (1...7).contains(d) else { return nil }
            return Tile(TileKind(index: 27 + d - 1)!)
        default: return nil
        }
        if d == 0 { return Tile(TileKind(index: base + 4)!, red: true) }
        guard (1...9).contains(d) else { return nil }
        return Tile(TileKind(index: base + d - 1)!)
    }
}
