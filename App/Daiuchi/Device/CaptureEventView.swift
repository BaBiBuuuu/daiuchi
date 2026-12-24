import AVKit
import SwiftUI

/// 音量ボタンで撮影する（AVCaptureEventInteraction、UR-404）。
/// カメラが動いているあいだ、音量ボタンを押すと音量は変わらず、ここに知らせが来る。
struct CaptureEventView: UIViewRepresentable {
    var enabled: Bool
    var onPress: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.isUserInteractionEnabled = true
        let c = context.coordinator
        let interaction = AVCaptureEventInteraction { event in
            if event.phase == .began { c.onPress?() }
        }
        interaction.isEnabled = enabled
        v.addInteraction(interaction)
        c.interaction = interaction
        c.onPress = onPress
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onPress = onPress
        context.coordinator.interaction?.isEnabled = enabled
    }

    final class Coordinator {
        var onPress: (() -> Void)?
        var interaction: AVCaptureEventInteraction?
    }
}
