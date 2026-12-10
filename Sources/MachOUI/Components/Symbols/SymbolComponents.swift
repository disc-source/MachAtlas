import MachOCore
import SwiftUI

// MARK: - SymbolFilter

/// Props of the All / Exported / Imported / Local filter.
public struct SymbolFilterProps: Hashable, Sendable {
    public let value: SymbolVisibilityFilter
    public let counts: [SymbolVisibilityFilter: Int]

    public init(value: SymbolVisibilityFilter, counts: [SymbolVisibilityFilter: Int]) {
        self.value = value
        self.counts = counts
    }
}

/// Filter chips with counts. Pure.
public struct SymbolFilter: View, Equatable {
    public let props: SymbolFilterProps
    public let onChange: Send<SymbolVisibilityFilter>

    public init(props: SymbolFilterProps, onChange: Send<SymbolVisibilityFilter>) {
        self.props = props
        self.onChange = onChange
    }

    public var body: some View {
        SegmentedControl(
            options: SymbolVisibilityFilter.allCases.map { SegmentOption($0, "\($0.title) \(props.counts[$0] ?? 0)") },
            selected: props.value, accessibilityLabel: "Filter symbols", onChange: onChange)
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - SymbolTable

/// One `nlist_64` row.
public struct SymbolRowProps: Hashable, Sendable {
    public let index: Int
    public let name: String
    public let type: String
    public let section: String
    public let value: String
    public let strx: String

    public init(index: Int, name: String, type: String, section: String, value: String, strx: String) {
        self.index = index
        self.name = name
        self.type = type
        self.section = section
        self.value = value
        self.strx = strx
    }
}

/// Props of the symbol table.
public struct SymbolTableProps: Hashable, Sendable {
    /// `nlist_64 @ 0x80A0 · 3 entries`.
    public let caption: String
    public let rows: [SymbolRowProps]
    public let selectedIndex: Int?

    public init(caption: String, rows: [SymbolRowProps], selectedIndex: Int?) {
        self.caption = caption
        self.rows = rows
        self.selectedIndex = selectedIndex
    }
}

/// # / Name / Type / Section / Value / String. Pure, lazily stacked.
public struct SymbolTable: View, Equatable {
    public let props: SymbolTableProps
    public let onSelect: Send<Int>

    public init(props: SymbolTableProps, onSelect: Send<Int>) {
        self.props = props
        self.onSelect = onSelect
    }

    public var body: some View {
        DataTable(props: DataTableProps(
            columns: [TableColumnSpec("#", 0.05), TableColumnSpec("Name", 0.27), TableColumnSpec("Type", 0.19),
                      TableColumnSpec("Section", 0.19), TableColumnSpec("Value", 0.18), TableColumnSpec("String", 0.12)],
            rows: props.rows.map { s in
                TableRow(id: s.index, cells: [TableCell("\(s.index)", dim: true), TableCell(s.name), TableCell(s.type),
                                              TableCell(s.section), TableCell(s.value), TableCell(s.strx, dim: true)])
            },
            selectedID: props.selectedIndex), onSelect: onSelect)
        .equatable()
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - StringPool

/// One string-table chip.
public struct StringChipProps: Hashable, Sendable {
    public let offset: String
    public let text: String
    public let active: Bool
    public let padding: Bool

    public init(offset: String, text: String, active: Bool, padding: Bool) {
        self.offset = offset
        self.text = text
        self.active = active
        self.padding = padding
    }
}

/// Props of the string-table pane.
public struct StringPoolProps: Hashable, Sendable {
    public let subtitle: String
    public let entries: [StringChipProps]

    public init(subtitle: String, entries: [StringChipProps]) {
        self.subtitle = subtitle
        self.entries = entries
    }
}

/// The string table as chips; the selected symbol's string is highlighted. Pure.
public struct StringPool: View, Equatable {
    public let props: StringPoolProps

    public init(props: StringPoolProps) { self.props = props }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "String Table", detail: props.subtitle)
            WrapLayout(hSpacing: 6, vSpacing: 6) {
                ForEach(Array(props.entries.enumerated()), id: \.offset) { _, e in StringChip(props: e) }
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
        }
    }
}

/// One chip. Leaf, pure.
public struct StringChip: View, Equatable {
    public let props: StringChipProps

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(props.offset).font(Theme.Font.mono(10.5)).foregroundStyle(Theme.textTertiary)
            Text(props.text)
                .font(Theme.Font.mono(12))
                .foregroundStyle(props.active ? Theme.onAccent : (props.padding ? Theme.textTertiary : Theme.stringChipText))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(
                    props.active ? Theme.accent : (props.padding ? Theme.paddingChip : Theme.stringChip)))
        }
    }
}

