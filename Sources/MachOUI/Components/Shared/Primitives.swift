import MachOCore
import SwiftUI

/// A small coloured dot identifying a `RegionKind`.
public struct RegionTag: View, Equatable {
    public let kind: RegionKind?
    public var size: CGFloat = Theme.Metric.tagSize
    /// Overrides the kind colour (e.g. white on a selected row).
    public var tint: Color?

    public init(kind: RegionKind?, size: CGFloat = Theme.Metric.tagSize, tint: Color? = nil) {
        self.kind = kind
        self.size = size
        self.tint = tint
    }

    public var body: some View {
        Circle()
            .fill(tint ?? kind.map(Theme.region) ?? .clear)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.kind == r.kind && l.size == r.size }
}

/// The grey bar that titles a pane: `Sections ··· 4 × section_64`.
public struct PaneHeader: View, Equatable {
    public let title: String
    public let detail: String?

    public init(title: String, detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    public var body: some View {
        HStack {
            Text(title).font(Theme.Font.captionStrong).foregroundStyle(Theme.textSecondary)
            Spacer(minLength: 8)
            if let detail {
                Text(detail).font(Theme.Font.mono(11.5)).foregroundStyle(Theme.textTertiary).lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: Theme.Metric.paneHeaderHeight)
        .background(Theme.pane)
        .overlay(alignment: .top) { Theme.separator.frame(height: 1) }
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
    }
}

/// A collapsible-looking titled group in the inspector column.
public struct InspectorGroup<Content: View>: View {
    public let title: String
    public let isLast: Bool
    @ViewBuilder public let content: Content

    public init(_ title: String, isLast: Bool = false, @ViewBuilder content: () -> Content) {
        self.title = title
        self.isLast = isLast
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text("▼").font(.system(size: 9)).foregroundStyle(Theme.textTertiary).accessibilityHidden(true)
                Text(title).font(Theme.Font.smallStrong).foregroundStyle(Theme.textPrimary)
            }
            .padding(.bottom, 8)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 10, leading: 14, bottom: 12, trailing: 14))
        .overlay(alignment: .bottom) { if !isLast { Theme.separator.frame(height: 1) } }
    }
}

/// Semantic text colour of a value or table cell.
public enum Tone: Hashable, Sendable {
    case normal, secondary, muted, positive, negative

    public var color: Color {
        switch self {
        case .normal: Theme.textPrimary
        case .secondary: Theme.textTertiary
        case .muted: Theme.textMuted
        case .positive: Theme.positive
        case .negative: Theme.negative
        }
    }
}

/// A label/value line of an inspector group.
public struct KeyValue: Hashable, Sendable {
    public let label: String
    public let value: String
    public var mono = true
    public var small = false
    public var strong = false
    public var tone: Tone = .normal

    public init(_ label: String, _ value: String, mono: Bool = true, small: Bool = false, strong: Bool = false,
                tone: Tone = .normal) {
        self.label = label
        self.value = value
        self.mono = mono
        self.small = small
        self.strong = strong
        self.tone = tone
    }
}

/// Renders one `KeyValue` with the design's right-aligned 96 pt label column.
public struct KeyValueRow: View, Equatable {
    public let item: KeyValue

    public init(_ item: KeyValue) { self.item = item }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(item.label)
                .font(Theme.Font.small)
                .foregroundStyle(Theme.textTertiary)
                .frame(width: Theme.Metric.kvLabelWidth, alignment: .trailing)
            Text(item.value)
                .font(item.mono ? Theme.Font.mono(item.small ? 11 : 12, item.strong ? .medium : .regular)
                                : Theme.Font.small)
                .foregroundStyle(item.tone.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 3)
    }
}

/// A read-only checkbox, as in the Protection group.
public struct ReadOnlyCheckbox: View, Equatable {
    public let label: String
    public let isOn: Bool

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .foregroundStyle(isOn ? Theme.accent : Theme.textTertiary)
                .font(.system(size: 12))
            Text(label).font(Theme.Font.small).foregroundStyle(Theme.textPrimary)
                .lineLimit(1).fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(isOn ? "on" : "off")
    }
}

/// A centered grey message for empty states.
public struct EmptyMessage: View, Equatable {
    public let text: String
    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .font(Theme.Font.small)
            .foregroundStyle(Theme.textTertiary)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Lays children out at fixed fractions of the available width (table columns).
public struct FractionalHStack: Layout {
    public let fractions: [CGFloat]

    public init(_ fractions: [CGFloat]) { self.fractions = fractions }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let height = subviews.enumerated().map { i, v in
            v.sizeThatFits(ProposedViewSize(width: width * fraction(i), height: proposal.height)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (i, v) in subviews.enumerated() {
            let w = bounds.width * fraction(i)
            v.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: w, height: bounds.height))
            x += w
        }
    }

    private func fraction(_ i: Int) -> CGFloat { i < fractions.count ? fractions[i] : 0 }
}
