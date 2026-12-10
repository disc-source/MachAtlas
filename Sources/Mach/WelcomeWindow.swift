import AppKit
import MachOBridge
import MachOUI
import SwiftUI

/// The launch window: runs the pure `WelcomeScreen`, turns its events into open panels and explorer
/// windows, and asks which slice to open when a universal binary is opened from here.
struct WelcomeWindow: View {
    static let id = "welcome"

    /// A universal binary waiting for its slice to be chosen.
    struct PendingSlice: Identifiable {
        let url: URL
        let archs: [String]
        var id: URL { url }
    }

    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(AppModel.showWelcomeKey, store: AppModel.defaults) private var showAtLaunch = true
    @AppStorage(AppModel.openNativeSliceKey, store: AppModel.defaults) private var alwaysNative = false
    @State private var filter = ""
    @State private var selectedID: String?
    @State private var dropTargeted = false
    @State private var pending: PendingSlice?
    @State private var sliceSelection = 0
    /// The slice chosen in the sheet, opened once the sheet has closed.
    @State private var chosen: OpenRequest?

    private var recents: RecentFilesStore { AppModel.recents }

    var body: some View {
        let props = WelcomeSelectors.screen(recents: recents.files, filter: filter, selectedID: selectedID,
                                            version: Self.version, showAtLaunch: showAtLaunch,
                                            dropTargeted: dropTargeted)
        WelcomeScreen(props: props, send: Send { handle($0, props) })
            .frame(width: 900, height: 560)
            // Opening waits until the sheet has gone: closing the window while a sheet is still
            // attached is ignored, which left the welcome window open.
            .sheet(item: $pending, onDismiss: {
                guard let request = chosen else { return }
                chosen = nil
                // `onDismiss` runs while the sheet is still attached; a dismissWindow then is ignored.
                DispatchQueue.main.async { finish(request.url, arch: request.arch) }
            }) { p in
                SliceChooser(fileName: p.url.lastPathComponent, archs: p.archs,
                             selection: $sliceSelection, alwaysNative: $alwaysNative,
                             onCancel: { pending = nil },
                             onOpen: {
                                 chosen = OpenRequest(url: p.url,
                                                      arch: p.archs.indices.contains(sliceSelection) ? p.archs[sliceSelection] : nil)
                                 pending = nil
                             })
            }
            .onAppear(perform: launch)
    }

    // MARK: Events

    /// `MACH_TRACE_ACTIONS=1` logs welcome events next to the explorer's actions (UI checks).
    private static let trace = ProcessInfo.processInfo.environment["MACH_TRACE_ACTIONS"] != nil

    private func handle(_ event: WelcomeEvent, _ props: WelcomeProps) {
        if Self.trace, case .dropTargeted = event {} else if Self.trace {
            FileHandle.standardError.write(Data("action: welcome.\(event)\n".utf8))
        }
        switch event {
        case .chooseFile: open(OpenPanel.choose())
        case .openApp: open(OpenPanel.chooseApp().map { [$0] } ?? [])
        case .goToPath: open(OpenPanel.goToPath().map { [$0] } ?? [])
        case .drop(let urls):
            dropTargeted = false
            open(urls)
        case .dropTargeted(let on): dropTargeted = on
        case .filter(let text): filter = text
        case .select(let id): selectedID = id
        case .open(let id):
            selectedID = id
            guard props.rows.first(where: { $0.id == id })?.missing == false else { return }
            open([URL(fileURLWithPath: id)])
        case .showInFinder(let id):
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: id)])
        case .remove(let id): recents.remove(path: id)
        case .clearRecents: recents.clear()
        case .showAtLaunch(let on): showAtLaunch = on
        }
    }

    /// Opens one file, asking for the slice if it is universal; several files open as they are.
    private func open(_ urls: [URL]) {
        guard urls.count == 1, let url = urls.first else {
            urls.forEach { openWindow(value: OpenRequest(url: $0)) }
            if !urls.isEmpty { dismissWindow(id: Self.id) }
            return
        }
        let archs = FilePeek.sliceArchs(of: url)
        guard archs.count > 1 else { return finish(url, arch: nil) }
        if alwaysNative, let i = HostArch.nativeIndex(in: archs) { return finish(url, arch: archs[i]) }
        sliceSelection = HostArch.nativeIndex(in: archs) ?? 0
        pending = PendingSlice(url: url, archs: archs)
    }

    private func finish(_ url: URL, arch: String?) {
        if Self.trace { FileHandle.standardError.write(Data("action: welcome.opened(\(url.path), \(arch ?? "-"))\n".utf8)) }
        openWindow(value: OpenRequest(url: url, arch: arch))
        dismissWindow(id: Self.id)
    }

    // MARK: Launch

    /// The first time the window appears: hand `--open` / `--sample` launches to an explorer window,
    /// and with the welcome window turned off, reopen the most recent file that still exists.
    private func launch() {
        guard LaunchOptions.takeLaunch() else { return }
        if let url = LaunchOptions.takeInitialURL() {
            openWindow(value: OpenRequest(url: url))
            dismissWindow(id: Self.id)
        } else if LaunchOptions.sample {
            openWindow(id: "explorer")
            dismissWindow(id: Self.id)
        } else if !showAtLaunch,
                  let last = recents.files.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            finish(last.url, arch: nil)
        }
    }

    /// `Version 1.0 (1)` from the bundle; a `swift run` build has no Info.plist.
    static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        guard let short = info["CFBundleShortVersionString"] as? String else { return "Development build" }
        let build = info["CFBundleVersion"] as? String
        return build.map { $0 == short ? "Version \(short)" : "Version \(short) (\($0))" } ?? "Version \(short)"
    }()
}
