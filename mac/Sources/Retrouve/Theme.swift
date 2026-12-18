import SwiftUI
import AppKit
import CoreText

/// Cores, fontes e texturas do "Salão clássico": marfim, tinta, céu do Constable e grão.
enum Theme {
    static let paper = Color(red: 0.949, green: 0.925, blue: 0.878)   // #F2ECE0
    static let paper2 = Color(red: 0.906, green: 0.875, blue: 0.808)  // #E7DFCE
    // Cor das letras: vem da paleta escolhida (Visualizar > Cor das letras)
    @MainActor static var ink: Color { Palettes.shared.current.ink }        // títulos, item ativo
    @MainActor static var ink2: Color { Palettes.shared.current.ink2 }      // datas, itens inativos, rótulos
    @MainActor static var faint: Color { Palettes.shared.current.faint }
    @MainActor static var accent: Color { Palettes.shared.current.accent }  // sublinhados e marcadores

    // Movimento (o mesmo do portfólio): expo-out para entradas e hovers, in-out para trocas de lugar.
    static let spring = Animation.spring(response: 0.55, dampingFraction: 1)
    static let softSpring = Animation.spring(response: 0.85, dampingFraction: 1)
    static func expo(_ d: Double = 0.9) -> Animation { .timingCurve(0.16, 1, 0.3, 1, duration: d) }
    static func glide(_ d: Double = 0.9) -> Animation { .timingCurve(0.76, 0, 0.24, 1, duration: d) }

    static func registerFonts() {
        for name in ["Switzer-Regular", "Switzer-Medium", "Switzer-Semibold", "PinyonScript-Regular", "Kalnia-Medium"] {
            let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
                ?? Bundle.main.url(forResource: name, withExtension: "ttf")
            if let url { CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil) }
        }
    }

    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        switch weight {
        case .semibold, .bold, .heavy, .black: return .custom("Switzer-Semibold", size: size)
        case .medium: return .custom("Switzer-Medium", size: size)
        default: return .custom("Switzer-Regular", size: size)
        }
    }
}

// MARK: - Zoom da página (pinça): dentro da página tudo cresce junto e é desenhado de novo no tamanho maior

private struct UIZoomKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues {
    /// Quanto a página está ampliada (1 = normal). Só vale dentro da página; menu flutuante e foto aberta ficam em 1.
    var uiZoom: CGFloat {
        get { self[UIZoomKey.self] }
        set { self[UIZoomKey.self] = newValue }
    }
}

/// Rótulo em maiúsculas espaçadas (menus, datas, contagens), no tamanho do zoom da página.
struct Caps: ViewModifier {
    let size: CGFloat
    let color: Color?          // nil = cor secundária da paleta
    @Environment(\.uiZoom) private var z
    func body(content: Content) -> some View {
        content.font(Theme.sans(size * z, .semibold)).tracking(size * 0.13 * z).textCase(.uppercase).foregroundStyle(color ?? Theme.ink2)
    }
}

/// Letra Switzer no tamanho do zoom da página.
struct Sans: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    @Environment(\.uiZoom) private var z
    func body(content: Content) -> some View { content.font(Theme.sans(size * z, weight)) }
}

extension View {
    func caps(_ size: CGFloat = 12, color: Color? = nil) -> some View { modifier(Caps(size: size, color: color)) }
    func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> some View { modifier(Sans(size: size, weight: weight)) }
}

// MARK: - Grão de filme

enum Grain {
    static let image: NSImage = {
        let w = 240, h = 240
        var px = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let v = UInt8.random(in: 0...255)
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v; px[i * 4 + 3] = 255
        }
        let cg: CGImage = px.withUnsafeMutableBytes { buf in
            let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return ctx.makeImage()!
        }
        return NSImage(cgImage: cg, size: NSSize(width: w / 2, height: h / 2))
    }()
}

struct GrainOverlay: View {
    var opacity: Double = 0.07
    var body: some View {
        Image(nsImage: Grain.image)
            .resizable(resizingMode: .tile)
            .opacity(opacity)
            .blendMode(.overlay)
            .allowsHitTesting(false)
            .ignoresSafeArea()
    }
}

// MARK: - Céu de John Constable (Estudo de nuvens, c. 1822, domínio público)

enum Sky {
    static let image: NSImage? = Bundle.main.url(forResource: "ceu", withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
}

/// Fundo pintado: sobe bem devagar com a rolagem e as nuvens andam sozinhas.
struct SkyBackground: View {
    var scroll: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drift = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .top) {
                Theme.paper
                if let img = Sky.image {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: w * 1.1, height: h * 1.9, alignment: .top)
                        .scaleEffect(drift ? 1.08 : 1, anchor: .center)
                        .offset(x: drift ? -w * 0.025 : -w * 0.05, y: -min(scroll * 0.035, h * 0.75) - h * 0.03)
                        .frame(width: w, height: h, alignment: .top)
                        .clipped()
                }
                LinearGradient(stops: [
                    .init(color: Theme.paper.opacity(0.24), location: 0),
                    .init(color: Theme.paper.opacity(0.40), location: 0.3),
                    .init(color: Theme.paper.opacity(0.56), location: 0.75),
                ], startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 38).repeatForever(autoreverses: true)) { drift = true }
        }
    }
}

func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { min(max(v, lo), hi) }

// MARK: - Paletas das letras (tons pastéis legíveis sobre o céu)

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct Palette: Identifiable {
    let id: String
    let name: String
    let ink: Color
    let ink2: Color
    let faint: Color
    let accent: Color
}

