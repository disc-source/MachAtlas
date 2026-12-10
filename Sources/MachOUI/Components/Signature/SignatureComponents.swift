import MachOCore
import SwiftUI

// MARK: - SignatureHeader

/// Look of a header badge.
public enum BadgeStyle: Hashable, Sendable {
    case signature, neutral, positive, pending, negative
}

/// A small mono chip in the signature header.
public struct Badge: Hashable, Sendable {
    public let text: String
    public let style: BadgeStyle

    public init(_ text: String, _ style: BadgeStyle) {
        self.text = text
        self.style = style
    }
}

/// Props of the 34 pt bar at the top of the Signature window.
public struct SignatureHeaderProps: Hashable, Sendable {
    public let title: String
    /// Kind and flag chips (`ad-hoc`, `linker-signed`).
    public let badges: [Badge]
    /// Verification verdict (`valid · 9/9 pages`); clicking it verifies again.
    public let verdict: Badge
    public let trailing: String
}

/// Title, kind/flag chips, verdict chip and the `LC_CODE_SIGNATURE` location. Pure.
public struct SignatureHeader: View, Equatable {
    public let props: SignatureHeaderProps
    public let onVerify: Send<Void>

    public init(props: SignatureHeaderProps, onVerify: Send<Void>) {
        self.props = props
        self.onVerify = onVerify
    }

    public var body: some View {
        HStack(spacing: 8) {
            Text(props.title).font(Theme.Font.smallStrong).foregroundStyle(Theme.textPrimary)
            ForEach(props.badges, id: \.self) { BadgeView(badge: $0) }
            Button { onVerify(()) } label: { BadgeView(badge: props.verdict) }
                .buttonStyle(.plain)
                .help("Hash every page again and compare with the CodeDirectory")
                .accessibilityLabel("Verification: \(props.verdict.text)")
                .accessibilityHint("Verifies again")
            Spacer(minLength: 8)
            Text(props.trailing).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

struct BadgeView: View {
    let badge: Badge

    var body: some View {
        let (bg, fg): (Color, Color) = switch badge.style {
        case .signature: (Theme.badgeSignature, Theme.badgeSignatureText)
        case .neutral, .pending: (Theme.paddingChip, Theme.textSecondary)
        case .positive: (Theme.fixupChip, Theme.fixupChipText)
        case .negative: (Theme.badgeNegative, Theme.negative)
        }
        Text(badge.text)
            .font(Theme.Font.mono(11))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 4).fill(bg))
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - BlobIndexTable

/// Props of the SuperBlob index: pane title + one row per well-known slot.
public struct BlobIndexTableProps: Hashable, Sendable {
    public let detail: String
    public let table: DataTableProps
}

/// `SuperBlob` pane: slot, blob, magic, offset, length, present/absent. Pure.
public struct BlobIndexTable: View, Equatable {
    public let props: BlobIndexTableProps
    public let onSelect: Send<Int>

    public init(props: BlobIndexTableProps, onSelect: Send<Int>) {
        self.props = props
        self.onSelect = onSelect
    }

    public var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "SuperBlob", detail: props.detail)
            DataTable(props: props.table, onSelect: onSelect).equatable()
        }
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - CodeDirectoryFields

/// Props of the CodeDirectory field grid.
public struct CodeDirectoryFieldsProps: Hashable, Sendable {
    public let detail: String
    public let fields: [KeyValue]
    public let columns: Int
}

/// `CodeDirectory` pane: decoded header fields in a 3-column key/value grid. Pure.
public struct CodeDirectoryFields: View, Equatable {
    public let props: CodeDirectoryFieldsProps

    public init(props: CodeDirectoryFieldsProps) { self.props = props }

    public var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "CodeDirectory", detail: props.detail)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .leading),
                                     count: props.columns),
                      alignment: .leading, spacing: 2) {
                ForEach(Array(props.fields.enumerated()), id: \.offset) { _, kv in KeyValueRow(kv) }
            }
            .padding(EdgeInsets(top: 8, leading: 12, bottom: 10, trailing: 12))
        }
    }
}

// MARK: - PageStrip

/// One page button of the strip.
public struct PageStripItem: Hashable, Sendable {
    public let index: Int
    /// Bytes hashed: sets the button's share of the width.
    public let size: Int
    public let kind: RegionKind
    public let selected: Bool
}

