import SwiftUI
import AppKit
import AVKit

/// Foto aberta: grande, sem ocupar a tela toda. A placa de dados aparece só com o mouse na faixa de baixo;
/// zoom e movimento como no Pré-Visualização (pinça no ponto do cursor, dois dedos movem a foto ampliada).
struct ViewerView: View {
    @Environment(Store.self) private var store
    let state: ViewerState
    let ns: Namespace.ID

    @State private var detail: Detail?
    @State private var plate = false          // placa de dados (faixa de baixo)
    @State private var controls = true        // fechar e setas (qualquer movimento)
    @State private var hideTask: Task<Void, Never>?
    @State private var plateTask: Task<Void, Never>?
    @State private var cursor: CGPoint = .zero
    @State private var zoom: CGFloat = 1
    @State private var zoomBase: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var panBase: CGSize = .zero
    @State private var swipeX: CGFloat = 0
    @State private var monitor: Any?
    @State private var copied = false
    @State private var editingTags = false
    @State private var player: AVPlayer?      // só quando o item aberto é um vídeo
    @FocusState private var focused: Bool

    private var photo: Photo { state.current }

    var body: some View {
        ZStack {
            Theme.paper
                .ignoresSafeArea()
                .onTapGesture {
                    // com os controles escondidos, o primeiro clique só os traz de volta
                    if controls { store.closeViewer() } else { wake() }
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
        .onKeyPress(.space) {
            // no vídeo, espaço toca e pausa; na foto, fecha
            if let player { player.rate == 0 ? player.play() : player.pause() } else { store.closeViewer() }
            return .handled
        }
        .onContinuousHover { phase in
            guard case .active(let p) = phase else { return }
            cursor = p
            wake()
            setPlate(p.y > store.viewport.height - 200)
        }
        .onAppear {
            focused = true
            wake()
            installSwipe()
        }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            stopVideo()
        }
        .task(id: photo.id) {
            detail = nil
            stopVideo()
            resetZoom(animated: false)
            let id = photo.id
            if photo.isVideo {
                // a capa voa para o lugar primeiro; o player entra por cima quando ela para
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled, photo.id == id else { return }
                let p = AVPlayer(url: Backend.base.appending(path: "video/\(id).mp4"))
                withAnimation(Theme.expo(0.4)) { player = p }
                p.play()
            }
            detail = try? await Backend.shared.get("api/photo/\(photo.id)")
        }
    }

    // MARK: foto

    private var image: some View {
        RemoteImage(path: "full/\(photo.id)", placeholder: "thumb/\(photo.id).jpg", contentMode: .fit)
            .aspectRatio(photo.ratio, contentMode: .fit)
            .overlay { if photo.isVideo, let player { PlayerView(player: player).transition(.opacity) } }
            // só a foto clicada volta voando para o lugar; as outras deslizam ao trocar
            .matchedGeometryEffect(id: photo.id == state.openedId ? "\(state.origin)-\(photo.id)" : "step-\(photo.id)", in: ns)
            .shadow(color: .black.opacity(0.3), radius: 40, y: 26)
            .scaleEffect(zoom)
            .offset(x: pan.width + swipeX, y: pan.height)
            .id(photo.id)
            .transition(.asymmetric(insertion: .blurSlide(CGFloat(state.dir) * 56), removal: .opacity))
            .gesture(
                MagnifyGesture()
                    .onChanged { v in
                        guard !photo.isVideo else { return }
                        // amplia em volta do ponto onde está o cursor (o ponto embaixo dos dedos fica parado)
                        let z = max(1, min(8, zoomBase * v.magnification))
                        let a = anchor
                        let k = z / zoomBase
                        zoom = z
                        pan = clampPan(CGSize(width: a.width - (a.width - panBase.width) * k,
                                              height: a.height - (a.height - panBase.height) * k), z)
                    }
                    .onEnded { _ in
                        guard !photo.isVideo else { return }
                        zoomBase = zoom
                        panBase = pan
                        if zoom < 1.05 { resetZoom(animated: true) }
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { v in
                        guard zoom > 1 else { return }
                        pan = clampPan(CGSize(width: panBase.width + v.translation.width, height: panBase.height + v.translation.height), zoom)
                    }
                    .onEnded { _ in panBase = pan }
            )
            .onTapGesture(count: 2) {
                guard !photo.isVideo else { return }
                withAnimation(Theme.expo(0.7)) {
                    if zoom > 1 {
                        zoom = 1; zoomBase = 1; pan = .zero; panBase = .zero
                    } else {
                        let a = anchor
                        zoom = 2.4; zoomBase = 2.4
                        pan = clampPan(CGSize(width: a.width - a.width * 2.4, height: a.height - a.height * 2.4), 2.4)
                        panBase = pan
                    }
                }
            }
    }

    // MARK: geometria da foto na tela (para o zoom e o movimento pararem nas bordas)

    private var area: CGSize { store.viewport }
    /// Centro da foto sem zoom (a foto fica entre 58 pt do topo e 150 pt de baixo).
    private var center: CGPoint { CGPoint(x: area.width / 2, y: (58 + area.height - 150) / 2) }
    /// Tamanho da foto sem zoom.
    private var fitted: CGSize {
        let aw = max(area.width - 240, 1), ah = max(area.height - 208, 1), r = photo.ratio
        return r > aw / ah ? CGSize(width: aw, height: aw / r) : CGSize(width: ah * r, height: ah)
    }
    /// Cursor em relação ao centro da foto.
    private var anchor: CGSize { CGSize(width: cursor.x - center.x, height: cursor.y - center.y) }

    /// Com zoom, a foto anda até a borda dela encostar na borda da janela, e não além.
    private func clampPan(_ p: CGSize, _ z: CGFloat) -> CGSize {
        let w = fitted.width * z, h = fitted.height * z
        let x1 = w / 2 - center.x, x2 = area.width - center.x - w / 2
        let y1 = h / 2 - center.y, y2 = area.height - center.y - h / 2
        return CGSize(width: min(max(p.width, min(x1, x2)), max(x1, x2)),
                      height: min(max(p.height, min(y1, y2)), max(y1, y2)))
    }

    private func resetZoom(animated: Bool) {
        let apply = { zoom = 1; zoomBase = 1; pan = .zero; panBase = .zero }
        if animated { withAnimation(Theme.spring, apply) } else { apply() }
    }

    private func stopVideo() {
        player?.pause()
        player = nil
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
        .opacity(controls && zoom <= 1 ? 1 : 0)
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
        .opacity(controls ? 1 : 0)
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
                    if let d = detail {
                        HStack(spacing: 8) {
                            Text(d.tags.isEmpty ? "sem tags" : d.tags.prefix(8).map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: ", "))
                                .font(Theme.sans(14))
                                .foregroundStyle(Theme.ink2)
                            Button { editingTags = true } label: {
                                Image(systemName: "pencil").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink2)
                                    .padding(4).contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .help("Corrigir as tags desta foto")
                            .popover(isPresented: $editingTags, arrowEdge: .top) {
                                TagEditor(tags: d.tags.map { $0.replacingOccurrences(of: "_", with: " ") }) { new in
                                    if let r: TagsReply = try? await Backend.shared.post("api/photo/\(d.id)/tags", json: ["tags": new]), r.ok == true {
                                        detail = try? await Backend.shared.get("api/photo/\(d.id)")
                                    }
                                }
                            }
                        }
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    PlateButton(title: "Parecidas", symbol: "square.grid.2x2") { if let d = detail { store.showSimilar(d) } }
                    PlateButton(title: "Mostrar no Finder", symbol: "folder") { store.reveal(photo.id) }
                    if !photo.isVideo { PlateButton(title: copied ? "Copiada" : "Copiar", symbol: copied ? "checkmark" : "doc.on.doc") { copy() } }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 18)
            .frame(maxWidth: 1120)
            .glassEffect(.regular.tint(Theme.paper.opacity(0.45)), in: .rect(cornerRadius: 22))
            .padding(.horizontal, 40)
            .padding(.bottom, 26)
            .modifier(BlurFade(t: plate ? 0 : 1, y: 16, blur: 6))
            .allowsHitTesting(plate)
        }
        .animation(Theme.expo(0.6), value: detail?.id)
    }

