import AppKit
import MachOBridge
import MachOCore
import MachOUI
import SwiftUI

/// App entry point: a welcome window at launch, then one explorer window per opened file (File ▸
/// Open, drag and drop, `--open`), plus menu commands that dispatch into the focused window's store.
/// An explorer window without a file shows the built-in sample `hello` binary.
@main
struct MachAtlasApp: App {
    init() {
        if let dir = LaunchOptions.exportIconDirectory {
            IconExport.run(into: dir)
        }
        // `swift run` launches a bare executable; make it a regular foreground app with the icon
        // that a packaged build gets from AppIcon.icns.
        NSApplication.shared.setActivationPolicy(.regular)
        HitchMonitor.startIfRequested()
        if Bundle.main.bundleIdentifier == nil {
            NSApplication.shared.applicationIconImage = IconExport.image(size: 512)
        }
    }

    var body: some Scene {
        // First scene: the one SwiftUI opens at launch. It hands off to an explorer window right
        // away when launched with `--open`, `--sample` or `--view`.
        Window("Welcome to MachAtlas", id: WelcomeWindow.id) {
            WelcomeWindow()
                .onAppear { NSApplication.shared.activate(ignoringOtherApps: true) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .keyboardShortcut("1", modifiers: [.command, .shift])

        WindowGroup("MachAtlas", id: "explorer", for: OpenRequest.self) { $request in
            DocumentWindow(request: request)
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

    /// `--export-icon <dir>`: write the icon's PNGs for `iconutil` and quit (scripts/make_icon.sh).
    static let exportIconDirectory: URL? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--export-icon"), i + 1 < args.count else { return nil }
        return URL(fileURLWithPath: args[i + 1], isDirectory: true)
    }()

    /// `--sample` (or `--view` without `--open`): start on the sample binary, skipping the welcome
    /// window (UI checks, screenshots).
    static let sample: Bool = CommandLine.arguments.contains("--sample") || view != nil

    /// Hands the `--open` file to the first window that asks, then nil.
    @MainActor static func takeInitialURL() -> URL? {
        defer { initialURL = nil }
        return initialURL
    }

    /// Whether launch handling still has to run; true once per process.
    @MainActor static func takeLaunch() -> Bool {
        defer { launchPending = false }
        return launchPending
    }

    @MainActor private static var launchPending = true
}

// MARK: - Icon

/// Renders `AppIconCanvas` to images.
@MainActor
enum IconExport {
    static func image(size: CGFloat) -> NSImage? {
        let renderer = ImageRenderer(content: AppIconCanvas().frame(width: size, height: size))
        renderer.scale = 1
        return renderer.nsImage
    }

    /// Writes an `.iconset` folder's PNGs (16–512 pt at 1× and 2×) into `dir`, then exits.
    static func run(into dir: URL) -> Never {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failed = false
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let px = CGFloat(points * scale)
                let name = scale == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
                guard let tiff = image(size: px)?.tiffRepresentation,
                      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
                      (try? png.write(to: dir.appendingPathComponent(name))) != nil else {
                    failed = true
                    continue
                }
            }
        }
        exit(failed ? 1 : 0)
    }
}

// MARK: - Open requests

/// What an explorer window opens: a file, and optionally the slice to start on.
struct OpenRequest: Codable, Hashable {
    var url: URL
    /// Architecture name of the slice to show first; nil for the default slice.
    var arch: String?
}

/// App-wide state shared by the windows.
@MainActor
enum AppModel {
    /// Settings and recent files. `MACH_DEFAULTS_SUITE=<name>` keeps them in a separate domain
    /// (UI checks seed their own recent files there, leaving the user's untouched).
    nonisolated(unsafe) static let defaults: UserDefaults = ProcessInfo.processInfo.environment["MACH_DEFAULTS_SUITE"]
        .flatMap { UserDefaults(suiteName: $0) } ?? .standard

    static let recents = RecentFilesStore(defaults: defaults)

    /// `@AppStorage` keys.
    static let showWelcomeKey = "showWelcomeAtLaunch"
    static let openNativeSliceKey = "openNativeSlice"

    static var openNativeSlice: Bool { defaults.bool(forKey: openNativeSliceKey) }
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
    @State private var arch: String?
    @State private var phase: Phase = .loading
    @State private var warningsDismissed = false
    @Environment(\.openWindow) private var openWindow

