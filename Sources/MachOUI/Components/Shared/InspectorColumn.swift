import AppKit
import SwiftUI

/// The inspector column: a vertical scroll area of fixed `width` with a draggable divider on its
/// leading edge. Like `VerticalSplit`, the divider follows the pointer locally while dragging and
/// reports the final width once, on release; a double-click asks for the default width. Pure apart
/// from that drag state.
public struct InspectorColumn<Content: View>: View {
    public let width: Double
    public let range: ClosedRange<Double>
    public let defaultWidth: Double
    public let onResize: Send<Double>
    public let content: Content

    /// The width while a drag is under way, and where it started.
    @State private var live: Double?
    @State private var dragStart: Double?

    /// The grab area straddles the separator line, inside the column.
    static var handleWidth: CGFloat { 6 }

    public init(width: Double, range: ClosedRange<Double>, defaultWidth: Double, onResize: Send<Double>,
                @ViewBuilder content: () -> Content) {
        self.width = width
        self.range = range
        self.defaultWidth = defaultWidth
        self.onResize = onResize
        self.content = content()
    }

    static func clamp(_ w: Double, range: ClosedRange<Double>) -> Double {
        min(max(w, range.lowerBound), range.upperBound)
    }

    public var body: some View {
        let shown = CGFloat(Self.clamp(live ?? width, range: range))
        // Content is pinned to the column's width: wider content (a deep exports trie) otherwise
        // widened the scroll content, which centred it over the main view.
        ScrollView(.vertical) { content.frame(width: shown) }
            .frame(width: shown)
            .clipped()
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Theme.inspector)
            .overlay(alignment: .leading) { Theme.separator.frame(width: 1) }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Inspector")
            // After the label, so the divider is the scroll area's sibling rather than inside it.
            .overlay(alignment: .leading) { handle(shown: Double(shown)) }
    }

    private func handle(shown: Double) -> some View {
        Color.clear
            .frame(width: Self.handleWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { inside in inside ? NSCursor.resizeLeftRight.push() : NSCursor.pop() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? shown
                        dragStart = start
                        // The divider is on the leading edge: dragging left widens the column.
                        live = Self.clamp(start - Double(value.translation.width), range: range)
                    }
                    .onEnded { _ in
                        if let live { onResize(live) }
                        live = nil
                        dragStart = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { onResize(defaultWidth) })
            .accessibilityElement()
            .accessibilityLabel("Inspector divider")
            .accessibilityValue("\(Int(shown.rounded())) points")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 20.0 : -20.0
                onResize(Self.clamp(shown + step, range: range))
            }
    }
}