/// A labelled band under the strip spanning one segment's pages.
public struct PageBand: Hashable, Sendable {
    public let label: String
    public let size: Int
    /// Pages the band spans: sets its width when the strip scrolls.
    public let pageCount: Int
    public let kind: RegionKind
}

/// Props of the Page Hashes strip.
public struct PageStripProps: Hashable, Sendable {
    public let detail: String
    public let pages: [PageStripItem]
    public let bands: [PageBand]
}

/// `Page Hashes` pane: one proportional button per code page, tinted by segment, plus segment
/// bands underneath. Pure; reports the clicked page.
public struct PageStrip: View, Equatable {
    public let props: PageStripProps
    public let onSelect: Send<Int>

    public init(props: PageStripProps, onSelect: Send<Int>) {
        self.props = props
        self.onSelect = onSelect
    }

    @State private var available: CGFloat = 0

    static let spacing: CGFloat = 2

    /// Above this many pages the strip is built lazily.
    static let lazyPageCount = 1_000

    /// Narrowest page button that still shows its number: binaries with hundreds of pages
    /// otherwise squeezed each button to a few points, unreadable and hard to click.
    static func minCellWidth(pageCount: Int) -> CGFloat {
        max(18, CGFloat(String(max(0, pageCount - 1)).count) * 6.6 + 8)
    }

    /// The strip fills the pane when the pages fit, and grows past it (scrolling) when they do not.
    static func contentWidth(pageCount: Int, available: CGFloat) -> CGFloat {
        let needed = CGFloat(pageCount) * (minCellWidth(pageCount: pageCount) + spacing) - spacing
        return max(available, needed)
    }