    /// SwiftUI re-runs this on every parent update and keeps only the first `State` values, so it
    /// must stay free of side effects; the store is built once, in `load()`.
    @MainActor
    init(request: OpenRequest?) {
        _url = State(initialValue: request?.url)
        _arch = State(initialValue: request?.arch)
    }

    var body: some View {
        content
            .task(id: url) { await load() }
            .dropDestination(for: URL.self) { urls, _ in
                urls.forEach { openWindow(value: OpenRequest(url: $0)) }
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
                Button("Open Another File…") { OpenPanel.choose().forEach { openWindow(value: OpenRequest(url: $0)) } }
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
        guard url != nil else { return "MachAtlas" }
        return store?.file.name ?? url?.lastPathComponent ?? "MachAtlas"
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
            let archs = file.slices.map(\.cpu.name)
            let sliceIdx = arch.flatMap { a in archs.firstIndex(of: a) }
                ?? (AppModel.openNativeSlice && archs.count > 1 ? HostArch.nativeIndex(in: archs) : nil)
            let store = Self.makeStore(file, sliceIdx: sliceIdx)
            AppModel.recents.add(RecentFile(path: url.path, fileType: store.slice.header.fileType,
                                            archs: archs, openedAt: Date()))
            phase = .loaded(store)
        } catch {
            phase = .failed(String(describing: error))
        }
    }

    @MainActor
    private static func makeStore(_ file: MachOFile, sliceIdx: Int? = nil) -> ExplorerStore {
        let store = ExplorerStore(file: file, state: ExplorerState(file: file, sliceIdx: sliceIdx))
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

    /// Asks for an app, starting in /Applications.
    @MainActor static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Open an App"
        panel.prompt = "Open"
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Asks for a typed or pasted path. Returns nil when cancelled or when nothing is at the path
    /// (after saying so).
    @MainActor static func goToPath() -> URL? {
        let alert = NSAlert()
        alert.messageText = "Go to Path"
        alert.informativeText = "Type or paste the path of a Mach-O file or bundle."
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "/usr/lib/dyld"
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        if let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           pasted.hasPrefix("/") || pasted.hasPrefix("~"), !pasted.contains("\n") {
            field.stringValue = pasted
        }
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let path = (field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
        guard !path.isEmpty else { return nil }
        guard FileManager.default.fileExists(atPath: path) else {
            let missing = NSAlert()
            missing.messageText = "Nothing at “\(path)”"
            missing.informativeText = "Check the path and try again."
            missing.runModal()
            return nil
        }
        return URL(fileURLWithPath: path)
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

/// File ▸ Open (⌘O), Open an App (⇧⌘A), Go to Path (⇧⌘G) and Help ▸ Open Sample Binary.
struct FileCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open…") { OpenPanel.choose().forEach { openWindow(value: OpenRequest(url: $0)) } }
                .keyboardShortcut("o", modifiers: .command)
            Button("Open an App…") { OpenPanel.chooseApp().map { openWindow(value: OpenRequest(url: $0)) } }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Button("Go to Path…") { OpenPanel.goToPath().map { openWindow(value: OpenRequest(url: $0)) } }
                .keyboardShortcut("g", modifiers: [.command, .shift])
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

// MARK: - Hitch monitor

/// `MACH_TRACE_HITCHES=1`: logs every main-thread stall longer than 25 ms (a frame and a half at
/// 60 Hz) to stderr as `hitch: <ms>`, including while scrolling. A debugging aid for large files.
@MainActor
enum HitchMonitor {
    private static var last = ContinuousClock.now

    static func startIfRequested() {
        guard ProcessInfo.processInfo.environment["MACH_TRACE_HITCHES"] != nil else { return }
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
            MainActor.assumeIsolated {
                let now = ContinuousClock.now
                let gap = now - last
                last = now
                if gap > .milliseconds(25) {
                    let ms = Double(gap.components.attoseconds) / 1e15 + Double(gap.components.seconds) * 1000
                    FileHandle.standardError.write(Data("hitch: \(Int(ms)) ms\n".utf8))
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common) // .common keeps it firing during scroll tracking
    }
}
