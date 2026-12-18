import SwiftUI

struct ContentView: View {
    @Environment(Store.self) private var store
    @Namespace private var ns
    @State private var scrollY: CGFloat = 0
    @State private var section = "redisc"

    var body: some View {
        ZStack {
            SkyBackground(scroll: scrollY)

            if store.ready {
                main.transition(.opacity.combined(with: .scale(scale: 0.985)))
            } else {
                Splash(error: store.bootError).transition(.opacity)
            }

            if let v = store.viewer {
                ViewerView(state: v, ns: ns)
                    .zIndex(10)
                    .transition(.opacity)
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
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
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
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    header(proxy).id("top")
                    RediscoverSection(ns: ns).id("redisc")
                    ArchiveSection(ns: ns).id("archive")
                }
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.automatic)
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y }) { _, y in
                scrollY = max(0, y)
                let s = y > 700 ? "archive" : "redisc"
                if s != section { withAnimation(.easeOut(duration: 0.2)) { section = s } }
            }
            .onAppear {
                // o macOS dá foco ao campo de busca ao abrir e rola até ele; o app começa no topo
                Task {
                    try? await Task.sleep(for: .milliseconds(120))
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    // um link retrouve:// que chegou enquanto o motor ligava já deixou o destino guardado
                    proxy.scrollTo(store.scrollTarget ?? "top", anchor: .top)
                    store.scrollTarget = nil
                }
            }
            .onChange(of: store.scrollTarget) { _, t in
                guard let t else { return }
                withAnimation(Theme.softSpring) { proxy.scrollTo(t, anchor: .top) }
                store.scrollTarget = nil
            }
        }
    }

    private func header(_ proxy: ScrollViewProxy) -> some View {
        ZStack {
            HStack(spacing: 30) {
                CapsButton(title: "Redescobrir", active: section == "redisc") {
                    withAnimation(Theme.softSpring) { proxy.scrollTo("redisc", anchor: .top) }
                }
                CapsButton(title: "Arquivo · \(fmt(store.meta?.total ?? 0))", active: section == "archive") {
                    withAnimation(Theme.softSpring) { proxy.scrollTo("archive", anchor: .top) }
                }
                Spacer()
                CapsButton(title: "Atualizar", symbol: "arrow.clockwise", spinning: store.reindexing) {
                    Task { await store.refreshIndex() }
                }
                .help("Relê a pasta Photos: tira do índice as fotos apagadas, acha as que mudaram de pasta e lê as novas. Não mexe nas fotos. (⌘R)")
            }
            ScriptLogo(width: 400)
                .padding(.top, 4)
        }
        .padding(.leading, 96)      // espaço dos botões da janela
        .padding(.trailing, 48)
        .padding(.top, 22)
    }
}

// MARK: - Abertura enquanto o motor liga

struct Splash: View {
    var error: String?
    var body: some View {
        VStack(spacing: 26) {
            ScriptLogo(width: 520, replayOnHover: false)
            if let error {
                Text(error).font(Theme.sans(15, .medium)).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            } else {
                Text("abrindo o arquivo").caps(12.5)
                    .phaseAnimator([0.45, 1]) { v, p in v.opacity(p) } animation: { _ in .easeInOut(duration: 1.1) }
            }
        }
        .paperHalo()
    }
}

// MARK: - Redescobrir: uma sessão sorteada

struct RediscoverSection: View {
    @Environment(Store.self) private var store
    let ns: Namespace.ID
    @State private var spin = 0

