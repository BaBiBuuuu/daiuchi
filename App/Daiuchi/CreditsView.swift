import DaiuchiCore
import SwiftUI

/// クレジット（spec 12章）。学習に使った公開データ（CC BY 4.0）と、参考にしたソフトウェア（MIT）の出典とライセンスを表示する。
struct CreditsView: View {
    @EnvironmentObject var app: AppModel

    var body: some View {
        List {
            if let m = app.activeModel {
                Section("使っている認識モデル") {
                    Text(m.manifest.name)
                    Text(m.manifest.source).font(.caption).foregroundStyle(.secondary)
                }
                let credits = m.manifest.credits ?? []
                if !credits.isEmpty {
                    Section("学習に使ったデータ") {
                        ForEach(Array(credits.enumerated()), id: \.offset) { _, c in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name)
                                Text("\(c.license)\(c.version.map { "・版 \($0)" } ?? "")")
                                    .font(.caption).foregroundStyle(.secondary)
                                if let url = URL(string: c.url) {
                                    Link(c.url, destination: url).font(.caption)
                                }
                            }
                        }
                    }
                }
            } else {
                Text("認識モデルが読み込まれていません").foregroundStyle(.secondary)
            }
            Section("役と点数の計算") {
                Text("\(RulesAttribution.library) \(RulesAttribution.version)（MIT）を参考にしています。")
                if let url = URL(string: RulesAttribution.url) {
                    Link(RulesAttribution.url, destination: url).font(.caption)
                }
                DisclosureGroup("ライセンスの全文") {
                    Text(RulesAttribution.license).font(.caption2).textSelection(.enabled)
                }
            }
            Section("ライセンスについて") {
                Text("CC BY 4.0 のデータは、出典を表示する条件で使っています（https://creativecommons.org/licenses/by/4.0/）。")
                    .font(.caption)
            }
        }
        .navigationTitle("クレジット")
    }
}
