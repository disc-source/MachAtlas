import Foundation
import Observation

/// A file opened before, as the welcome window lists it. What it shows (type, architectures) is
/// recorded when the file was last opened, so the list draws without reading any file.
public struct RecentFile: Codable, Hashable, Sendable, Identifiable {
    /// The path the user opened: a bundle's path, not its main executable's.
    public var path: String
    /// `filetype` of the opened slice, e.g. `MH_EXECUTE`.
    public var fileType: String
    /// Slice architectures in file order; more than one for a universal binary.
    public var archs: [String]
    public var openedAt: Date

    public init(path: String, fileType: String, archs: [String], openedAt: Date) {
        self.path = path
        self.fileType = fileType
        self.archs = archs
        self.openedAt = openedAt
    }

    public var id: String { path }
    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { url.lastPathComponent }

    /// Bundle extension (`app`, `framework`, `bundle`, …), nil for a plain file.
    public var bundleKind: String? {
        let ext = url.pathExtension.lowercased()
        return ["app", "framework", "bundle", "kext", "appex", "xpc", "plugin", "dsym"].contains(ext) ? ext : nil
    }

    /// `MH_EXECUTE`, or `app · MH_EXECUTE` for an app or framework (whose binary was opened).
    public var typeLabel: String {
        switch bundleKind {
        case "app", "framework": "\(bundleKind!) · \(fileType)"
        default: fileType
        }
    }

    /// The short label on the document icon.
    public var badge: FileBadge {
        switch bundleKind {
        case "app": return .app
        case "framework": return .framework
        case .some: return .bundle
        case nil: break
        }
        switch fileType {
        case "MH_EXECUTE": return .executable
        case "MH_DYLIB", "MH_DYLIB_STUB", "MH_DYLINKER": return .dylib
        case "MH_BUNDLE", "MH_KEXT_BUNDLE": return .bundle
        case "MH_OBJECT": return .object
        default: return .other
        }
    }

    /// The path with the home folder shortened to `~`.
    public func displayPath(home: String = NSHomeDirectory()) -> String {
        guard !home.isEmpty, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// `Today, 09:32`, `Yesterday`, else `8 Dec` (with the year when not this year).
    public func whenLabel(now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if calendar.isDate(openedAt, inSameDayAs: now) {
            return "Today, " + openedAt.formatted(style.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits))
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
           calendar.isDate(openedAt, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.component(.year, from: openedAt) == calendar.component(.year, from: now)
        return openedAt.formatted(sameYear ? style.day().month(.abbreviated) : style.day().month(.abbreviated).year())
    }

    /// Whether `query` (case ignored) appears in the name or the path.
    public func matches(_ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty || path.localizedCaseInsensitiveContains(q)
    }
}

/// The document-icon badge of a recent file.
public enum FileBadge: String, Sendable {
    case executable = "EXE"
    case app = "APP"
    case dylib = "DYLIB"
    case framework = "FW"
    case bundle = "BNDL"
    case object = "OBJ"
    case other = "MACH"
}

/// Recently opened files, newest first, kept in user defaults.
@Observable @MainActor
public final class RecentFilesStore {
    public nonisolated static let limit = 20

    public private(set) var files: [RecentFile]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "recentFiles") {
        self.defaults = defaults
        self.key = key
        files = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([RecentFile].self, from: $0) } ?? []
    }

    /// Puts `file` first, replacing an entry with the same path.
    public func add(_ file: RecentFile) {
        files = Self.adding(file, to: files)
        save()
    }

    public func remove(path: String) {
        files.removeAll { $0.path == path }
        save()
    }

    public func clear() {
        files = []
        save()
    }

    /// `add(_:)` as a pure function.
    public nonisolated static func adding(_ file: RecentFile, to list: [RecentFile]) -> [RecentFile] {
        Array(([file] + list.filter { $0.path != file.path }).prefix(limit))
    }

    private func save() {
        if let data = try? JSONEncoder().encode(files) { defaults.set(data, forKey: key) }
    }
}

/// The CPU of this Mac, for the slice chooser.
public enum HostArch {
    #if arch(arm64)
    public static let isAppleSilicon = true
    #else
    public static let isAppleSilicon = false
    #endif

    /// Note shown beside an architecture in the slice chooser.
    public static func note(for arch: String, appleSilicon: Bool = isAppleSilicon) -> String {
        let arm = arch.hasPrefix("arm64")
        let intel64 = arch.hasPrefix("x86_64")
        if appleSilicon {
            if arm { return "native on this Mac" }
            if intel64 { return "runs under Rosetta 2" }
        } else if intel64 {
            return "native on this Mac"
        }
        return ""
    }

    /// The slice this Mac runs natively, nil if none. Prefers plain `arm64` over `arm64e`, as the
    /// loader does for third-party code.
    public static func nativeIndex(in archs: [String], appleSilicon: Bool = isAppleSilicon) -> Int? {
        let preferred = appleSilicon ? ["arm64", "arm64e"] : ["x86_64h", "x86_64"]
        for name in preferred { if let i = archs.firstIndex(of: name) { return i } }
        return archs.firstIndex { note(for: $0, appleSilicon: appleSilicon) == "native on this Mac" }
    }
}
