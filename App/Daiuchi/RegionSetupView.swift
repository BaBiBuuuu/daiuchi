import SwiftUI

/// 手牌の領域を決める（spec 6.1 の 2.）。手牌を並べる前に使う画面なので、カメラの映像をそのまま出してよい。
/// 枠を指でずらして動かし、右下の丸で大きさを変える。
struct RegionSetupView: View {
    @EnvironmentObject var app: AppModel
    @State private var roi = CGRect(x: 0.05, y: 0.35, width: 0.9, height: 0.4)
    @State private var dragStart: CGRect?

    var body: some View {
        VStack(spacing: 8) {
            Text("手牌を並べる前に設定してください（映像がそのまま映ります）")
                .font(.callout).foregroundStyle(.orange)
            GeometryReader { geo in
                let size = fitted(geo.size)
                ZStack(alignment: .topLeading) {
                    if let img = app.preview {
                        Image(decorative: img, scale: 1).resizable()
                            .frame(width: size.width, height: size.height)
                    } else {
                        Color.gray.opacity(0.3).frame(width: size.width, height: size.height)
                            .overlay(Text("映像を待っています…"))
                    }
                    let r = CGRect(x: roi.minX * size.width, y: roi.minY * size.height,
                                   width: roi.width * size.width, height: roi.height * size.height)
                    Rectangle()
                        .stroke(Color.green, lineWidth: 3)
                        .background(Color.green.opacity(0.12))
                        .frame(width: r.width, height: r.height)
                        .offset(x: r.minX, y: r.minY)
                        .gesture(DragGesture().onChanged { g in
                            let s = dragStart ?? roi
                            dragStart = s
                            roi = clamp(CGRect(x: s.minX + g.translation.width / size.width,
                                               y: s.minY + g.translation.height / size.height,
                                               width: s.width, height: s.height))
                        }.onEnded { _ in dragStart = nil })
                    Text("上家側").font(.caption.bold()).padding(4).background(.green)
                        .offset(x: r.minX, y: max(0, r.minY - 22))
                    Text("下家側").font(.caption.bold()).padding(4).background(.green)
                        .offset(x: max(0, r.maxX - 44), y: max(0, r.minY - 22))
                    Circle().fill(Color.green).frame(width: 30, height: 30)
                        .offset(x: r.maxX - 15, y: r.maxY - 15)
                        .gesture(DragGesture().onChanged { g in
                            let s = dragStart ?? roi
                            dragStart = s
                            roi = clamp(CGRect(x: s.minX, y: s.minY,
                                               width: s.width + g.translation.width / size.width,
                                               height: s.height + g.translation.height / size.height))
                        }.onEnded { _ in dragStart = nil })
                }
                .frame(width: size.width, height: size.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Text("ズーム ×\(app.settings.zoom, specifier: "%.1f")").font(.callout).monospacedDigit()
                Slider(value: Binding(get: { app.settings.zoom }, set: { app.setZoom($0, commit: true) }),
                       in: 1...CaptureService.maxZoom, step: 0.1)
            }
            .padding(.horizontal)
            Text("ズームを変えたら、枠を合わせ直してください。手牌が枠いっぱいに大きく写るほど読みやすくなります。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("元に戻す") { roi = CGRect(x: 0.05, y: 0.35, width: 0.9, height: 0.4) }
                Spacer()
                Button("この領域にする") { app.settings.roi = roi }
                    .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal)
        }
        .padding(.vertical, 8)
        .navigationTitle("手牌の領域")
        .onAppear {
            roi = app.settings.roi
            app.regionSetupActive = true
        }
        .onDisappear {
            app.regionSetupActive = false
        }
    }

    /// 16:9 の映像を、与えられた大きさに収める
    private func fitted(_ s: CGSize) -> CGSize {
        let aspect: CGFloat = 16.0 / 9.0
        return s.width / s.height > aspect
            ? CGSize(width: s.height * aspect, height: s.height)
            : CGSize(width: s.width, height: s.width / aspect)
    }

    private func clamp(_ r: CGRect) -> CGRect {
        let w = min(1, max(0.1, r.width)), h = min(1, max(0.05, r.height))
        let x = min(1 - w, max(0, r.minX)), y = min(1 - h, max(0, r.minY))
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
