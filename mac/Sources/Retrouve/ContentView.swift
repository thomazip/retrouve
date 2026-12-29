import SwiftUI
import AppKit

struct ContentView: View {
    @Environment(Store.self) private var store
    @Namespace private var ns
    @State private var scrollY: CGFloat = 0
    @State private var lastY: CGFloat = 0
    @State private var section = "redisc"
    @State private var bar = false          // menu flutuante (aparece ao rolar para cima)
    @State private var position = ScrollPosition()
    @State private var magBase: CGFloat = 1      // pinça: parte do gesto que já virou página redesenhada
    @State private var panMonitor: Any?
    @GestureState private var pinching = false   // volta a false quando a pinça termina ou é cancelada
    private var zoom: Zoom { Zoom.shared }

    var body: some View {
        ZStack {
            SkyBackground(scroll: scrollY)

            // a moldura tem sempre o tamanho da janela: nada lá dentro (página ampliada, barra de rolagem)
            // consegue empurrar a medida da janela, que é a base de todos os tamanhos
            GeometryReader { _ in main }

            // abertura: o logo se escreve no meio enquanto o motor liga, depois sobe para o lugar dele
            if !store.ready {
                VStack(spacing: 28) {
                    TitleMark(size: store.metrics.mark * 1.3, animated: true)
                        .matchedGeometryEffect(id: "logo", in: ns)
                    if let e = store.bootError {
                        Text(e)
                            .font(Theme.sans(15, .medium))
                            .foregroundStyle(Theme.ink2)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                            .transition(.blurUp)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.identity)
            }

            if store.ready {
                FloatingBar(visible: bar, section: section)
                    .zIndex(5)
            }

            if let v = store.viewer {
                ViewerView(state: v, ns: ns)
                    .zIndex(10)
                    .transition(.asymmetric(insertion: .opacity, removal: .opacity.animation(.easeOut(duration: 0.25))))
            }

            GrainOverlay().zIndex(20)

            if let t = store.toast {
                VStack {
                    Spacer()
                    Text(t)
                        .font(Theme.sans(15, .medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 22).padding(.vertical, 13)
                        .glassEffect(.regular.tint(Theme.paper.opacity(0.35)), in: .capsule)
                        .padding(.bottom, 28)
                        .id(t)
                        .transition(.blurUp)
                }
                .transition(.blurUp)
                .zIndex(30)
                .allowsHitTesting(false)
            }
        }
        .background(Theme.paper)
        .ignoresSafeArea()
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { store.viewport = $0 }
        .task { await store.boot() }
    }

    private var main: some View {
        let m = store.metrics
        let zoomed = m.z > 1.001
        return ScrollViewReader { proxy in
            // a página rola só na vertical (assim só o que está na tela é desenhado, e o zoom assenta rápido);
            // com zoom, ela anda para os lados pelo deslocamento panX (dois dedos, ver installPan)
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    header(proxy).id("top")
                    if store.ready {
                        Group {
                            RediscoverSection(ns: ns).id("redisc")
                            ArchiveSection(ns: ns).id("archive")
                                .padding(.top, store.metrics.section)
                        }
                        // o resto do app entra depois que o logo chega no lugar
                        .transition(.asymmetric(
                            insertion: .modifier(active: BlurFade(t: 1, y: 30), identity: BlurFade(t: 0, y: 30))
                                .animation(Theme.expo(1.2).delay(0.55)),
                            removal: .opacity))
                    }
                }
                .frame(width: zoomed ? m.W : nil)
                .offset(x: zoomed ? -zoom.panX : 0)
                // a página ampliada passa da largura da janela, mas aqui ela "mede" só a largura da janela:
                // assim não empurra a área de rolagem (antes isso fazia a página crescer sem parar)
                .frame(width: zoomed ? m.w : nil, alignment: .leading)
                .frame(maxWidth: .infinity)
                .environment(\.uiZoom, m.z)
            }
            .scrollIndicators(.automatic)
            .scrollDisabled(!store.ready)
            .scrollPosition($position)
            .clipped()
            // zoom de pinça: durante o gesto a tela é ampliada como imagem; ao soltar, a página é desenhada
            // de novo no tamanho novo (ver settleZoom)
            .scaleEffect(zoom.live, anchor: zoom.anchor)
            .simultaneousGesture(
                MagnifyGesture()
                    .updating($pinching) { _, s, _ in s = true }
                    .onChanged { v in
                        guard store.ready, store.viewer == nil else { return }
                        if zoom.live == 1 && magBase == 1 { zoom.anchor = v.startAnchor }
                        zoom.live = min(max(v.magnification / magBase, Zoom.range.lowerBound / zoom.scale), Zoom.range.upperBound / zoom.scale)
                        // a cada 20% de mudança a página é redesenhada já durante o gesto:
                        // ao reduzir ela sempre preenche a tela, ao ampliar a nitidez chega antes de soltar
                        if abs(zoom.live - 1) > 0.2 {
                            settleZoom()
                            magBase = v.magnification
                        }
                    }
            )
            .onChange(of: pinching) { _, p in if !p { settleZoom(); magBase = 1 } }
            .onAppear(perform: installPan)
            .onChange(of: zoom.commitTick) { _, _ in settleZoom() }
            .onScrollGeometryChange(for: CGPoint.self, of: { $0.contentOffset }) { _, o in
                let y = o.y
                scrollY = max(0, y)
                let z = zoom.scale
                let s = y > store.viewport.height * 0.8 * z ? "archive" : "redisc"
                if s != section { section = s }
                // menu flutuante: some ao descer, volta ao subir; no topo da página não precisa dele
                let d = y - lastY
                var show = bar
                if y < 220 * z { show = false } else if d < -5 { show = true } else if d > 5 { show = false }
                if abs(d) > 5 || y < 220 * z { lastY = y }
                if show != bar { withAnimation(Theme.expo(0.7)) { bar = show } }
            }
            .onChange(of: store.ready) { _, ready in
                guard ready else { return }
                // o macOS dá foco ao campo de busca quando ele aparece e rola até ele; o app começa no topo
                Task {
                    try? await Task.sleep(for: .milliseconds(60))
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    // um link retrouve:// que chegou enquanto o motor ligava já deixou o destino guardado
                    if let t = store.scrollTarget {
                        try? await Task.sleep(for: .milliseconds(900))
                        withAnimation(Theme.glide(1.1)) { proxy.scrollTo(t, anchor: .top) }
                    } else {
                        proxy.scrollTo("top", anchor: .top)
                    }
                    store.scrollTarget = nil
                }
            }
            .onChange(of: store.scrollTarget) { _, t in
                guard let t, store.ready else { return }
                withAnimation(Theme.glide(1.0)) { proxy.scrollTo(t, anchor: .top) }
                store.scrollTarget = nil
            }
        }
    }

