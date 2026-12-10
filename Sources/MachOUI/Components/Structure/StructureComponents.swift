import MachOCore
import SwiftUI

// MARK: - PathBar

/// One breadcrumb.
public struct Crumb: Hashable, Sendable {
    public let label: String
    public var tag: RegionKind?
    public var emphasized = false

    public init(_ label: String, tag: RegionKind? = nil, emphasized: Bool = false) {
        self.label = label
        self.tag = tag
        self.emphasized = emphasized
    }
}

/// Props of the breadcrumb bar above the field table.
public struct PathBarProps: Hashable, Sendable {
    public let crumbs: [Crumb]
    /// `0x68 · 392 B`.
    public let trailing: String

    public init(crumbs: [Crumb], trailing: String) {
        self.crumbs = crumbs
        self.trailing = trailing
    }
}

/// `hello › arm64 › Load Commands › ● LC_SEGMENT_64 (__TEXT)    0x68 · 392 B`. Pure.
public struct PathBar: View, Equatable {
    public let props: PathBarProps

    public init(props: PathBarProps) { self.props = props }

    public var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(props.crumbs.enumerated()), id: \.offset) { i, crumb in
                if i > 0 { Text("›").foregroundStyle(Theme.chevron).accessibilityHidden(true) }
                if let tag = crumb.tag { RegionTag(kind: tag, size: 8) }
                Text(crumb.label)
                    .font(crumb.emphasized ? Theme.Font.mono(12, .medium) : Theme.Font.small)
                    .foregroundStyle(crumb.emphasized ? Theme.textPrimary : Theme.textSecondary)
            }
            Spacer(minLength: 8)
            Text(props.trailing).font(Theme.Font.mono(12)).foregroundStyle(Theme.textTertiary)
        }
        .font(Theme.Font.small)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }
}

// MARK: - FieldTable

/// One decoded field row: `0x70 · 5F5F5445 58540000 … · Segment Name · __TEXT`.
public struct FieldRowProps: Hashable, Sendable {
    public let offset: String
    public let data: String
    public let name: String
    public let value: String

    public init(offset: String, data: String, name: String, value: String) {
        self.offset = offset
        self.data = data
        self.name = name
        self.value = value
    }
}

/// Props of the field table.
public struct FieldTableProps: Hashable, Sendable {
    public let fields: [FieldRowProps]
    public let selectedIndex: Int?
    /// Shown instead of rows when the node has no decoded fields.
    public let emptyMessage: String?

    public init(fields: [FieldRowProps], selectedIndex: Int?, emptyMessage: String? = nil) {
        self.fields = fields
        self.selectedIndex = selectedIndex
        self.emptyMessage = emptyMessage
    }
}

/// Offset / Data / Description / Value table for the selected node. Pure.
public struct FieldTable: View, Equatable {
    public let props: FieldTableProps
    public let onSelect: Send<Int>

    public init(props: FieldTableProps, onSelect: Send<Int>) {
        self.props = props
        self.onSelect = onSelect
    }

    static let columns = [TableColumnSpec("Offset", 0.11), TableColumnSpec("Data", 0.30),
                          TableColumnSpec("Description", 0.27), TableColumnSpec("Value", 0.32)]

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DataTable(props: DataTableProps(
                columns: Self.columns,
                rows: props.fields.enumerated().map { i, f in
                    TableRow(id: i, cells: [TableCell(f.offset, dim: true), TableCell(f.data),
                                            TableCell(f.name, mono: false), TableCell(f.value)])
                },
                selectedID: props.selectedIndex), onSelect: onSelect)
            .equatable()
            if let message = props.emptyMessage {
                EmptyMessage(message).padding(12)
            }
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - SectionTable

/// One `section_64` summary row.
public struct SectionRowProps: Hashable, Sendable {
    public let name: String
    public let address: String
    public let size: String
    public let offset: String
    public let kind: String

    public init(name: String, address: String, size: String, offset: String, kind: String) {
        self.name = name
        self.address = address
        self.size = size
        self.offset = offset
        self.kind = kind
    }
}

/// Props of the sections pane under a segment's fields.
public struct SectionTableProps: Hashable, Sendable {
    public let subtitle: String
    public let sections: [SectionRowProps]

    public init(subtitle: String, sections: [SectionRowProps]) {
        self.subtitle = subtitle
        self.sections = sections
    }
}

/// Sections of the selected segment. Pure, read-only.
public struct SectionTable: View, Equatable {
    public let props: SectionTableProps

