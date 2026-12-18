import SwiftUI
import AppKit

/// Foto aberta: grande, sem ocupar a tela toda, com a placa de dados embaixo (aparece ao mexer o mouse).
struct ViewerView: View {
    @Environment(Store.self) private var store
    let state: ViewerState
    let ns: Namespace.ID

    @State private var detail: Detail?
    @State private var plate = true
    @State private var hideTask: Task<Void, Never>?
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panBase: CGSize = .zero
    @State private var swipeX: CGFloat = 0
    @State private var monitor: Any?
    @State private var copied = false
    @FocusState private var focused: Bool

    private var photo: Photo { state.current }

    var body: some View {
        ZStack {
            Theme.paper
                .ignoresSafeArea()
                .onTapGesture {
                    // com a placa escondida, o primeiro clique só traz os controles de volta
                    if plate { store.closeViewer() } else { wake() }
                }

            image
                .padding(.top, 58)
                .padding(.horizontal, 120)
                .padding(.bottom, 150)

            arrows
            closeButton
            plateView
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.escape) { store.closeViewer(); return .handled }
        .onKeyPress(.leftArrow) { go(-1); return .handled }
        .onKeyPress(.rightArrow) { go(1); return .handled }
        .onKeyPress(.space) { store.closeViewer(); return .handled }
        .onContinuousHover { phase in if case .active = phase { wake() } }
        .onAppear {
            focused = true
            wake()
            installSwipe()
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
        .task(id: photo.id) {
            detail = nil
            resetZoom(animated: false)
            detail = try? await Backend.shared.get("api/photo/\(photo.id)")
        }
    }

    // MARK: foto

    private var image: some View {
        RemoteImage(path: "full/\(photo.id)", placeholder: "thumb/\(photo.id).jpg", contentMode: .fit)
            .aspectRatio(photo.ratio, contentMode: .fit)
            // só a foto clicada volta voando para o lugar; as outras deslizam ao trocar
            .matchedGeometryEffect(id: photo.id == state.openedId ? "\(state.origin)-\(photo.id)" : "step-\(photo.id)", in: ns)
            .shadow(color: .black.opacity(0.3), radius: 40, y: 26)
            .scaleEffect(zoom)
            .offset(x: pan.width + swipeX, y: pan.height)
            .id(photo.id)
            .transition(.asymmetric(insertion: .blurSlide(CGFloat(state.dir) * 56), removal: .opacity))
            .gesture(
                MagnifyGesture()
                    .onChanged { v in zoom = max(1, min(6, zoomBase * v.magnification)) }
                    .onEnded { _ in
                        zoomBase = zoom
                        if zoom < 1.05 { resetZoom(animated: true) }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        guard zoom > 1 else { return }
                        pan = CGSize(width: panBase.width + v.translation.width, height: panBase.height + v.translation.height)
                    }
                    .onEnded { _ in panBase = pan }
            )
            .onTapGesture(count: 2) {
                withAnimation(Theme.spring) {
                    if zoom > 1 { zoom = 1; zoomBase = 1; pan = .zero; panBase = .zero } else { zoom = 2.4; zoomBase = 2.4 }
                }
            }
    }

    private func resetZoom(animated: Bool) {
        let apply = { zoom = 1; zoomBase = 1; pan = .zero; panBase = .zero }
        if animated { withAnimation(Theme.spring, apply) } else { apply() }
    }

    private func go(_ d: Int) {
        guard zoom <= 1 else { return }
        store.step(d)
        wake()
    }

    // MARK: setas e fechar

    private var arrows: some View {
        HStack {
            GlassIcon(symbol: "chevron.left", help: "Anterior (←)") { go(-1) }
                .opacity(state.index > 0 ? 1 : 0)
            Spacer()
            GlassIcon(symbol: "chevron.right", help: "Próxima (→)") { go(1) }
                .opacity(state.index < state.list.count - 1 ? 1 : 0)
        }
        .padding(.horizontal, 30)
        .padding(.bottom, 90)
        .opacity(plate ? 1 : 0)
    }

    private var closeButton: some View {
        VStack {
            HStack {
                Spacer()
                GlassIcon(symbol: "xmark", help: "Fechar (Esc)") { store.closeViewer() }
            }
            Spacer()
        }
        .padding(.top, 22)
        .padding(.trailing, 26)
        .opacity(plate ? 1 : 0)
    }

    // MARK: placa de dados

    private var plateView: some View {
        VStack {
            Spacer()
            HStack(alignment: .bottom, spacing: 36) {
                VStack(alignment: .leading, spacing: 5) {
                    let time = timeOf(photo.taken_at)
                    (Text("\(cleanFolder(photo.folder)), ") +
                     Text("\(fullDate(photo.taken_at))\(time.isEmpty ? "" : ", \(time)")").foregroundStyle(Theme.ink2))
                        .font(Theme.sans(21, .semibold))
                        .tracking(-0.3)
                        .foregroundStyle(Theme.ink)
                    Text(techLine)
                        .font(Theme.sans(14, .medium))
                        .foregroundStyle(Theme.ink2)
                        .monospacedDigit()
                    if let tags = detail?.tags, !tags.isEmpty {
                        Text(tags.prefix(6).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "))
                            .font(Theme.sans(14))
                            .foregroundStyle(Theme.ink2)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    PlateButton(title: "Parecidas", symbol: "square.grid.2x2") { if let d = detail { store.showSimilar(d) } }
                    PlateButton(title: "Mostrar no Finder", symbol: "folder") { store.reveal(photo.id) }
                    PlateButton(title: copied ? "Copiada" : "Copiar", symbol: copied ? "checkmark" : "doc.on.doc") { copy() }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
            .frame(maxWidth: 1120)
            .glassEffect(.regular.tint(Theme.paper.opacity(0.45)), in: .rect(cornerRadius: 22))
            .padding(.horizontal, 40)
            .padding(.bottom, 26)
            .modifier(BlurFade(t: plate ? 0 : 1, y: 16, blur: 6))
            .onHover { h in if h { wake(hold: true) } }
        }
        .animation(Theme.expo(0.6), value: detail?.id)
        .reveal(delay: 0.25, y: 24, duration: 1.0)
    }

    private var techLine: String {
        guard let d = detail else { return " " }
        let parts: [String?] = [
            d.camera, d.lens,
            d.focal.map { "\(Int($0.rounded())) mm" },
            d.fnumber.map { "f/\($0.formatted())" },
            exposureText(d.exposure),
            d.iso.map { "ISO \(Int($0))" },
        ]
        let s = parts.compactMap { $0 }.joined(separator: "  ·  ")
        return s.isEmpty ? (d.filename ?? "") : s
    }

    private func copy() {
        guard let img = ImageStore.shared.cached("full/\(photo.id)") ?? ImageStore.shared.cached("thumb/\(photo.id).jpg") else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([img])
        withAnimation(Theme.spring) { copied = true }
        Task { try? await Task.sleep(for: .seconds(1.6)); withAnimation(Theme.spring) { copied = false } }
    }

    /// Mostra a placa e os botões; somem sozinhos depois de um tempo parado.
    private func wake(hold: Bool = false) {
        if !plate { withAnimation(Theme.expo(0.7)) { plate = true } }
        hideTask?.cancel()
        guard !hold else { return }
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.expo(0.9)) { plate = false }
        }
    }

    // MARK: deslizar com dois dedos no trackpad

    private func installSwipe() {
        var acc: CGFloat = 0
        var fired = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard store.viewer != nil, zoom <= 1, e.hasPreciseScrollingDeltas else { return e }
            if e.phase == .began { acc = 0; fired = false }
            if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) || acc != 0 {
                acc += e.scrollingDeltaX
                if !fired { swipeX = max(-90, min(90, acc * 0.6)) }
                if !fired, abs(acc) > 110 {
                    fired = true
                    let dir = acc < 0 ? 1 : -1
                    withAnimation(Theme.spring) { swipeX = 0 }
                    go(dir)
                }
            }
            if e.phase == .ended || e.phase == .cancelled || e.momentumPhase == .ended {
                acc = 0
                withAnimation(Theme.spring) { swipeX = 0 }
            }
            return nil
        }
    }
}

struct GlassIcon: View {
    let symbol: String
    var help: String = ""
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 46, height: 46)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(help)
    }
}

struct PlateButton: View {
    let title: String
    let symbol: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                Text(title).contentTransition(.opacity)
            }
            .font(Theme.sans(13, .semibold))
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14).padding(.vertical, 9)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
