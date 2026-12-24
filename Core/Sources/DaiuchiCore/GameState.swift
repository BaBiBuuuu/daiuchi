// 局の状態と進行（architecture.md 7章、spec 7章・10.1節）
// 状態の変化は reduce(_:_:) だけで行い、外への作用は Effect として返す。

/// 局の設定（場風・自風・ドラ表示牌・何局目・本場・供託）
public struct RoundSettings: Sendable, Codable, Equatable {
    public var bakaze: TileKind
    public var jikaze: TileKind
    public var doraIndicators: [TileKind]
    /// その場の何局目（1〜4）
    public var kyoku: Int
    /// 本場（積み棒の数）
    public var honba: Int
    /// 供託（場に出ているリーチ棒の数）
    public var kyotaku: Int
    /// 赤五のドラ表示牌（ドラ表示牌の位置ごとのビット）
    public var doraIndicatorRed = 0

    public init(bakaze: TileKind = .east, jikaze: TileKind = .east, doraIndicators: [TileKind] = [],
                kyoku: Int = 1, honba: Int = 0, kyotaku: Int = 0) {
        self.bakaze = bakaze
        self.jikaze = jikaze
        self.doraIndicators = doraIndicators
        self.kyoku = kyoku
        self.honba = honba
        self.kyotaku = kyotaku
    }

    public var isDealer: Bool { jikaze == .east }
}

extension RoundSettings {
    /// 古い保存ファイル（局・本場・供託がない）でも読めるようにする
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(bakaze: try c.decodeIfPresent(TileKind.self, forKey: .bakaze) ?? .east,
                  jikaze: try c.decodeIfPresent(TileKind.self, forKey: .jikaze) ?? .east,
                  doraIndicators: try c.decodeIfPresent([TileKind].self, forKey: .doraIndicators) ?? [],
                  kyoku: try c.decodeIfPresent(Int.self, forKey: .kyoku) ?? 1,
                  honba: try c.decodeIfPresent(Int.self, forKey: .honba) ?? 0,
                  kyotaku: try c.decodeIfPresent(Int.self, forKey: .kyotaku) ?? 0)
        doraIndicatorRed = try c.decodeIfPresent(Int.self, forKey: .doraIndicatorRed) ?? 0
    }
}

public struct GameState: Sendable, Codable, Equatable {
    public enum Phase: String, Sendable, Codable {
        /// 配牌の入力中（予備モード：3・3・3・4枚）
        case haipai
        /// 13枚。ツモを待っている
        case waitingTsumo
        /// 自動モード：14枚。指示した牌が捨てられるのを待っている
        case waitingDiscard
        /// 和了で局が終わった
        case finished
    }

    public var phase: Phase = .haipai
    /// 手牌（上家側 → 下家側）
    public var hand: [Tile] = []
    /// 配牌の入力中に読んだ牌
    public var haipaiBuffer: [Tile] = []
    /// 自分の捨て牌（捨てた順）
    public var discards: [Tile] = []
    public var riichi = RiichiState()
    public var round = RoundSettings()
    /// 直前の指示（聞き直し用）
    public var lastInstruction: Instruction?
    /// 直前の判断（デバッグ用：切る前の14枚と候補）
    public var lastDecision: DecisionRecord?
    /// 自動モード：指示した打牌
    public var pendingDiscard: PendingDiscard?
    /// 自動モード：記憶と合わなかった読み取りと、同じ読み取りが続いた回数
    public var mismatch: [Tile]?
    public var mismatchCount = 0
    /// 場の公開情報（テンキーで入れる。design/keypad-input.md）
    public var publicTable = PublicTable()
    /// テンキーの入力の記録（取り消し用。局の中だけ）
    public var publicLog: [PublicLogEntry] = []

    public init(round: RoundSettings = RoundSettings()) {
        self.round = round
    }