    public init(props: SectionTableProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Sections", detail: props.subtitle)
            DataTable(props: DataTableProps(
                columns: [TableColumnSpec("Name", 0.22), TableColumnSpec("Address", 0.22),
                          TableColumnSpec("Size", 0.12), TableColumnSpec("Offset", 0.12),
                          TableColumnSpec("Type", 0.32)],
                rows: props.sections.enumerated().map { i, s in
                    TableRow(id: i, cells: [TableCell(s.name), TableCell(s.address), TableCell(s.size),
                                            TableCell(s.offset), TableCell(s.kind, mono: false)])
                },
                selectedID: nil))
            .equatable()
        }
    }
}

// MARK: - HexView

/// Visual style of one byte cell.
public enum HexByteStyle: Hashable, Sendable {
    case plain, zero, selected, tinted(RegionKind)
}

/// One byte of a hex row.
public struct HexByte: Hashable, Sendable {
    public let hex: String
    public let ascii: String
    public let style: HexByteStyle

    public init(hex: String, ascii: String, style: HexByteStyle) {
        self.hex = hex
        self.ascii = ascii
        self.style = style
    }
}

/// One 16-byte row.
public struct HexRowProps: Hashable, Sendable, Identifiable {
    public let id: Int
    public let offset: String
    public let bytes: [HexByte]

    public init(id: Int, offset: String, bytes: [HexByte]) {
        self.id = id
        self.offset = offset
        self.bytes = bytes
    }
}

/// Props of the hex pane: a window of rows around the selection.
public struct HexViewProps: Hashable, Sendable {
    /// `0x60 – 0xCF · little-endian`.
    public let subtitle: String
    public let rows: [HexRowProps]

    public init(subtitle: String, rows: [HexRowProps]) {
        self.subtitle = subtitle
        self.rows = rows
    }
}

/// Offset · 16 hex bytes · ASCII. Pure, lazily stacked.
public struct HexView: View, Equatable {
    public let props: HexViewProps

    public init(props: HexViewProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Hex", detail: props.subtitle)
            ScrollView(.horizontal) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(props.rows) { row in HexRow(props: row).equatable() }
                }
                .padding(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
            }
        }
    }
}

/// One hex line. Leaf, pure.
public struct HexRow: View, Equatable {
    public let props: HexRowProps

    public var body: some View {
        HStack(spacing: 14) {
            Text(props.offset).foregroundStyle(Theme.textMuted).frame(width: 70, alignment: .leading)
            HStack(spacing: 2) {
                ForEach(Array(props.bytes.enumerated()), id: \.offset) { i, b in
                    cell(b.hex, b.style, width: 21).padding(.leading, i == 8 ? 8 : 0)
                }
            }
            HStack(spacing: 0) {
                ForEach(Array(props.bytes.enumerated()), id: \.offset) { _, b in cell(b.ascii, b.style, width: 8) }
            }
        }
        .font(Theme.Font.mono(11.5))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Offset \(props.offset): \(props.bytes.map(\.hex).joined(separator: " "))")
    }

    private func cell(_ text: String, _ style: HexByteStyle, width: CGFloat) -> some View {
        let (bg, fg): (Color, Color) = switch style {
        case .plain: (.clear, Theme.textPrimary)
        case .zero: (.clear, Theme.textMuted)
        case .selected: (Theme.accent, Theme.onAccent)
        case .tinted(let kind): (kind == .loadCommands ? Theme.hexLoadCommand : Theme.hexSection, Theme.textPrimary)
        }
        return Text(text)
            .foregroundStyle(fg)
            .frame(width: width, height: 19)
            .background(RoundedRectangle(cornerRadius: 3).fill(bg))
    }
}

// MARK: - Inspector groups

/// Props of the "Selected Field" inspector group.
public struct FieldInspectorProps: Hashable, Sendable {
    public let name: String
    public let ctype: String
    public let range: String
    public let vmAddress: String
    public let value: String

    public init(name: String, ctype: String, range: String, vmAddress: String, value: String) {
        self.name = name
        self.ctype = ctype
        self.range = range
        self.vmAddress = vmAddress
        self.value = value
    }
}

/// Selected field details. Pure.
public struct FieldInspector: View, Equatable {
    public let props: FieldInspectorProps

