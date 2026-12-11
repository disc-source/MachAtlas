import AppKit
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

/// The string table as chips, in its own scroll area; the selected symbol's string is highlighted
/// and scrolled into view. Pure.
///
/// Chips are packed into lines from their text widths, which are cheap to compute (monospaced
/// fonts), and the lines are lazy: a string table can hold thousands of entries, and building and
/// measuring every chip as a view stalled the window.
public struct StringPool: View, Equatable {
    public let props: StringPoolProps
    @State private var width: CGFloat = 0

    public init(props: StringPoolProps) { self.props = props }

    static let spacing: CGFloat = 6

    public var body: some View {
        let lines = Self.lines(widths: props.entries.map(StringChip.width), available: width)
        let active = props.entries.firstIndex(where: \.active)
        let target = active.flatMap { a in lines.first { $0.indices.contains(a) }?.id }
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.spacing) {
                    ForEach(lines) { line in
                        HStack(alignment: .top, spacing: Self.spacing) {
                            ForEach(line.indices, id: \.self) { StringChip(props: props.entries[$0]) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .padding(EdgeInsets(top: 10, leading: 12, bottom: 12, trailing: 12))
            }
            // Lines depend on the width, so the selected string's line is found again when it changes.
            .task(id: ScrollTarget(id: target, width: width)) { await scrollIntoView(proxy, target) }
        }
    }

    struct Line: Identifiable {
        let indices: Range<Int>
        var id: Int { indices.lowerBound }
    }

    /// Greedy line breaking, as `WrapLayout` does it. Before the first geometry pass the width is
    /// unknown; a typical width keeps that first frame from being one very long line.
    static func lines(widths: [CGFloat], available: CGFloat) -> [Line] {
        let limit = available > 0 ? available : 800
        var lines: [Line] = []
        var start = 0, used: CGFloat = 0
        for (i, w) in widths.enumerated() {
            if i > start, used + spacing + w > limit {
                lines.append(Line(indices: start..<i))
                start = i
                used = w
            } else {
                used = i == start ? w : used + spacing + w
            }
        }
        if start < widths.count { lines.append(Line(indices: start..<widths.count)) }
        return lines
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// One chip. Leaf, pure.
public struct StringChip: View, Equatable {
    public let props: StringChipProps

    private static let textFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    private static let offsetFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)

    /// The chip's width without building it: the wider of the offset label and the padded text.
    static func width(_ props: StringChipProps) -> CGFloat {
        let text = (props.text as NSString).size(withAttributes: [.font: textFont]).width + 16
        let offset = (props.offset as NSString).size(withAttributes: [.font: offsetFont]).width
        return ceil(max(text, offset)) + 1
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(props.offset).font(Theme.Font.mono(10.5)).foregroundStyle(Theme.textTertiary)
                .accessibilityHidden(true)
            Text(props.text)
                .font(Theme.Font.mono(12))
                .foregroundStyle(props.active ? Theme.onAccent : (props.padding ? Theme.textTertiary : Theme.stringChipText))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 5).fill(
                    props.active ? Theme.accent : (props.padding ? Theme.paddingChip : Theme.stringChip)))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(props.offset), \(props.text)")
        .accessibilityValue(props.active ? "selected" : "")
        .accessibilityAddTraits(props.active ? .isSelected : [])
    }
}

/// What a detail pane scrolls to, and the width it was laid out at.
struct ScrollTarget<ID: Hashable>: Hashable {
    let id: ID?
    var width: CGFloat = 0
}

/// Brings the row with `id` to the middle of the pane, once the lazy list has had a pass to lay out.
@MainActor
func scrollIntoView<ID: Hashable>(_ proxy: ScrollViewProxy, _ id: ID?) async {
    guard let id else { return }
    await Task.yield()
    proxy.scrollTo(id, anchor: .center)
}

// MARK: - ImportsOutline

/// One imported symbol line.
public struct ImportedSymbolProps: Hashable, Sendable {
    public let name: String
    public let got: String
    public let stub: String
    /// The symbol selected in the table.
    public let selected: Bool