    var body: some View {
        VStack(spacing: 0) {
            if let s = store.session, let hero = store.hero {
                let (w, h) = heroSize(hero)
                    ZStack {
                        if store.viewer?.origin != "hero" || store.viewer?.current.id != hero.id {
                            RemoteImage(path: "full/\(hero.id)", placeholder: "thumb/\(hero.id).jpg")
                                .matchedGeometryEffect(id: "hero-\(hero.id)", in: ns)
                                .frame(width: w, height: h)
                                .clipped()
                                .shadow(color: .black.opacity(0.28), radius: 34, y: 24)
                                .onTapGesture { store.open(store.sessionItems, store.sessionItems.firstIndex(of: hero) ?? 0, origin: "hero") }
                                .transition(.asymmetric(
                                    insertion: .opacity.combined(with: .scale(scale: 0.96)).combined(with: .offset(y: 18)),
                                    removal: .opacity))
                                .id(hero.id)
                        } else {
                            Color.clear.frame(width: w, height: h)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 34)

                VStack(spacing: 14) {
                    (Text("\(cleanFolder(s.folder)), ") + Text("em \(dayMonth(s.day))").foregroundStyle(Theme.ink2))
                        .font(Theme.sans(64, .medium))
                        .tracking(-2.2)
                        .foregroundStyle(Theme.ink)
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                        .paperHalo()
                    Text("\(ago(s.days_ago)) · \(fmt(s.n)) fotografias · \(s.day.prefix(4))").caps(12.5).paperHalo()
                    Button {
                        spin += 1
                        Task { await store.rediscover() }
                    } label: {
                        HStack(spacing: 8) {
                            Text("outra lembrança")
                            Image(systemName: "arrow.trianglehead.2.clockwise")
                                .symbolEffect(.rotate, value: spin)
                        }
                        .font(Theme.sans(16, .medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 18).padding(.vertical, 9)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.tint(Theme.paper.opacity(0.55)).interactive(), in: .capsule)
                    .help("Sortear outra sessão (⌘N)")
                    .padding(.top, 6)
                }
                .padding(.top, 40)
                .padding(.horizontal, 48)
                .id(s.key)
                .transition(.opacity.combined(with: .offset(y: 8)))

                strip
                    .padding(.top, 38)

                Text("Ao fundo: John Constable, Estudo de nuvens, c. 1822 · domínio público")
                    .caps(10, color: Theme.ink2.opacity(0.8))
                    .paperHalo()
                    .padding(.top, 26)
            }
        }
        .padding(.bottom, 40)
    }

    /// A foto do topo cabe na janela: título e botão aparecem sem rolar.
    private func heroSize(_ p: Photo) -> (CGFloat, CGFloat) {
        let maxW = min(store.viewport.width - 96, 1180)
        let maxH = max(300, store.viewport.height - 330)
        let w = min(maxW, maxH * p.ratio)
        return (w, w / p.ratio)
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 12) {
                ForEach(Array(store.sessionItems.prefix(16).enumerated()), id: \.element.id) { i, p in
                    StripThumb(photo: p, hidden: store.viewer?.origin == "strip" && store.viewer?.current.id == p.id, ns: ns) {
                        store.open(store.sessionItems, i, origin: "strip")
                    }
                }
            }
            .padding(.horizontal, 48)
            .padding(.vertical, 14)
            .frame(minWidth: store.viewport.width)
        }
        .scrollIndicators(.never)
    }
}

struct StripThumb: View {
    let photo: Photo
    let hidden: Bool
    let ns: Namespace.ID
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Color.clear
            .frame(width: 112 * photo.ratio, height: 112)
            .overlay {
                if !hidden {
                    RemoteImage(path: "thumb/\(photo.id).jpg").matchedGeometryEffect(id: "strip-\(photo.id)", in: ns)
                }
            }
            .clipShape(.rect(cornerRadius: 2))
            .shadow(color: .black.opacity(hover ? 0.25 : 0.1), radius: hover ? 14 : 4, y: hover ? 9 : 2)
            .offset(y: hover ? -4 : 0)
            .onHover { h in withAnimation(Theme.spring) { hover = h } }
            .onTapGesture(perform: action)
    }
}

// MARK: - Arquivo: busca, pastas, anos e grade

struct ArchiveSection: View {
    @Environment(Store.self) private var store
    let ns: Namespace.ID
    @FocusState private var searchFocused: Bool

    var body: some View {
        @Bindable var store = store
        VStack(spacing: 0) {
            // busca
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: "magnifyingglass").font(.system(size: 22, weight: .regular)).foregroundStyle(Theme.ink2)
                TextField("", text: $store.query, prompt: Text("procure uma cena, um gesto, uma luz").foregroundColor(Theme.ink2.opacity(0.55)))
                    .textFieldStyle(.plain)
                    .font(Theme.sans(34))
                    .tracking(-0.6)
                    .foregroundStyle(Theme.ink)
                    .focused($searchFocused)
                    .onChange(of: store.query) { _, _ in store.queryChanged() }
                    .onSubmit { store.queryChanged() }
                if !store.query.isEmpty {
                    Button { store.query = ""; store.queryChanged() } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.ink2)
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.bottom, 12)
            .overlay(alignment: .bottom) {
                Rectangle().fill(searchFocused ? Theme.ink : Theme.ink2.opacity(0.55)).frame(height: searchFocused ? 1.5 : 1)
            }
            .animation(Theme.spring, value: searchFocused)
            .animation(Theme.spring, value: store.query.isEmpty)
            .frame(maxWidth: 880)
            .onChange(of: store.focusSearchTick) { _, _ in searchFocused = true }

