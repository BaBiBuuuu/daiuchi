// 試作 ver1 との一致試験（design/core-engine.md 8章、spec 11.2「打牌の判断」）
import Foundation
import Testing
@testable import DaiuchiCore

private struct FixtureFile: Decodable {
    var seed: Int
    var cases: [FixtureCase]
}

private struct FixtureCase: Decodable {
    struct Choice: Decodable {
        var tile: String
        var shanten: Int
        var ukeire: Int
    }
    var id: Int
    var hand: [String]
    var discards: [String]
    var doraIndicator: String?
    var bakaze: String
    var jikaze: String
    var shanten14: Int
    var choice: Choice
    var waitsAfter: [String]
}

private func loadFixtures() throws -> [FixtureCase] {
    let url = try #require(Bundle.module.url(forResource: "ver1_cases", withExtension: "json",
                                             subdirectory: "Fixtures"))
    let data = try Data(contentsOf: url)
    return try JSONDecoder().decode(FixtureFile.self, from: data).cases
}

private func tile(_ s: String) -> Tile { TileNotation.parseTile(s)! }
private func kind(_ s: String) -> TileKind { tile(s).kind }

@Suite("試作 ver1 との一致")
struct Ver1FixtureTests {
    @Test("1000件の向聴数・選んだ牌・受け入れ・待ちが一致する")
    func matchesPrototype() throws {
        let cases = try loadFixtures()
        #expect(cases.count == 1000)
        let policy = EfficiencyPolicy()
        var mismatches: [String] = []
        for c in cases {
            let hand = c.hand.map(tile)
            let table = TableContext(
                bakaze: kind(c.bakaze), jikaze: kind(c.jikaze),
                doraIndicators: c.doraIndicator.map { [kind($0)] } ?? [],
                ownDiscards: c.discards.map(tile))

            let s14 = Shanten.of(TileCounts(hand))
            let choice = policy.choose(hand: hand, tsumoIndex: nil, table: table)
            let got = choice.candidate

            var rest = hand
            rest.remove(at: rest.firstIndex(of: got.tile)!)
            let waits = got.shantenAfter == 0 ? Waits.of(rest).map(\.description) : []

            if s14 != c.shanten14 || got.tile.description != c.choice.tile
                || got.shantenAfter != c.choice.shanten || got.ukeire != c.choice.ukeire
                || waits != c.waitsAfter {
                mismatches.append(
                    "#\(c.id) \(c.hand.joined()) 期待: \(c.shanten14)/\(c.choice.tile)/\(c.choice.shanten)/\(c.choice.ukeire)/\(c.waitsAfter) "
                    + "実際: \(s14)/\(got.tile)/\(got.shantenAfter)/\(got.ukeire)/\(waits)")
            }
        }
        let report = "\(mismatches.count)件の不一致:\n" + mismatches.prefix(20).joined(separator: "\n")
        #expect(mismatches.isEmpty, Comment(rawValue: report))
    }
}