    /// Fim da pinça (terminada ou cancelada) ou ⌘+ ⌘− ⌘0: a página é desenhada de novo no tamanho novo
    /// (nítida, sem pixel) e rolada para que o ponto que estava sob os dedos continue no mesmo lugar.
    private func settleZoom() {
        let live = zoom.live
        guard abs(live - 1) > 0.001 else { zoom.live = 1; return }
        let old = zoom.scale
        var new = min(max(old * live, Zoom.range.lowerBound), Zoom.range.upperBound)
        if new < 1.04 { new = 1 }
        let k = new / old
        let ax = zoom.anchor.x * store.viewport.width, ay = zoom.anchor.y * store.viewport.height
        let w = store.viewport.width
        let x = new <= 1.001 ? 0 : min(max(0, (zoom.panX + ax) * k - ax), w * new - w)
        let y = max(0, (scrollY + ay) * k - ay)
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) {
            zoom.set(new)
            zoom.live = 1
            zoom.panX = x
            position.scrollTo(y: y)
        }
    }

    /// Com zoom, dois dedos para os lados (ou na diagonal) andam pela página ampliada, com a inércia do trackpad.
    /// O movimento vertical segue normal para a rolagem da página.
    private func installPan() {
        guard panMonitor == nil else { return }
        panMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            let z = Zoom.shared
            guard z.scale > 1.001, store.viewer == nil, e.scrollingDeltaX != 0 else { return e }
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 8
            let w = store.viewport.width
            z.panX = min(max(0, z.panX - e.scrollingDeltaX * k), w * z.scale - w)
            return e
        }
    }

    // MARK: topo

    private func header(_ proxy: ScrollViewProxy) -> some View {
        let m = store.metrics
        let nav = Group {
            CapsButton(title: "Redescobrir", active: section == "redisc") { store.scrollTarget = "top" }
            CapsButton(title: store.meta.map { "Arquivo · \(fmt($0.total))" } ?? "Arquivo", active: section == "archive") {
                store.scrollTarget = "archive"
            }
        }
        let refresh = CapsButton(title: "Atualizar", symbol: "arrow.clockwise", spinning: store.reindexing) {
            Task { await store.refreshIndex() }
        }
        .help("Relê a pasta Photos: tira do índice as fotos apagadas, acha as que mudaram de pasta e lê as novas. Não mexe nas fotos. (⌘R)")

        // o logo do topo só existe depois da abertura (ele chega voando do meio da janela)
        let logo = Group {
            if store.ready {
                TitleMark(size: m.mark).matchedGeometryEffect(id: "logo", in: ns)
            } else {
                Color.clear.frame(width: 10, height: TitleMark.height(m.mark))
            }
        }
        // menu entra depois do logo, descendo de leve
        let menuIn = BlurFade(t: store.ready ? 0 : 1, y: -10, blur: 6)

        return Group {
            if m.compact {
                VStack(spacing: m.s(14)) {
                    logo
                    HStack(spacing: m.s(26)) { nav; refresh }.modifier(menuIn)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, m.s(40))
            } else {
                ZStack(alignment: Alignment(horizontal: .center, vertical: .logoLine)) {
                    // só o menu leva a margem dos botões da janela; o nome fica no centro exato da janela
                    HStack(spacing: m.s(30)) { nav; Spacer(); refresh }
                        .modifier(menuIn)
                        .padding(.leading, max(m.s(96), m.edge))
                        .padding(.trailing, m.edge)
                    logo
                        .alignmentGuide(.logoLine) { d in d[VerticalAlignment.center] }
                }
                .padding(.top, m.s(52))
            }
        }
        .animation(Theme.expo(1.1).delay(0.7), value: store.ready)
        // ao rolar, o topo fica para trás mais devagar e se desfaz
        .visualEffect { c, p in
            let s = max(0, -p.frame(in: .scrollView).minY)
            return c
                .offset(y: s * 0.35)
                .opacity(1 - min(s / (260 * m.z), 1))
                .blur(radius: m.z > 1.001 ? 0 : min(s / 45, 6))
        }
    }
}

