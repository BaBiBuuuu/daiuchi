// 牌の表現（design/core-engine.md 2章）

/// 牌の種類。0〜8 萬子、9〜17 筒子、18〜26 索子、27〜33 東南西北白發中（spec 8.1）。
public struct TileKind: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let index: Int

    public init?(index: Int) {
        guard (0..<34).contains(index) else { return nil }
        self.index = index
    }

    init(unchecked index: Int) {
        self.index = index
    }

    public enum Suit: Int, Sendable, Codable {
        case man, pin, sou, honor
    }

    /// 34種すべて（0〜33 の順）
    public static let all: [TileKind] = (0..<34).map { TileKind(unchecked: $0) }

    public static let east = TileKind(unchecked: 27)
    public static let south = TileKind(unchecked: 28)
    public static let west = TileKind(unchecked: 29)
    public static let north = TileKind(unchecked: 30)
    public static let white = TileKind(unchecked: 31)
    public static let green = TileKind(unchecked: 32)
    public static let red = TileKind(unchecked: 33)

    public var suit: Suit { index < 27 ? Suit(rawValue: index / 9)! : .honor }

    /// 数牌なら 1〜9、字牌なら nil
    public var number: Int? { index < 27 ? index % 9 + 1 : nil }

    public var isHonor: Bool { index >= 27 }
    public var isWind: Bool { (27...30).contains(index) }
    public var isDragon: Bool { index >= 31 }

    /// 么九牌（1・9・字牌）
    public var isTerminalOrHonor: Bool { index >= 27 || index % 9 == 0 || index % 9 == 8 }

    /// この牌をドラ表示牌としたときのドラ（9→1、北→東、中→白）。試作の doraOf と同じ。
    public var doraNext: TileKind {
        let i = index
        let n: Int
        if i < 27 {
            n = (i % 9 == 8) ? i - 8 : i + 1
        } else if i < 31 {
            n = (i == 30) ? 27 : i + 1
        } else {
            n = (i == 33) ? 31 : i + 1
        }
        return TileKind(unchecked: n)
    }

    public static func < (a: TileKind, b: TileKind) -> Bool { a.index < b.index }

    public var description: String { TileNotation.code(self) }
}

extension TileKind: Codable {
    public init(from decoder: any Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let t = TileNotation.parseTile(s), !t.isRed else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "牌の種類として読めません: \(s)"))
        }
        self = t.kind
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(TileNotation.code(self))
    }
}

/// 1枚の牌。種類と赤の印。
public struct Tile: Hashable, Sendable, CustomStringConvertible {
    public let kind: TileKind
    /// 赤五のときだけ true（kind は 5m / 5p / 5s）
    public let isRed: Bool

    public init(_ kind: TileKind, red: Bool = false) {
        precondition(!red || kind.number == 5, "赤にできるのは数牌の5だけ")
        self.kind = kind
        self.isRed = red
    }

    public var description: String { TileNotation.code(self) }
}

extension Tile: Codable {
    public init(from decoder: any Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let t = TileNotation.parseTile(s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "牌として読めません: \(s)"))
        }
        self = t
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(TileNotation.code(self))
    }
}