    public var body: some View {
        let cell = Self.minCellWidth(pageCount: props.pages.count)
        let width = Self.contentWidth(pageCount: props.pages.count, available: available)
        let selected = props.pages.first(where: \.selected)?.index
        VStack(spacing: 0) {
            PaneHeader(title: "Page Hashes", detail: props.detail)
            ScrollViewReader { proxy in
                // Pages and segment bands scroll together, so the bands stay under their pages.
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 4) {
                        if props.pages.count > Self.lazyPageCount {
                            // Tens of thousands of pages (a 180 MB binary): building and weighing every
                            // button at once froze the window. They far overflow the pane, so each is at
                            // its minimum width anyway; lay them out lazily. Below the threshold every
                            // button stays in the accessibility tree.
                            LazyHStack(spacing: Self.spacing) {
                                ForEach(props.pages, id: \.index) { page in
                                    pageButton(page).frame(width: cell)
                                }
                            }
                            .frame(height: 22)
                            HStack(spacing: Self.spacing) {
                                ForEach(Array(props.bands.enumerated()), id: \.offset) { _, band in
                                    bandLabel(band)
                                        .frame(width: CGFloat(band.pageCount) * (cell + Self.spacing) - Self.spacing)
                                }
                            }
                        } else {
                            WeightedHStack(weights: props.pages.map { CGFloat($0.size) },
                                           minWidths: props.pages.map { _ in cell }, spacing: Self.spacing) {
                                ForEach(props.pages, id: \.index) { page in pageButton(page) }
                            }
                            .frame(width: width, height: 22)
                            WeightedHStack(weights: props.bands.map { CGFloat($0.size) },
                                           minWidths: props.bands.map { _ in 104 }, spacing: Self.spacing) {
                                ForEach(Array(props.bands.enumerated()), id: \.offset) { _, band in bandLabel(band) }
                            }
                            .frame(width: width)
                        }
                    }
                    .padding(.bottom, width > available ? 8 : 0) // room for the scroller
                }
                .scrollIndicators(width > available ? .visible : .hidden)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
                // A page picked elsewhere (hash table, sidebar) is brought into view.
                .onChange(of: selected) { _, page in
                    guard let page else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(page, anchor: .center) }
                }
            }
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 6, trailing: 12))
        }
    }

    private func pageButton(_ page: PageStripItem) -> some View {
        Button { onSelect(page.index) } label: {
            Text("\(page.index)")
                .font(Theme.Font.mono(10.5))
                .foregroundStyle(page.selected ? Theme.onAccent : Theme.textPrimary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 4)
                    .fill(page.selected ? Theme.accent : Theme.pageTint(page.kind)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(height: 22)
        .id(page.index)
        .accessibilityLabel("Page \(page.index)")
        .accessibilityAddTraits(page.selected ? .isSelected : [])
    }

    private func bandLabel(_ band: PageBand) -> some View {
        Text(band.label)
            .font(Theme.Font.mono(10.5))
            .foregroundStyle(Theme.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.top, 2)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Theme.region(band.kind).frame(height: 1.5) }
            // A band only a few pages wide truncates its caption; hover shows it whole.
            .help(band.label)
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Lays children out side by side with widths proportional to `weights`; children whose share
/// would fall below their minimum width are pinned to it and the rest share what is left.
public struct WeightedHStack: Layout {
    public let weights: [CGFloat]
    public let minWidths: [CGFloat]
    public let spacing: CGFloat

    public init(weights: [CGFloat], minWidths: [CGFloat], spacing: CGFloat) {
        self.weights = weights
        self.minWidths = minWidths
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = Self.widths(weights: weights, minWidths: minWidths, spacing: spacing,
                                 total: proposal.width ?? 600)
        let height = zip(subviews, widths).map { v, w in
            v.sizeThatFits(ProposedViewSize(width: w, height: proposal.height)).height
        }.max() ?? 0
        return CGSize(width: proposal.width ?? 600, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = Self.widths(weights: weights, minWidths: minWidths, spacing: spacing, total: bounds.width)
        var x = bounds.minX
        for (v, w) in zip(subviews, widths) {
            v.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w + spacing
        }
    }

    /// Pure width computation (unit-tested).
    public static func widths(weights: [CGFloat], minWidths: [CGFloat], spacing: CGFloat, total: CGFloat) -> [CGFloat] {
        let n = weights.count
        guard n > 0 else { return [] }
        let available = max(0, total - spacing * CGFloat(n - 1))
        let mins = (0..<n).map { $0 < minWidths.count ? minWidths[$0] : 0 }
        var pinned = Set<Int>()
        while true {
            let free = available - pinned.reduce(0) { $0 + mins[$1] }
            let weight = (0..<n).filter { !pinned.contains($0) }.reduce(0) { $0 + weights[$1] }
            let widths = (0..<n).map { i in
                pinned.contains(i) ? mins[i] : (weight > 0 ? max(0, free) * weights[i] / weight : 0)
            }
            let newlyPinned = (0..<n).filter { !pinned.contains($0) && widths[$0] < mins[$0] }
            if newlyPinned.isEmpty || pinned.count + newlyPinned.count == n { return widths }
            pinned.formUnion(newlyPinned)
        }
    }
}

// MARK: - PageHashTable

/// Code-slot table: slot, file range, segment, SHA-256 and check result. Pure.
public struct PageHashTable: View, Equatable {
    public let props: DataTableProps
    public let onSelect: Send<Int>

    public init(props: DataTableProps, onSelect: Send<Int>) {
        self.props = props
        self.onSelect = onSelect
    }

    public var body: some View { DataTable(props: props, onSelect: onSelect).equatable() }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

// MARK: - Inspector groups

/// `Signature` inspector group: type, signer, identifier, team, flags, CDHash, verdict. Pure.
public struct SignatureSummary: View, Equatable {
    public let props: KeyValueGroupProps

    public init(props: KeyValueGroupProps) { self.props = props }

    public var body: some View { KeyValueGroup(props: props) }
}

/// Props of the `Selected Page` inspector group.
public struct PageInspectorProps: Hashable, Sendable {
    public let heading: String
    public let rows: [KeyValue]
}

/// `Selected Page` group: range, bytes hashed, segment, hash slot and full hash. Pure.
public struct PageInspector: View, Equatable {
    public let props: PageInspectorProps

    public init(props: PageInspectorProps) { self.props = props }

    public var body: some View {
        InspectorGroup("Selected Page") {
            Text(props.heading)
                .font(Theme.Font.mono(15, .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 2)
                .padding(.bottom, 8)
            ForEach(Array(props.rows.enumerated()), id: \.offset) { _, kv in KeyValueRow(kv) }
        }
    }
}

/// `Executable Segment` group: execSegBase, execSegLimit, execSegFlags. Pure.
public struct ExecSegmentGroup: View, Equatable {
    public let props: KeyValueGroupProps

    public init(props: KeyValueGroupProps) { self.props = props }

    public var body: some View { KeyValueGroup(props: props) }
}