    /// 打牌の判断に渡す卓の状況。牌効率モードでは河・ドラ・風を見ない（試作 ver1 と同じ判断）
    public func table(for mode: PlayMode) -> TableContext {
        switch mode {
        case .efficiency:
            return TableContext(ownDiscards: discards)
        case .smart:
            return TableContext(bakaze: round.bakaze, jikaze: round.jikaze,
                                doraIndicators: round.doraIndicators, ownDiscards: discards,
                                othersVisible: publicTable.visibleKinds,
                                opponents: publicTable.opponents, scores: publicTable.scores)
        }
    }

    /// 次の局の状態（点数だけ残す）
    func nextRound(_ round: RoundSettings) -> GameState {
        var r = round
        r.doraIndicators = []   // ドラ表示牌は局ごとに入れ直す
        r.doraIndicatorRed = 0
        var n = GameState(round: r)
        n.publicTable = publicTable.nextRound()
        return n
    }

    /// 予備モードで次に撮る枚数
    public var expectedCaptureCount: Int {
        switch phase {
        case .haipai: return haipaiBuffer.count < 9 ? 3 : 13 - haipaiBuffer.count
        case .waitingTsumo: return 1
        case .waitingDiscard, .finished: return 0
        }
    }
}

extension GameState {
    /// 古い保存ファイル（項目が足りない）でも読めるようにする
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(round: try c.decodeIfPresent(RoundSettings.self, forKey: .round) ?? RoundSettings())
        phase = try c.decodeIfPresent(Phase.self, forKey: .phase) ?? .haipai
        hand = try c.decodeIfPresent([Tile].self, forKey: .hand) ?? []
        haipaiBuffer = try c.decodeIfPresent([Tile].self, forKey: .haipaiBuffer) ?? []
        discards = try c.decodeIfPresent([Tile].self, forKey: .discards) ?? []
        riichi = try c.decodeIfPresent(RiichiState.self, forKey: .riichi) ?? RiichiState()
        lastInstruction = try c.decodeIfPresent(Instruction.self, forKey: .lastInstruction)
        lastDecision = try c.decodeIfPresent(DecisionRecord.self, forKey: .lastDecision)
        pendingDiscard = try c.decodeIfPresent(PendingDiscard.self, forKey: .pendingDiscard)
        mismatch = try c.decodeIfPresent([Tile].self, forKey: .mismatch)
        mismatchCount = try c.decodeIfPresent(Int.self, forKey: .mismatchCount) ?? 0
        publicTable = try c.decodeIfPresent(PublicTable.self, forKey: .publicTable) ?? PublicTable()
        publicLog = try c.decodeIfPresent([PublicLogEntry].self, forKey: .publicLog) ?? []
    }
}

/// 自動モードで指示した打牌
public struct PendingDiscard: Sendable, Codable, Equatable {
    public var tile: Tile
    public var index: Int
}

/// デバッグ・牌譜用の判断の記録
public struct DecisionRecord: Sendable, Codable, Equatable {
    public var hand14: [Tile]
    public var tsumoIndex: Int?
    public var decision: TurnDecision
}

/// 状態を変える出来事
public enum GameEvent: Sendable, Equatable {
    /// 予備モードの撮影結果（写真の左 → 右 ＝ 上家側 → 下家側）
    case fallbackCapture([Tile])
    /// 撮影したが読み取れなかった
    case captureFailed
    /// 他家の捨て牌（ロンの判定。リーチ中のみ意味がある）。画面の牌の一覧から。席は打つ順から見込む
    case opponentDiscard(TileKind)
    /// テンキーで入れた場の情報
    case publicInput(PublicInput)
    /// テンキーの入力を1つ取り消す
    case undoPublicInput
    /// 新しい局を始める
    case newRound(RoundSettings)
    /// 局の設定を変える（局の途中でもよい）
    case updateRound(RoundSettings)
    /// 手牌を直接置き換える（デバッグの手修正）
    case replaceHand([Tile])
    /// 直前の指示をもう一度
    case repeatLast
    /// 自動モード：手牌トラッカーが確定させた手牌（上家側 → 下家側。空なら牌がない状態が続いた）
    case autoStable([Tile])
    /// 自動モード：落ち着いているのに牌が読めない
    case autoUnreadable
}