    private var techLine: String {
        guard let d = detail else { return " " }
        let parts: [String?] = [
            d.duration.map { "Vídeo de \(durationText($0))" },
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

    /// Mostra fechar e setas; somem sozinhos depois de um tempo parado.
    private func wake() {
        if !controls { withAnimation(Theme.expo(0.7)) { controls = true } }
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.expo(0.9)) { controls = false }
        }
    }

    /// Placa de dados: entra quando o mouse chega na faixa de baixo e sai pouco depois de ele sair.
    private func setPlate(_ on: Bool) {
        plateTask?.cancel()
        if editingTags { return }   // editando tags, a placa fica
        if on {
            if !plate { withAnimation(Theme.expo(0.7)) { plate = true } }
        } else if plate {
            plateTask = Task {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                withAnimation(Theme.expo(0.8)) { plate = false }
            }
        }
    }

    // MARK: deslizar com dois dedos no trackpad

    private func installSwipe() {
        var acc: CGFloat = 0
        var fired = false
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard store.viewer != nil else { return e }
            // com zoom, dois dedos (ou a roda do mouse) movem a foto, com a inércia do próprio trackpad
            if zoom > 1 {
                let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 8
                pan = clampPan(CGSize(width: pan.width + e.scrollingDeltaX * k, height: pan.height + e.scrollingDeltaY * k), zoom)
                panBase = pan
                return nil
            }
            guard e.hasPreciseScrollingDeltas else { return nil }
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

struct TagsReply: Codable { let ok: Bool?; let tags: [String]? }

/// Corrigir as tags de uma foto: tirar as erradas, escrever as certas. Só o índice muda; a foto não é tocada.
struct TagEditor: View {
    @State var tags: [String]
    var onSave: ([String]) async -> Void
    @State private var draft = ""
    @State private var saving = false
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Tags desta foto").caps(11)
            if tags.isEmpty {
                Text("Nenhuma tag. Escreva abaixo.").font(Theme.sans(13)).foregroundStyle(Theme.ink2)
            } else {
                FlowLayout(spacing: 6, lineSpacing: 6, centered: false) {
                    ForEach(tags, id: \.self) { t in
                        HStack(spacing: 6) {
                            Text(t).font(Theme.sans(13, .medium)).foregroundStyle(Theme.ink)
                            Button {
                                withAnimation(Theme.expo(0.4)) { tags.removeAll { $0 == t } }
                            } label: {
                                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Theme.ink2)
                            }
                            .buttonStyle(.plain)
                            .help("Tirar \(t)")
                        }
                        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 5)
                        .background(Capsule().fill(Theme.paper2))
                        .transition(.blurUp)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            TextField("nova tag, Enter para adicionar", text: $draft)
                .textFieldStyle(.roundedBorder)
                .font(Theme.sans(13))
                .focused($focused)
                .onSubmit(add)
            HStack {
                Text("O indexador não troca mais as tags desta foto.")
                    .font(Theme.sans(11)).foregroundStyle(Theme.faint)
                Spacer()
                Button("Cancelar") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(saving ? "Salvando…" : "Salvar") {
                    add()
                    saving = true
                    Task { await onSave(tags); dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving)
            }
        }
        .padding(20)
        .frame(width: 420)
        .onAppear { focused = true }
    }

    private func add() {
        let parts = draft.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        for p in parts where !tags.contains(p) { withAnimation(Theme.expo(0.4)) { tags.append(p) } }
        draft = ""
    }
}
