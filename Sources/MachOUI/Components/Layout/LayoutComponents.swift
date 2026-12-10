import MachOCore
import SwiftUI

// MARK: - ByteMap

/// One map cell: its region kind and how strongly it is drawn (focus / entropy).
public struct ByteMapCell: Hashable, Sendable {
    public let kind: RegionKind
    public let opacity: Double

    public init(kind: RegionKind, opacity: Double) {
        self.kind = kind
        self.opacity = opacity
    }
}

/// One row of 32 cells.
public struct ByteMapRowProps: Hashable, Sendable, Identifiable {
    public let id: Int
    public let offset: String
    /// File offset of the row's first byte (reported when a cell is clicked).
    public let startOffset: Int
    public let cells: [ByteMapCell]
    /// Segment that starts in this row, if any.
    public let label: String

    public init(id: Int, offset: String, startOffset: Int, cells: [ByteMapCell], label: String) {
        self.id = id
        self.offset = offset
        self.startOffset = startOffset
        self.cells = cells
        self.label = label
    }
}

/// Props of the byte map.
public struct ByteMapProps: Hashable, Sendable {
    /// `arm64 · 33,432 B · 1 cell = 64 B`.
    public let subtitle: String
    public let cellBytes: Int
    public let rows: [ByteMapRowProps]
    public let cellSize: CellSize

    public init(subtitle: String, cellBytes: Int, rows: [ByteMapRowProps], cellSize: CellSize) {
        self.subtitle = subtitle
        self.cellBytes = cellBytes
        self.rows = rows
        self.cellSize = cellSize
    }
}

/// The whole slice as a grid of coloured cells; the focused segment is drawn opaque. Pure.
public struct ByteMap: View, Equatable {
    public let props: ByteMapProps
    public let onSelectCell: Send<Int>
    public let onCellSize: Send<CellSize>

    public init(props: ByteMapProps, onSelectCell: Send<Int>, onCellSize: Send<CellSize>) {
        self.props = props
        self.onSelectCell = onSelectCell
        self.onCellSize = onCellSize
    }

    /// One width for every row's offset label, from the longest offset: past 0xFFFFF a fixed width
    /// wrapped the labels onto two lines.
    var offsetWidth: CGFloat { ByteMapRow.offsetWidth(characters: props.rows.map(\.offset.count).max() ?? 0) }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("Byte Map").font(Theme.Font.smallStrong).foregroundStyle(Theme.textPrimary)
                Text(props.subtitle).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary)
                Spacer()
                CellSizePicker(value: props.cellSize, onChange: onCellSize).equatable()
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }

            // Its own scroll area, lazy: a large binary has hundreds of rows, which were all built at
            // once and pushed the segment table below thousands of points of map.
            ScrollView([.horizontal, .vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(props.rows) { row in
                        ByteMapRow(props: row, cellBytes: props.cellBytes, offsetWidth: offsetWidth,
                                   onSelectCell: onSelectCell).equatable()
                    }
                }
                .padding(EdgeInsets(top: 12, leading: 12, bottom: 10, trailing: 12))
            }
            // A two-axis scroll view centres content narrower than itself; keep the map at the left.
            .defaultScrollAnchor(.topLeading)
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// One row of the map, drawn with `Canvas` (cheap for hundreds of cells). Leaf, pure.
public struct ByteMapRow: View, Equatable {
    public let props: ByteMapRowProps
    public let cellBytes: Int
    /// Width of the offset column, the same for every row of a map.
    public let offsetWidth: CGFloat
    public let onSelectCell: Send<Int>

    static let cell: CGFloat = 14
    static let gap: CGFloat = 2

    /// The offset column's width for labels of up to `characters` characters (11 pt monospaced),
    /// never narrower than the 48 pt the column has always had.
    public static func offsetWidth(characters: Int) -> CGFloat {
        max(48, ceil(CGFloat(characters) * 6.7) + 2)
    }

