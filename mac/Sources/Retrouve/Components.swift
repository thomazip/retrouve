import SwiftUI
import AppKit

/// Imagem vinda do motor local. Mostra a miniatura enquanto a foto inteira carrega.
struct RemoteImage: View {
    let path: String
    var placeholder: String? = nil
    var contentMode: ContentMode = .fill

    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let img = image ?? ImageStore.shared.cached(path) ?? placeholder.flatMap({ ImageStore.shared.cached($0) }) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                Theme.paper2.opacity(0.7)
            }
        }
        .task(id: path) {
            if let p = placeholder, ImageStore.shared.cached(p) == nil, image == nil {
                let thumb = await ImageStore.shared.image(p)
                if image == nil { withAnimation(.easeOut(duration: 0.25)) { image = thumb } }
            }
            let full = await ImageStore.shared.image(path)
            withAnimation(.easeOut(duration: 0.35)) { image = full }
        }
    }
}

/// Linhas centralizadas que quebram sozinhas (lista de pastas e de anos).
struct FlowLayout: Layout {
    var spacing: CGFloat = 22
    var lineSpacing: CGFloat = 4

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
            var x = bounds.minX + (bounds.width - row.w) / 2
            for i in row.idx {
                let s = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + row.h - s.height), proposal: ProposedViewSize(s))
                x += s.width + spacing
            }
            y += row.h + lineSpacing
        }
    }
}

/// Foto da grade: formato 4:5, sobe de leve no hover e mostra pasta e data.
struct PhotoCell: View {
    let photo: Photo
    let hidden: Bool
    let ns: Namespace.ID
    var action: () -> Void

    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(0.8, contentMode: .fit)
                .overlay {
                    if !hidden {
                        RemoteImage(path: "thumb/\(photo.id).jpg")
                            .matchedGeometryEffect(id: "grid-\(photo.id)", in: ns)
                    }
                }
                .clipShape(.rect(cornerRadius: 3))
                .shadow(color: .black.opacity(hover ? 0.22 : 0.08), radius: hover ? 22 : 6, y: hover ? 14 : 3)
                .scaleEffect(hover ? 1.025 : 1)
            HStack {
                Text(cleanFolder(photo.folder))
                Spacer(minLength: 8)
                Text(shortDate(photo.taken_at))
            }
            .caps(10.5)
            .lineLimit(1)
            .opacity(hover ? 1 : 0)
            .offset(y: hover ? 0 : -4)
        }
        .contentShape(.rect)
        .onHover { h in withAnimation(Theme.spring) { hover = h } }
        .onTapGesture(perform: action)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Foto de \(fullDate(photo.taken_at)), \(cleanFolder(photo.folder))")
    }
}

/// Botão de texto em maiúsculas do topo (Redescobrir, Arquivo, Atualizar).
struct CapsButton: View {
    let title: String
    var active = false
    var symbol: String? = nil
    var spinning = false
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: .semibold))
                            .symbolEffect(.rotate, options: .repeating, isActive: spinning)
                    }
                    Text(title)
                }
                .caps(14.5, color: active || hover ? Theme.ink : Theme.ink2)
                Circle().fill(Theme.ink).frame(width: 5, height: 5).opacity(active ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.2)) { hover = h } }
        .paperHalo()
    }
}
