// 打牌の判断の速さを測る（architecture.md 14章：判断は1手50ミリ秒以内）
//   swift run -c release --package-path Core DaiuchiBench <ver1_cases.json> [上限ms]
// 試作との一致試験と同じ1000件の手で Engine.onTsumo の時間を、牌効率と、自前の AI（RulesBrain）で測り、
// 9割の手（p90）が上限を超えたら終了コード1で終わる。
import DaiuchiCore
import Foundation

private struct FixtureFile: Decodable {
    var cases: [FixtureCase]
}

private struct FixtureCase: Decodable {
    var hand: [String]
    var discards: [String]
    var doraIndicator: String?
    var bakaze: String
    var jikaze: String
}

private struct Input {
    var hand: [Tile]
    var table: TableContext
}

@main
struct DaiuchiBench {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count >= 2 else {
            print("使い方: DaiuchiBench <ver1_cases.json> [上限ms（初期値50）]")
            exit(2)
        }
        let limitMs = args.count >= 3 ? (Double(args[2]) ?? 50) : 50

        let data = try Data(contentsOf: URL(fileURLWithPath: args[1]))
        let cases = try JSONDecoder().decode(FixtureFile.self, from: data).cases
        let inputs: [Input] = cases.map { c in
            func tile(_ s: String) -> Tile { TileNotation.parseTile(s)! }
            return Input(
                hand: c.hand.map(tile),
                table: TableContext(bakaze: tile(c.bakaze).kind, jikaze: tile(c.jikaze).kind,
                                    doraIndicators: c.doraIndicator.map { [tile($0).kind] } ?? [],
                                    ownDiscards: c.discards.map(tile)))
        }

        var ok = measure("牌効率", inputs, limitMs) {
            Engine().onTsumo(hand: $0.hand, tsumoIndex: 13, table: $0.table, riichi: RiichiState())
        }
        // 自前の AI：リーチした人がいる場。早い巡目の手も、先が長い（重い）ものとして測る
        let smart = Engine.make(EngineSettings(mode: .smart), brain: RulesBrain())
        ok = measure("自前の AI", inputs, limitMs) { x in
            var s = GameState(round: RoundSettings(bakaze: x.table.bakaze, jikaze: x.table.jikaze,
                                                   doraIndicators: x.table.doraIndicators))
            s.discards = x.table.ownDiscards
            s.publicTable[.toimen].discards = [Tile(.north), Tile(.white)]
            s.publicTable[.toimen].riichiIndex = 1
            return smart.onTsumo(hand: x.hand, tsumoIndex: 13, table: s.table(for: .smart), riichi: RiichiState(), state: s)
        } && ok
        if !ok { exit(1) }
    }

    private static func measure(_ title: String, _ inputs: [Input], _ limitMs: Double,
                                _ decide: (Input) -> TurnDecision) -> Bool {
        let clock = ContinuousClock()
        var checksum = 0  // 最適化で計算が消されないように結果を使う

        // 慣らし
        for x in inputs.prefix(50) {
            checksum &+= summarize(decide(x))
        }

        var samples: [Double] = []
        samples.reserveCapacity(inputs.count)
        for x in inputs {
            var r = 0
            let d = clock.measure {
                r = summarize(decide(x))
            }
            checksum &+= r
            samples.append(milliseconds(d))
        }

        samples.sort()
        let mean = samples.reduce(0, +) / Double(samples.count)
        func pct(_ p: Double) -> Double { samples[min(samples.count - 1, Int(Double(samples.count) * p))] }
        let p50 = pct(0.5), p90 = pct(0.9), p99 = pct(0.99), maxV = samples.last!
        let ok = p90 <= limitMs

        let lines = [
            "\(title)：打牌の判断の時間（\(samples.count)件、release ビルド）",
            String(format: "  平均 %.2f ms / p50 %.2f ms / p90 %.2f ms / p99 %.2f ms / 最大 %.2f ms", mean, p50, p90, p99, maxV),
            String(format: "  上限（p90）%.0f ms → ", limitMs) + (ok ? "合格" : "不合格"),
            "  （確認用の値 \(checksum)）",
        ]
        lines.forEach { print($0) }

        if let path = ProcessInfo.processInfo.environment["GITHUB_STEP_SUMMARY"] {
            let md = """
            ### \(title)：打牌の判断の時間（\(samples.count)件、release ビルド）

            | 平均 | p50 | p90 | p99 | 最大 | 上限（p90） | 結果 |
            |---|---|---|---|---|---|---|
            | \(f(mean)) | \(f(p50)) | \(f(p90)) | \(f(p99)) | \(f(maxV)) | \(f(limitMs)) | \(ok ? "合格" : "不合格") |

            """
            if let h = FileHandle(forWritingAtPath: path) {
                h.seekToEndOfFile()
                h.write(Data(md.utf8))
                h.closeFile()
            }
        }

        return ok
    }

    private static func summarize(_ d: TurnDecision) -> Int {
        switch d {
        case .tsumoWin: return 1
        case let .discard(c, riichi): return c.index &* 3 &+ (riichi ? 2 : 0) &+ c.candidate.ukeire
        case let .tsumogiriInRiichi(index, _): return index
        }
    }

    private static func milliseconds(_ d: Duration) -> Double {
        let c = d.components
        return Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15
    }

    private static func f(_ v: Double) -> String { String(format: "%.2f ms", v) }
}
