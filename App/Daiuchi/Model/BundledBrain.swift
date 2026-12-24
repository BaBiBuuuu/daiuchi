import DaiuchiCore

/// スマートモードの AI。何を入れるかはここだけで決める。
enum BundledBrain {
    static let shared: (any TableBrain)? = RulesBrain()
}