/// 外への作用
public enum GameEffect: Sendable, Equatable {
    case announce(Instruction)
    /// テンキーの入力を受け付けた（読み返し用。捨て牌なら見込んだ席も）
    case publicAccepted(PublicInput, seat: Seat?)
    /// テンキーの入力を受け付けなかった
    case publicRejected(PublicInputError)
    /// テンキーの入力を取り消した
    case publicUndone(PublicInput)
}

public enum GameReducer {
    /// 出来事を1つ処理する
    public static func reduce(_ s: inout GameState, _ e: GameEvent, engine: Engine) -> [GameEffect] {
        switch e {
        case let .fallbackCapture(tiles):
            return capture(&s, tiles, engine: engine)

        case .captureFailed:
            return say(&s, .retake(.unreadable))

        case let .opponentDiscard(kind):
            // 画面の牌の一覧から：記録して、ロンの判定の結果だけを返す
            if case .failure = applyPublic(&s, .discard(Tile(kind), seat: nil)) {
                return []
            }
            return ronCheck(&s, kind, engine: engine)

        case let .publicInput(input):
            switch applyPublic(&s, input) {
            case let .failure(e):
                return [.publicRejected(e)]
            case let .success(seat):
                var fx: [GameEffect] = [.publicAccepted(input, seat: seat)]
                if case let .discard(t, _) = input { fx += ronCheck(&s, t.kind, engine: engine) }
                return fx
            }

        case .undoPublicInput:
            guard s.phase != .finished else { return [.publicRejected(.roundFinished)] }
            guard let last = s.publicLog.popLast() else { return [.publicRejected(.nothingToUndo)] }
            // 取り消した入力の後の自分の打牌は、できごとの並びに残す
            let kept = s.publicTable.timeline.dropFirst(last.tableBefore.timeline.count).filter {
                if case .discard = $0 { return $0.seat == 0 }
                return false
            }
            s.publicTable = last.tableBefore
            s.publicTable.timeline += kept
            s.round = last.roundBefore
            return [.publicUndone(last.input)]

        case let .newRound(round):
            s = s.nextRound(round)
            return say(&s, .newRound)

        case let .updateRound(round):
            s.round = round
            return []

        case let .replaceHand(tiles):
            if tiles.count == 13 {
                s.hand = tiles
                s.haipaiBuffer = []
                if s.phase == .haipai { s.phase = .waitingTsumo }
                return []
            }
            if tiles.count == 14 {
                s.hand = Array(tiles.prefix(13))
                s.haipaiBuffer = []
                s.phase = .waitingTsumo
                return capture(&s, [tiles[13]], engine: engine)
            }
            return []

        case .repeatLast:
            if let last = s.lastInstruction { return [.announce(last)] }
            return []

        case let .autoStable(tiles):
            return autoStable(&s, tiles, engine: engine)

        case .autoUnreadable:
            guard s.phase == .waitingTsumo || s.phase == .waitingDiscard else { return [] }
            return say(&s, .retake(.handMismatch))
        }
    }

    // MARK: - 自動モード（spec 6.3節）

