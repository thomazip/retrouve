import SwiftUI
import AppKit
import ImageIO

// MARK: - Pinturas de fundo (domínio público), que se revezam

/// Uma pintura. A lista vem de fundos.json, a mesma da versão web (gerada por ferramentas/fundos.py).
struct Backdrop: Codable, Identifiable, Equatable {
    let id: String
    let tema: String
    let arquivo: String
    let autor: String
    let titulo: String
    let ano: String
    var label: String { "\(autor), \(titulo), \(ano)" }
}

/// Carrossel do fundo: troca sozinho num esfumado lento, ou fica fixo na pintura escolhida (Visualizar > Fundo).
@MainActor @Observable
final class Backdrops {
    static let shared = Backdrops()
    static let intervals: [(String, Double)] = [("30 segundos", 30), ("1 minuto", 60), ("5 minutos", 300), ("15 minutos", 900)]

    let all: [Backdrop]
    private(set) var current: Backdrop?
    private(set) var image: CGImage?
    /// Pintura fixa; nil = carrossel.
    private(set) var pinned: String?
    private(set) var interval: Double

    private var loop: Task<Void, Never>?
    private var loading: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        let url = Bundle.main.url(forResource: "fundos", withExtension: "json", subdirectory: "Fundos")
        let list = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Backdrop].self, from: $0) } ?? []
        all = list
        let saved = d.string(forKey: "fundo")
        pinned = list.contains { $0.id == saved } ? saved : nil
        let i = d.double(forKey: "fundoIntervalo")
        interval = Self.intervals.contains { $0.1 == i } ? i : 60
        // a primeira já aparece pronta na abertura
        let first = list.first { $0.id == pinned } ?? list.randomElement()
        current = first
        image = first.flatMap { Self.load($0.arquivo) }
        restart()
    }

    /// Na ordem em que os temas aparecem na lista (para o menu).
    var themes: [String] { all.reduce(into: []) { if !$0.contains($1.tema) { $0.append($1.tema) } } }

    var credit: String { current.map { "Ao fundo: \($0.label) · domínio público" } ?? "" }

    func pin(_ id: String?) {
        pinned = id
        UserDefaults.standard.set(id, forKey: "fundo")
        if let b = all.first(where: { $0.id == id }) { show(b, duration: 1.4) }
        restart()
    }

    func setInterval(_ s: Double) {
        interval = s
        UserDefaults.standard.set(s, forKey: "fundoIntervalo")
        restart()
    }

    /// Próxima da lista. Se havia uma fixa, a nova passa a ser a fixa.
    func next(duration: Double = 1.4) {
        guard !all.isEmpty else { return }
        let i = all.firstIndex { $0.id == current?.id } ?? -1
        let b = all[(i + 1) % all.count]
        if pinned != nil { pin(b.id) } else { show(b, duration: duration); restart() }
    }

    private func show(_ b: Backdrop, duration: Double) {
        guard b.id != current?.id else { return }
        loading?.cancel()
        loading = Task {
            // abre a imagem fora da tela principal, para a troca não engasgar
            let img = await Task.detached(priority: .utility) { Self.load(b.arquivo) }.value
            guard !Task.isCancelled, let img else { return }
            withAnimation(.easeInOut(duration: duration)) { current = b; image = img }
        }
    }

    private func restart() {
        loop?.cancel()
        guard pinned == nil, all.count > 1 else { return }
        let s = interval
        loop = Task { [weak self] in
            try? await Task.sleep(for: .seconds(s))
            guard !Task.isCancelled else { return }
            // com a janela escondida não troca (não gasta bateria à toa)
            if NSApp?.occlusionState.contains(.visible) == true { self?.next(duration: 5) } else { self?.restart() }
        }
    }

    nonisolated private static func load(_ file: String) -> CGImage? {
        let name = (file as NSString).deletingPathExtension
        guard let url = Bundle.main.url(forResource: name, withExtension: "jpg", subdirectory: "Fundos"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// Fundo pintado: sobe bem devagar com a rolagem, as nuvens andam sozinhas e uma pintura se desfaz na outra.
struct SkyBackground: View {
    var scroll: CGFloat
    private var backdrops: Backdrops { .shared }

    var body: some View {
        ZStack {
            Theme.paper
            if let b = backdrops.current, let img = backdrops.image {
                Painting(image: img, scroll: scroll)
                    .id(b.id)
                    .transition(.opacity)
            }
            LinearGradient(stops: [
                .init(color: Theme.paper.opacity(0.24), location: 0),
                .init(color: Theme.paper.opacity(0.40), location: 0.3),
                .init(color: Theme.paper.opacity(0.56), location: 0.75),
            ], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }
}

/// Uma pintura na parede; cada uma tem o seu próprio movimento, que começa quando ela entra.
private struct Painting: View {
    let image: CGImage
    var scroll: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            Image(decorative: image, scale: 1)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: w * 1.1, height: h * 1.25)   // o quadro quase inteiro, com folga para subir na rolagem
                .scaleEffect(drift ? 1.08 : 1, anchor: .center)
                .offset(x: drift ? -w * 0.025 : -w * 0.05, y: -min(scroll * 0.035, h * 0.18) - h * 0.03)
                .frame(width: w, height: h, alignment: .top)
                .clipped()
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 38).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}