    public var body: some View {
        HStack(spacing: 10) {
            Text(props.offset).font(Theme.Font.mono(11)).foregroundStyle(Theme.textTertiary)
                .lineLimit(1)
                .fixedSize()
                .frame(width: offsetWidth, alignment: .trailing)
            let width = CGFloat(32) * (Self.cell + Self.gap) - Self.gap
            Canvas { ctx, _ in
                for (i, c) in props.cells.enumerated() {
                    let rect = CGRect(x: CGFloat(i) * (Self.cell + Self.gap), y: 0, width: Self.cell, height: Self.cell)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 2),
                             with: .color(Theme.region(c.kind).opacity(c.opacity)))
                }
            }
            .frame(width: width, height: Self.cell)
            .contentShape(Rectangle())
            .onTapGesture { location in
                let i = Int(location.x / (Self.cell + Self.gap))
                if i < props.cells.count { onSelectCell(props.startOffset + i * cellBytes) }
            }
            .accessibilityLabel("Byte map row \(props.offset)")
            // One line at its natural width: squeezed, `__LINKEDIT` broke after `__LINK`.
            Text(props.label).font(Theme.Font.mono(11)).foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool {
        l.props == r.props && l.cellBytes == r.cellBytes && l.offsetWidth == r.offsetWidth
    }
}

/// 64 B / 256 B / Entropy. Pure.
public struct CellSizePicker: View, Equatable {
    public let value: CellSize
    public let onChange: Send<CellSize>

    public var body: some View {
        SegmentedControl(options: CellSize.allCases.map { SegmentOption($0, $0.title) },
                         selected: value, accessibilityLabel: "Cell size", onChange: onChange)
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.value == r.value }
}

/// Props of the colour legend.
public struct MapLegendProps: Hashable, Sendable {
    public let items: [LegendItem]
    public init(items: [LegendItem]) { self.items = items }
}

/// One legend swatch.
public struct LegendItem: Hashable, Sendable {
    public let kind: RegionKind
    public let label: String
    public init(_ kind: RegionKind, _ label: String) {
        self.kind = kind
        self.label = label
    }
}

/// Colour key under the byte map. Pure.
public struct MapLegend: View, Equatable {
    public let props: MapLegendProps

    public init(props: MapLegendProps) { self.props = props }

