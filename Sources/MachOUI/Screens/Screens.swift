import MachOCore
import SwiftUI

// MARK: - Structure

/// Everything the Structure view renders.
public struct StructureScreenProps: Hashable, Sendable {
    public let path: PathBarProps
    public let strip: FileLayoutStripProps
    public let fields: FieldTableProps
    public let sections: SectionTableProps?
    public let hex: HexViewProps
    public let field: FieldInspectorProps?
    public let protection: ProtectionProps?
    public let summary: KeyValueGroupProps
    public let libraries: KeyValueGroupProps
    public let status: StatusBarProps
}

/// Events of the Structure view.
public enum StructureEvent: Hashable, Sendable { case selectField(Int), selectOffset(Int) }

/// Structure view: path bar, file layout strip, field table, sections, hex. Pure composition.
public struct StructureScreen: View, Equatable {
    public let props: StructureScreenProps
    public let send: Send<StructureEvent>

    public init(props: StructureScreenProps, send: Send<StructureEvent>) {
        self.props = props
        self.send = send
    }

    public var body: some View {
        VStack(spacing: 0) {
            PathBar(props: props.path).equatable()
            FileLayoutStrip(props: props.strip, onSelectOffset: send.map { .selectOffset($0) }).equatable()
            ScrollView {
                VStack(spacing: 0) {
                    FieldTable(props: props.fields, onSelect: send.map { .selectField($0) }).equatable()
                    if let sections = props.sections {
                        SectionTable(props: sections).equatable().padding(.top, 6)
                    }
                    HexView(props: props.hex).equatable().padding(.top, 6)
                }
            }
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Structure inspector column. Pure composition.
public struct StructureInspector: View, Equatable {
    public let props: StructureScreenProps

    public init(props: StructureScreenProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            if let field = props.field { FieldInspector(props: field).equatable() }
            if let prot = props.protection { ProtectionGroup(props: prot).equatable() }
            SliceSummary(props: props.summary).equatable()
            LibraryList(props: props.libraries).equatable()
        }
    }
}

// MARK: - Layout

/// Everything the Layout view renders.
public struct LayoutScreenProps: Hashable, Sendable {
    public let map: ByteMapProps
    public let legend: MapLegendProps
    public let segments: SegmentTableProps
    public let inspector: SegmentInspectorProps
    public let protection: ProtectionProps
    public let contents: RegionBreakdownProps
    public let status: StatusBarProps
}

/// Events of the Layout view.
public enum LayoutEvent: Hashable, Sendable { case selectSegment(Int), selectCell(Int), cellSize(CellSize) }

/// Layout view: byte map, legend, segments table. Pure composition.
public struct LayoutScreen: View, Equatable {
    public let props: LayoutScreenProps
    public let send: Send<LayoutEvent>

    public init(props: LayoutScreenProps, send: Send<LayoutEvent>) {
        self.props = props
        self.send = send
    }

    public var body: some View {
        // The map scrolls on its own and takes the height left over, so the legend and the segment
        // table stay on screen however large the binary is.
        VStack(alignment: .leading, spacing: 0) {
            ByteMap(props: props.map, onSelectCell: send.map { .selectCell($0) },
                    onCellSize: send.map { .cellSize($0) }).equatable()
                .frame(maxHeight: .infinity, alignment: .top)
            MapLegend(props: props.legend).equatable().padding(.top, 8)
            SegmentTable(props: props.segments, onSelect: send.map { .selectSegment($0) }).equatable()
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Layout inspector column. Pure composition.
public struct LayoutInspector: View, Equatable {
    public let props: LayoutScreenProps

    public init(props: LayoutScreenProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            SegmentInspector(props: props.inspector).equatable()
            ProtectionGroup(props: props.protection).equatable()
            RegionBreakdown(props: props.contents).equatable()
        }
    }
}

// MARK: - Symbols

/// Everything the Symbols view renders.
public struct SymbolsScreenProps: Hashable, Sendable {
    public let filter: SymbolFilterProps
    public let table: SymbolTableProps
    public let strings: StringPoolProps
    public let imports: ImportsOutlineProps
    public let fixups: FixupChainProps
    /// The pane under the table, its tabs (with counts) and the table's share of the height.
    public let detail: SymbolDetailPane
    public let detailTabs: [SegmentOption<SymbolDetailPane>]
    public let split: Double
    public let inspector: SymbolInspectorProps
    public let references: ReferenceListProps
    public let trie: ExportTrieProps
    public let status: StatusBarProps
}

/// Events of the Symbols view.
public enum SymbolsEvent: Hashable, Sendable {
    case filter(SymbolVisibilityFilter), selectSymbol(Int), toggleLibrary(String)
    case detail(SymbolDetailPane), split(Double)
}

/// Symbols view: filter bar, then the symbol table over a detail pane (strings, imports or fixups),
/// with a draggable divider between them. Each pane scrolls on its own, and the detail pane follows
/// the selected symbol. Pure composition.
public struct SymbolsScreen: View, Equatable {
    public let props: SymbolsScreenProps
    public let send: Send<SymbolsEvent>

    public init(props: SymbolsScreenProps, send: Send<SymbolsEvent>) {
        self.props = props
        self.send = send
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                SymbolFilter(props: props.filter, onChange: send.map { .filter($0) }).equatable()
                Spacer()
                Text(props.table.caption).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
            VerticalSplit(fraction: props.split, range: ExplorerState.symbolSplitRange,
                          onResize: send.map { .split($0) }) {
                ScrollView {
                    SymbolTable(props: props.table, onSelect: send.map { .selectSymbol($0) }).equatable()
                }
            } bottom: {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        SegmentedControl(options: props.detailTabs, selected: props.detail,
                                         accessibilityLabel: "Symbol details", onChange: send.map { .detail($0) })
                            .equatable()
                        Spacer(minLength: 8)
                        Text(detailSubtitle).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(Theme.pane)
                    .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
                    Group {
                        switch props.detail {
                        case .strings: StringPool(props: props.strings).equatable()
                        case .imports: ImportsOutline(props: props.imports, onToggle: send.map { .toggleLibrary($0) }).equatable()
                        case .fixups: FixupChainView(props: props.fixups).equatable()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    private var detailSubtitle: String {
        switch props.detail {
        case .strings: props.strings.subtitle
        case .imports: props.imports.subtitle
        case .fixups: props.fixups.subtitle
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Symbols inspector column. Pure composition.
public struct SymbolsInspector: View, Equatable {
    public let props: SymbolsScreenProps

    public init(props: SymbolsScreenProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            SymbolInspector(props: props.inspector).equatable()
            ReferenceList(props: props.references).equatable()
            ExportTrieView(props: props.trie).equatable()
        }
    }
}

// MARK: - Signature

/// Everything the Signature window renders, produced by `SignatureSelectors.screen`.
public struct SignatureScreenProps: Hashable, Sendable {
    public let header: SignatureHeaderProps
    public let blobs: BlobIndexTableProps
    public let codeDirectory: CodeDirectoryFieldsProps
    public let strip: PageStripProps
    public let hashes: DataTableProps
    public let summary: KeyValueGroupProps
    public let page: PageInspectorProps
    public let execSegment: KeyValueGroupProps
    public let status: StatusBarProps
}

/// Events the Signature window emits.
public enum SignatureEvent: Hashable, Sendable {
    case selectPage(Int)
    case selectSlot(Int)
    case verify
}

/// Signature content pane: header, SuperBlob index, CodeDirectory fields, page strip and the
/// page-hash table. Pure composition.
public struct SignatureScreen: View, Equatable {
    public let props: SignatureScreenProps
    public let send: Send<SignatureEvent>

    public init(props: SignatureScreenProps, send: Send<SignatureEvent>) {
        self.props = props
        self.send = send
    }

    public var body: some View {
        VStack(spacing: 0) {
            SignatureHeader(props: props.header, onVerify: send.map { .verify }).equatable()
            ScrollView {
                VStack(spacing: 0) {
                    BlobIndexTable(props: props.blobs, onSelect: send.map { .selectSlot($0) }).equatable()
                    CodeDirectoryFields(props: props.codeDirectory).equatable().padding(.top, 6)
                    PageStrip(props: props.strip, onSelect: send.map { .selectPage($0) }).equatable()
                    PageHashTable(props: props.hashes, onSelect: send.map { .selectPage($0) }).equatable()
                }
            }
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Signature inspector column. Pure composition.
public struct SignatureInspector: View, Equatable {
    public let props: SignatureScreenProps

    public init(props: SignatureScreenProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            SignatureSummary(props: props.summary).equatable()
            PageInspector(props: props.page).equatable()
            ExecSegmentGroup(props: props.execSegment).equatable()
        }
    }
}