// MARK: - ImportsOutline

/// One imported symbol line.
public struct ImportedSymbolProps: Hashable, Sendable {
    public let name: String
    public let got: String
    public let stub: String

    public init(name: String, got: String, stub: String) {
        self.name = name
        self.got = got
        self.stub = stub
    }
}

/// One library with its imported symbols.
public struct ImportLibraryProps: Hashable, Sendable {
    public let path: String
    public let meta: String
    public let expanded: Bool
    public let symbols: [ImportedSymbolProps]

    public init(path: String, meta: String, expanded: Bool, symbols: [ImportedSymbolProps]) {
        self.path = path
        self.meta = meta
        self.expanded = expanded
        self.symbols = symbols
    }
}

/// Props of the Imports pane.
public struct ImportsOutlineProps: Hashable, Sendable {
    public let subtitle: String
    public let libraries: [ImportLibraryProps]

    public init(subtitle: String, libraries: [ImportLibraryProps]) {
        self.subtitle = subtitle
        self.libraries = libraries
    }
}

/// Libraries → imported symbols, with GOT and stub addresses. Pure.
public struct ImportsOutline: View, Equatable {
    public let props: ImportsOutlineProps
    public let onToggle: Send<String>

    public init(props: ImportsOutlineProps, onToggle: Send<String>) {
        self.props = props
        self.onToggle = onToggle
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "Imports", detail: props.subtitle)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(props.libraries, id: \.path) { lib in
                    Button { onToggle(lib.path) } label: {
                        HStack(spacing: 8) {
                            Text(lib.expanded ? "▼" : "▶").font(.system(size: 9)).foregroundStyle(Theme.textTertiary)
                            Text(lib.path).font(Theme.Font.mono(12, .medium)).foregroundStyle(Theme.textPrimary)
                            Text(lib.meta).font(Theme.Font.small).foregroundStyle(Theme.textTertiary)
                        }
                        .padding(.vertical, 3).padding(.horizontal, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(lib.expanded ? "Collapse" : "Expand") \(lib.path)")
                    if lib.expanded {
                        ForEach(lib.symbols, id: \.name) { sym in
                            HStack(spacing: 8) {
                                Text(sym.name).font(Theme.Font.mono(12)).foregroundStyle(Theme.textPrimary)
                                Text("bound in").foregroundStyle(Theme.textTertiary)
                                Text(sym.got).font(Theme.Font.mono(12)).foregroundStyle(Theme.gotText)
                                Text("called from").foregroundStyle(Theme.textTertiary)
                                Text(sym.stub).font(Theme.Font.mono(12)).foregroundStyle(Theme.stubText)
                            }
                            .font(Theme.Font.small)
                            .padding(EdgeInsets(top: 3, leading: 26, bottom: 3, trailing: 6))
                        }
                    }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - FixupChainView

/// One page's chain rendered as a single line of facts.
public struct FixupPageProps: Hashable, Sendable {
    public let page: String
    public let format: String
    public let address: String
    public let raw: String
    public let description: String

    public init(page: String, format: String, address: String, raw: String, description: String) {
        self.page = page
        self.format = format
        self.address = address
        self.raw = raw
        self.description = description
    }
}

/// Props of the chained-fixups pane.
public struct FixupChainProps: Hashable, Sendable {
    public let subtitle: String
    public let pages: [FixupPageProps]

    public init(subtitle: String, pages: [FixupPageProps]) {
        self.subtitle = subtitle
        self.pages = pages
    }
}

/// Chained fixups per page. Pure.
public struct FixupChainView: View, Equatable {
    public let props: FixupChainProps

    public init(props: FixupChainProps) { self.props = props }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PaneHeader(title: "Chained Fixups", detail: props.subtitle)
            ForEach(props.pages, id: \.self) { p in
                WrapLayout(hSpacing: 24, vSpacing: 10) {
                    Text(p.page).font(Theme.Font.mono(12)).foregroundStyle(Theme.fixupChipText)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Theme.fixupChip))
                    Text(p.format).foregroundStyle(Theme.textTertiary)
                    Text(p.address).font(Theme.Font.mono(12))
                    Text(p.raw).font(Theme.Font.mono(12)).foregroundStyle(Theme.textTertiary)
                    Text(p.description).font(Theme.Font.mono(12))
                }
                .font(Theme.Font.small)
                .foregroundStyle(Theme.textPrimary)
                .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
            }
        }
    }
}

