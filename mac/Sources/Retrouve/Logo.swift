import SwiftUI

/// O nome do app: "RETROUVE" em Kalnia (caixa alta, traço que abre nas pontas, alto contraste; licença OFL).
/// Na abertura surge do desfoque com as letras afastadas, que se aproximam devagar até assentar (como um título de cinema).
/// Isso acontece uma vez só; depois (topo, menu flutuante, janela mudando de tamanho) aparece pronto.
struct TitleMark: View {
    var size: CGFloat = 40
    var color: Color? = nil        // nil = cor principal da paleta
    var animated = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on: Bool
    @MainActor private static var played = false

    init(size: CGFloat = 40, color: Color? = nil, animated: Bool = false) {
        self.size = size
        self.color = color
        self.animated = animated
        let settled = MainActor.assumeIsolated { !animated || TitleMark.played }
        _on = State(initialValue: settled)
    }

    /// Altura da linha do nome para um tamanho de letra (reserva o espaço antes de ele chegar).
    static func height(_ size: CGFloat) -> CGFloat { size * 1.15 }

    var body: some View {
        HStack(spacing: size * (on ? 0.05 : 0.6)) {
            ForEach(Array("RETROUVE".enumerated()), id: \.offset) { _, c in
                Text(String(c))
                    .font(.custom("Kalnia-Medium", size: size))
                    .foregroundStyle(color ?? Theme.ink)
            }
        }
        .fixedSize()
        .opacity(on ? 1 : 0)
        .blur(radius: on ? 0 : size * 0.25)
        .frame(height: Self.height(size))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Retrouve")
        .onAppear {
            guard !on else { return }
            Self.played = true
            if reduceMotion { on = true; return }
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 2.2).delay(0.25)) { on = true }
        }
    }
}
