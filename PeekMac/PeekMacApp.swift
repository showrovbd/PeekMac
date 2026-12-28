import SwiftUI

@main
struct PeekMacApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(state)
                .onOpenURL { url in state.openMedia(url: url) }
        }
        .windowStyle(.titleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open Photo or Video…") { state.openMediaPanel() }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Import LUTs…") { state.importLUTsPanel() }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }
    }
}
