// 場の公開情報（テンキーで入れる。design/keypad-input.md）
// 捨て牌・鳴き・リーチ・ドラ・風・点数。カメラで読むのは自分の手牌だけで、これらは人が入れる。

/// 判断のモード（オーナーの判断 2026-12-10）
public enum PlayMode: String, Sendable, Codable, CaseIterable {
    /// 牌効率だけ（河・ドラ・風は見ない。試作 ver1 と同じ判断）
    case efficiency
    /// 河・ドラ・風・鳴き・リーチ・点数を使う
    case smart
}

/// 他家の席（自分から見て）。テンキーの 1〜3 に当たる
public enum Seat: Int, Sendable, Codable, CaseIterable {
    case shimocha = 1   // 下家（自分の次に打つ）
    case toimen = 2     // 対面
    case kamicha = 3    // 上家（自分の前に打つ）

    public var name: String {
        switch self {
        case .shimocha: return "下家"
        case .toimen: return "対面"
        case .kamicha: return "上家"
        }
    }

    /// 打つ順で次の席（上家の次は自分なので nil）
    public var next: Seat? { Seat(rawValue: rawValue + 1) }
}

/// 他家1人分の公開情報
public struct OpponentState: Sendable, Codable, Equatable {
    /// 捨て牌（捨てた順。鳴かれた牌も含む）
    public var discards: [Tile] = []
    /// 鳴かれた捨て牌の位置
    public var calledIndices: [Int] = []
    /// 鳴いてさらした牌（鳴いた捨て牌を除く）
    public var exposed: [Tile] = []
    /// 鳴いた回数
    public var callCount = 0
    /// リーチを宣言した捨て牌の位置（宣言していなければ nil）
    public var riichiIndex: Int?

    public init() {}

    public var isRiichi: Bool { riichiIndex != nil }
}

/// 場の公開情報（局ごと。点数だけは局をまたいで残す）
public struct PublicTable: Sendable, Codable, Equatable {
    /// 下家・対面・上家（Seat.rawValue - 1 の位置）
    public var opponents: [OpponentState] = [OpponentState(), OpponentState(), OpponentState()]
    /// 次に捨てる席の見込み（席を言わずに捨て牌を入れたときに使う）。自分の番なら nil
    public var nextSeat: Seat? = .shimocha
    /// 最後に入れた捨て牌の席
    public var lastDiscardSeat: Seat?
    /// 持ち点（自分・下家・対面・上家）。入れていなければ nil
    public var scores: [Int?] = [nil, nil, nil, nil]
    /// その局のできごとの並び（自分と他家の打牌・鳴き・カン）。AI（TableBrain）が場を読むのに使う
    public var timeline: [TableEvent] = []

    public init() {}

    public subscript(_ seat: Seat) -> OpponentState {
        get { opponents[seat.rawValue - 1] }
        set { opponents[seat.rawValue - 1] = newValue }
    }

    /// 他家の捨て牌とさらした牌（見えている牌）
    public var visibleKinds: [TileKind] {
        opponents.flatMap { $0.discards.map(\.kind) + $0.exposed.map(\.kind) }
    }

    /// 次の局へ：点数だけ残す
    public func nextRound() -> PublicTable {
        var t = PublicTable()
        t.scores = scores
        return t
    }
}

extension PublicTable {
    /// 古い保存ファイル（項目が足りない）でも読めるようにする
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        opponents = try c.decodeIfPresent([OpponentState].self, forKey: .opponents) ?? opponents
        nextSeat = try c.decodeIfPresent(Seat.self, forKey: .nextSeat)
        lastDiscardSeat = try c.decodeIfPresent(Seat.self, forKey: .lastDiscardSeat)
        scores = try c.decodeIfPresent([Int?].self, forKey: .scores) ?? scores
        timeline = try c.decodeIfPresent([TableEvent].self, forKey: .timeline) ?? []
    }
}

/// 局のできごと 1 つ。席は 0 が自分、1〜3 が下家・対面・上家（Seat.rawValue）
public enum TableEvent: Sendable, Codable, Equatable {
    /// 打牌。calledBy は鳴いた人の席
    case discard(seat: Int, tile: Tile, tsumogiri: Bool, riichi: Bool, calledBy: Int?)
    /// チー・ポン・大明槓：鳴いた席、鳴かれた席、鳴いた牌、さらした牌（鳴いた牌を除く）
    case call(seat: Int, from: Int, called: Tile, exposed: [Tile])
    /// 暗槓
    case closedKan(seat: Int, tiles: [Tile])
    /// 加槓（ポンに足した牌）
    case addedKan(seat: Int, tile: Tile)