/// Contraste sobre o céu (fundo ~#CEC8B8) entre parênteses. Pastéis puros não dão para ler como letra (1,3:1),
/// então eles entram só como detalhe (sublinhados), e as letras usam tons pastel mais fundos.
@MainActor @Observable
final class Palettes {
    static let shared = Palettes()
    static let all: [Palette] = [
        // tons tirados da própria pintura do Constable: ardósia azulada (3,8:1) e malva (2,7:1)
        Palette(id: "ceu", name: "Céu (pastel da pintura)",
                ink: Color(hex: 0x4F6178), ink2: Color(hex: 0x7C7383), faint: Color(hex: 0x958D9A), accent: Color(hex: 0x4F6178)),
        // cores exatas da referência "Gravura azul" do quadro: azul #29499C (5,0:1) e o mesmo azul mais claro (3,0:1)
        Palette(id: "gravura", name: "Gravura azul",
                ink: Color(hex: 0x29499C), ink2: Color(hex: 0x5A6FA6), faint: Color(hex: 0x8D9BC0), accent: Color(hex: 0x29499C)),
        // cores exatas da paleta de Asteroid City do quadro: Million Dollar Red (3,7:1), Golden Dunes (2,0:1), Miami Teal nos sublinhados
        Palette(id: "asteroid", name: "Asteroid City",
                ink: Color(hex: 0xB2352F), ink2: Color(hex: 0xC27C41), faint: Color(hex: 0xC9A27E), accent: Color(hex: 0x57C2B0)),
        // sépia de foto antiga (5,0:1 e 2,6:1)
        Palette(id: "sepia", name: "Sépia",
                ink: Color(hex: 0x5C4A3B), ink2: Color(hex: 0x8A7462), faint: Color(hex: 0xA6927F), accent: Color(hex: 0x5C4A3B)),
        // azul bem escuro (azul-noite)
        Palette(id: "noite", name: "Azul-noite",
                ink: Color(hex: 0x1C2A44), ink2: Color(hex: 0x45536D), faint: Color(hex: 0x7A8499), accent: Color(hex: 0x1C2A44)),
        // marrom mais escuro
        Palette(id: "marrom", name: "Marrom escuro",
                ink: Color(hex: 0x3A291F), ink2: Color(hex: 0x5F4B3D), faint: Color(hex: 0x8C7A6B), accent: Color(hex: 0x3A291F)),
        // o preto de antes, para comparar
        Palette(id: "tinta", name: "Tinta (preto)",
                ink: Color(hex: 0x24231C), ink2: Color(hex: 0x47443A), faint: Color(hex: 0x6E6959), accent: Color(hex: 0x24231C)),
    ]
    private(set) var currentID: String = UserDefaults.standard.string(forKey: "paleta") ?? "noite"
    var current: Palette { Self.all.first { $0.id == currentID } ?? Self.all.last! }
    func pick(_ id: String) {
        currentID = id
        UserDefaults.standard.set(id, forKey: "paleta")
    }
}

/// Tamanhos e espaços que seguem a janela (nada de espaço fixo entre as partes).
/// Com zoom (z > 1), tudo sai multiplicado por z a partir da janela normal: a página fica igual, só maior.
struct Metrics {
    var w: CGFloat                 // largura da janela
    var h: CGFloat                 // altura da janela
    var z: CGFloat = 1             // zoom da página
    var W: CGFloat { w * z }       // largura da página
    func s(_ v: CGFloat) -> CGFloat { v * z }   // valores fixos também crescem com o zoom
    var edge: CGFloat { clamp(w * 0.04, 20, 72) * z }
    var section: CGFloat { clamp(h * 0.16, 64, 200) * z }
    var title: CGFloat { clamp(w * 0.044, 34, 78) * z }
    var search: CGFloat { clamp(w * 0.024, 22, 38) * z }
    var folder: CGFloat { clamp(w * 0.019, 19, 30) * z }
    var rowHeight: CGFloat { clamp(w * 0.2, 170, 380) * z }
    var gap: CGFloat { clamp(w * 0.016, 12, 26) * z }
    var strip: CGFloat { clamp(h * 0.2, 120, 210) * z }
    var mark: CGFloat { clamp(w * 0.035, 30, 54) * z }   // tamanho da letra do nome no topo
    var compact: Bool { w < 1000 }
}

/// Zoom de pinça da página, como no navegador: o arranjo não muda, a página só fica maior.
/// Durante a pinça a tela é ampliada como imagem (gesto fluido); ao soltar, a página é desenhada
/// de novo no tamanho novo (letras, traços e fotos nítidos, sem pixel aparente).
@MainActor @Observable
final class Zoom {
    static let shared = Zoom()
    static let range: ClosedRange<CGFloat> = 1...4
    var scale: CGFloat = 1              // zoom já assentado (a página é desenhada nesse tamanho)
    var live: CGFloat = 1               // multiplicador durante a pinça
    var anchor: UnitPoint = .center     // ponto da janela que fica parado
    var commitTick = 0                  // pedido de assentar o zoom (⌘+ ⌘− ⌘0)
    var panX: CGFloat = 0               // quanto a página ampliada andou para o lado
    var total: CGFloat { scale * live }
    func set(_ v: CGFloat) { scale = min(max(v, Self.range.lowerBound), Self.range.upperBound) }
    /// ⌘+ / ⌘− / ⌘0: mesmo caminho da pinça, centrado na janela.
    func step(_ factor: CGFloat) {
        anchor = .center
        live = min(max(factor, Self.range.lowerBound / scale), Self.range.upperBound / scale)
        commitTick += 1
    }
}
