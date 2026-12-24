// 1半荘の進行。4人とも GameReducer に、アプリと同じ入力（ツモ・他家の捨て牌・リーチ・ドラ・点数）を渡して打たせる。
// 鳴きはない（アプリの AI は鳴かず、相手も同じ AI なので）。
import DaiuchiCore

/// 種から同じ並びを作る乱数（SplitMix64）
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// 1人分の成績（席ごと、または AI ごとに足し合わせる）
struct Tally: Codable {
    var hands = 0
    var wins = 0
    var winPoints = 0
    var ronWins = 0
    var damaWins = 0
    var dealIns = 0
    var dealInPoints = 0
    var riichis = 0
    /// 局の収支の合計（リーチ棒・ノーテン罰符を含む）
    var net = 0
    var games = 0
    var rankSum = 0
    /// 最後の点と順位点（ウマ 10-20、オカ 20）を合わせた成績
    var result = 0.0

    static func += (a: inout Tally, b: Tally) {
        a.hands += b.hands
        a.wins += b.wins
        a.winPoints += b.winPoints
        a.ronWins += b.ronWins
        a.damaWins += b.damaWins
        a.dealIns += b.dealIns
        a.dealInPoints += b.dealInPoints
        a.riichis += b.riichis
        a.net += b.net
        a.games += b.games
        a.rankSum += b.rankSum
        a.result += b.result
    }
}

/// 進行の誤り（役なしや振聴の和了など）。1つでも起きたら試験を失敗にする
struct FoulPlay: Error, CustomStringConvertible {
    var description: String
}

struct Match {
    private static let deck: [Tile] = TileKind.all.flatMap { k in
        (0..<4).map { Tile(k, red: $0 == 0 && k.number == 5) }
    }

    let engines: [Engine]
    let seed: UInt64
    private(set) var tally = [Tally](repeating: Tally(), count: 4)
    private var scores = [Int](repeating: 25000, count: 4)
    private var sticks = 0

    init(engines: [Engine], seed: UInt64) {
        self.engines = engines
        self.seed = seed
    }

