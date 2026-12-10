import Foundation
import MachOCore
import Testing
@testable import MachOUI

@Suite("Welcome window")
struct WelcomeTests {
    let now = ISO8601DateFormatter().date(from: "2026-12-10T12:00:00Z")!
    var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func file(_ path: String, _ type: String = "MH_EXECUTE", archs: [String] = ["arm64"], daysAgo: Int = 0) -> RecentFile {
        RecentFile(path: path, fileType: type, archs: archs, openedAt: now.addingTimeInterval(Double(-daysAgo) * 86_400))
    }

    @Test func labelsAndBadges() {
        #expect(file("/Applications/Sketchpad.app").typeLabel == "app · MH_EXECUTE")
        #expect(file("/Applications/Sketchpad.app").badge == .app)
        #expect(file("/L/Widgets.framework", "MH_DYLIB").badge == .framework)
        #expect(file("/p/Exporter.bundle", "MH_BUNDLE").typeLabel == "MH_BUNDLE")
        #expect(file("/p/Exporter.bundle", "MH_BUNDLE").badge == .bundle)
        #expect(file("/p/libfoo.dylib", "MH_DYLIB").badge == .dylib)
        #expect(file("/p/main.o", "MH_OBJECT").badge == .object)
        #expect(file("/p/hello").badge == .executable)
    }

    @Test func displayPathShortensHome() {
        #expect(file("/Users/me/p/hello").displayPath(home: "/Users/me") == "~/p/hello")
        #expect(file("/Users/meadow/hello").displayPath(home: "/Users/me") == "/Users/meadow/hello")
    }

    @Test func whenLabel() {
        let locale = Locale(identifier: "en_GB")
        #expect(file("/a").whenLabel(now: now, calendar: utc, locale: locale).hasPrefix("Today, "))
        #expect(file("/a", daysAgo: 1).whenLabel(now: now, calendar: utc, locale: locale) == "Yesterday")
        #expect(file("/a", daysAgo: 2).whenLabel(now: now, calendar: utc, locale: locale) == "8 Dec")
        #expect(file("/a", daysAgo: 400).whenLabel(now: now, calendar: utc, locale: locale).contains("2025"))
    }

    @Test func addingMovesToFrontAndCaps() {
        var list: [RecentFile] = []
        for i in 0..<25 { list = RecentFilesStore.adding(file("/f\(i)"), to: list) }
        #expect(list.count == RecentFilesStore.limit)
        #expect(list.first?.path == "/f24")
        list = RecentFilesStore.adding(file("/f20", archs: ["x86_64"]), to: list)
        #expect(list.first?.path == "/f20" && list.first?.archs == ["x86_64"])
        #expect(list.filter { $0.path == "/f20" }.count == 1)
    }

    @MainActor @Test func storePersists() {
        let defaults = UserDefaults(suiteName: "WelcomeTests-\(UUID().uuidString)")!
        let store = RecentFilesStore(defaults: defaults)
        store.add(file("/a"))
        store.add(file("/b"))
        #expect(RecentFilesStore(defaults: defaults).files.map(\.path) == ["/b", "/a"])
        store.remove(path: "/b")
        #expect(RecentFilesStore(defaults: defaults).files.map(\.path) == ["/a"])
        store.clear()
        #expect(RecentFilesStore(defaults: defaults).files.isEmpty)
    }

    @Test func selectorFiltersAndKeepsSelectionVisible() {
        let recents = [file("/p/hello"), file("/p/libfoo.dylib", "MH_DYLIB"), file("/gone/x")]
        let props = WelcomeSelectors.screen(recents: recents, filter: "LIB", selectedID: "/p/hello",
                                            version: "v", showAtLaunch: true, dropTargeted: false,
                                            now: now, home: "/Users/me", exists: { $0 != "/gone/x" })
        #expect(props.rows.map(\.id) == ["/p/libfoo.dylib"])
        #expect(props.totalRecents == 3)
        #expect(props.selectedID == "/p/libfoo.dylib")

        let all = WelcomeSelectors.screen(recents: recents, filter: "", selectedID: nil, version: "v",
                                          showAtLaunch: true, dropTargeted: false, now: now,
                                          exists: { $0 != "/gone/x" })
        #expect(all.selectedID == "/p/hello")
        #expect(all.rows.last?.missing == true)
    }

    @Test func hostArch() {
        #expect(HostArch.note(for: "arm64", appleSilicon: true) == "native on this Mac")
        #expect(HostArch.note(for: "x86_64", appleSilicon: true) == "runs under Rosetta 2")
        #expect(HostArch.note(for: "arm64", appleSilicon: false) == "")
        #expect(HostArch.nativeIndex(in: ["x86_64", "arm64e", "arm64"], appleSilicon: true) == 2)
        #expect(HostArch.nativeIndex(in: ["x86_64", "arm64e"], appleSilicon: true) == 1)
        #expect(HostArch.nativeIndex(in: ["x86_64", "arm64"], appleSilicon: false) == 0)
        #expect(HostArch.nativeIndex(in: ["i386"], appleSilicon: true) == nil)
    }

    @Test func initialSlice() {
        let f = SampleHello.file
        #expect(ExplorerState(file: f, sliceIdx: 0).sliceIdx == 0)
        #expect(ExplorerState(file: f, sliceIdx: 99).sliceIdx == f.slices.count - 1)
    }
}