    private static func autoStable(_ s: inout GameState, _ tiles: [Tile], engine: Engine) -> [GameEffect] {
        // 牌がない状態が続いた → 局の終わり
        if tiles.isEmpty {
            if s.phase == .haipai && s.hand.isEmpty && s.haipaiBuffer.isEmpty { return [] }
            var r = s.round
            r.doraIndicators = []   // ドラ表示牌は局ごとに変わる
            s = s.nextRound(r)
            return say(&s, .roundEnded)
        }
        if hasMoreThanFour(tiles) { return [] }   // ありえない読み取りは確定させない（spec 6.3）

        switch s.phase {
        case .finished:
            return []   // 倒した手牌などは無視して、牌がなくなるのを待つ

        case .haipai:
            if tiles.count == 13 {
                s.hand = tiles
                s.haipaiBuffer = []
                s.phase = .waitingTsumo
                return say(&s, .haipaiRecorded)
            }
            if tiles.count == 14 {
                // 親の配牌：そのまま打牌の判断へ（ツモ牌は特定できない）
                s.haipaiBuffer = []
                return decideAuto(&s, hand14: tiles, tsumoIndex: nil, engine: engine)
            }
            return []   // 並べている途中

        case .waitingTsumo:
            if tiles.count == 14 {
                let d = kindDiff(tiles, s.hand)
                if d.plus.count == 1 && d.minus.isEmpty {
                    clearMismatch(&s)
                    // ツモ牌：増えた種類のうち、いちばん下家側にあるもの
                    let idx = tiles.lastIndex { $0.kind == d.plus[0] }
                    return decideAuto(&s, hand14: tiles, tsumoIndex: idx, engine: engine)
                }
                return mismatch(&s, tiles, engine: engine)
            }
            if tiles.count == 13 {
                if kindDiff(tiles, s.hand).isEmpty {
                    s.hand = tiles   // 並べ替え：並びだけ更新する
                    clearMismatch(&s)
                    return []
                }
                return mismatch(&s, tiles, engine: engine)
            }
            return mismatch(&s, tiles, engine: engine)

        case .waitingDiscard:
            if tiles.count == 13 {
                let d = kindDiff(s.hand, tiles)   // 14枚から減った牌
                if d.plus.count == 1 && d.minus.isEmpty {
                    clearMismatch(&s)
                    let removedKind = d.plus[0]
                    let removed = s.hand.last { $0.kind == removedKind } ?? Tile(removedKind)
                    s.discards.append(removed)
                    var fromTsumo = false
                    if let r = s.lastDecision, let ti = r.tsumoIndex, r.hand14.indices.contains(ti),
                       r.hand14[ti].kind == removedKind {
                        switch r.decision {
                        case .tsumogiriInRiichi: fromTsumo = true
                        case let .discard(choice, _): fromTsumo = choice.index == ti
                        case .tsumoWin: break
                        }
                    }
                    ownDiscarded(&s, removed, tsumogiri: fromTsumo, riichi: s.riichi.riichiTurn == s.discards.count)
                    s.hand = tiles
                    let expected = s.pendingDiscard
                    s.pendingDiscard = nil
                    s.phase = .waitingTsumo
                    if let e = expected, e.tile.kind != removedKind {
                        return say(&s, .wrongDiscard(removed))   // UR-205。捨て牌は取り消せないので、そのまま続ける
                    }
                    return []
                }
                return mismatch(&s, tiles, engine: engine)
            }
            if tiles.count == 14 && kindDiff(tiles, s.hand).isEmpty {
                // 打牌の前に並べ替えた
                if let p = s.pendingDiscard, let i = tiles.lastIndex(of: p.tile) {
                    s.pendingDiscard = PendingDiscard(tile: p.tile, index: i)
                }
                s.hand = tiles
                clearMismatch(&s)
                return []
            }
            return mismatch(&s, tiles, engine: engine)
        }
    }

    private static func decideAuto(_ s: inout GameState, hand14: [Tile], tsumoIndex: Int?,
                                   engine: Engine) -> [GameEffect] {
        let d = engine.onTsumo(hand: hand14, tsumoIndex: tsumoIndex, table: s.table(for: engine.settings.mode), riichi: s.riichi, state: s)
        s.lastDecision = DecisionRecord(hand14: hand14, tsumoIndex: tsumoIndex, decision: d)
        s.hand = hand14
        switch d {
        case .tsumoWin:
            s.phase = .finished
            return say(&s, .tsumo)
        case let .discard(choice, riichi):
            let tile = hand14[choice.index]
            s.pendingDiscard = PendingDiscard(tile: tile, index: choice.index)
            s.phase = .waitingDiscard
            if riichi {
                s.riichi.isRiichi = true
                s.riichi.riichiTurn = s.discards.count + 1
            }
            let pos = HandPosition.of(index: choice.index, count: 14, tsumoIndex: tsumoIndex)
            return say(&s, .discard(position: pos, tile: tile, riichi: riichi))
        case let .tsumogiriInRiichi(index, tile):
            s.pendingDiscard = PendingDiscard(tile: tile, index: index)
            s.phase = .waitingDiscard
            let pos = HandPosition.of(index: index, count: 14, tsumoIndex: tsumoIndex)
            return say(&s, .discard(position: pos, tile: tile, riichi: false))
        }
    }