    public init(name: String, got: String, stub: String, selected: Bool = false) {
        self.name = name
        self.got = got
        self.stub = stub
        self.selected = selected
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

/// Libraries → imported symbols, with GOT and stub addresses, in its own scroll area. The selected
/// symbol's row is highlighted and scrolled into view (its library's row when collapsed). Pure.
public struct ImportsOutline: View, Equatable {
    public let props: ImportsOutlineProps
    public let onToggle: Send<String>

    public init(props: ImportsOutlineProps, onToggle: Send<String>) {
        self.props = props
        self.onToggle = onToggle
    }

    public var body: some View {
        let rows = rows
        ScrollViewReader { proxy in
            ScrollView {
                // Lazy over a flat list of rows: a library header, then its symbols when expanded. A big
                // app imports thousands of symbols, and building them all at once stalled the window.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        switch row {
                        case let .library(lib): libraryRow(lib)
                        case let .symbol(_, _, sym): symbolRow(sym)
                        }
                    }
                }
                .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
            }
            .task(id: ScrollTarget(id: Self.target(in: props))) { await scrollIntoView(proxy, Self.target(in: props)) }
        }
    }

    /// The selected symbol's row, or its library's row when the library is collapsed.
    static func target(in props: ImportsOutlineProps) -> String? {
        for lib in props.libraries {
            guard let i = lib.symbols.firstIndex(where: \.selected) else { continue }
            return lib.expanded ? Row.symbol(library: lib.path, index: i, lib.symbols[i]).id : lib.path
        }
        return nil
    }

    enum Row: Identifiable {
        case library(ImportLibraryProps)
        case symbol(library: String, index: Int, ImportedSymbolProps)

        var id: String {
            switch self {
            case let .library(lib): lib.path
            case let .symbol(library, index, _): "\(library)#\(index)"
            }
        }
    }

    var rows: [Row] {
        props.libraries.flatMap { lib -> [Row] in
            [.library(lib)] + (lib.expanded ? lib.symbols.enumerated().map { .symbol(library: lib.path, index: $0, $1) } : [])
        }
    }

    private func libraryRow(_ lib: ImportLibraryProps) -> some View {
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
    }

    private func symbolRow(_ sym: ImportedSymbolProps) -> some View {
        HStack(spacing: 8) {
            Text(sym.name).font(Theme.Font.mono(12)).foregroundStyle(Theme.textPrimary)
            Text("bound in").foregroundStyle(Theme.textTertiary)
            Text(sym.got).font(Theme.Font.mono(12)).foregroundStyle(Theme.gotText)
            Text("called from").foregroundStyle(Theme.textTertiary)
            Text(sym.stub).font(Theme.Font.mono(12)).foregroundStyle(Theme.stubText)
        }
        .lineLimit(1)
        .font(Theme.Font.small)
        .padding(EdgeInsets(top: 3, leading: 20, bottom: 3, trailing: 6))
        .background(RoundedRectangle(cornerRadius: 4).fill(sym.selected ? Theme.highlight : .clear))
        .padding(.leading, 6)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(sym.name), bound in \(sym.got), called from \(sym.stub)")
        .accessibilityValue(sym.selected ? "selected" : "")
        .accessibilityAddTraits(sym.selected ? .isSelected : [])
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
    /// Binds the symbol selected in the table.
    public let selected: Bool

    public init(page: String, format: String, address: String, raw: String, description: String,
                selected: Bool = false) {
        self.selected = selected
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

/// Chained fixups, in its own scroll area. Fixups that bind the selected symbol are highlighted, and
/// the first is scrolled into view. Pure.
public struct FixupChainView: View, Equatable {
    public let props: FixupChainProps

    public init(props: FixupChainProps) { self.props = props }

    public var body: some View {
        let target = props.pages.firstIndex(where: \.selected)
        ScrollViewReader { proxy in
            ScrollView {
                // Lazy, one row per fixup: a binary can have thousands (the bridge caps them at 5,000),
                // and building a wrapping layout for each one stalled the window for seconds.
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(props.pages.enumerated()), id: \.offset) { _, p in
                        FixupRow(props: p)
                    }
                }
                .padding(.vertical, 4)
            }
            .task(id: ScrollTarget(id: target)) { await scrollIntoView(proxy, target) }
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// One fixup as a single line of facts. Leaf, pure.
struct FixupRow: View {
    let props: FixupPageProps

    var body: some View {
        // Two lines: the fixed-width facts, then the bound target, which wraps rather than truncates.
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 24) {
                Text(props.page).font(Theme.Font.mono(12)).foregroundStyle(Theme.fixupChipText)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Theme.fixupChip))
                Text(props.format).foregroundStyle(Theme.textTertiary)
                Text(props.address).font(Theme.Font.mono(12))
                Text(props.raw).font(Theme.Font.mono(12)).foregroundStyle(Theme.textTertiary)
            }
            .lineLimit(1)
            Text(props.description).font(Theme.Font.mono(12))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 8)
        }
        .font(Theme.Font.small)
        .foregroundStyle(Theme.textPrimary)
        .padding(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 5).fill(props.selected ? Theme.highlight : .clear))
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(props.page), \(props.address), \(props.description)")
        .accessibilityValue(props.selected ? "selected" : "")
        .accessibilityAddTraits(props.selected ? .isSelected : [])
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
            // Lazy, with rows that redraw only when their own props change: a large binary's trie has
            // thousands of rows (6,319 for Zed), which, built at once, made scrolling the inspector
            // crawl and a symbol selection (two rows change highlight) rebuild every one.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(props.rows.indices, id: \.self) { i in
                    TrieRow(props: props.rows[i]).equatable()
                }
            }
        }
    }

    static let indentStep: CGFloat = 12
    /// Deepest level that still indents. Mangled C++ names make tries twenty or more levels deep,
    /// which at full indent pushed rows far past the inspector's width.
    static let maxIndentDepth = 8

    static func indent(depth: Int) -> CGFloat { CGFloat(min(max(depth, 0), maxIndentDepth)) * indentStep }
}

/// One exports-trie row: edge label, then the terminal offset or "non-terminal". Leaf, pure.
public struct TrieRow: View, Equatable {
    public let props: TrieRowProps

    public init(props: TrieRowProps) { self.props = props }

    public var body: some View {
        HStack(spacing: 8) {
            Text(props.label).font(Theme.Font.mono(12))
                .foregroundStyle(props.isRoot ? Theme.textTertiary : Theme.textPrimary)
                .lineLimit(1).truncationMode(.middle)
            if let detail = props.detail {
                // The offset stays whole on one line; the label truncates instead.
                Text(detail)
                    .font(detail.hasPrefix("+") ? Theme.Font.mono(12) : Theme.Font.small)
                    .foregroundStyle(Theme.textTertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .padding(.trailing, 6)
        .padding(.leading, 6 + ExportTrieView.indent(depth: props.depth))
        .background(RoundedRectangle(cornerRadius: 5).fill(props.highlighted ? Theme.highlight : .clear))
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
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