// MARK: - Menu flutuante: some ao descer a página, volta ao subir (como o topo do portfólio)

struct FloatingBar: View {
    @Environment(Store.self) private var store
    let visible: Bool
    let section: String

    var body: some View {
        VStack {
            HStack(spacing: 22) {
                CapsButton(title: "Redescobrir", size: 12, active: section == "redisc") { store.scrollTarget = "top" }
                CapsButton(title: store.meta.map { "Arquivo · \(fmt($0.total))" } ?? "Arquivo", size: 12, active: section == "archive") {
                    store.scrollTarget = "archive"
                }
                TitleMark(size: 17).padding(.horizontal, 8)
                CapsButton(title: "Buscar", size: 12, symbol: "magnifyingglass") {
                    store.scrollTarget = "archive"; store.focusSearchTick += 1
                }
                CapsButton(title: "Atualizar", size: 12, symbol: "arrow.clockwise", spinning: store.reindexing) {
                    Task { await store.refreshIndex() }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .glassEffect(.regular.tint(Theme.paper.opacity(0.5)), in: .capsule)
            .padding(.top, 14)
            Spacer()
        }
        .modifier(BlurFade(t: visible ? 0 : 1, y: -70, blur: 4))
        .allowsHitTesting(visible)
    }
}

// MARK: - Redescobrir: uma sessão sorteada

struct RediscoverSection: View {
    @Environment(Store.self) private var store
    let ns: Namespace.ID
    @State private var spin = 0

    var body: some View {
        let m = store.metrics
        VStack(spacing: 0) {
            if let s = store.session, let hero = store.hero {
                let size = heroSize(hero, m)
                ZStack {
                    if !store.isHidden(hero.id, "hero") {
                        RemoteImage(path: "full/\(hero.id)", placeholder: "thumb/\(hero.id).jpg")
                            .matchedGeometryEffect(id: "hero-\(hero.id)", in: ns)
                            .frame(width: size.width, height: size.height)
                            .clipShape(.rect(cornerRadius: m.s(12)))
                            .shadow(color: .black.opacity(0.24), radius: m.s(34), y: m.s(22))
                            .onTapGesture { store.open(store.sessionItems, store.sessionItems.firstIndex(of: hero) ?? 0, origin: "hero") }
                            .transition(.identity)
                    }
                }
                .frame(width: size.width, height: size.height)
                .id(hero.id)
                .transition(.blurUp)
                .scrollOut()
                .padding(.top, m.s(clamp(m.h * 0.04, 16, 44)))

                ZStack {   // o título velho e o novo ocupam o mesmo lugar durante a troca
                VStack(spacing: m.s(clamp(m.h * 0.018, 10, 18))) {
                    RiseTitle(parts: [("\(cleanFolder(s.folder)),", Theme.ink), ("em \(dayMonth(s.day))", Theme.ink2)],
                              font: Theme.sans(m.title, .medium), size: m.title, tracking: -m.title * 0.034, delay: 0.1 + intro)
                    Text("\(ago(s.days_ago)) · \(fmt(s.n)) fotografias · \(s.day.prefix(4))")
                        .caps(12.5)
                        .reveal(delay: 0.55 + intro, y: 10)
                    Button {
                        spin += 1
                        Task { await store.rediscover() }
                    } label: {
                        HStack(spacing: m.s(8)) {
                            Text("outra lembrança")
                            Image(systemName: "arrow.trianglehead.2.clockwise")
                                .symbolEffect(.rotate, value: spin)
                        }
                        .font(Theme.sans(m.s(16), .medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, m.s(18)).padding(.vertical, m.s(9))
                    }
                    .buttonStyle(.plain)
                    // o vidro fica só no fundo: o texto por cima é desenhado como o resto (nítido no zoom)
                    .background(Capsule().fill(.clear).glassEffect(.regular.tint(Theme.paper.opacity(0.55)).interactive(), in: .capsule))
                    .help("Sortear outra sessão (⌘N)")
                    .padding(.top, m.s(4))
                    .reveal(delay: 0.65 + intro, y: 10)
                }
                .padding(.top, m.s(clamp(m.h * 0.045, 20, 56)))
                .padding(.horizontal, m.edge)
                .id(s.key)
                .transition(.opacity.animation(Theme.expo(0.4)))
                }
                .scrollOut()

                strip(m)
                    .padding(.top, m.s(clamp(m.h * 0.06, 28, 72)))
                    .scrollOut()

                Text(Backdrops.shared.credit)
                    .caps(10, color: Theme.ink2.opacity(0.8))
                    .contentTransition(.opacity)
                    .padding(.top, m.s(clamp(m.h * 0.03, 14, 34)))
                    .scrollIn(y: 16, blur: 3)
            }
        }
    }

    /// Na abertura, espera o logo chegar no lugar antes de mostrar o título.
    private var intro: Double {
        guard let t = store.readyAt else { return 0 }
        return max(0, 0.7 - Date().timeIntervalSince(t))
    }

    /// A foto do topo cabe na janela junto com o título e o botão, sem rolar.
    private func heroSize(_ p: Photo, _ m: Metrics) -> CGSize {
        let b = Metrics(w: m.w, h: m.h)          // calcula no tamanho normal e depois aplica o zoom
        let top: CGFloat = b.compact ? 175 : 130
        let maxW = min(b.w - b.edge * 2, 1180)
        let maxH = max(260, b.h - top - b.title * 1.25 - 150)
        let w = min(maxW, maxH * p.ratio)
        return CGSize(width: w * m.z, height: w / p.ratio * m.z)
    }

    private func strip(_ m: Metrics) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: m.s(clamp(m.w * 0.009, 8, 14))) {
                ForEach(Array(store.sessionItems.prefix(16).enumerated()), id: \.element.id) { i, p in
                    StripThumb(photo: p, height: m.strip, hidden: store.isHidden(p.id, "strip"), ns: ns) {
                        store.open(store.sessionItems, i, origin: "strip")
                    }
                    .reveal(delay: 0.6 + intro + Double(i) * 0.04, y: 14)
                }
            }
            .padding(.horizontal, m.edge)
            .padding(.vertical, m.s(16))
            .frame(minWidth: m.W)
        }
        .scrollIndicators(.never)
    }
}