    /// 記憶と合わない読み取り（spec 6.3「食い違い」、UR-751）。
    /// 同じ読み取りが2回続いたら、読み取りのほうを正しいとみなして直す。直せない形なら置き直しを頼む。
    private static func mismatch(_ s: inout GameState, _ tiles: [Tile], engine: Engine) -> [GameEffect] {
        if s.mismatch == tiles {
            s.mismatchCount += 1
        } else {
            s.mismatch = tiles
            s.mismatchCount = 1
        }
        guard s.mismatchCount >= 2 else { return [] }

        if tiles.count == s.hand.count {
            // 同じ枚数：記憶の読み違い → 読み取りで置き換える
            s.hand = tiles
            if s.phase == .waitingDiscard, let p = s.pendingDiscard {
                if let i = tiles.lastIndex(where: { $0.kind == p.tile.kind }) {
                    s.pendingDiscard = PendingDiscard(tile: tiles[i], index: i)
                }
            }
            clearMismatch(&s)
            return []
        }
        if s.phase == .waitingTsumo && tiles.count == 14 {
            // ツモ＋記憶の読み違い：増えた牌のうち、いちばん下家側をツモ牌とみなす
            let d = kindDiff(tiles, s.hand)
            let idx = tiles.indices.last { i in d.plus.contains(tiles[i].kind) }
            clearMismatch(&s)
            return decideAuto(&s, hand14: tiles, tsumoIndex: idx, engine: engine)
        }
        if s.mismatchCount == 2 {
            return say(&s, .retake(.handMismatch))
        }
        return []
    }

    private static func clearMismatch(_ s: inout GameState) {
        s.mismatch = nil
        s.mismatchCount = 0
    }

    /// 種類ごとの枚数の差（a − b）。赤の印は見ない（読み取りの揺れに強くするため）
    static func kindDiff(_ a: [Tile], _ b: [Tile]) -> (plus: [TileKind], minus: [TileKind], isEmpty: Bool) {
        let ca = TileCounts(a), cb = TileCounts(b)
        var plus: [TileKind] = [], minus: [TileKind] = []
        for k in TileKind.all {
            let d = ca[k] - cb[k]
            if d > 0 { plus += Array(repeating: k, count: d) }
            if d < 0 { minus += Array(repeating: k, count: -d) }
        }
        return (plus, minus, plus.isEmpty && minus.isEmpty)
    }

    private static func say(_ s: inout GameState, _ i: Instruction) -> [GameEffect] {
        s.lastInstruction = i
        return [.announce(i)]
    }

    private static func capture(_ s: inout GameState, _ tiles: [Tile], engine: Engine) -> [GameEffect] {
        switch s.phase {
        case .finished, .waitingDiscard:
            return []

        case .haipai:
            let expected = s.expectedCaptureCount
            guard tiles.count == expected else {
                return say(&s, .retake(.wrongCount(expected: expected, seen: tiles.count)))
            }
            let next = s.haipaiBuffer + tiles
            guard !hasMoreThanFour(next) else { return say(&s, .retake(.impossibleHand)) }
            s.haipaiBuffer = next
            if next.count < 13 {
                let remaining = 13 - next.count
                return say(&s, .haipaiProgress(remaining: remaining, next: next.count < 9 ? 3 : remaining))
            }
            s.hand = next
            s.haipaiBuffer = []
            s.phase = .waitingTsumo
            return say(&s, .haipaiRecorded)

        case .waitingTsumo:
            guard tiles.count == 1 else {
                return say(&s, .retake(.wrongCount(expected: 1, seen: tiles.count)))
            }
            let hand14 = s.hand + tiles
            guard !hasMoreThanFour(hand14 + s.discards) else { return say(&s, .retake(.impossibleHand)) }
            let tsumoIndex = 13
            let d = engine.onTsumo(hand: hand14, tsumoIndex: tsumoIndex, table: s.table(for: engine.settings.mode), riichi: s.riichi, state: s)
            s.lastDecision = DecisionRecord(hand14: hand14, tsumoIndex: tsumoIndex, decision: d)
            switch d {
            case .tsumoWin:
                s.hand = hand14
                s.phase = .finished
                return say(&s, .tsumo)
            case let .discard(choice, riichi):
                let tile = hand14[choice.index]
                let pos = HandPosition.of(index: choice.index, count: 14, tsumoIndex: tsumoIndex)
                var rest = hand14
                rest.remove(at: choice.index)
                s.hand = rest
                s.discards.append(tile)
                ownDiscarded(&s, tile, tsumogiri: choice.index == tsumoIndex, riichi: riichi)
                if riichi {
                    s.riichi.isRiichi = true
                    s.riichi.riichiTurn = s.discards.count
                }
                return say(&s, .discard(position: pos, tile: tile, riichi: riichi))
            case let .tsumogiriInRiichi(index, tile):
                var rest = hand14
                rest.remove(at: index)
                s.hand = rest
                s.discards.append(tile)
                ownDiscarded(&s, tile, tsumogiri: index == tsumoIndex, riichi: false)
                let pos = HandPosition.of(index: index, count: 14, tsumoIndex: tsumoIndex)
                return say(&s, .discard(position: pos, tile: tile, riichi: false))
            }
        }
    }

