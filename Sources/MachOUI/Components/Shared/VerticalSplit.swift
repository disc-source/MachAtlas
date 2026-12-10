import AppKit
import SwiftUI

/// Two panes stacked vertically with a draggable divider. `fraction` is the top pane's share of the
/// height. The divider follows the pointer locally while dragging and reports the final fraction once,
/// on release, so a drag is one action rather than one per mouse move. Pure apart from that drag state.
public struct VerticalSplit<Top: View, Bottom: View>: View {
    public let fraction: Double
    public let range: ClosedRange<Double>
    public let onResize: Send<Double>
    public let top: Top
    public let bottom: Bottom

    /// The fraction while a drag is under way, and where it started.
    @State private var live: Double?
    @State private var dragStart: Double?

    static var handleHeight: CGFloat { 7 }
    /// Neither pane gets shorter than this, whatever the fraction.
    static var minPane: CGFloat { 90 }

    public init(fraction: Double, range: ClosedRange<Double>, onResize: Send<Double>,
                @ViewBuilder top: () -> Top, @ViewBuilder bottom: () -> Bottom) {
        self.fraction = fraction
        self.range = range
        self.onResize = onResize
        self.top = top()
        self.bottom = bottom()
    }

    /// `f` limited to `range`, and to what leaves both panes at least `minPane` tall.
    static func clamp(_ f: Double, range: ClosedRange<Double>, height: CGFloat) -> Double {
        let minShare = height > 0 ? Double(minPane / height) : 0
        let lower = max(range.lowerBound, minShare), upper = min(range.upperBound, 1 - minShare)
        return lower <= upper ? min(max(f, lower), upper) : 0.5
    }

    public var body: some View {
        GeometryReader { geo in
            let height = max(0, geo.size.height - Self.handleHeight)
            let shown = Self.clamp(live ?? fraction, range: range, height: height)
            VStack(spacing: 0) {
                top.frame(height: (height * shown).rounded())
                handle(height: height, shown: shown)
                bottom.frame(maxHeight: .infinity)
            }
        }
    }

    private func handle(height: CGFloat, shown: Double) -> some View {
        Theme.separator.frame(height: 1)
            .frame(maxWidth: .infinity)
            .frame(height: Self.handleHeight)
            .background(Theme.pane)
            .contentShape(Rectangle())
            .onHover { inside in inside ? NSCursor.resizeUpDown.push() : NSCursor.pop() }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStart ?? shown
                        dragStart = start
                        guard height > 0 else { return }
                        live = Self.clamp(start + Double(value.translation.height / height), range: range, height: height)
                    }
                    .onEnded { _ in
                        if let live { onResize(live) }
                        live = nil
                        dragStart = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Split divider")
            .accessibilityValue("\(Int((shown * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.05 : -0.05
                onResize(Self.clamp(shown + step, range: range, height: height))
            }
    }
}