// MARK: - Inspector

/// Props of the Symbol inspector group.
public struct SymbolInspectorProps: Hashable, Sendable {
    public let name: String
    public let rows: [KeyValue]

    public init(name: String, rows: [KeyValue]) {
        self.name = name
        self.rows = rows
    }
}

/// Raw `nlist_64` fields of the selected symbol. Pure.
public struct SymbolInspector: View, Equatable {
    public let props: SymbolInspectorProps

    public init(props: SymbolInspectorProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Symbol") {
            Text(props.name).font(Theme.Font.mono(15, .semibold)).foregroundStyle(Theme.textPrimary)
                .padding(EdgeInsets(top: 2, leading: 0, bottom: 8, trailing: 0))
            ForEach(Array(props.rows.enumerated()), id: \.offset) { _, kv in KeyValueRow(kv) }
        }
    }
}

/// Props of the "Referenced By" group.
public struct ReferenceListProps: Hashable, Sendable {
    public let refs: [String]
    public init(refs: [String]) { self.refs = refs }
}

/// Where the selected symbol is used. Pure.
public struct ReferenceList: View, Equatable {
    public let props: ReferenceListProps

    public init(props: ReferenceListProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Referenced By") {
            ForEach(props.refs, id: \.self) { ref in
                Text(ref).font(Theme.Font.small).foregroundStyle(Theme.textPrimary)
                    .lineSpacing(2).padding(.vertical, 3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - ExportTrieView

/// A flattened trie node row.
public struct TrieRowProps: Hashable, Sendable {
    public let label: String
    public let detail: String?
    public let depth: Int
    public let highlighted: Bool
    public let isRoot: Bool

    public init(label: String, detail: String?, depth: Int, highlighted: Bool, isRoot: Bool = false) {
        self.label = label
        self.detail = detail
        self.depth = depth
        self.highlighted = highlighted
        self.isRoot = isRoot
    }
}

/// Props of the exports-trie group.
public struct ExportTrieProps: Hashable, Sendable {
    public let rows: [TrieRowProps]
    public init(rows: [TrieRowProps]) { self.rows = rows }
}

/// The exports trie, with the selected symbol's path highlighted. Pure.
public struct ExportTrieView: View, Equatable {
    public let props: ExportTrieProps

    public init(props: ExportTrieProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Exports Trie", isLast: true) {
            ForEach(Array(props.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 8) {
                    Text(row.label).font(Theme.Font.mono(12))
                        .foregroundStyle(row.isRoot ? Theme.textTertiary : Theme.textPrimary)
                        .lineLimit(1).truncationMode(.middle)
                    if let detail = row.detail {
                        Text(detail)
                            .font(row.detail?.hasPrefix("+") == true ? Theme.Font.mono(12) : Theme.Font.small)
                            .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 3)
                .padding(.trailing, 6)
                .padding(.leading, 6 + CGFloat(row.depth) * 20)
                .background(RoundedRectangle(cornerRadius: 5).fill(row.highlighted ? Theme.highlight : .clear))
            }
        }
    }
}

#if DEBUG
struct Symbolspieces_Previews: PreviewProvider {
    static var previews: some View {
        VStack(alignment: .leading, spacing: 0) {
            SymbolFilter(props: SymbolFilterProps(value: .all, counts: [.all: 3, .exported: 2, .imported: 1, .local: 0]),
                         onChange: .noop)
                .padding(8)
            StringPool(props: StringPoolProps(subtitle: "0x80D8 · 40 B", entries: [
                StringChipProps(offset: "+22", text: "_main\\0", active: false, padding: false),
                StringChipProps(offset: "+28", text: "_printf\\0", active: true, padding: false)
            ]))
        }
        .frame(width: 700)
    }
}
#endif
