import SwiftUI
import AppKit
import CoreText

/// Cores, fontes e texturas do "Salão clássico": marfim, tinta, céu do Constable e grão.
enum Theme {
    static let paper = Color(red: 0.949, green: 0.925, blue: 0.878)   // #F2ECE0
    static let paper2 = Color(red: 0.906, green: 0.875, blue: 0.808)  // #E7DFCE
    static let ink = Color(red: 0.141, green: 0.137, blue: 0.110)     // #24231C
    static let ink2 = Color(red: 0.278, green: 0.267, blue: 0.227)    // #47443A
    static let faint = Color(red: 0.431, green: 0.412, blue: 0.349)   // #6E6959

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

    /// Toda letra do app passa por aqui, já multiplicada pelo zoom (pinça ou ⌘+ / ⌘−), e é desenhada nítida no tamanho novo.
    @MainActor static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        let size = size * Zoom.shared.scale
        switch weight {
        case .semibold, .bold, .heavy, .black: return .custom("Switzer-Semibold", size: size)
        case .medium: return .custom("Switzer-Medium", size: size)
        default: return .custom("Switzer-Regular", size: size)
        }
    }
}

extension View {
    /// Rótulo em maiúsculas espaçadas (menus, datas, contagens).
    func caps(_ size: CGFloat = 12, color: Color = Theme.ink2) -> some View {
        font(Theme.sans(size, .semibold)).tracking(size * 0.13 * Zoom.shared.scale).textCase(.uppercase).foregroundStyle(color)
    }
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

/// Tamanhos e espaços que seguem a janela (nada de espaço fixo entre as partes).
/// Os tamanhos de letra daqui passam por Theme.sans (que já aplica o zoom); os demais (fotos, espaços, nome) são multiplicados aqui.
struct Metrics {
    var w: CGFloat
    var h: CGFloat
    var s: CGFloat = 1                       // zoom do app
    var edge: CGFloat { clamp(w * 0.04, 20, 72) }
    var section: CGFloat { clamp(h * 0.16, 64, 200) * s }
    var title: CGFloat { clamp(w * 0.044, 34, 78) }
    var search: CGFloat { clamp(w * 0.024, 22, 38) }
    var folder: CGFloat { clamp(w * 0.019, 19, 30) }
    var rowHeight: CGFloat { clamp(w * 0.2, 170, 380) * s }
    var gap: CGFloat { clamp(w * 0.016, 12, 26) * s }
    var strip: CGFloat { clamp(h * 0.13, 80, 140) * s }
    var mark: CGFloat { clamp(w * 0.035, 30, 54) * s }   // tamanho da letra do nome no topo
    var compact: Bool { w / s < 1000 }
}

/// Zoom do app todo, como no navegador: a pinça amplia a tela na hora e, ao soltar, tudo é redesenhado nítido no tamanho novo.
@MainActor @Observable
final class Zoom {
    static let shared = Zoom()
    static let range: ClosedRange<CGFloat> = 0.8...1.8
    private(set) var scale: CGFloat
    init() {
        let v = UserDefaults.standard.double(forKey: "zoom")
        scale = v > 0 ? CGFloat(v) : 1
    }
    func set(_ v: CGFloat) {
        scale = min(max((v * 100).rounded() / 100, Self.range.lowerBound), Self.range.upperBound)
        UserDefaults.standard.set(Double(scale), forKey: "zoom")
    }
}
