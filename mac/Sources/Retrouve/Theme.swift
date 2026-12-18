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

    static let spring = Animation.spring(response: 0.5, dampingFraction: 0.86)
    static let softSpring = Animation.spring(response: 0.7, dampingFraction: 0.9)

    static func registerFonts() {
        for name in ["Switzer-Regular", "Switzer-Medium", "Switzer-Semibold", "PinyonScript-Regular"] {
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

extension View {
    /// Rótulo em maiúsculas espaçadas (menus, datas, contagens).
    func caps(_ size: CGFloat = 12, color: Color = Theme.ink2) -> some View {
        font(Theme.sans(size, .semibold)).tracking(size * 0.13).textCase(.uppercase).foregroundStyle(color)
    }
    /// Halo de papel bem suave: deixa as letras legíveis sobre as nuvens sem desenhar caixas.
    func paperHalo() -> some View {
        shadow(color: Theme.paper.opacity(0.95), radius: 7).shadow(color: Theme.paper.opacity(0.6), radius: 2)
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
                    .init(color: Theme.paper.opacity(0.14), location: 0),
                    .init(color: Theme.paper.opacity(0.34), location: 0.3),
                    .init(color: Theme.paper.opacity(0.52), location: 0.75),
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