    // MARK: - 場の公開情報（design/keypad-input.md 4章）

    /// 自分が捨てた：次は下家の番
    private static func ownDiscarded(_ s: inout GameState, _ tile: Tile, tsumogiri: Bool, riichi: Bool) {
        s.publicTable.nextSeat = .shimocha
        s.publicTable.lastDiscardSeat = nil
        s.publicTable.timeline.append(.discard(seat: 0, tile: tile, tsumogiri: tsumogiri, riichi: riichi, calledBy: nil))
    }

    /// リーチ中のロンの判定（UR-604〜606）
    private static func ronCheck(_ s: inout GameState, _ kind: TileKind, engine: Engine) -> [GameEffect] {
        guard s.phase == .waitingTsumo, s.hand.count == 13 else { return [] }
        // スマートモードで AI が使えるなら、ダマでも役があればロンを判断する
        if case let .discard(seat, tile, _, _, _)? = s.publicTable.timeline.last, seat != 0, tile.kind == kind,
           let ron = engine.brainRon(s, tile: tile, seat: seat) {
            if ron {
                s.phase = .finished
                return say(&s, .ron)
            }
            if s.riichi.isRiichi { s.riichi.passedWinningTile = true }
            return s.riichi.isRiichi ? [.announce(.ronPass)] : []
        }
        guard s.riichi.isRiichi else { return [] }
        let d = ronDetail(hand13: s.hand, discarded: kind, ownDiscards: s.discards, riichi: s.riichi)
        if d.judgement {
            s.phase = .finished
            return say(&s, .ron)
        }
        if d.isWinningTile {
            // フリテンで当たり牌が出た → 見逃しとして記録（UR-606）
            s.riichi.passedWinningTile = true
        }
        return [.announce(.ronPass)]
    }

    /// 見えている枚数（自分の手牌・捨て牌、ドラ表示牌、他家の見えている牌）に足すと5枚目になる種類
    private static func fifth(_ s: GameState, adding kinds: [TileKind]) -> TileKind? {
        var c = TileCounts(s.hand + s.discards)
        for k in s.round.doraIndicators + s.publicTable.visibleKinds { c[k] += 1 }
        for k in kinds {
            c[k] += 1
            if c[k] > 4 { return k }
        }
        return nil
    }