struct StripThumb: View {
    let photo: Photo
    let height: CGFloat
    let hidden: Bool
    let ns: Namespace.ID
    var action: () -> Void
    @Environment(\.uiZoom) private var z
    @State private var hover = false

    var body: some View {
        Color.clear
            .frame(width: height * photo.ratio, height: height)
            .overlay {
                if !hidden {
                    RemoteImage(path: "thumb/\(photo.id).jpg")
                        .scaleEffect(hover ? 1.06 : 1)
                        .matchedGeometryEffect(id: "strip-\(photo.id)", in: ns)
                        .transition(.identity)
                }
            }
            .overlay(alignment: .bottomTrailing) { if !hidden { VideoBadge(photo: photo) } }
            .clipShape(.rect(cornerRadius: 3 * z))
            .shadow(color: .black.opacity(hover ? 0.2 : 0.08), radius: (hover ? 14 : 4) * z, y: (hover ? 8 : 2) * z)
            .onHover { h in withAnimation(Theme.expo(h ? 0.9 : 0.6)) { hover = h } }
            .onTapGesture(perform: action)
    }
}

// MARK: - Arquivo: busca, pastas, anos e grade

struct ArchiveSection: View {
    @Environment(Store.self) private var store
    let ns: Namespace.ID
    @FocusState private var searchFocused: Bool
    /// O campo só vira editável quando a pessoa clica nele ou aperta ⌘F; antes é só a aparência dele.
    /// Assim o macOS não consegue dar foco a ele sozinho e rolar a página ao abrir o app.
    @State private var searchActive = false