    public var seat: Int {
        switch self {
        case let .discard(seat, _, _, _, _): return seat
        case let .call(seat, _, _, _): return seat
        case let .closedKan(seat, _): return seat
        case let .addedKan(seat, _): return seat
        }
    }
}

/// テンキーで入れる1つ分の情報
public enum PublicInput: Sendable, Codable, Equatable {
    /// 他家の捨て牌。seat が nil なら打つ順から見込む
    case discard(Tile, seat: Seat?)
    /// 他家の鳴き：鳴いた席と、さらした牌（直前の捨て牌を除く）。直前の捨て牌は鳴かれた印を付ける
    case call(Seat, exposed: [Tile])
    /// 他家のリーチ（直前のその席の捨て牌が宣言牌）
    case riichi(Seat)
    /// 直前の捨て牌の席を直す
    case fixLastSeat(Seat)
    /// ドラ表示牌を足す
    case dora(TileKind)
    /// 赤五のドラ表示牌を足す
    case redDora(TileKind)
    case bakaze(TileKind)
    case jikaze(TileKind)
    /// 持ち点（0 = 自分、1〜3 = 下家・対面・上家）
    case score(player: Int, points: Int)
    /// 直前の他家の捨て牌はツモ切りだった
    case tsumogiri
    /// 何局目（1〜4）・本場・供託（局の始めに入れる）
    case roundInfo(kyoku: Int, honba: Int, kyotaku: Int)
}

/// 取り消しのための記録（入れる前の状態をそのまま残す）
public struct PublicLogEntry: Sendable, Codable, Equatable {
    public var input: PublicInput
    public var tableBefore: PublicTable
    public var roundBefore: RoundSettings
}

/// 入力を受け付けなかった理由
public enum PublicInputError: Error, Sendable, Codable, Equatable {
    /// 5枚目になる
    case fifthTile(TileKind)
    /// 鳴かれる捨て牌がない
    case noDiscardToCall
    /// 風の牌ではない
    case notWind
    /// ドラ表示牌が多すぎる
    case tooManyDora
    /// 取り消すものがない
    case nothingToUndo
    /// 局が終わった後なので取り消せない
    case roundFinished
}

extension PublicTable {
    /// 鳴きを記録する：直前の打牌（誰のものでも）を鳴かれた印にし、鳴きを足す
    mutating func recordCall(_ caller: Int, exposed: [Tile]) {
        guard let i = timeline.lastIndex(where: { if case .discard = $0 { return true }; return false }),
              case let .discard(from, tile, tsumogiri, riichi, nil) = timeline[i], from != caller else { return }
        timeline[i] = .discard(seat: from, tile: tile, tsumogiri: tsumogiri, riichi: riichi, calledBy: caller)
        timeline.append(.call(seat: caller, from: from, called: tile, exposed: exposed))
    }

    /// その席の最後の打牌をリーチの宣言牌にする
    mutating func markRiichi(_ seat: Int) {
        guard let i = timeline.lastIndex(where: { if case .discard = $0 { return $0.seat == seat }; return false }),
              case let .discard(_, tile, tsumogiri, _, calledBy) = timeline[i] else { return }
        timeline[i] = .discard(seat: seat, tile: tile, tsumogiri: tsumogiri, riichi: true, calledBy: calledBy)
    }

    /// その席がその種類をポンしている（加槓されていない）
    func hasPon(_ seat: Int, _ kind: TileKind) -> Bool {
        var pons = 0
        for e in timeline {
            switch e {
            case let .call(s, _, called, exposed) where s == seat && called.kind == kind && exposed.count == 2
                && exposed.allSatisfy({ $0.kind == kind }):
                pons += 1
            case let .addedKan(s, tile) where s == seat && tile.kind == kind:
                pons -= 1
            default: break
            }
        }
        return pons > 0
    }

    /// 最後の他家の打牌をツモ切りにする
    mutating func markTsumogiri() -> Bool {
        guard let i = timeline.lastIndex(where: { if case .discard = $0 { return $0.seat != 0 }; return false }),
              case let .discard(seat, tile, _, riichi, calledBy) = timeline[i] else { return false }
        timeline[i] = .discard(seat: seat, tile: tile, tsumogiri: true, riichi: riichi, calledBy: calledBy)
        return true
    }

    /// 最後の他家の打牌の席を直す
    mutating func moveLastDiscard(to seat: Int) {
        guard let i = timeline.lastIndex(where: { if case .discard = $0 { return $0.seat != 0 }; return false }),
              case let .discard(_, tile, tsumogiri, riichi, calledBy) = timeline[i] else { return }
        timeline[i] = .discard(seat: seat, tile: tile, tsumogiri: tsumogiri, riichi: riichi, calledBy: calledBy)
    }
}
