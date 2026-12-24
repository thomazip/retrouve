import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { Backend.shared.stop() }
    }
}

@main
struct RetrouveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()

    init() { Theme.registerFonts() }

    var body: some Scene {
        Window("Retrouve", id: "main") {
            ContentView()
                .environment(store)
                .frame(minWidth: 820, minHeight: 600)
                .preferredColorScheme(.light)   // o app é de papel claro; o vidro segue o modo claro
                .onOpenURL { store.handle(url: $0) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified)
        .defaultSize(width: 1440, height: 920)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .toolbar) {
                // mesmo zoom da pinça: só amplia, nítido
                Button("Ampliar") { Zoom.shared.step(1.25) }
                    .keyboardShortcut("+")
                Button("Reduzir") { Zoom.shared.step(1 / 1.25) }
                    .keyboardShortcut("-")
                Button("Tamanho real") { Zoom.shared.step(1 / Zoom.shared.scale) }
                    .keyboardShortcut("0")
                Divider()
                Picker("Fundo", selection: Binding(get: { Backdrops.shared.pinned ?? "" },
                                                   set: { Backdrops.shared.pin($0.isEmpty ? nil : $0) })) {
                    Text("Carrossel (trocam sozinhos)").tag("")
                    ForEach(Backdrops.shared.themes, id: \.self) { t in
                        Section(t) {
                            ForEach(Backdrops.shared.all.filter { $0.tema == t }) { b in Text(b.label).tag(b.id) }
                        }
                    }
                }
                Picker("Trocar o fundo a cada", selection: Binding(get: { Backdrops.shared.interval },
                                                                   set: { Backdrops.shared.setInterval($0) })) {
                    ForEach(Backdrops.intervals, id: \.1) { i in Text(i.0).tag(i.1) }
                }
                .disabled(Backdrops.shared.pinned != nil)
                Button("Próximo fundo") { Backdrops.shared.next() }
                    .keyboardShortcut("b")
                Picker("Cor das letras", selection: Binding(get: { Palettes.shared.currentID },
                                                            set: { id in withAnimation(Theme.expo(0.6)) { Palettes.shared.pick(id) } })) {
                    ForEach(Palettes.all) { p in Text(p.name).tag(p.id) }
                }
                Divider()
            }
            CommandMenu("Fotos") {
                Button("Buscar") { store.scrollTarget = "archive"; store.focusSearchTick += 1 }
                    .keyboardShortcut("f")
                Button("Outra lembrança") { Task { await store.rediscover() }; store.scrollTarget = "top" }
                    .keyboardShortcut("n")
                Divider()
                Button("Atualizar índice") { Task { await store.refreshIndex() } }
                    .keyboardShortcut("r")
                    .disabled(store.reindexing)
            }
        }
    }
}
