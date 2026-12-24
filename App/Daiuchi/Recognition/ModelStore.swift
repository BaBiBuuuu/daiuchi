import CoreML
import Foundation

/// 認識モデルの説明ファイル（tools/model-convert/convert_pattern_a.py が作る manifest.json）
struct ModelManifest: Codable {
    struct Stage: Codable {
        var file: String
        var kind: String
        var inputSize: Int
        /// 入力の幅と高さ（省略時は inputSize の正方形）
        var inputWidth: Int?
        var inputHeight: Int?
        /// 検出：重なりがこの割合を超える枠を、同じ牌とみなして消す（省略時は 0.7）
        var nmsIoU: Double?
        var labels: [String]
    }
    /// 学習に使った公開データの出典（CC BY 4.0 の表示義務。クレジット画面に出す）
    struct Credit: Codable {
        var name: String
        var url: String
        var license: String
        var version: String?
    }
    var credits: [Credit]?
    var formatVersion: Int
    var name: String
    var pattern: String
    var source: String
    var revision: String?
    var obtained: String
    var stages: [String: Stage]
}

/// 読み込んだモデル1つ分
struct InstalledModel: Identifiable, Equatable {
    var id: String          // フォルダ名
    var folder: URL
    var manifest: ModelManifest

    static func == (a: InstalledModel, b: InstalledModel) -> Bool { a.id == b.id }

    /// アプリに同梱したモデル（消せない）
    var isBundled: Bool { id == ModelStore.bundledID }

    var title: String { "\(isBundled ? "同梱：" : "")\(manifest.name)（パターン \(manifest.pattern)、\(manifest.obtained)）" }
}

/// 認識モデルの読み込み・変換・一覧（spec 5.6節）
/// 「ファイル」アプリで zip を展開したフォルダ（manifest.json と .mlpackage が入ったもの）を受け取り、
/// 端末内でコンパイルして書類フォルダの Models/ に保存する。
enum ModelStore {
    static var root: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return docs.appendingPathComponent("Models", isDirectory: true)
    }

    static let bundledID = "bundled"

    /// アプリに同梱したモデル（ビルドのときに BundledModel フォルダとして入れる。コンパイル済みの .mlmodelc と manifest.json）
    static func bundled() -> InstalledModel? {
        guard let dir = Bundle.main.url(forResource: "BundledModel", withExtension: nil),
              let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              let m = try? JSONDecoder().decode(ModelManifest.self, from: data) else { return nil }
        return InstalledModel(id: bundledID, folder: dir, manifest: m)
    }

    /// 同梱のモデル（あれば先頭）と、読み込んだモデル
    static func list() -> [InstalledModel] {
        (bundled().map { [$0] } ?? []) + installed()
    }

    static func installed() -> [InstalledModel] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
                  let m = try? JSONDecoder().decode(ModelManifest.self, from: data) else { return nil }
            return InstalledModel(id: dir.lastPathComponent, folder: dir, manifest: m)
        }.sorted { $0.id < $1.id }
    }

    enum ImportError: LocalizedError {
        case noManifest
        case missingStage(String)
        var errorDescription: String? {
            switch self {
            case .noManifest: return "manifest.json が見つかりません。zip を展開したフォルダを選んでください。"
            case let .missingStage(s): return "モデルの段 \(s) がありません。"
            }
        }
    }

    /// 選んだフォルダから読み込む。manifest.json がフォルダの直下か、1つ下の階層にあればよい。
    static func importFolder(_ picked: URL) async throws -> InstalledModel {
        let access = picked.startAccessingSecurityScopedResource()
        defer { if access { picked.stopAccessingSecurityScopedResource() } }

        let fm = FileManager.default
        var src = picked
        if !fm.fileExists(atPath: src.appendingPathComponent("manifest.json").path) {
            let subs = (try? fm.contentsOfDirectory(at: picked, includingPropertiesForKeys: nil)) ?? []
            guard let sub = subs.first(where: { fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) })
            else { throw ImportError.noManifest }
            src = sub
        }
        let data = try Data(contentsOf: src.appendingPathComponent("manifest.json"))
        let manifest = try JSONDecoder().decode(ModelManifest.self, from: data)
        for need in ["detector", "classifier"] where manifest.stages[need] == nil {
            throw ImportError.missingStage(need)
        }

        let id = "\(manifest.pattern)-\(manifest.obtained)-\(Int(Date().timeIntervalSince1970))"
        let dst = root.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        try data.write(to: dst.appendingPathComponent("manifest.json"))

        // 各段を端末内でコンパイルして .mlmodelc として保存する
        for (key, stage) in manifest.stages {
            let pkg = src.appendingPathComponent(stage.file)
            guard fm.fileExists(atPath: pkg.path) else {
                if key == "regions" { continue }   // regions は自動モード用。なくてもよい
                throw ImportError.missingStage(key)
            }
            let compiled = try await MLModel.compileModel(at: pkg)
            let target = dst.appendingPathComponent("\(key).mlmodelc")
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.moveItem(at: compiled, to: target)
        }
        return InstalledModel(id: id, folder: dst, manifest: manifest)
    }

    static func delete(_ model: InstalledModel) throws {
        guard !model.isBundled else { return }
        try FileManager.default.removeItem(at: model.folder)
    }
}