    public init(props: FieldInspectorProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Selected Field") {
            Text(props.name).font(Theme.Font.title).foregroundStyle(Theme.textPrimary).padding(.top, 2)
            Text(props.ctype).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary).padding(.bottom, 8)
            KeyValueRow(KeyValue("Range", props.range))
            KeyValueRow(KeyValue("VM Address", props.vmAddress))
            KeyValueRow(KeyValue("Value", props.value, strong: true))
        }
    }
}

/// Props of the Protection group.
public struct ProtectionProps: Hashable, Sendable {
    public let maxProt: VMProt
    public let initProt: VMProt

    public init(maxProt: VMProt, initProt: VMProt) {
        self.maxProt = maxProt
        self.initProt = initProt
    }
}

/// Read/Write/Exec checkboxes for maxprot and initprot. Reused by Structure and Layout. Pure.
public struct ProtectionGroup: View, Equatable {
    public let props: ProtectionProps

    public init(props: ProtectionProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Protection") {
            Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 6) {
                row("Maximum", props.maxProt)
                row("Initial", props.initProt)
            }
        }
    }

    private func row(_ title: String, _ prot: VMProt) -> some View {
        GridRow {
            Text(title).font(Theme.Font.small).foregroundStyle(Theme.textTertiary)
                .lineLimit(1).fixedSize()
                .frame(width: 56, alignment: .trailing)
            ReadOnlyCheckbox(label: "Read", isOn: prot.contains(.read))
            ReadOnlyCheckbox(label: "Write", isOn: prot.contains(.write))
            ReadOnlyCheckbox(label: "Exec", isOn: prot.contains(.execute))
        }
    }
}

/// Props of a plain list of key/values under a title (Slice, Libraries, Segment...).
public struct KeyValueGroupProps: Hashable, Sendable {
    public let title: String
    public let rows: [KeyValue]
    public let isLast: Bool

    public init(title: String, rows: [KeyValue], isLast: Bool = false) {
        self.title = title
        self.rows = rows
        self.isLast = isLast
    }
}

/// Slice header summary (magic, CPU, file type, entry, platform, flags). Pure.
public struct SliceSummary: View, Equatable {
    public let props: KeyValueGroupProps

    public init(props: KeyValueGroupProps) { self.props = props }

    public var body: some View { KeyValueGroup(props: props) }
}

/// Dependent libraries and the loader. Pure.
///
/// Not the shared 96 pt label column: dylib names are the content here, and in that column long
/// ones (`libswiftUniformTypeIdentifiers`) wrapped mid-word. The name takes the free width on one
/// line, cut in the middle so both ends stay readable; the version keeps its full width at the right.
public struct LibraryList: View, Equatable {
    public let props: KeyValueGroupProps

    public init(props: KeyValueGroupProps) { self.props = props }

    public var body: some View {
        InspectorGroup(props.title, isLast: props.isLast) {
            ForEach(Array(props.rows.enumerated()), id: \.offset) { _, kv in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(kv.label)
                        .font(Theme.Font.small)
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .help(kv.label)
                    Text(kv.value)
                        .font(Theme.Font.mono(12))
                        .foregroundStyle(kv.tone.color)
                        .lineLimit(1)
                        .fixedSize()
                        .textSelection(.enabled)
                }
                .padding(.vertical, 3)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// Shared renderer for key/value inspector groups.
public struct KeyValueGroup: View, Equatable {
    public let props: KeyValueGroupProps

    public init(props: KeyValueGroupProps) { self.props = props }

    public var body: some View {
        InspectorGroup(props.title, isLast: props.isLast) {
            ForEach(Array(props.rows.enumerated()), id: \.offset) { _, kv in KeyValueRow(kv) }
        }
    }
}

#if DEBUG
struct FieldTableHex_Previews: PreviewProvider {
    static var previews: some View {
        VStack(spacing: 0) {
            FieldTable(props: FieldTableProps(fields: [
                FieldRowProps(offset: "0x68", data: "00000019", name: "Command", value: "LC_SEGMENT_64"),
                FieldRowProps(offset: "0x6C", data: "00000188", name: "Command Size", value: "392"),
                FieldRowProps(offset: "0x70", data: "5F5F5445 58540000 …", name: "Segment Name", value: "__TEXT")
            ], selectedIndex: 2), onSelect: .noop)
            HexView(props: HexViewProps(subtitle: "0x60 – 0x6F · little-endian", rows: [
                HexRowProps(id: 0, offset: "00000060", bytes: (0..<16).map {
                    HexByte(hex: "5F", ascii: "_", style: $0 < 8 ? .tinted(.loadCommands) : .selected)
                })
            ]))
        }
        .frame(width: 760)
    }
}
#endif
