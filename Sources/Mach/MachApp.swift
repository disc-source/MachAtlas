import AppKit
import MachOCore
import MachOUI
import SwiftUI

/// App entry point: one explorer window over the sample `hello` binary, plus menu commands that
/// dispatch into the same store the window uses.
@main
struct MachApp: App {
    @State private var store: ExplorerStore

    init() {
        // `swift run` launches a bare executable; make it a regular foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
        let file = (try? SampleFileSource().load()) ?? SampleHello.file
        let store = ExplorerStore(file: file)
        // `--view layout|symbols|signature` opens straight into a view (screenshots, UI checks).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--view"), i + 1 < args.count, let view = ExplorerView(rawValue: args[i + 1]) {
            store.send(.setView(view))
        }
        _store = State(initialValue: store)
    }

    var body: some Scene {
        Window("Mach-O Explorer", id: "explorer") {
            ExplorerWindow(store: store)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 832)
        .commands { ExplorerCommands(store: store) }
    }
}

/// View / Navigate menu items mapped onto `ExplorerAction`s.
struct ExplorerCommands: Commands {
    let store: ExplorerStore

    var body: some Commands {
        // Sidebar uses ⌃⌘S (the macOS standard): with ⌥⌘S AppKit dropped the key equivalent
        // after the first use (found by scripts/ui_flows.sh, flow F11; see UI_FLOWS.md §6).
        CommandGroup(after: .toolbar) {
            ForEach(Array(ExplorerView.allCases.enumerated()), id: \.element) { i, view in
                Button(view.title) { store.send(.setView(view)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
            }
            Divider()
            Button(store.state.sidebarOpen ? "Hide Structure Sidebar" : "Show Structure Sidebar") {
                store.send(.toggleSidebar)
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Button(store.state.inspectorOpen ? "Hide Inspector" : "Show Inspector") { store.send(.toggleInspector) }
                .keyboardShortcut("i", modifiers: [.command, .option])
        }
        CommandMenu("Navigate") {
            Button("Back") { store.send(.back) }
                .keyboardShortcut("[", modifiers: .command)
            Button("Forward") { store.send(.forward) }
                .keyboardShortcut("]", modifiers: .command)
        }
    }
}