    mutating func play() throws {
        var dealer = 0, wind = 0, honba = 0, number: UInt64 = 0
        while wind < 2 {
            let (dealerStays, drawn) = try playHand(dealer: dealer, wind: wind, honba: honba,
                                                    wallSeed: seed &* 1_000_003 &+ number)
            number += 1
            honba = dealerStays || drawn ? honba + 1 : 0
            if scores.contains(where: { $0 < 0 }) { break }
            let isLast = wind == 1 && dealer == 3
            if dealerStays {
                // 南4局の親がトップなら、そこで終わる
                if isLast && scores[3] > scores[0..<3].max()! { break }
                if honba > 20 { break }
                continue
            }
            dealer += 1
            if dealer == 4 {
                dealer = 0
                wind += 1
            }
        }
        let order = (0..<4).sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }
        scores[order[0]] += sticks * 1000
        for (rank, p) in order.enumerated() {
            tally[p].games += 1
            tally[p].rankSum += rank + 1
            tally[p].result += Double(scores[p] - 30000) / 1000 + [40, 10, -10, -20][rank]
        }
    }

    private mutating func playHand(dealer: Int, wind: Int, honba: Int,
                                   wallSeed: UInt64) throws -> (dealerStays: Bool, drawn: Bool) {
        var rng = SeededRandom(wallSeed)
        let wall = Self.deck.shuffled(using: &rng)
        let dora = wall[135], ura = wall[134]
        let before = scores
        let roundWind = TileKind(index: 27 + wind)!
        func seatWind(_ p: Int) -> TileKind { TileKind(index: 27 + (p - dealer + 4) % 4)! }

        var states: [GameState] = (0..<4).map { p in
            var round = RoundSettings(bakaze: roundWind, jikaze: seatWind(p), doraIndicators: [dora.kind],
                                      kyoku: dealer + 1, honba: honba, kyotaku: sticks)
            round.doraIndicatorRed = dora.isRed ? 1 : 0
            var s = GameState(round: round)
            s.publicTable.scores = (0..<4).map { scores[(p + $0) % 4] }
            // 席の順に13枚ずつ。どの席がどの AI でも、同じ席には同じ配牌が行く
            let start = (p - dealer + 4) % 4 * 13
            _ = GameReducer.reduce(&s, .replaceHand(Array(wall[start..<(start + 13)])), engine: engines[p])
            return s
        }
        for p in 0..<4 { tally[p].hands += 1 }
        defer { for p in 0..<4 { tally[p].net += scores[p] - before[p] } }

        var riichi = [Bool](repeating: false, count: 4)
        var doubleRiichi = riichi, ippatsu = riichi, passed = riichi
        var discards = [[TileKind]](repeating: [], count: 4)

        func input(_ p: Int, _ tiles: [Tile], _ winning: Tile, tsumo: Bool, last: Bool) -> WinInput {
            var i = WinInput(concealed: tiles, winningTile: winning, isTsumo: tsumo,
                             roundWind: roundWind, seatWind: seatWind(p))
            i.riichi = doubleRiichi[p] ? .double : riichi[p] ? .riichi : .none
            i.ippatsu = ippatsu[p]
            i.circumstance = last ? .lastTile : tsumo && discards[p].isEmpty ? .firstDraw : .none
            i.doraIndicators = [dora]
            i.uraDoraIndicators = [ura]
            i.honba = honba
            i.riichiSticks = sticks
            return i
        }

        for draw in 0..<70 {
            let p = (dealer + draw) % 4
            let drawnTile = wall[52 + draw]
            let hand14 = states[p].hand + [drawnTile]
            states[p].publicLog = []   // 取り消しは使わないので、記録を捨てて速くする
            let effects = GameReducer.reduce(&states[p], .fallbackCapture([drawnTile]), engine: engines[p])
            guard case let .announce(instruction)? = effects.last else { throw FoulPlay(description: "指示がない") }

            if instruction == .tsumo {
                guard let s = try WinCalculator.evaluate(input(p, hand14, drawnTile, tsumo: true, last: draw == 69)).score else {
                    throw FoulPlay(description: "和了れない手でツモ: \(TileNotation.format(hand14))")
                }
                for q in 0..<4 where q != p {
                    scores[q] -= q == dealer ? s.payment.fromDealer : s.payment.fromEachNonDealer
                }
                scores[p] += s.payment.total
                sticks = 0
                won(p, s, dama: !riichi[p])
                return (p == dealer, false)
            }

            guard case let .discard(_, tile, declares) = instruction else {
                throw FoulPlay(description: "打牌でも和了でもない指示: \(instruction)")
            }
            if !riichi[p] { passed[p] = false }   // リーチ後の見逃しは、局の終わりまで振聴のまま
            ippatsu[p] = false
            discards[p].append(tile.kind)
            // 1,000点か、あと1回のツモがなければ、リーチは認めない（ただの打牌にする）
            var declared = false
            if declares {
                if scores[p] >= 1000 && draw < 66 {
                    guard !Waits.of(states[p].hand).isEmpty else { throw FoulPlay(description: "テンパイしていないリーチ") }
                    declared = true
                } else {
                    states[p].riichi = RiichiState()
                }
            }

            // ロン：打った人の次の席から順に。2人以上なら全員が和了り、供託は最初の人が取る
            var winners: [Int] = []
            let wasFirst = discards[p].count == 1
            for step in 1...3 {
                let q = (p + step) % 4
                states[q].publicLog = []
                let seat = Seat(rawValue: 4 - step)!
                let fx = GameReducer.reduce(&states[q], .publicInput(.discard(tile, seat: seat)), engine: engines[q])
                let completes = WinCalculator.isWinningShape(TileCounts(states[q].hand + [tile]))
                if fx.contains(.announce(.ron)) {
                    let furiten = passed[q] || Waits.of(states[q].hand).contains { discards[q].contains($0) }
                    guard completes, !furiten else {
                        throw FoulPlay(description: "振聴か、待ちでない牌でロン: \(TileNotation.format(states[q].hand)) \(tile)")
                    }
                    winners.append(q)
                } else {
                    if completes { passed[q] = true }
                    if declared {
                        _ = GameReducer.reduce(&states[q], .publicInput(.riichi(seat)), engine: engines[q])
                    }
                }
            }
            if !winners.isEmpty {
                for q in winners {
                    guard let s = try WinCalculator.evaluate(
                        input(q, states[q].hand + [tile], tile, tsumo: false, last: draw == 69)).score else {
                        throw FoulPlay(description: "役のないロン: \(TileNotation.format(states[q].hand)) \(tile)")
                    }
                    let pay = s.payment.fromDiscarder
                    scores[p] -= pay
                    scores[q] += s.payment.total
                    sticks = 0
                    won(q, s, dama: !riichi[q])
                    tally[q].ronWins += 1
                    tally[p].dealInPoints += pay
                }
                tally[p].dealIns += 1
                return (winners.contains(dealer), false)
            }
            if declared {
                riichi[p] = true
                doubleRiichi[p] = wasFirst
                ippatsu[p] = true
                scores[p] -= 1000
                sticks += 1
                tally[p].riichis += 1
            }
        }

        let ready = (0..<4).filter { !Waits.of(states[$0].hand).isEmpty }
        if (1...3).contains(ready.count) {
            for p in 0..<4 { scores[p] += ready.contains(p) ? 3000 / ready.count : -3000 / (4 - ready.count) }
        }
        return (ready.contains(dealer), true)
    }

    private mutating func won(_ p: Int, _ s: WinScore, dama: Bool) {
        tally[p].wins += 1
        tally[p].winPoints += s.payment.total
        if dama { tally[p].damaWins += 1 }
    }
}
