// 役と点数の計算を Python 版と突き合わせるための道具（アプリには入らない）
//   swift run -c release --package-path Core DaiuchiRulesCheck <cases.jsonl> <actual.jsonl>
// 手を1行ずつ読んで計算し、答えを書き出す。正解は知らない。比べるのは tools/rules-reference/rules_reference.py。
import DaiuchiCore
import Foundation

private struct Case: Decodable {
    struct MeldText: Decodable {
        var form: Meld.Form
        var tiles: String
    }

    struct Rules: Decodable {
        var openTanyao: Bool
        var doubleYakuman: Bool
        var kiriageMangan: Bool
        var doubleWindPairFu: Int
        var countedYakuman: ScoringRules.CountedYakuman
    }

    var id: Int
    var concealed: String
    var melds: [MeldText]
    var win: String
    var tsumo: Bool
    var riichi: WinInput.Riichi
    var ippatsu: Bool
    var circumstance: WinCircumstance
    var round: String
    var seat: String
    var dora: String
    var ura: String
    var honba: Int
    var sticks: Int
    var rules: Rules
}

private struct Answer: Encodable {
    var id: Int
    var result: String
    var yaku: [String]?
    var han: Int?
    var fu: Int?
    var rawFu: Int?
    var dora: Int?
    var redDora: Int?
    var uraDora: Int?
    var limit: String?
    var fromDiscarder: Int?
    var fromDealer: Int?
    var fromEachNonDealer: Int?
    var riichiSticks: Int?
    var total: Int?
}

private struct Failure: Error, CustomStringConvertible {
    var description: String
}

@main
struct RulesCheck {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 3 else { throw Failure(description: "使い方: DaiuchiRulesCheck <cases.jsonl> <actual.jsonl>") }
        let text = try String(contentsOfFile: args[1], encoding: .utf8)
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        var out = Data()
        var count = 0
        var spent = Duration.zero
        for line in text.split(separator: "\n") {
            let c = try decoder.decode(Case.self, from: Data(line.utf8))
            let (input, rules) = try convert(c)
            var result = WinResult.notWinning
            spent += try ContinuousClock().measure { result = try WinCalculator.evaluate(input, rules: rules) }
            // 形だけの判定も、同じ答えになるはず
            let shape = WinCalculator.isWinningShape(TileCounts(input.concealed), meldCount: input.melds.count)
            guard shape == (result != .notWinning) else { throw Failure(description: "形の判定が合わない: \(line)") }
            out += try encoder.encode(answer(c.id, result))
            out.append(UInt8(ascii: "\n"))
            count += 1
        }
        try out.write(to: URL(fileURLWithPath: args[2]))
        print("\(count) 件を計算した。1件あたり平均 \(spent / max(count, 1))")
    }

    private static func tiles(_ text: String) throws -> [Tile] {
        guard let t = TileNotation.parseHand(text) else { throw Failure(description: "牌を読めない: \(text)") }
        return t
    }

    private static func tile(_ text: String) throws -> Tile {
        guard let t = TileNotation.parseTile(text) else { throw Failure(description: "牌を読めない: \(text)") }
        return t
    }

    private static func convert(_ c: Case) throws -> (WinInput, ScoringRules) {
        var input = WinInput(concealed: try tiles(c.concealed),
                             melds: try c.melds.map { Meld($0.form, try tiles($0.tiles)) },
                             winningTile: try tile(c.win), isTsumo: c.tsumo,
                             roundWind: try tile(c.round).kind, seatWind: try tile(c.seat).kind)
        input.riichi = c.riichi
        input.ippatsu = c.ippatsu
        input.circumstance = c.circumstance
        input.doraIndicators = try tiles(c.dora)
        input.uraDoraIndicators = try tiles(c.ura)
        input.honba = c.honba
        input.riichiSticks = c.sticks
        var rules = ScoringRules()
        rules.openTanyao = c.rules.openTanyao
        rules.doubleYakuman = c.rules.doubleYakuman
        rules.kiriageMangan = c.rules.kiriageMangan
        rules.doubleWindPairFu = c.rules.doubleWindPairFu
        rules.countedYakuman = c.rules.countedYakuman
        return (input, rules)
    }

    private static func answer(_ id: Int, _ result: WinResult) -> Answer {
        switch result {
        case .notWinning: return Answer(id: id, result: "notWinning")
        case .noYaku: return Answer(id: id, result: "noYaku")
        case .win(let s):
            return Answer(id: id, result: "win", yaku: s.yaku.map(\.rawValue).sorted(), han: s.han, fu: s.fu,
                          rawFu: s.fuItems.reduce(0) { $0 + $1.fu },
                          dora: s.dora, redDora: s.redDora, uraDora: s.uraDora, limit: name(s.limit),
                          fromDiscarder: s.payment.fromDiscarder, fromDealer: s.payment.fromDealer,
                          fromEachNonDealer: s.payment.fromEachNonDealer,
                          riichiSticks: s.payment.riichiSticks, total: s.payment.total)
        }
    }

    private static func name(_ limit: ScoreLimit) -> String {
        switch limit {
        case .none: return "none"
        case .mangan: return "mangan"
        case .haneman: return "haneman"
        case .baiman: return "baiman"
        case .sanbaiman: return "sanbaiman"
        // Python 版は、数え役満と役満を同じ段階として返す
        case .countedYakuman: return "yakuman1"
        case .yakuman(let n): return "yakuman\(n)"
        }
    }
}
