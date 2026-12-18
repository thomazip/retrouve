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
                Button("Aumentar") { Zoom.shared.set(Zoom.shared.scale + 0.1) }
                    .keyboardShortcut("+")
                Button("Diminuir") { Zoom.shared.set(Zoom.shared.scale - 0.1) }
                    .keyboardShortcut("-")
                Button("Tamanho real") { Zoom.shared.set(1) }
                    .keyboardShortcut("0")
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
