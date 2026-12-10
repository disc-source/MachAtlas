import SwiftUI

/// One column of a `DataTable`.
public struct TableColumnSpec: Hashable, Sendable {
    public let title: String
    /// Share of the table width (columns should sum to 1).
    public let fraction: CGFloat

    public init(_ title: String, _ fraction: CGFloat) {
        self.title = title
        self.fraction = fraction
    }
}

/// One cell of a `DataTable` row.
public struct TableCell: Hashable, Sendable {
    public let text: String
    public var mono = true
    /// Secondary colour (offsets, indices).
    public var dim = false
    /// Semantic colour (status columns); `dim` wins when set.
    public var tone: Tone = .normal

    public init(_ text: String, mono: Bool = true, dim: Bool = false, tone: Tone = .normal) {
        self.text = text
        self.mono = mono
        self.dim = dim
        self.tone = tone
    }
}

/// A table row: an id that is reported on click, plus its cells.
public struct TableRow: Hashable, Sendable, Identifiable {
    public let id: Int
    public let cells: [TableCell]

    public init(id: Int, cells: [TableCell]) {
        self.id = id
        self.cells = cells
    }
}

/// Props of the generic striped, selectable table every view uses.
public struct DataTableProps: Hashable, Sendable {
    public let columns: [TableColumnSpec]
    public let rows: [TableRow]
    /// Row id shown selected.
    public let selectedID: Int?

    public init(columns: [TableColumnSpec], rows: [TableRow], selectedID: Int?) {
        self.columns = columns
        self.rows = rows
        self.selectedID = selectedID
    }
}

/// The design's table: 26 pt header, 24 pt striped rows, accent-filled selection.
/// Pure: renders `props`, reports clicks through `onSelect` (nil = not selectable).
public struct DataTable: View, Equatable {
    public let props: DataTableProps
    public let onSelect: Send<Int>?

    public init(props: DataTableProps, onSelect: Send<Int>? = nil) {
        self.props = props
        self.onSelect = onSelect
    }

    public var body: some View {
        let fractions = props.columns.map(\.fraction)
        VStack(spacing: 0) {
            FractionalHStack(fractions) {
                ForEach(Array(props.columns.enumerated()), id: \.offset) { i, col in
                    Text(col.title)
                        .font(Theme.Font.small.weight(.medium))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .overlay(alignment: .trailing) {
                            if i < props.columns.count - 1 { Theme.columnSeparator.frame(width: 1) }
                        }
                }
            }
            .frame(height: Theme.Metric.headerRowHeight)
            .background(Theme.content)
            .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }

            LazyVStack(spacing: 0) {
                ForEach(Array(props.rows.enumerated()), id: \.element.id) { index, row in
                    rowView(row, index: index, fractions: fractions)
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: TableRow, index: Int, fractions: [CGFloat]) -> some View {
        let selected = row.id == props.selectedID
        let content = FractionalHStack(fractions) {
            ForEach(Array(row.cells.enumerated()), id: \.offset) { _, cell in
                Text(cell.text)
                    .font(cell.mono ? Theme.Font.mono(12) : Theme.Font.table)
                    .foregroundStyle(selected ? Theme.onAccent : (cell.dim ? Theme.textTertiary : cell.tone.color))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .frame(height: Theme.Metric.rowHeight)
        .background(selected ? Theme.accent : (index % 2 == 1 ? Theme.stripe : Theme.content))
        .contentShape(Rectangle())

        if let onSelect {
            Button { onSelect(row.id) } label: { content }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
        } else {
            content
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}
