import SwiftUI

/// 対局中の画面に、自動モードで牌を探す領域（手牌の領域）の枠を常に出す。
/// 鍵のボタンで「動かす」にすると、その場で枠を動かしたり大きさを変えたりできる。
/// - 枠の中をドラッグ：動かす
/// - 四隅の丸をドラッグ：大きさを変える
/// 映像はモザイクのまま（手牌の絵柄は見えない。UR-101）。
struct RegionOverlay: View {
    @EnvironmentObject var app: AppModel
    var editing: Bool

    /// ドラッグ中の枠（指を離したら設定に保存する）
    @State private var draft: CGRect?
    @State private var dragStart: CGRect?

    var body: some View {
        GeometryReader { geo in
            let shown = Self.shownImageRect(in: geo.size)
            let roi = draft ?? app.settings.roi
            let r = CGRect(x: shown.minX + roi.minX * shown.width, y: shown.minY + roi.minY * shown.height,
                           width: roi.width * shown.width, height: roi.height * shown.height)
            let visible = Self.visibleRange(shown: shown, screen: geo.size)

            ZStack(alignment: .topLeading) {
                Rectangle()
                    .stroke(Color.green.opacity(editing ? 1 : 0.8),
                            style: StrokeStyle(lineWidth: editing ? 3 : 2, dash: editing ? [] : [10, 6]))
                    .background(Color.green.opacity(editing ? 0.15 : 0))
                    .contentShape(Rectangle())
                    .frame(width: r.width, height: r.height)
                    .accessibilityElement()
                    .accessibilityIdentifier("regionFrame")
                    .accessibilityLabel("牌を探す領域")
                    // UI の試験で、設定に保存された枠を読むため（左, 上, 幅, 高さ を 0〜1000 で）
                    .accessibilityValue(String(format: "%.0f,%.0f,%.0f,%.0f", app.settings.roi.minX * 1000, app.settings.roi.minY * 1000,
                                               app.settings.roi.width * 1000, app.settings.roi.height * 1000))
                    .offset(x: r.minX, y: r.minY)
                    .highPriorityGesture(DragGesture().onChanged { g in
                        let s = dragStart ?? roi
                        dragStart = s
                        draft = Self.clamp(CGRect(x: s.minX + g.translation.width / shown.width,
                                                  y: s.minY + g.translation.height / shown.height,
                                                  width: s.width, height: s.height), visible: visible)
                    }.onEnded { _ in commit() }, including: editing ? .all : .none)

                Text(editing ? "中をドラッグで移動・角で大きさ" : "牌を探す領域")
                    .font(.caption.bold()).foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.green.opacity(editing ? 1 : 0.7), in: RoundedRectangle(cornerRadius: 4))
                    .offset(x: r.minX, y: max(0, r.minY - 22))
                    .allowsHitTesting(false)

                if editing {
                    ForEach(Corner.allCases, id: \.self) { c in
                        let p = c.point(in: r)
                        Circle().fill(Color.green)
                            .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                            .frame(width: 30, height: 30)
                            .frame(width: 54, height: 54)       // 指で押しやすいように広めに取る
                            .contentShape(Rectangle())
                            .offset(x: p.x - 27, y: p.y - 27)
                            .highPriorityGesture(DragGesture().onChanged { g in
                                let s = dragStart ?? roi
                                dragStart = s
                                draft = Self.clamp(c.resized(s, dx: g.translation.width / shown.width,
                                                             dy: g.translation.height / shown.height),
                                                   visible: visible)
                            }.onEnded { _ in commit() })
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .allowsHitTesting(editing)
    }

    private func commit() {
        if let d = draft { app.settings.roi = d }
        draft = nil
        dragStart = nil
    }

    // MARK: - 位置の計算

    /// 16:9 の映像を、画面いっぱいに（はみ出しは切って）表示したときの映像の位置。
    /// RootView のモザイク（aspectRatio .fill）と同じ置き方。
    static func shownImageRect(in screen: CGSize) -> CGRect {
        let aspect: CGFloat = 16.0 / 9.0
        let w = max(screen.width, screen.height * aspect)
        let h = w / aspect
        return CGRect(x: (screen.width - w) / 2, y: (screen.height - h) / 2, width: w, height: h)
    }

    /// 画面に見えている映像の範囲（0〜1）。枠がはみ出して角を押せなくならないようにする
    static func visibleRange(shown: CGRect, screen: CGSize) -> CGRect {
        let x0 = max(0, -shown.minX / shown.width), y0 = max(0, -shown.minY / shown.height)
        let x1 = min(1, (screen.width - shown.minX) / shown.width)
        let y1 = min(1, (screen.height - shown.minY) / shown.height)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    static func clamp(_ r: CGRect, visible v: CGRect) -> CGRect {
        let w = min(v.width, max(0.1, r.width)), h = min(v.height, max(0.05, r.height))
        let x = min(v.maxX - w, max(v.minX, r.minX)), y = min(v.maxY - h, max(v.minY, r.minY))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        func point(in r: CGRect) -> CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: r.minX, y: r.minY)
            case .topRight: return CGPoint(x: r.maxX, y: r.minY)
            case .bottomLeft: return CGPoint(x: r.minX, y: r.maxY)
            case .bottomRight: return CGPoint(x: r.maxX, y: r.maxY)
            }
        }

        /// 反対側の角を動かさずに、この角だけを動かす
        func resized(_ s: CGRect, dx: CGFloat, dy: CGFloat) -> CGRect {
            var x0 = s.minX, y0 = s.minY, x1 = s.maxX, y1 = s.maxY
            switch self {
            case .topLeft: x0 += dx; y0 += dy
            case .topRight: x1 += dx; y0 += dy
            case .bottomLeft: x0 += dx; y1 += dy
            case .bottomRight: x1 += dx; y1 += dy
            }
            // 小さくしすぎたときは、動かした角の側で止める
            if x1 - x0 < 0.1 { if self == .topLeft || self == .bottomLeft { x0 = x1 - 0.1 } else { x1 = x0 + 0.1 } }
            if y1 - y0 < 0.05 { if self == .topLeft || self == .topRight { y0 = y1 - 0.05 } else { y1 = y0 + 0.05 } }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }
}
