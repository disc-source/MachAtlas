import MachOCore
import SwiftUI

/// Props of one slice row (`x86_64 ··· 0x4000`).
public struct SliceRowProps: Hashable, Sendable, Identifiable {
    public let id: Int
    public let arch: String
    public let offset: String
    public let selected: Bool

    public init(id: Int, arch: String, offset: String, selected: Bool) {
        self.id = id
        self.arch = arch
        self.offset = offset
        self.selected = selected
    }
}

/// Disclosure state of an outline row.
public enum Disclosure: Hashable, Sendable { case none, collapsed, expanded }

/// Props of one outline row.
public struct OutlineRowProps: Hashable, Sendable, Identifiable {
    public let id: NodeID
    public let label: String
    /// Load-command style monospaced label.
    public let labelMono: Bool
    public let detail: String?
    public let detailMono: Bool
    public let tag: RegionKind?
    public let depth: Int
    public let disclosure: Disclosure
    public let selected: Bool

    public init(id: NodeID, label: String, labelMono: Bool = false, detail: String? = nil, detailMono: Bool = false,
                tag: RegionKind? = nil, depth: Int = 0, disclosure: Disclosure = .none, selected: Bool = false) {
        self.id = id
        self.label = label
        self.labelMono = labelMono
        self.detail = detail
        self.detailMono = detailMono
        self.tag = tag
        self.depth = depth
        self.disclosure = disclosure
        self.selected = selected
    }
}

/// Props of the sidebar.
public struct SidebarProps: Hashable, Sendable {
    public let slices: [SliceRowProps]
    /// Section header above the outline (the selected slice's arch).
    public let outlineTitle: String
    public let rows: [OutlineRowProps]

    public init(slices: [SliceRowProps], outlineTitle: String, rows: [OutlineRowProps]) {
        self.slices = slices
        self.outlineTitle = outlineTitle
        self.rows = rows
    }
}

/// Left column: slices, then the structure outline of the selected slice.
public struct Sidebar: View, Equatable {
    public let props: SidebarProps
    public let onSelectSlice: Send<Int>
    public let onSelectNode: Send<NodeID>
    public let onToggle: Send<NodeID>
    public let onHide: Send<Void>

