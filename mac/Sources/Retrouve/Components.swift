import SwiftUI
import AppKit

// MARK: - Revelar: sair do desfoque, subir um pouco e assentar (expo-out)

/// t = 0 visível, t = 1 escondido (desfocado, transparente e deslocado).
struct BlurFade: ViewModifier {
    var t: Double
    var y: CGFloat = 18
    var x: CGFloat = 0
    var blur: CGFloat = 10
    func body(content: Content) -> some View {
        content
            .opacity(1 - t)
            .blur(radius: blur * t)
            .offset(x: x * t, y: y * t)
    }
}

extension AnyTransition {
    /// Entra saindo do desfoque e sobe; sai só desbotando.
    static var blurUp: AnyTransition {
        .asymmetric(insertion: .modifier(active: BlurFade(t: 1), identity: BlurFade(t: 0)), removal: .opacity)
    }
    /// Desliza de lado saindo do desfoque (troca de foto).
    static func blurSlide(_ x: CGFloat) -> AnyTransition {
        .modifier(active: BlurFade(t: 1, y: 0, x: x, blur: 8), identity: BlurFade(t: 0, y: 0, x: x, blur: 8))
    }
}

/// Aparece uma vez, quando a vista surge na tela.
struct Reveal: ViewModifier {
    var delay: Double = 0
    var y: CGFloat = 18
    var duration: Double = 1.1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .modifier(BlurFade(t: on ? 0 : 1, y: y))
            .onAppear {
                guard !on else { return }
                if reduceMotion { on = true; return }
                withAnimation(Theme.expo(duration).delay(delay)) { on = true }
            }
    }
}

/// Entra conforme a rolagem traz a vista de baixo para dentro da janela (preso à rolagem, sem salto).
struct ScrollIn: ViewModifier {
    var y: CGFloat = 40
    var blur: CGFloat = 6
    func body(content: Content) -> some View {
        // com zoom de pinça ligado, os efeitos de rolagem desligam (eles desfocariam o que está sendo ampliado)
        let off = Zoom.shared.total > 1.001
        return content.scrollTransition(topLeading: .identity, bottomTrailing: .interactive.threshold(.visible(0.25))) { c, phase in
            let v = off ? 0 : max(0, phase.value)
            return c
                .opacity(1 - v * 0.85)
                .blur(radius: blur * v)
                .scaleEffect(1 - v * 0.04)
                .offset(y: y * v)
        }
    }
}

/// Some aos poucos conforme sai pelo topo da janela, para não brigar com o que passa por cima.
struct ScrollOut: ViewModifier {
    func body(content: Content) -> some View {
        let off = Zoom.shared.total > 1.001
        return content.scrollTransition(topLeading: .interactive.threshold(.visible(0.98)), bottomTrailing: .identity) { c, phase in
            let v = off ? 0 : max(0, -phase.value)
            return c
                .opacity(1 - v)
                .blur(radius: 5 * v)
                .scaleEffect(1 - v * 0.03)
        }
    }
}

extension View {
    func scrollOut() -> some View { modifier(ScrollOut()) }
    func reveal(delay: Double = 0, y: CGFloat = 18, duration: Double = 1.1) -> some View {
        modifier(Reveal(delay: delay, y: y, duration: duration))
    }
    func scrollIn(y: CGFloat = 40, blur: CGFloat = 6) -> some View { modifier(ScrollIn(y: y, blur: blur)) }
}

/// Título que entra palavra por palavra, cada uma saindo do desfoque (como o título do portfólio).
struct RevealWords: View {
    let parts: [(String, Color)]
    let font: Font
    var size: CGFloat
    var tracking: CGFloat = 0
    var delay: Double = 0