    var body: some View {
        @Bindable var store = store
        let m = store.metrics
        VStack(spacing: 0) {
            // busca
            HStack(alignment: .center, spacing: m.s(16)) {
                Image(systemName: "magnifyingglass").font(.system(size: m.search * 0.62)).foregroundStyle(Theme.ink2)
                if searchActive || !store.query.isEmpty {
                    TextField("", text: $store.query, prompt: Text("procure uma cena, um gesto, uma luz").foregroundColor(Theme.ink2.opacity(0.55)))
                        .textFieldStyle(.plain)
                        .font(Theme.sans(m.search))
                        .tracking(m.s(-0.6))
                        .foregroundStyle(Theme.ink)
                        .focused($searchFocused)
                        .onChange(of: store.query) { _, _ in store.queryChanged() }
                        .onSubmit { store.queryChanged() }
                        .onAppear { searchFocused = true }
                        .onChange(of: searchFocused) { _, f in if !f && store.query.isEmpty { searchActive = false } }
                } else {
                    Text("procure uma cena, um gesto, uma luz")
                        .font(Theme.sans(m.search))
                        .tracking(m.s(-0.6))
                        .foregroundStyle(Theme.ink2.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(.rect)
                        .onTapGesture { searchActive = true }
                        .onHover { h in if h { NSCursor.iBeam.push() } else { NSCursor.pop() } }
                        .accessibilityAddTraits(.isSearchField)
                }
                if !store.query.isEmpty {
                    Button { store.query = ""; store.queryChanged() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: m.s(20))).foregroundStyle(Theme.ink2)
                    }
                    .buttonStyle(.plain)
                    .transition(.blurUp)
                }
            }
            .padding(.bottom, m.s(12))
            .overlay(alignment: .bottom) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.ink2.opacity(0.45)).frame(height: m.s(1))
                    Rectangle().fill(Theme.accent).frame(height: m.s(1.5))
                        .scaleEffect(x: searchFocused ? 1 : 0, anchor: .leading)
                }
            }
            .animation(Theme.expo(0.8), value: searchFocused)
            .animation(Theme.expo(0.5), value: store.query.isEmpty)
            .frame(maxWidth: m.s(880))
            .onChange(of: store.focusSearchTick) { _, _ in searchActive = true; searchFocused = true }
            .scrollIn()

            // pastas
            FlowLayout(spacing: m.s(clamp(m.w * 0.018, 16, 28)), lineSpacing: m.s(6)) {
                FolderButton(title: "Todas", count: store.meta?.total ?? 0, size: m.folder, on: store.folder == nil) { store.pick(folder: nil) }
                ForEach(store.meta?.folders ?? [], id: \.self) { f in
                    FolderButton(title: cleanFolder(f.folder), count: f.n, size: m.folder, on: store.folder == f.folder) { store.pick(folder: f.folder) }
                }
            }
            .frame(maxWidth: m.s(1180))
            .padding(.top, m.s(clamp(m.h * 0.05, 24, 48)))
            .scrollIn()

            // anos
            // só os que o álbum tem; com um ano só não há o que escolher, e a linha some
            let years = store.years(of: store.folder)
            if years.count > 1 {
                FlowLayout(spacing: m.s(26), lineSpacing: m.s(4)) {
                    YearButton(title: "Todos os anos", on: store.year == nil) { store.pick(year: nil) }
                    ForEach(years, id: \.self) { y in
                        YearButton(title: y, on: store.year == y) { store.pick(year: y) }
                    }
                }
                .padding(.top, m.s(clamp(m.h * 0.025, 14, 26)))
                .scrollIn()
                .transition(.opacity)
            }

            // situação
            HStack(spacing: m.s(14)) {
                Text(store.statusLine)
                    .font(Theme.sans(m.s(18), .medium))
                    .foregroundStyle(Theme.ink2)
                    .contentTransition(.numericText())
                if store.similarTo != nil {
                    Button("voltar") { store.clearSimilar() }.buttonStyle(.plain).caps(12, color: Theme.ink)
                        .transition(.blurUp)
                }
            }
            .frame(minHeight: m.s(30))
            .padding(.top, m.s(clamp(m.h * 0.05, 24, 52)))
            .padding(.bottom, m.s(clamp(m.h * 0.03, 16, 30)))
            .animation(Theme.expo(0.7), value: store.statusLine)

            grid(m)
        }
        .padding(.horizontal, m.edge)
        .padding(.bottom, m.s(clamp(m.h * 0.15, 60, 160)))
    }

    private func grid(_ m: Metrics) -> some View {
        Group {
            if store.items.isEmpty && !store.loading {
                Text(store.query.isEmpty ? "Nenhuma foto aqui ainda." : "Nada parecido com isso. Tente descrever a cena de outro jeito.")
                    .font(Theme.sans(m.s(22), .medium))
                    .foregroundStyle(Theme.ink2)
                    .padding(.vertical, m.s(70))
                    .transition(.blurUp)
            } else {
                let rows = JustifiedRows.make(store.items, width: m.W - m.edge * 2, target: m.rowHeight, gap: m.gap)
                LazyVStack(spacing: m.gap) {
                    ForEach(rows) { row in
                        HStack(alignment: .top, spacing: m.gap) {
                            ForEach(row.cells, id: \.photo.id) { c in
                                PhotoCell(photo: c.photo, size: CGSize(width: c.width, height: row.height),
                                          hidden: store.isHidden(c.photo.id, "grid"), ns: ns) {
                                    store.open(store.items, c.index, origin: "grid")
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: row.last ? .leading : .center)
                        .onAppear { if row.endIndex >= store.items.count - 12 { Task { await store.more() } } }
                        .transition(.blurUp)
                        .scrollIn()
                    }
                }
                .opacity(store.refreshing ? 0.4 : 1)
                .blur(radius: store.refreshing ? 3 : 0)
            }
        }
    }
}

struct FolderButton: View {
    let title: String
    let count: Int
    let size: CGFloat
    let on: Bool
    var action: () -> Void
    @Environment(\.uiZoom) private var z
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4 * z) {
                Text(title)
                    .font(Theme.sans(size, .medium))
                    .tracking(-size * 0.018)
                    .foregroundStyle(on || hover ? Theme.ink : Theme.ink2)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Theme.accent).frame(height: 1.5 * z).offset(y: 5 * z)
                            .scaleEffect(x: on ? 1 : (hover ? 0.35 : 0), anchor: .leading)
                            .opacity(on ? 1 : 0.5)
                    }
                Text(fmt(count))
                    .font(Theme.sans(11 * z, .semibold))
                    .foregroundStyle(Theme.ink2.opacity(0.8))
                    .baselineOffset(size * 0.5)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.expo(0.6)) { hover = h } }
        .animation(Theme.expo(0.8), value: on)
    }
}

