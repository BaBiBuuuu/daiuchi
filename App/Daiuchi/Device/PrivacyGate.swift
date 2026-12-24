import LocalAuthentication

/// 秘匿を解く表示に入るときの本人確認（spec 11.1、UR-105）。Face ID かパスコード。
enum PrivacyGate {
    static func authenticate() async -> Bool {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            // パスコードも設定されていない端末では確かめようがないので通す
            return true
        }
        do {
            return try await ctx.evaluatePolicy(.deviceOwnerAuthentication,
                                                localizedReason: "デバッグ画面を開きます")
        } catch {
            return false
        }
    }
}
