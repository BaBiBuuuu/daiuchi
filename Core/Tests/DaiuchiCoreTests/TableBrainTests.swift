// AI の差し込み口（TableBrain）の試験：スマートモードだけで使い、答えが無ければ今までの選び方に戻るか。
import Testing
@testable import DaiuchiCore

private struct StubBrain: TableBrain {
    var summary = "試験用"
    var decision: TurnDecision?
    var ronAnswer: Bool?
    func turn(_ state: GameState, hand: [Tile], tsumoIndex: Int?) -> TurnDecision? { decision }
    func ron(_ state: GameState, tile: Tile, seat: Int) -> Bool? { ronAnswer }
}

@Suite struct TableBrainTests {
    static let hand14 = TileNotation.parseHand("234m456m345p678s1z5p")!

    static func waiting(_ engine: Engine) -> GameState {
        var s = GameState()
        _ = GameReducer.reduce(&s, .replaceHand(TileNotation.parseHand("234m456m345p678s5p")!), engine: engine)
        return s
    }

    static func discard(_ s: inout GameState, _ engine: Engine) -> [GameEffect] {
        GameReducer.reduce(&s, .publicInput(.discard(TileNotation.parseTile("5p")!, seat: .shimocha)), engine: engine)
    }

    @Test("スマートモードでは AI の答えを使う")
    func usesBrain() {
        let engine = Engine.make(EngineSettings(mode: .smart), brain: StubBrain(decision: .tsumoWin))
        #expect(engine.onTsumo(hand: Self.hand14, tsumoIndex: 13, table: TableContext(), riichi: RiichiState(),
                               state: GameState()) == .tsumoWin)
    }

    @Test("牌効率モードでは AI を使わない")
    func efficiencyIgnoresBrain() {
        let engine = Engine.make(EngineSettings(mode: .efficiency), brain: StubBrain(decision: .tsumoWin))
        #expect(engine.brain == nil)
        #expect(engine.onTsumo(hand: Self.hand14, tsumoIndex: 13, table: TableContext(), riichi: RiichiState(),
                               state: GameState()) != .tsumoWin)
    }

    @Test("AI が答えないとき・AI が無いときは、どちらも今までの選び方で同じ答え")
    func fallsBack() {
        let none = Engine.make(EngineSettings(mode: .smart))
        let silent = Engine.make(EngineSettings(mode: .smart), brain: StubBrain())
        let a = none.onTsumo(hand: Self.hand14, tsumoIndex: 13, table: TableContext(), riichi: RiichiState(), state: GameState())
        let b = silent.onTsumo(hand: Self.hand14, tsumoIndex: 13, table: TableContext(), riichi: RiichiState(), state: GameState())
        #expect(a == b)
        guard case let .discard(choice, _) = a else { Issue.record("打牌のはず"); return }
        #expect(choice.candidate.tile == TileNotation.parseTile("1z")!)
    }

    @Test("ロン：AI がロンと言えばロン、見送りや AI なしなら何も言わない（リーチしていないとき）")
    func ron() {
        for (answer, expected) in [(true, true), (false, false)] {
            let engine = Engine.make(EngineSettings(mode: .smart), brain: StubBrain(ronAnswer: answer))
            var s = Self.waiting(engine)
            #expect(Self.discard(&s, engine).contains(.announce(.ron)) == expected)
        }
        let none = Engine.make(EngineSettings(mode: .smart))
        var s = Self.waiting(none)
        #expect(!Self.discard(&s, none).contains(.announce(.ron)))
    }
}