            // pastas
            FlowLayout(spacing: 26, lineSpacing: 6) {
                FolderButton(title: "Todas", count: store.meta?.total ?? 0, on: store.folder == nil) { store.pick(folder: nil) }
                ForEach(store.meta?.folders ?? [], id: \.self) { f in
                    FolderButton(title: cleanFolder(f.folder), count: f.n, on: store.folder == f.folder) { store.pick(folder: f.folder) }
                }
            }
            .frame(maxWidth: 1180)
            .padding(.top, 40)

            // anos
            FlowLayout(spacing: 26) {
                YearButton(title: "Todos os anos", on: store.year == nil) { store.pick(year: nil) }
                ForEach((store.meta?.years ?? []).compactMap(\.y), id: \.self) { y in
                    YearButton(title: y, on: store.year == y) { store.pick(year: y) }
                }
            }
            .padding(.top, 22)

            // situação
            HStack(spacing: 14) {
                Text(store.statusLine)
                    .font(Theme.sans(18, .medium))
                    .foregroundStyle(Theme.ink2)
                    .contentTransition(.numericText())
                if store.similarTo != nil {
                    Button("voltar") { store.clearSimilar() }.buttonStyle(.plain).caps(12, color: Theme.ink)
                }
            }
            .paperHalo()
            .frame(minHeight: 30)
            .padding(.top, 46)
            .padding(.bottom, 26)
            .animation(Theme.spring, value: store.statusLine)

            grid
        }
        .padding(.horizontal, 56)
        .padding(.top, 60)
        .padding(.bottom, 120)
    }

    private var grid: some View {
        Group {
            if store.items.isEmpty && !store.loading {
                Text(store.query.isEmpty ? "Nenhuma foto aqui ainda." : "Nada parecido com isso. Tente descrever a cena de outro jeito.")
                    .font(Theme.sans(22, .medium))
                    .foregroundStyle(Theme.ink2)
                    .paperHalo()
                    .padding(.vertical, 70)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 420), spacing: 24)], spacing: 22) {
                    ForEach(Array(store.items.enumerated()), id: \.element.id) { i, p in
                        PhotoCell(photo: p, hidden: store.viewer?.origin == "grid" && store.viewer?.current.id == p.id, ns: ns) {
                            store.open(store.items, i, origin: "grid")
                        }
                        .onAppear { if i >= store.items.count - 12 { Task { await store.more() } } }
                        .transition(.opacity.combined(with: .offset(y: 14)))
                    }
                }
                .animation(Theme.softSpring, value: store.items.count)
            }
        }
    }
}

struct FolderButton: View {
    let title: String
    let count: Int
    let on: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(Theme.sans(28, .medium))
                    .tracking(-0.5)
                    .foregroundStyle(on || hover ? Theme.ink : Theme.ink2)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Theme.ink).frame(height: 1.5).offset(y: 5)
                            .scaleEffect(x: on ? 1 : 0, anchor: .leading)
                    }
                Text(fmt(count))
                    .font(Theme.sans(11, .semibold))
                    .foregroundStyle(Theme.ink2.opacity(0.8))
                    .baselineOffset(14)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .paperHalo()
        .onHover { h in withAnimation(.easeOut(duration: 0.2)) { hover = h } }
        .animation(Theme.spring, value: on)
    }
}

struct YearButton: View {
    let title: String
    let on: Bool
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .caps(13.5, color: on || hover ? Theme.ink : Theme.ink2)
                .overlay(alignment: .bottom) {
                    Rectangle().fill(Theme.ink).frame(height: 1.2).offset(y: 4).scaleEffect(x: on ? 1 : 0)
                }
        }
        .buttonStyle(.plain)
        .paperHalo()
        .onHover { h in withAnimation(.easeOut(duration: 0.2)) { hover = h } }
        .animation(Theme.spring, value: on)
    }
}