    var body: some View {
        let words = parts.flatMap { p in p.0.split(separator: " ").map { (String($0), p.1) } }
        FlowLayout(spacing: size * 0.24, lineSpacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { i, w in
                Text(w.0)
                    .font(font)
                    .tracking(tracking)
                    .foregroundStyle(w.1)
                    .reveal(delay: delay + Double(i) * 0.07, y: size * 0.28, duration: 1.0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Título que sobe de trás de uma linha invisível, todas as palavras juntas, e assenta.
/// (Diferente do portfólio, que desfoca palavra por palavra da esquerda para a direita.)
struct RiseTitle: View {
    let parts: [(String, Color)]
    let font: Font
    var size: CGFloat
    var tracking: CGFloat = 0
    var delay: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var on = false

    var body: some View {
        let words = parts.flatMap { p in p.0.split(separator: " ").map { (String($0), p.1) } }
        FlowLayout(spacing: size * 0.24, lineSpacing: 0) {
            ForEach(Array(words.enumerated()), id: \.offset) { _, w in
                Text(w.0)
                    .font(font)
                    .tracking(tracking)
                    .foregroundStyle(w.1)
                    .padding(.bottom, size * 0.12)          // espaço para o "ç" e o "j" não serem cortados
                    .offset(y: on ? 0 : size * 1.15)
                    .opacity(on ? 1 : 0)
                    .clipped()
                    .padding(.bottom, -size * 0.12)
            }
        }
        .accessibilityElement(children: .combine)
        .onAppear {
            if reduceMotion { on = true; return }
            withAnimation(.timingCurve(0.22, 1, 0.36, 1, duration: 1.25).delay(delay)) { on = true }
        }
    }
}

// MARK: - Imagem do motor local

/// Imagem vinda do motor local. Surge saindo do desfoque; depois troca a miniatura pela foto inteira sem piscar.
struct RemoteImage: View {
    let path: String
    var placeholder: String? = nil
    var contentMode: ContentMode = .fill

    @State private var image: NSImage?
    @State private var shown: Bool

    init(path: String, placeholder: String? = nil, contentMode: ContentMode = .fill) {
        self.path = path
        self.placeholder = placeholder
        self.contentMode = contentMode
        let ready = MainActor.assumeIsolated {
            ImageStore.shared.cached(path) != nil || placeholder.map { ImageStore.shared.cached($0) != nil } == true
        }
        _shown = State(initialValue: ready)
    }

    var body: some View {
        ZStack {
            Theme.paper2.opacity(0.55)
            if let img = image ?? ImageStore.shared.cached(path) ?? placeholder.flatMap({ ImageStore.shared.cached($0) }) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
                    .modifier(BlurFade(t: shown ? 0 : 1, y: 0, blur: 10))
                    .scaleEffect(shown ? 1 : 1.05)
            }
        }
        .task(id: path) {
            if let p = placeholder, ImageStore.shared.cached(p) == nil, image == nil {
                let thumb = await ImageStore.shared.image(p)
                if image == nil { image = thumb; appear() }
            }
            image = await ImageStore.shared.image(path) ?? image
            appear()
        }
    }

    private func appear() {
        guard !shown else { return }
        withAnimation(Theme.expo(1.1)) { shown = true }
    }
}

// MARK: - Linhas que quebram sozinhas (pastas, anos, palavras do título)

struct FlowLayout: Layout {
    var spacing: CGFloat = 22
    var lineSpacing: CGFloat = 4
    var centered = true

    struct Row { var idx: [Int] = []; var w: CGFloat = 0; var h: CGFloat = 0 }

    private func rows(_ maxW: CGFloat, _ subviews: Subviews) -> [Row] {
        var out: [Row] = [], cur = Row()
        for (i, v) in subviews.enumerated() {
            let s = v.sizeThatFits(.unspecified)
            let add = cur.idx.isEmpty ? s.width : cur.w + spacing + s.width
            if add > maxW, !cur.idx.isEmpty { out.append(cur); cur = Row() }
            cur.w = cur.idx.isEmpty ? s.width : cur.w + spacing + s.width
            cur.h = max(cur.h, s.height)
            cur.idx.append(i)
        }
        if !cur.idx.isEmpty { out.append(cur) }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let r = rows(maxW, subviews)
        let h = r.reduce(0) { $0 + $1.h } + lineSpacing * CGFloat(max(r.count - 1, 0))
        return CGSize(width: proposal.width ?? (r.map(\.w).max() ?? 0), height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX + (centered ? (bounds.width - row.w) / 2 : 0)
            for i in row.idx {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + row.h - s.height), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += row.h + lineSpacing
        }
    }
}

// MARK: - Foto da grade

/// Tamanho vindo da linha justificada. No hover a foto cresce um pouco dentro da moldura e aparecem pasta e data.
struct PhotoCell: View {
    let photo: Photo
    let size: CGSize
    let hidden: Bool
    let ns: Namespace.ID
    var action: () -> Void

    @Environment(\.uiZoom) private var z
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8 * z) {
            Color.clear
                .frame(width: size.width, height: size.height)
                .overlay {
                    if !hidden {
                        // com zoom alto a miniatura (640 px) ficaria borrada: vem uma versão maior da foto
                        RemoteImage(path: z >= 1.5 ? "full/\(photo.id)?max=1800" : "thumb/\(photo.id).jpg",
                                    placeholder: z >= 1.5 ? "thumb/\(photo.id).jpg" : nil)
                            .scaleEffect(hover ? 1.045 : 1)
                            .matchedGeometryEffect(id: "grid-\(photo.id)", in: ns)
                            .transition(.identity)   // volta opaca, sem rastro
                    }
                }
                .overlay(alignment: .bottomTrailing) { if !hidden { VideoBadge(photo: photo) } }
                .clipShape(.rect(cornerRadius: 4 * z))
                .shadow(color: .black.opacity(hover ? 0.16 : 0.07), radius: (hover ? 18 : 6) * z, y: (hover ? 10 : 3) * z)
            HStack {
                Text(cleanFolder(photo.folder))
                Spacer(minLength: 8 * z)
                Text(shortDate(photo.taken_at))
            }
            .caps(10.5)
            .lineLimit(1)
            .modifier(BlurFade(t: hover ? 0 : 1, y: -4, blur: 4))
        }
        .contentShape(.rect)
        .onHover { h in withAnimation(Theme.expo(h ? 0.9 : 0.6)) { hover = h } }
        .onTapGesture(perform: action)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(photo.isVideo ? "Vídeo" : "Foto") de \(fullDate(photo.taken_at)), \(cleanFolder(photo.folder))")
    }
}

// MARK: - Botão de texto do topo (Redescobrir, Arquivo, Atualizar)

struct CapsButton: View {
    let title: String
    var size: CGFloat = 14.5
    var active = false
    var symbol: String? = nil
    var spinning = false
    var action: () -> Void
    @Environment(\.uiZoom) private var z
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                HStack(spacing: 8 * z) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: size * 0.9 * z, weight: .semibold))
                            .symbolEffect(.rotate, options: .repeating, isActive: spinning)
                    }
                    Text(title).contentTransition(.numericText())
                }
                .caps(size, color: active || hover ? Theme.ink : Theme.ink2)
            }
            .overlay(alignment: .bottom) {
                Capsule().fill(Theme.accent)
                    .frame(width: (active ? 18 : (hover ? 10 : 0)) * z, height: 2 * z)
                    .opacity(active || hover ? 1 : 0)
                    .offset(y: 8 * z)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.expo(0.5)) { hover = h } }
        .animation(Theme.expo(0.7), value: active)
    }
}
