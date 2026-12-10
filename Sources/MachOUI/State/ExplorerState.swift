import MachOCore

/// Identifies a node of the sidebar outline.
public enum NodeID: Hashable, Sendable {
    case header
    case loadCommandsGroup
    case loadCommand(Int)
    case sectionsGroup
    /// Index into `Slice.sections`.
    case section(Int)
    case dyldInfoGroup
    /// Index into `Slice.dyldInfoBlobs`.
    case dyldInfo(Int)
    case symbolsGroup
    case symbol(Int)
    case signatureGroup
    /// Index into `CodeSignature.blobs`.
    case signatureBlob(Int)

    /// The group a child node lives under (nil for top-level nodes).
    public var parent: NodeID? {
        switch self {
        case .loadCommand: .loadCommandsGroup
        case .section: .sectionsGroup
        case .dyldInfo: .dyldInfoGroup
        case .symbol: .symbolsGroup
        case .signatureBlob: .signatureGroup
        default: nil
        }
    }
}

/// The four views of the segmented control.
public enum ExplorerView: String, Hashable, Sendable, CaseIterable {
    case structure, layout, symbols, signature

    public var title: String { rawValue.capitalized }
}

/// Byte-map granularity (or entropy shading).
public enum CellSize: Hashable, Sendable, CaseIterable {
    case b64, b256, entropy

    public var bytes: Int { self == .b256 ? 256 : 64 }
    public var title: String {
        switch self {
        case .b64: "64 B"
        case .b256: "256 B"
        case .entropy: "Entropy"
        }
    }
}

/// What the Symbols view shows under the symbol table.
public enum SymbolDetailPane: String, Hashable, Sendable, CaseIterable {
    case strings, imports, fixups

    public var title: String { rawValue.capitalized }
}

/// A point in navigation history.
public struct NavLocation: Hashable, Sendable {
    public var view: ExplorerView
    public var sliceIdx: Int
    public var nodeID: NodeID
    public var fieldIdx: Int
}

/// All UI state of an explorer window. A plain value: only `ExplorerReducer.reduce` changes it.
public struct ExplorerState: Hashable, Sendable {
    // Shared
    public var view: ExplorerView = .structure
    public var sliceIdx: Int
    public var query = ""
    public var back: [NavLocation] = []
    public var forward: [NavLocation] = []
    public var sidebarOpen = true
    public var inspectorOpen = true
    /// Width of the inspector column, from its divider; clamped to `inspectorWidthRange`.
    public var inspectorWidth = ExplorerState.defaultInspectorWidth
    public static let defaultInspectorWidth = Double(Theme.Metric.inspectorWidth)
    public static let inspectorWidthRange = 220.0...560.0
    public var expanded: Set<NodeID> = [.loadCommandsGroup]

    // Structure
    public var nodeID: NodeID = .loadCommand(1)
    public var fieldIdx = 2

    // Layout
    public var segIdx = 1
    public var cellSize: CellSize = .b64

    // Symbols
    public var symIdx = 2
    public var symbolFilter: SymbolVisibilityFilter = .all
    public var expandedLibraries: Set<String> = []
    /// The pane under the symbol table.
    public var symbolDetail: SymbolDetailPane = .strings
    /// The symbol table's share of the view's height; the detail pane gets the rest.
    public var symbolSplit = ExplorerState.defaultSymbolSplit
    public static let defaultSymbolSplit = 0.58
    public static let symbolSplitRange = 0.2...0.85

    // Signature
    /// Selected code page (hash slot).
    public var pageIdx = 0
    /// Selected row of the SuperBlob index table (index into `CodeSignature.slots`).
    public var slotIdx: Int?
    /// Page verification results per slice; nil until verification has started for that slice.
    public var pageChecks: [Int: [PageCheck]] = [:]

    /// Initial state matching the design's screens: last slice, the `__TEXT` segment command with
    /// its Segment Name field and, in the Symbols view, the first imported symbol (it shows a binding),
    /// else `_main`. Files without those fall back to the header and the first entry of each table.
    /// `sliceIdx` picks another slice to start on (the welcome window's slice chooser).
    public init(file: MachOFile, sliceIdx requested: Int? = nil) {
        sliceIdx = requested.flatMap { file.slices.indices.contains($0) ? $0 : nil }
            ?? max(0, file.slices.count - 1)
        expandedLibraries = Set(file.slices.flatMap(\.dylibs).map(\.path))
        guard file.slices.indices.contains(sliceIdx) else { return }
        let s = file.slices[sliceIdx]
        if let i = s.segments.firstIndex(where: { $0.name == "__TEXT" }) {
            segIdx = i
            nodeID = .loadCommand(s.segments[i].loadCommandIndex)
            // `segname` follows `cmd` and `cmdsize`.
            fieldIdx = min(2, max(0, s.loadCommands[s.segments[i].loadCommandIndex].fields.count - 1))
        } else {
            segIdx = 0
            nodeID = .header
            fieldIdx = 0
        }
        symIdx = s.symbols.firstIndex { $0.visibility == .imported }
            ?? s.symbols.firstIndex { $0.name == "_main" } ?? 0
    }

    var location: NavLocation {
        NavLocation(view: view, sliceIdx: sliceIdx, nodeID: nodeID, fieldIdx: fieldIdx)
    }
}

/// Symbol table filter.
public enum SymbolVisibilityFilter: Hashable, Sendable, CaseIterable {
    case all, exported, imported, local

    public var title: String {
        switch self {
        case .all: "All"
        case .exported: "Exported"
        case .imported: "Imported"
        case .local: "Local"
        }
    }

    public func includes(_ v: SymbolVisibility) -> Bool {
        switch self {
        case .all: true
        case .exported: v == .exported
        case .imported: v == .imported
        case .local: v == .local
        }
    }
}
