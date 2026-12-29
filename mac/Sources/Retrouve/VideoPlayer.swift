import SwiftUI
import AVKit

/// Toca o vídeo com os controles do próprio macOS (tocar, barra de tempo, volume, tela cheia).
struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let v = AVPlayerView()
        v.controlsStyle = .inline
        v.showsFullScreenToggleButton = true
        v.videoGravity = .resizeAspect
        v.player = player
        return v
    }

    func updateNSView(_ v: AVPlayerView, context: Context) {
        if v.player !== player { v.player = player }
    }

    static func dismantleNSView(_ v: AVPlayerView, coordinator: ()) {
        v.player?.pause()
        v.player = nil
    }
}

/// Selo dos vídeos na grade: triângulo e duração, pequeno, no canto.
struct VideoBadge: View {
    let photo: Photo
    @Environment(\.uiZoom) private var z

    var body: some View {
        if let d = photo.duration {
            HStack(spacing: 4 * z) {
                Image(systemName: "play.fill").font(.system(size: 8 * z))
                Text(durationText(d)).font(Theme.sans(11 * z, .semibold)).monospacedDigit()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7 * z).padding(.vertical, 4 * z)
            .background(Capsule().fill(.black.opacity(0.42)))
            .padding(7 * z)
            .allowsHitTesting(false)
        }
    }
}

func durationText(_ s: Double) -> String {
    let t = Int(s.rounded())
    return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
}