struct YearButton: View {
    let title: String
    let on: Bool
    var action: () -> Void
    @Environment(\.uiZoom) private var z
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .caps(13.5, color: on || hover ? Theme.ink : Theme.ink2)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.accent).frame(height: 1.2 * z).offset(y: 4 * z)
                        .scaleEffect(x: on ? 1 : (hover ? 0.35 : 0))
                        .opacity(on ? 1 : 0.5)
                }
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(Theme.expo(0.6)) { hover = h } }
        .animation(Theme.expo(0.8), value: on)
    }
}

/// Linha do topo: o meio das letras minúsculas do logo, onde os botões se alinham.
extension VerticalAlignment {
    private enum LogoLine: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }
    static let logoLine = VerticalAlignment(LogoLine.self)
}

/// Grade em linhas justificadas: cada foto no próprio formato (a 2:3 da câmera fica 2:3)
/// e cada linha estica um pouco para fechar a largura.
struct JustifiedRows {
    struct Cell { let photo: Photo; let index: Int; let width: CGFloat }
    struct Row: Identifiable { let id: Int; let cells: [Cell]; let height: CGFloat; let last: Bool; let endIndex: Int }

    static func shape(_ p: Photo) -> CGFloat {
        let r = p.ratio
        if r >= 0.97 && r <= 1.03 { return 1 }   // quadradas
        // Própria proporção. Antes toda vertical virava 4:5 e a 2:3 da câmera perdia 17% de altura.
        // Os limites seguram só a panorâmica muito comprida, deitada ou em pé, que esticaria a linha.
        return min(max(r, 0.45), 2.2)
    }

    static func make(_ items: [Photo], width: CGFloat, target: CGFloat, gap: CGFloat) -> [Row] {
        guard width > 0 else { return [] }
        var rows: [Row] = []
        var cur: [(Photo, Int, CGFloat)] = []
        var sum: CGFloat = 0
        func flush(last: Bool) {
            guard !cur.isEmpty else { return }
            let free = width - gap * CGFloat(cur.count - 1)
            let h = last ? min(target, free / sum) : free / sum
            rows.append(Row(id: cur[0].0.id, cells: cur.map { Cell(photo: $0.0, index: $0.1, width: ($0.2 * h).rounded(.down)) },
                            height: h.rounded(), last: last, endIndex: cur.last!.1))
            cur = []; sum = 0
        }
        for (i, p) in items.enumerated() {
            let r = shape(p)
            cur.append((p, i, r)); sum += r
            if sum * target + gap * CGFloat(cur.count - 1) >= width { flush(last: false) }
        }
        flush(last: true)
        return rows
    }
}