    public init(props: SidebarProps, onSelectSlice: Send<Int>, onSelectNode: Send<NodeID>, onToggle: Send<NodeID>,
                onHide: Send<Void>) {
        self.props = props
        self.onSelectSlice = onSelectSlice
        self.onSelectNode = onSelectNode
        self.onToggle = onToggle
        self.onHide = onHide
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Title-bar area: the real traffic lights sit here (hidden title bar).
            HStack {
                Spacer()
                IconButton(systemName: "sidebar.left", label: "Hide sidebar") { onHide(()) }
            }
            .padding(.horizontal, 14)
            .frame(height: Theme.Metric.toolbarHeight)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SidebarSectionHeader(title: "Slices")
                    ForEach(props.slices) { slice in
                        SliceRow(props: slice, onSelect: onSelectSlice).equatable()
                    }
                    SidebarSectionHeader(title: props.outlineTitle)
                    ForEach(props.rows) { row in
                        OutlineRow(props: row, onSelect: onSelectNode, onToggle: onToggle).equatable()
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 8, bottom: 12, trailing: 8))
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) { Theme.sidebarBorder.frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sidebar")
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// `Slices`, `arm64` small grey headers.
struct SidebarSectionHeader: View {
    let title: String
    var body: some View {
        Text(title)
            .font(Theme.Font.sectionHeader)
            .foregroundStyle(Theme.textTertiary)
            .padding(EdgeInsets(top: 14, leading: 10, bottom: 4, trailing: 10))
            .accessibilityAddTraits(.isHeader)
    }
}

/// One slice row. Leaf, pure.
public struct SliceRow: View, Equatable {
    public let props: SliceRowProps
    public let onSelect: Send<Int>

    public var body: some View {
        Button { onSelect(props.id) } label: {
            HStack(spacing: 7) {
                Spacer().frame(width: 10)
                Image(systemName: "cpu")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(props.arch)
                    .font(props.selected ? Theme.Font.bodyStrong : Theme.Font.body)
                    .foregroundStyle(Theme.textPrimary)
                Spacer(minLength: 4)
                Text(props.offset).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary)
            }
            .padding(EdgeInsets(top: 0, leading: 6, bottom: 0, trailing: 10))
            .frame(height: Theme.Metric.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(props.selected ? .isSelected : [])
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// One outline row. Leaf, pure: the triangle toggles, the row selects.
public struct OutlineRow: View, Equatable {
    public let props: OutlineRowProps
    public let onSelect: Send<NodeID>
    public let onToggle: Send<NodeID>

    public var body: some View {
        let fg = props.selected ? Theme.onAccent : Theme.textPrimary
        let dim = props.selected ? Theme.onAccent : Theme.textTertiary
        HStack(spacing: 7) {
            if props.depth == 0 {
                disclosureButton(color: dim)
            }
            if let tag = props.tag {
                RegionTag(kind: tag, tint: props.selected ? Theme.onAccent : nil)
            }
            Text(props.label)
                .font(props.labelMono ? Theme.Font.mono(11.5) : Theme.Font.body)
                .foregroundStyle(fg)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if let detail = props.detail {
                Text(detail)
                    .font(props.detailMono ? Theme.Font.mono(11.5) : Theme.Font.caption)
                    .foregroundStyle(dim)
                    .lineLimit(1)
            }
        }
        .padding(.leading, props.depth == 0 ? 6 : 30)
        .padding(.trailing, 10)
        .frame(height: Theme.Metric.rowHeight)
        .background(RoundedRectangle(cornerRadius: Theme.Metric.cornerRadius)
            .fill(props.selected ? Theme.accent : .clear))
        .contentShape(Rectangle())
        .onTapGesture { onSelect(props.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(props.selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { onSelect(props.id) }
        // `.combine` folds the triangle button into the row, so expose it as a named action.
        .modifier(DisclosureAction(disclosure: props.disclosure) { onToggle(props.id) })
    }

    @ViewBuilder
    private func disclosureButton(color: Color) -> some View {
        switch props.disclosure {
        case .none:
            Spacer().frame(width: 10)
        case .collapsed, .expanded:
            Button { onToggle(props.id) } label: {
                Text(props.disclosure == .expanded ? "▼" : "▶")
                    .font(.system(size: 9))
                    .foregroundStyle(color)
                    .frame(width: 10, height: Theme.Metric.rowHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(props.disclosure == .expanded ? "Collapse \(props.label)" : "Expand \(props.label)")
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Adds an "Expand"/"Collapse" accessibility action to group rows.
struct DisclosureAction: ViewModifier {
    let disclosure: Disclosure
    let toggle: () -> Void

    func body(content: Content) -> some View {
        switch disclosure {
        case .none: content
        case .collapsed: content.accessibilityAction(named: "Expand", toggle)
        case .expanded: content.accessibilityAction(named: "Collapse", toggle)
        }
    }
}

/// A borderless 28 pt toolbar icon button.
public struct IconButton: View {
    let systemName: String
    let label: String
    var enabled = true
    let action: () -> Void

    public init(systemName: String, label: String, enabled: Bool = true, action: @escaping () -> Void) {
        self.systemName = systemName
        self.label = label
        self.enabled = enabled
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14))
                .foregroundStyle(enabled ? Theme.textSecondary : Theme.textDisabled)
                .frame(minWidth: 32, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(HoverButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Plain button with the design's faint hover fill.
struct HoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverWrapper(configuration: configuration)
    }

    private struct HoverWrapper: View {
        let configuration: Configuration
        @State private var hovering = false // purely visual hover feedback, not app state

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(hovering || configuration.isPressed ? Theme.controlFill : .clear))
                .onHover { hovering = $0 }
        }
    }
}

#if DEBUG
struct Sidebar_Previews: PreviewProvider {
    static var previews: some View {
        Sidebar(props: SidebarProps(
            slices: [SliceRowProps(id: 0, arch: "x86_64", offset: "0x4000", selected: false),
                     SliceRowProps(id: 1, arch: "arm64", offset: "0xC000", selected: true)],
            outlineTitle: "arm64",
            rows: [
                OutlineRowProps(id: .header, label: "Mach Header", detail: "32 B", tag: .header),
                OutlineRowProps(id: .loadCommandsGroup, label: "Load Commands", detail: "17", tag: .loadCommands,
                                disclosure: .expanded),
                OutlineRowProps(id: .loadCommand(1), label: "LC_SEGMENT_64", labelMono: true, detail: "__TEXT",
                                detailMono: true, depth: 1, selected: true)
            ]), onSelectSlice: .noop, onSelectNode: .noop, onToggle: .noop, onHide: .noop)
            .frame(width: 248, height: 400)
    }
}
#endif
