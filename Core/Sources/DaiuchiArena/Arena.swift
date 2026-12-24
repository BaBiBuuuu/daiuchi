// AI どうしの自己対戦（docs/design/rules-brain.md 4章）
//   DaiuchiArena <A> <B> --start <最初の種> --count <種の数>
// A・B は smart（今の SmartPolicy）、rules（RulesBrain）、rules:名前=値,名前=値…（設定を変えた RulesBrain）。
// 種1つにつき、席を入れ替えて2半荘（A が 1・3 番目の席／2・4 番目の席）を打つ。配牌と山の作り方は同じ。
// 誤差は種を1つのまとまりとして出す（同じ種の2半荘と、同じ半荘の中の局は互いに関係があるため）。
import DaiuchiCore
import Foundation

private func engine(_ text: String) throws -> Engine {
    let settings = EngineSettings(autoRiichi: true, mode: .smart)
    if text == "smart" { return Engine.make(settings) }
    guard text.hasPrefix("rules") else { throw FoulPlay(description: "知らない AI: \(text)") }
    var tuning = BrainTuning()
    for item in text.dropFirst(6).split(separator: ",") {
        let pair = item.split(separator: "=")
        guard pair.count == 2, let v = Double(pair[1]), tuning.set(String(pair[0]), v) else {
            throw FoulPlay(description: "知らない設定: \(item)")
        }
    }
    return Engine.make(settings, brain: RulesBrain(tuning: tuning))
}

private struct SeedResult: Sendable {
    var a: Tally
    var b: Tally
}

private func playSeed(_ seed: UInt64, _ a: Engine, _ b: Engine) throws -> SeedResult {
    var r = SeedResult(a: Tally(), b: Tally())
    for swapped in [false, true] {
        let isA = (0..<4).map { ($0 % 2 == 0) != swapped }
        var match = Match(engines: isA.map { $0 ? a : b }, seed: seed)
        try match.play()
        for p in 0..<4 {
            if isA[p] { r.a += match.tally[p] } else { r.b += match.tally[p] }
        }
    }
    return r
}

/// 種ごとの (分子, 分母) から、比の値と標準誤差を出す
private func ratio(_ xs: [(Double, Double)]) -> (value: Double, error: Double) {
    let n = Double(xs.count)
    let top = xs.reduce(0) { $0 + $1.0 }, bottom = xs.reduce(0) { $0 + $1.1 }
    guard bottom > 0, n > 1 else { return (0, 0) }
    let r = top / bottom
    let sum = xs.reduce(0) { $0 + pow($1.0 - r * $1.1, 2) }
    return (r, (sum * n / (n - 1)).squareRoot() / bottom)
}

@main
struct Arena {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            print("使い方: DaiuchiArena <A> <B> --start <種> --count <数>")
            exit(2)
        }
        func option(_ name: String, _ fallback: Int) -> Int {
            guard let i = args.firstIndex(of: name), i + 1 < args.count else { return fallback }
            return Int(args[i + 1]) ?? fallback
        }
        let a = try engine(args[1]), b = try engine(args[2])
        let start = option("--start", 1), count = option("--count", 100)
        let clock = ContinuousClock()
        let began = clock.now

        var results: [SeedResult] = []
        try await withThrowingTaskGroup(of: SeedResult.self) { group in
            var next = start
            let end = start + count
            func add() {
                guard next < end else { return }
                let seed = UInt64(next)
                next += 1
                group.addTask { try playSeed(seed, a, b) }
            }
            for _ in 0..<ProcessInfo.processInfo.activeProcessorCount { add() }
            while let r = try await group.next() {
                results.append(r)
                add()
            }
        }

        var ta = Tally(), tb = Tally()
        for r in results {
            ta += r.a
            tb += r.b
        }
        let spent = began.duration(to: clock.now)
        print("A=\(args[1])  B=\(args[2])  種 \(start)〜\(start + count - 1)（\(ta.games / 2)半荘、\(ta.hands / 2)局、\(spent.components.seconds)秒）")
        func line(_ name: String, _ scale: Double, _ digits: Int, _ top: (Tally) -> Double, _ bottom: (Tally) -> Double) {
            let x = ratio(results.map { (top($0.a), bottom($0.a)) }), y = ratio(results.map { (top($0.b), bottom($0.b)) })
            // 差の誤差は、同じ種の A と B の差から直接出す
            let ba = bottom(ta) / Double(count), bb = bottom(tb) / Double(count)
            let d = results.map { (top($0.a) - x.value * bottom($0.a)) / ba - (top($0.b) - y.value * bottom($0.b)) / bb }
            let n = Double(d.count)
            let error = (d.reduce(0) { $0 + $1 * $1 } / max(1, n - 1) / n).squareRoot()
            func f(_ v: Double, sign: Bool = false) -> String { String(format: sign ? "%+.\(digits)f" : "%.\(digits)f", v * scale) }
            print("  \(name): A \(f(x.value)) / B \(f(y.value)) / 差 \(f(x.value - y.value, sign: true)) ± \(f(1.96 * error))")
        }
        let hands: (Tally) -> Double = { Double($0.hands) }, wins: (Tally) -> Double = { Double($0.wins) }
        line("和了率%", 100, 2, wins, hands)
        line("放銃率%", 100, 2, { Double($0.dealIns) }, hands)
        line("収支/局", 1, 0, { Double($0.net) }, hands)
        line("平均順位", 1, 3, { Double($0.rankSum) }, { Double($0.games) })
        line("成績/半荘", 1, 2, { $0.result }, { Double($0.games) })
        line("リーチ率%", 100, 2, { Double($0.riichis) }, hands)
        line("ダマ和了率%", 100, 2, { Double($0.damaWins) }, hands)
        line("平均和了点", 1, 0, { Double($0.winPoints) }, wins)
        line("平均放銃点", 1, 0, { Double($0.dealInPoints) }, { Double($0.dealIns) })
        print("  （± は95%の幅）")
    }
}