    public var body: some View {
        WrapLayout(hSpacing: 14, vSpacing: 4) {
            ForEach(props.items, id: \.self) { item in
                HStack(spacing: 5) {
                    RegionTag(kind: item.kind)
                    Text(item.label).font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .padding(EdgeInsets(top: 0, leading: 12, bottom: 10, trailing: 12))
    }
}

// MARK: - SegmentTable

/// One `LC_SEGMENT_64` summary row.
public struct SegmentRowProps: Hashable, Sendable {
    public let name: String
    public let fileRange: String
    public let vmRange: String
    public let fileSize: String
    public let vmSize: String
    public let maxProt: String
    public let initProt: String

    public init(name: String, fileRange: String, vmRange: String, fileSize: String, vmSize: String,
                maxProt: String, initProt: String) {
        self.name = name
        self.fileRange = fileRange
        self.vmRange = vmRange
        self.fileSize = fileSize
        self.vmSize = vmSize
        self.maxProt = maxProt
        self.initProt = initProt
    }
}

/// Props of the segments table.
public struct SegmentTableProps: Hashable, Sendable {
    public let segments: [SegmentRowProps]
    public let selectedIndex: Int

    public init(segments: [SegmentRowProps], selectedIndex: Int) {
        self.segments = segments
        self.selectedIndex = selectedIndex
    }
}

/// Segments with file and VM ranges; clicking focuses one in the map. Pure.
public struct SegmentTable: View, Equatable {
    public let props: SegmentTableProps
    public let onSelect: Send<Int>

    public init(props: SegmentTableProps, onSelect: Send<Int>) {
        self.props = props
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Segments", detail: "click a row to focus it in the map")
            DataTable(props: DataTableProps(
                columns: [TableColumnSpec("Segment", 0.16), TableColumnSpec("File range", 0.18),
                          TableColumnSpec("VM range", 0.30), TableColumnSpec("Size (file / VM)", 0.20),
                          TableColumnSpec("Max / init", 0.16)],
                rows: props.segments.enumerated().map { i, s in
                    TableRow(id: i, cells: [TableCell(s.name), TableCell(s.fileRange), TableCell(s.vmRange),
                                            TableCell("\(s.fileSize) / \(s.vmSize)"),
                                            TableCell("\(s.maxProt) / \(s.initProt)")])
                },
                selectedID: props.selectedIndex), onSelect: onSelect)
            .equatable()
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - Inspector

/// Props of the Segment inspector group.
public struct SegmentInspectorProps: Hashable, Sendable {
    public let name: String
    public let rows: [KeyValue]

    public init(name: String, rows: [KeyValue]) {
        self.name = name
        self.rows = rows
    }
}

/// Name, ranges, size and flags of the focused segment. Pure.
public struct SegmentInspector: View, Equatable {
    public let props: SegmentInspectorProps

    public init(props: SegmentInspectorProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Segment") {
            Text(props.name).font(Theme.Font.mono(15, .semibold)).foregroundStyle(Theme.textPrimary)
                .padding(EdgeInsets(top: 2, leading: 0, bottom: 8, trailing: 0))
            ForEach(Array(props.rows.enumerated()), id: \.offset) { _, kv in KeyValueRow(kv) }
        }
    }
}

/// One bar of the contents breakdown.
public struct RegionBarProps: Hashable, Sendable {
    public let label: String
    public let offset: String
    public let size: String
    public let kind: RegionKind
    /// 0…1 relative to the largest item.
    public let ratio: Double

    public init(label: String, offset: String, size: String, kind: RegionKind, ratio: Double) {
        self.label = label
        self.offset = offset
        self.size = size
        self.kind = kind
        self.ratio = ratio
    }
}

/// Props of the Contents group.
public struct RegionBreakdownProps: Hashable, Sendable {
    public let items: [RegionBarProps]
    public let emptyMessage: String?

    public init(items: [RegionBarProps], emptyMessage: String?) {
        self.items = items
        self.emptyMessage = emptyMessage
    }
}

/// What the focused segment contains, as proportional bars. Pure.
public struct RegionBreakdown: View, Equatable {
    public let props: RegionBreakdownProps

    public init(props: RegionBreakdownProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Contents", isLast: true) {
            if let message = props.emptyMessage { EmptyMessage(message) }
            ForEach(Array(props.items.enumerated()), id: \.offset) { _, item in RegionBar(props: item) }
        }
    }
}

/// One proportional bar. Leaf, pure.
public struct RegionBar: View, Equatable {
    public let props: RegionBarProps

    public var body: some View {
        HStack(alignment: .center, spacing: 8) {
            RegionTag(kind: props.kind)
            VStack(alignment: .leading, spacing: 4) {
                (Text(props.label) + Text(" \(props.offset)").foregroundColor(Theme.textTertiary))
                    .font(Theme.Font.mono(11.5))
                    .lineLimit(1)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.barTrack)
                        Capsule().fill(Theme.region(props.kind))
                            .frame(width: max(2, geo.size.width * props.ratio))
                    }
                }
                .frame(height: 5)
            }
            Text(props.size).font(Theme.Font.mono(11.5)).frame(width: 64, alignment: .trailing)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Wrap layout

/// Flow layout that wraps children onto new lines (legend, string chips).
public struct WrapLayout: Layout {
    public var hSpacing: CGFloat
    public var vSpacing: CGFloat

    public init(hSpacing: CGFloat = 6, vSpacing: CGFloat = 6) {
        self.hSpacing = hSpacing
        self.vSpacing = vSpacing
    }

    /// Child sizes are measured once per update, and the rows for the last width are kept: SwiftUI
    /// asks for sizes several times per pass, and re-measuring thousands of chips each time was slow.
    public struct Cache {
        var sizes: [CGSize]
        var width: CGFloat?
        var rows: [Row] = []
    }

    public func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    public func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache = makeCache(subviews: subviews)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, cache: &cache)
        let height = rows.map(\.height).reduce(0, +) + vSpacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, cache: &cache) {
            var x = bounds.minX
            for i in row.indices {
                let size = cache.sizes[i]
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + hSpacing
            }
            y += row.height + vSpacing
        }
    }

    public struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, cache: inout Cache) -> [Row] {
        if cache.width == width { return cache.rows }
        var rows: [Row] = [Row()]
        for (i, size) in cache.sizes.enumerated() {
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + hSpacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows.removeLast()
            row.width = row.indices.isEmpty ? size.width : row.width + hSpacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(i)
            rows.append(row)
        }
        cache.width = width
        cache.rows = rows
        return rows
    }
}

#if DEBUG
struct Regionbreakdown_Previews: PreviewProvider {
    static var previews: some View {
        RegionBreakdown(props: RegionBreakdownProps(items: [
            RegionBarProps(label: "mach_header_64", offset: "0x0", size: "32 B", kind: .header, ratio: 0.01),
            RegionBarProps(label: "Load commands", offset: "0x20", size: "1,056 B", kind: .loadCommands, ratio: 0.07),
            RegionBarProps(label: "Zero fill", offset: "0x440", size: "15,128 B", kind: .zeroFill, ratio: 1)
        ], emptyMessage: nil))
        .frame(width: 260)
    }
}
#endif
