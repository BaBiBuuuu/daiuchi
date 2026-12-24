import DaiuchiCore
import GameController
import SwiftUI
import UIKit

/// テンキー（ハードウェアキーボード）のキーを受け取る（design/keypad-input.md 5.1節）。
/// 文字ではなくキーの番号（USB HID の Usage）を渡すので、日本語入力や Num Lock の状態に左右されにくい。
struct KeypadCaptureView: UIViewRepresentable {
    var enabled: Bool
    var onKey: (Int) -> Void

    func makeUIView(context: Context) -> KeyView {
        let v = KeyView()
        v.onKey = onKey
        v.enabled = enabled
        return v
    }

    func updateUIView(_ v: KeyView, context: Context) {
        v.onKey = onKey
        v.enabled = enabled
        if enabled && !v.isFirstResponder { DispatchQueue.main.async { v.becomeFirstResponder() } }
    }

    final class KeyView: UIView {
        var onKey: ((Int) -> Void)?
        var enabled = true

        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { DispatchQueue.main.async { self.becomeFirstResponder() } }
        }

        private var lastBackspace = 0.0

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            var handled = false
            for p in presses {
                guard let key = p.key else { continue }
                let code = key.keyCode.rawValue
                if code == 0x2A { lastBackspace = CACurrentMediaTime() }
                if enabled { onKey?(code) }
                handled = true
            }
            if !handled { super.pressesBegan(presses, with: event) }
        }

        // Backspace は、文字の削除として扱われて pressesBegan に届かないことがあるので、キーコマンドでも受け取る
        override var keyCommands: [UIKeyCommand]? {
            let c = UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: [], action: #selector(backspace))
            c.wantsPriorityOverSystemBehavior = true
            return [c]
        }

        @objc private func backspace() {
            // pressesBegan でも届いていたら、2回にしない
            guard CACurrentMediaTime() - lastBackspace > 0.15 else { return }
            if enabled { onKey?(0x2A) }
        }
    }
}

/// テンキーのつながり・切れを知らせる（GameController の GCKeyboard）
@MainActor
final class KeyboardMonitor: ObservableObject {
    @Published private(set) var connected = GCKeyboard.coalesced != nil
    var onChange: ((Bool) -> Void)?
    private var tokens: [NSObjectProtocol] = []

    init() {
        let nc = NotificationCenter.default
        tokens.append(nc.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.set(true) }
        })
        tokens.append(nc.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.set(GCKeyboard.coalesced != nil) }
        })
    }

    private func set(_ c: Bool) {
        guard c != connected else { return }
        connected = c
        onChange?(c)
    }
}

/// テンキーの入力の読み返しの文（公開の情報だけ。手牌の情報は含めない）
enum KeypadPhrase {
    static func tile(_ t: Tile) -> String { Phrase.displayName(t) }

    static func playerName(_ i: Int) -> String { ["自分", "下家", "対面", "上家"][i] }

    static func accepted(_ input: PublicInput, seat: Seat?) -> String {
        switch input {
        case let .discard(t, _):
            return (seat.map { $0.name + "、" } ?? "") + tile(t)
        case let .call(seat, exposed) where exposed.count == 4 && Set(exposed.map(\.kind)).count == 1:
            return "\(seat.name)、暗槓、" + tile(exposed[0])
        case let .call(seat, exposed):
            return "\(seat.name)、鳴き" + (exposed.isEmpty ? "" : "、" + exposed.map(tile).joined(separator: " "))
        case let .riichi(seat):
            return "\(seat.name)、リーチ"
        case let .fixLastSeat(seat):
            return "席を直しました、\(seat.name)"
        case let .dora(k):
            return "ドラ表示、\(tile(Tile(k)))"
        case let .redDora(k):
            return "ドラ表示、\(tile(Tile(k, red: true)))"
        case let .bakaze(k):
            return "場風、\(tile(Tile(k)))"
        case let .jikaze(k):
            return "自風、\(tile(Tile(k)))"
        case let .score(player, points):
            return "\(playerName(player))、\(points)点"
        case .tsumogiri:
            return "ツモ切り"
        case let .roundInfo(kyoku, honba, kyotaku):
            return "\(kyoku)局、\(honba)本場、供託\(kyotaku)"
        }
    }

    static func rejected(_ e: PublicInputError) -> String {
        switch e {
        case let .fifthTile(k): return "\(tile(Tile(k)))は、もう4枚見えています"
        case .noDiscardToCall: return "鳴かれる捨て牌がありません"
        case .notWind: return "東南西北を入れてください"
        case .tooManyDora: return "ドラ表示は、これ以上入れられません"
        case .nothingToUndo: return "取り消すものがありません"
        case .roundFinished: return "局が終わったので、取り消せません"
        }
    }

    static func keypadError(_ e: KeypadError) -> String? {
        switch e {
        case .suitWithoutNumber: return "先に数字を押してください"
        case .impossibleTile: return "その牌はありません"
        case .seatNeeded: return "席の番号を押してください"
        case .notInThisMode: return "このモードでは使えません"
        case .timeout: return nil
        }
    }

    static func undone(_ input: PublicInput) -> String {
        "取り消し、" + accepted(input, seat: nil)
    }
}
