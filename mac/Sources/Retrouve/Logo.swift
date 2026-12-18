import SwiftUI
import AppKit
import CoreText

/// Contorno das letras da Pinyon Script, tirado do CoreText, para o nome poder "se escrever".
enum GlyphPath {
    static func make(_ text: String, fontName: String = "PinyonScript-Regular", size: CGFloat = 150) -> Path {
        let font = NSFont(name: fontName, size: size) ?? NSFont.systemFont(ofSize: size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        let out = CGMutablePath()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            let attrs = CTRunGetAttributes(run) as NSDictionary
            let runFont = attrs[kCTFontAttributeName as String] as! CTFont
            var glyphs = [CGGlyph](repeating: 0, count: n)
            var pos = [CGPoint](repeating: .zero, count: n)
            CTRunGetGlyphs(run, CFRange(location: 0, length: n), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: n), &pos)
            for i in 0..<n {
                guard let g = CTFontCreatePathForGlyph(runFont, glyphs[i], nil) else { continue }
                // CoreText desenha com y para cima; a tela usa y para baixo.
                out.addPath(g, transform: CGAffineTransform(translationX: pos[i].x, y: pos[i].y).scaledBy(x: 1, y: -1))
            }
        }
        return Path(out)
    }
}

/// Encaixa um contorno no espaço disponível, mantendo a proporção.
struct FittedPath: Shape {
    let base: Path
    func path(in rect: CGRect) -> Path {
        let b = base.boundingRect
        guard b.width > 0, b.height > 0 else { return Path() }
        let s = min(rect.width / b.width, rect.height / b.height)
        let dx = rect.minX + (rect.width - b.width * s) / 2, dy = rect.minY + (rect.height - b.height * s) / 2
        return base.applying(CGAffineTransform(translationX: dx, y: dy).scaledBy(x: s, y: s).translatedBy(x: -b.minX, y: -b.minY))
    }
}

/// O nome "Retrouve" em letra cursiva: primeiro o traço corre letra por letra, depois a tinta preenche.
struct ScriptLogo: View {
    var width: CGFloat = 420
    var color: Color = Theme.ink
    var replayOnHover = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stroke: CGFloat = 0
    @State private var ink: Double = 0
    @State private var lastWrite = Date.distantPast
    private static let path = GlyphPath.make("Retrouve")

    var body: some View {
        let b = Self.path.boundingRect
        let shape = FittedPath(base: Self.path)
        ZStack {
            shape.trim(from: 0, to: stroke)
                .stroke(color, style: StrokeStyle(lineWidth: 1.1, lineCap: .round, lineJoin: .round))
                .opacity(1 - ink * 0.9)
            shape.fill(color).opacity(ink)
        }
        .frame(width: width, height: width * b.height / max(b.width, 1))
        .accessibilityLabel("Retrouve")
        .onAppear(perform: write)
        .onHover { inside in
            if inside, replayOnHover, Date().timeIntervalSince(lastWrite) > 4 { write() }
        }
    }

    func write() {
        lastWrite = Date()
        guard !reduceMotion else { stroke = 1; ink = 1; return }
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { stroke = 0; ink = 0 }
        withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: 2.3)) { stroke = 1 }
        withAnimation(.easeOut(duration: 1.0).delay(1.7)) { ink = 1 }
    }
}
