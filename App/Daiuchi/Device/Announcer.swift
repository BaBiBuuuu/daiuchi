import AVFoundation
import DaiuchiCore
import SwiftUI

/// 合図の種類（spec 9.3）
enum SignalKind {
    case discard, riichi, win, retake, info, pass

    var flashColor: Color {
        switch self {
        case .discard: return .yellow
        case .riichi: return .red
        case .win: return Color(red: 0.95, green: 0.76, blue: 0.3)
        case .retake: return .red
        case .info: return .blue
        case .pass: return .clear
        }
    }

    var flashCount: Int {
        switch self {
        case .discard: return 2
        case .riichi: return 3
        case .win: return 6
        case .retake: return 1
        case .info: return 1
        case .pass: return 0
        }
    }

    /// 背面ライト：(点灯秒, 消灯秒)
    var torch: [(Double, Double)] {
        switch self {
        case .discard: return [(0.15, 0.15), (0.15, 0.15)]
        case .riichi: return [(0.15, 0.15), (0.15, 0.15), (0.15, 0.15)]
        case .win: return [(0.5, 0.2), (0.5, 0.2), (0.5, 0.2)]
        case .retake: return [(0.6, 0.1)]
        case .info, .pass: return []
        }
    }

    /// 効果音（周波数の並び）
    var tones: [Double] {
        switch self {
        case .discard: return [784, 1046]
        case .riichi: return [660, 660, 990]
        case .win: return [880, 1108, 1320, 1760]
        case .retake: return [300, 220]
        case .info: return [523, 784]
        case .pass: return [330]
        }
    }

    static func of(_ i: Instruction) -> SignalKind {
        switch i {
        case let .discard(_, _, riichi): return riichi ? .riichi : .discard
        case .tsumo, .ron: return .win
        case .ronPass: return .pass
        case .retake, .notReady, .wrongDiscard: return .retake
        case .haipaiRecorded, .haipaiProgress, .newRound, .undone, .roundEnded: return .info
        }
    }
}

/// 指示を声・効果音・光で伝える（architecture.md 5.3節、UR-701〜704）。受け付けるのは Instruction だけ。
@MainActor
final class Announcer: NSObject, ObservableObject {
    private let synth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!

    /// 画面の点滅（PlayView が見る）
    @Published var flash: (color: Color, count: Int, id: Int)? = nil
    private var flashID = 0

    var speechRate: Double = 0.9
    var torchEnabled = true
    var onTorch: (([(Double, Double)]) -> Void)?
    /// 指示（打牌など）を話している間は true。テンキーの読み返しより指示を優先する
    private var speakingInstruction = false

    override init() {
        super.init()
        let session = AVAudioSession.sharedInstance()
        // マナーモードでも鳴らす（spec 9.2）
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        synth.delegate = self
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        try? engine.start()
    }

    func announce(_ i: Instruction) {
        let kind = SignalKind.of(i)
        playTones(kind.tones)
        if kind.flashCount > 0 {
            flashID += 1
            flash = (kind.flashColor, kind.flashCount, flashID)
        }
        if torchEnabled, !kind.torch.isEmpty { onTorch?(kind.torch) }
        if let text = Phrase.spoken(i) {
            // 効果音のあとに話す
            speakingInstruction = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08 * Double(kind.tones.count) + 0.1) {
                self.speak(text, instruction: true)
            }
        }
    }

    func speak(_ text: String) {
        speak(text, instruction: false)
    }

    private func speak(_ text: String, instruction: Bool, volume: Float = 1.0, faster: Double = 1.0) {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
        speakingInstruction = instruction
        let u = AVSpeechUtterance(string: text)
        u.voice = Self.japaneseVoice()
        u.rate = min(AVSpeechUtteranceMaximumSpeechRate,
                     Float(Double(AVSpeechUtteranceDefaultSpeechRate) * speechRate * faster))
        u.volume = volume
        synth.speak(u)
    }

    // MARK: - テンキーの読み返し（design/keypad-input.md 3.3節）

    enum Beep {
        case ok, tick, error

        var tones: [Double] {
            switch self {
            case .ok: return [1175]
            case .tick: return [1568]
            case .error: return [330, 247]
            }
        }
    }

    /// 短い音
    func beep(_ b: Beep) {
        playTones(b.tones)
    }

    /// テンキーの読み返し。ふだんより少し速く小さく話す。指示を話している間は、音だけにする
    func speakInfo(_ text: String) {
        if speakingInstruction && synth.isSpeaking {
            beep(.ok)
            return
        }
        speak(text, instruction: false, volume: 0.8, faster: 1.15)
    }

    private static func japaneseVoice() -> AVSpeechSynthesisVoice? {
        let ja = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == "ja-JP" }
        // 拡張版・プレミアムの声があればそれを使う
        return ja.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: "ja-JP")
    }

    private func playTones(_ freqs: [Double]) {
        guard !freqs.isEmpty else { return }
        if !engine.isRunning { try? engine.start() }
        let sr = format.sampleRate
        let noteLen = 0.16
        let frames = AVAudioFrameCount(sr * noteLen * Double(freqs.count))
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buf.frameLength = frames
        let data = buf.floatChannelData![0]
        let per = Int(sr * noteLen)
        for (n, f) in freqs.enumerated() {
            for k in 0..<per {
                let t = Double(k) / sr
                // 三角波。立ち上がり 20ms、その後に減衰
                let phase = (t * f).truncatingRemainder(dividingBy: 1)
                let tri = 4 * abs(phase - 0.5) - 1
                let env = t < 0.02 ? t / 0.02 : exp(-(t - 0.02) * 30)
                data[n * per + k] = Float(tri * env * 0.5)
            }
        }
        player.scheduleBuffer(buf, completionHandler: nil)
        if !player.isPlaying { player.play() }
    }
}

extension Announcer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in if !self.synth.isSpeaking { self.speakingInstruction = false } }
    }
}