    /// 場の情報を1つ記録する。成功なら捨て牌の席（捨て牌以外は nil）
    static func applyPublic(_ s: inout GameState, _ input: PublicInput) -> Result<Seat?, PublicInputError> {
        let before = PublicLogEntry(input: input, tableBefore: s.publicTable, roundBefore: s.round)
        var t = s.publicTable
        var r = s.round
        var seatOut: Seat?
        switch input {
        case let .discard(tile, seat):
            if let k = fifth(s, adding: [tile.kind]) { return .failure(.fifthTile(k)) }
            let who = seat ?? t.nextSeat ?? .shimocha
            t[who].discards.append(tile)
            t.timeline.append(.discard(seat: who.rawValue, tile: tile, tsumogiri: false, riichi: false, calledBy: nil))
            t.lastDiscardSeat = who
            t.nextSeat = who.next
            seatOut = who

        case let .call(caller, exposed) where exposed.count == 4 && Set(exposed.map(\.kind)).count == 1:
            // 暗槓（捨て牌を鳴かない。4枚とも見える）
            if let k = fifth(s, adding: exposed.map(\.kind)) { return .failure(.fifthTile(k)) }
            t.timeline.append(.closedKan(seat: caller.rawValue, tiles: exposed))
            t[caller].exposed += exposed
            t.nextSeat = caller   // 嶺上牌を引いて、また捨てる
            t.lastDiscardSeat = nil

        case let .call(caller, exposed) where exposed.count == 1 && t.hasPon(caller.rawValue, exposed[0].kind):
            // 加槓（ポンに1枚足す）
            if let k = fifth(s, adding: exposed.map(\.kind)) { return .failure(.fifthTile(k)) }
            t.timeline.append(.addedKan(seat: caller.rawValue, tile: exposed[0]))
            t[caller].exposed += exposed
            t.nextSeat = caller
            t.lastDiscardSeat = nil

        case let .call(caller, exposed):
            if let k = fifth(s, adding: exposed.map(\.kind)) { return .failure(.fifthTile(k)) }
            if let from = t.lastDiscardSeat {
                guard from != caller, !t[from].discards.isEmpty else { return .failure(.noDiscardToCall) }
                t[from].calledIndices.append(t[from].discards.count - 1)
            } else if s.discards.isEmpty {
                return .failure(.noDiscardToCall)   // 自分の捨て牌もまだない
            }
            t.recordCall(caller.rawValue, exposed: exposed)
            t[caller].exposed += exposed
            t[caller].callCount += 1
            t.nextSeat = caller   // 鳴いた人が次に捨てる
            t.lastDiscardSeat = nil

        case let .riichi(seat):
            t[seat].riichiIndex = max(0, t[seat].discards.count - 1)
            t.markRiichi(seat.rawValue)

        case let .fixLastSeat(seat):
            guard let from = t.lastDiscardSeat, let tile = t[from].discards.last else {
                return .failure(.noDiscardToCall)
            }
            if from != seat {
                t[from].discards.removeLast()
                t[seat].discards.append(tile)
                t.moveLastDiscard(to: seat.rawValue)
            }
            t.lastDiscardSeat = seat
            t.nextSeat = seat.next

        case let .dora(kind), let .redDora(kind):
            guard r.doraIndicators.count < 5 else { return .failure(.tooManyDora) }
            if let k = fifth(s, adding: [kind]) { return .failure(.fifthTile(k)) }
            if case .redDora = input {
                guard kind.number == 5 else { return .failure(.notWind) }
                r.doraIndicatorRed |= 1 << r.doraIndicators.count
            }
            r.doraIndicators.append(kind)

        case let .bakaze(kind):
            guard kind.isWind else { return .failure(.notWind) }
            r.bakaze = kind

        case let .jikaze(kind):
            guard kind.isWind else { return .failure(.notWind) }
            r.jikaze = kind

        case let .score(player, points):
            guard (0...3).contains(player) else { return .failure(.nothingToUndo) }
            t.scores[player] = points

        case .tsumogiri:
            guard t.markTsumogiri() else { return .failure(.noDiscardToCall) }

        case let .roundInfo(kyoku, honba, kyotaku):
            r.kyoku = min(max(kyoku, 1), 4)
            r.honba = max(honba, 0)
            r.kyotaku = max(kyotaku, 0)
        }
        s.publicTable = t
        s.round = r
        s.publicLog.append(before)
        return .success(seatOut)
    }

    private static func hasMoreThanFour(_ tiles: [Tile]) -> Bool {
        TileCounts(tiles).counts.contains { $0 > 4 }
    }
}
