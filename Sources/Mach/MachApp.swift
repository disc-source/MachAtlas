import AppKit
import MachOBridge
import MachOCore
import MachOUI
import SwiftUI

/// App entry point: one explorer window per opened file (File ▸ Open, drag and drop, `--open`),
/// plus menu commands that dispatch into the focused window's store. A window without a file shows
/// the built-in sample `hello` binary.
@main
struct MachApp: App {
    init() {
        // `swift run` launches a bare executable; make it a regular foreground app.
        NSApplication.shared.setActivationPolicy(.regular)
    }

    var body: some Scene {
        WindowGroup("Mach-O Explorer", id: "explorer", for: URL.self) { $url in
            DocumentWindow(requested: url)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 832)
        .commands {
            FileCommands()
            ExplorerCommands()
        }
    }
}

// MARK: - Launch options

/// Command-line options, read once.
enum LaunchOptions {
    /// `--open <path>`: the file the first window shows.
    @MainActor private static var initialURL: URL? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--open"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
    }()

    /// `--view layout|symbols|signature`: the view windows open in (screenshots, UI checks).
    static let view: ExplorerView? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--view"), i + 1 < args.count else { return nil }
        return ExplorerView(rawValue: args[i + 1])
    }()

    /// Hands the `--open` file to the first window that asks, then nil.
    @MainActor static func takeInitialURL() -> URL? {
        defer { initialURL = nil }
        return initialURL
    }
}

// MARK: - Document window

/// Loads one file off the main actor and shows it in an `ExplorerWindow`.
struct DocumentWindow: View {
    enum Phase {
        case loading
        case loaded(ExplorerStore)
        case failed(String)
    }

    @State private var url: URL?
    @State private var phase: Phase = .loading
    @State private var warningsDismissed = false
    @Environment(\.openWindow) private var openWindow

    /// SwiftUI re-runs this on every parent update and keeps only the first `State` values, so it
    /// must stay free of side effects; the store is built once, in `load()`.
    @MainActor
    init(requested: URL?) {
        _url = State(initialValue: requested ?? LaunchOptions.takeInitialURL())
    }

    var body: some View {
        content
            .task(id: url) { await load() }
            .dropDestination(for: URL.self) { urls, _ in
                urls.forEach { openWindow(value: $0) }
                return !urls.isEmpty
            }
            .focusedSceneValue(\.explorerStore, store)
            .navigationTitle(title)
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .loading:
            ProgressView("Reading \(url?.lastPathComponent ?? "file")…")
                .frame(minWidth: 980, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
                .background(Theme.content)
        case let .loaded(store):
            VStack(spacing: 0) {
                ExplorerWindow(store: store)
                if !store.file.warnings.isEmpty, !warningsDismissed {
                    WarningsBanner(warnings: store.file.warnings) { warningsDismissed = true }
                }
            }
        case let .failed(message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 32))
                    .foregroundStyle(.secondary)
                Text("Can't open \(url?.lastPathComponent ?? "file")").font(.headline)
                Text(message)
                    .font(Theme.Font.small)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
                    .textSelection(.enabled)
                Button("Open Another File…") { OpenPanel.choose().forEach { openWindow(value: $0) } }
            }
            .padding(32)
            .frame(minWidth: 980, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
            .background(Theme.content)
        }
    }

    private var store: ExplorerStore? {
        if case let .loaded(store) = phase { return store }
        return nil
    }

    /// The sample keeps the app's name as its title (UI checks look for it); files show their name.
    private var title: String {
        guard url != nil else { return "Mach-O Explorer" }
        return store?.file.name ?? url?.lastPathComponent ?? "Mach-O Explorer"
    }

    private func load() async {
        guard case .loading = phase else { return }
        guard let url else {
            phase = .loaded(Self.makeStore(SampleHello.file))
            return
        }
        let source = ParserFileSource(url: url)
        do {
            let file = try await Task.detached(priority: .userInitiated) { try source.load() }.value
            phase = .loaded(Self.makeStore(file))
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    @MainActor
    private static func makeStore(_ file: MachOFile) -> ExplorerStore {
        let store = ExplorerStore(file: file)
        if let view = LaunchOptions.view { store.send(.setView(view)) }
        return store
    }
}

/// Problems found while reading the file, shown under the window until dismissed.
struct WarningsBanner: View {
    let warnings: [String]
    let onDismiss: () -> Void
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                Text(warnings.count == 1 ? "1 problem while reading this file" : "\(warnings.count) problems while reading this file")
                    .font(Theme.Font.small)
                Button(expanded ? "Hide" : "Show") { expanded.toggle() }
                    .buttonStyle(.link)
                    .font(Theme.Font.small)
                Spacer()
                Button(action: onDismiss) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Dismiss problems")
            }
            if expanded {
                ForEach(Array(warnings.enumerated()), id: \.offset) { _, w in
                    Text("• " + w).font(Theme.Font.small).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.inspector)
        .overlay(alignment: .top) { Theme.separator.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Problems")
    }
}

// MARK: - Open panel

enum OpenPanel {
    /// Asks for binaries or bundles (`.app`, `.framework`, …, which open their main executable).
    @MainActor static func choose() -> [URL] {
        let panel = NSOpenPanel()
        panel.title = "Open Mach-O File"
        panel.prompt = "Open"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = true
        return panel.runModal() == .OK ? panel.urls : []
    }
}

// MARK: - Commands

private struct ExplorerStoreKey: FocusedValueKey {
    typealias Value = ExplorerStore
}

extension FocusedValues {
    /// The store of the key window's explorer.
    var explorerStore: ExplorerStore? {
        get { self[ExplorerStoreKey.self] }
        set { self[ExplorerStoreKey.self] = newValue }
    }
}

/// File ▸ Open (⌘O) and Help ▸ Open Sample Binary.
struct FileCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { OpenPanel.choose().forEach { openWindow(value: $0) } }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(after: .help) {
            Button("Open Sample Binary") { openWindow(id: "explorer") }
        }
    }
}

/// View / Navigate menu items mapped onto the focused window's `ExplorerAction`s.
struct ExplorerCommands: Commands {
    @FocusedValue(\.explorerStore) private var store: ExplorerStore?

    var body: some Commands {
        // Sidebar uses ⌃⌘S (the macOS standard): with ⌥⌘S AppKit dropped the key equivalent
        // after the first use (found by scripts/ui_flows.sh, flow F11; see UI_FLOWS.md §6).
        CommandGroup(after: .toolbar) {
            ForEach(Array(ExplorerView.allCases.enumerated()), id: \.element) { i, view in
                Button(view.title) { store?.send(.setView(view)) }
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                    .disabled(store == nil)
            }
            Divider()
            Button(store?.state.sidebarOpen ?? true ? "Hide Structure Sidebar" : "Show Structure Sidebar") {
                store?.send(.toggleSidebar)
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            .disabled(store == nil)
            Button(store?.state.inspectorOpen ?? true ? "Hide Inspector" : "Show Inspector") {
                store?.send(.toggleInspector)
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(store == nil)
        }
        CommandMenu("Navigate") {
            Button("Back") { store?.send(.back) }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(store == nil)
            Button("Forward") { store?.send(.forward) }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(store == nil)
        }
    }
}
