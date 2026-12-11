import AppKit
import MachOCore
import SwiftUI

/// Where everything in the byte map sits. Pure; shared by drawing, hit testing and accessibility.
public struct ByteMapGeometry: Equatable {
    public let rowCount: Int
    public let offsetWidth: CGFloat
    public let labelWidth: CGFloat

    public static let cell: CGFloat = 14
    public static let gap: CGFloat = 2
    public static let pitch = cell + gap
    static let columnGap: CGFloat = 10
    static let insets = NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12)

    public init(rowCount: Int, offsetChars: Int, labelChars: Int) {
        self.rowCount = rowCount
        offsetWidth = Self.offsetWidth(characters: offsetChars)
        labelWidth = labelChars > 0 ? Self.textWidth(characters: labelChars) : 0
    }

    /// The offset column's width for labels of up to `characters` characters (11 pt monospaced),
    /// never narrower than the 48 pt the column has always had.
    public static func offsetWidth(characters: Int) -> CGFloat {
        max(48, textWidth(characters: characters))
    }

    static func textWidth(characters: Int) -> CGFloat { ceil(CGFloat(characters) * 6.7) + 2 }

    var cellsX: CGFloat { Self.insets.left + offsetWidth + Self.columnGap }
    var cellsWidth: CGFloat { CGFloat(LayoutSelectors.columns) * Self.pitch - Self.gap }
    var labelX: CGFloat { cellsX + cellsWidth + Self.columnGap }

    /// The whole map, margins included.
    public var size: CGSize {
        let width = labelX - (labelWidth > 0 ? 0 : Self.columnGap) + labelWidth + Self.insets.right
        let height = rowCount == 0 ? 0 : Self.insets.top + CGFloat(rowCount) * Self.pitch - Self.gap + Self.insets.bottom
        return CGSize(width: width, height: height)
    }

    func rowY(_ row: Int) -> CGFloat { Self.insets.top + CGFloat(row) * Self.pitch }

    /// Rows that intersect `rect` (top-down coordinates).
    public func rows(in rect: CGRect) -> Range<Int> {
        guard rowCount > 0 else { return 0..<0 }
        let first = Int(floor((rect.minY - Self.insets.top) / Self.pitch))
        let end = Int(ceil((rect.maxY - Self.insets.top) / Self.pitch)) // exclusive
        let lo = min(max(first, 0), rowCount), hi = min(max(end, 0), rowCount)
        return lo..<max(lo, hi)
    }

    func cellRect(row: Int, column: Int) -> CGRect {
        CGRect(x: cellsX + CGFloat(column) * Self.pitch, y: rowY(row), width: Self.cell, height: Self.cell)
    }

    func cellsRect(row: Int) -> CGRect { CGRect(x: cellsX, y: rowY(row), width: cellsWidth, height: Self.cell) }

    func offsetRect(row: Int) -> CGRect { CGRect(x: Self.insets.left, y: rowY(row), width: offsetWidth, height: Self.cell) }

    /// The cell under `point`: the gaps between cells count as the cell to their left, as before.
    public func cell(at point: CGPoint) -> (row: Int, column: Int)? {
        let y = point.y - Self.insets.top, x = point.x - cellsX
        guard y >= 0, x >= 0, x < cellsWidth else { return nil }
        let row = Int(y / Self.pitch)
        guard row < rowCount, y - CGFloat(row) * Self.pitch < Self.cell else { return nil }
        return (row, Int(x / Self.pitch))
    }

    /// Opacity a cell at file offset `start` is drawn with: its own (entropy shade), dimmed outside
    /// the focused range.
    public static func opacity(_ cell: ByteMapCell, at start: Int, focus: Range<Int>?) -> Double {
        guard let focus else { return cell.opacity }
        return focus.contains(start) ? cell.opacity : cell.opacity * 0.28
    }
}

/// The map's scroll area, drawn by AppKit: only the rows in view are drawn, and scrolling involves
/// no SwiftUI work. A 180 MB binary has 89,000 rows; as SwiftUI views (lazy, or a window of them
/// moved by the scroll offset) every scroll step that changed the rows re-laid out the whole window,
/// 30–60 ms each time. Pure: props in, clicked file offsets out.
struct ByteMapScrollView: NSViewRepresentable {
    let props: ByteMapProps
    let onSelectCell: Send<Int>

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.documentView = ByteMapDocumentView()
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        (scroll.documentView as? ByteMapDocumentView)?.update(props: props, onSelectCell: onSelectCell)
    }
}

/// Draws the rows that intersect the dirty rect, answers clicks, and exposes the rows in view to
/// accessibility as the SwiftUI rows did: a "Byte map row <offset>" element over the cells and the
/// offset as static text.
final class ByteMapDocumentView: NSView {
    private var props = ByteMapProps(subtitle: "", cellBytes: 64, rows: [], cellSize: .b64)
    private var geometry = ByteMapGeometry(rowCount: 0, offsetChars: 0, labelChars: 0)
    private var onSelectCell: Send<Int> = .noop

    override var isFlipped: Bool { true }

    func update(props new: ByteMapProps, onSelectCell: Send<Int>) {
        self.onSelectCell = onSelectCell
        guard new != props else { return }
        props = new
        geometry = ByteMapGeometry(rowCount: new.rows.count, offsetChars: new.offsetChars, labelChars: new.labelChars)
        if frame.size != geometry.size { setFrameSize(geometry.size) }
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Drawing

    private static let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    override func draw(_ dirtyRect: NSRect) {
        let rows = geometry.rows(in: dirtyRect)
        guard !rows.isEmpty else { return }
        // Resolve the theme's light/dark colours once per draw.
        var colors: [RegionKind: NSColor] = [:]
        var offsetColor = NSColor.tertiaryLabelColor, labelColor = NSColor.secondaryLabelColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            for kind in RegionKind.allCases {
                colors[kind] = NSColor(Theme.region(kind)).usingColorSpace(.sRGB) ?? .gray
            }
            offsetColor = NSColor(Theme.textTertiary).usingColorSpace(.sRGB) ?? offsetColor
            labelColor = NSColor(Theme.textSecondary).usingColorSpace(.sRGB) ?? labelColor
        }
        let offsetAttrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: offsetColor]
        let labelAttrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: labelColor]
        let cellBytes = props.cellBytes

        for r in rows {
            let row = props.rows[r]
            let y = geometry.rowY(r)
            let offset = row.offset as NSString
            let size = offset.size(withAttributes: offsetAttrs)
            let offsetRect = geometry.offsetRect(row: r)
            offset.draw(at: CGPoint(x: offsetRect.maxX - size.width, y: y + (ByteMapGeometry.cell - size.height) / 2),
                        withAttributes: offsetAttrs)
            for (i, cell) in row.cells.enumerated() {
                let alpha = ByteMapGeometry.opacity(cell, at: row.startOffset + i * cellBytes, focus: props.focus)
                (colors[cell.kind] ?? .gray).withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: geometry.cellRect(row: r, column: i), xRadius: 2, yRadius: 2).fill()
            }
            if !row.label.isEmpty {
                let label = row.label as NSString
                let h = label.size(withAttributes: labelAttrs).height
                label.draw(at: CGPoint(x: geometry.labelX, y: y + (ByteMapGeometry.cell - h) / 2), withAttributes: labelAttrs)
            }
        }
    }

    // MARK: Clicks

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let (r, c) = geometry.cell(at: point), c < props.rows[r].cells.count else { return }
        let row = props.rows[r]
        MainActor.assumeIsolated { onSelectCell(row.startOffset + c * props.cellBytes) }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Byte map" }

    /// The elements last handed out: accessibility clients hold them weakly, so the view keeps them.
    private var axElements: [NSAccessibilityElement] = []

    override func accessibilityChildren() -> [Any]? {
        axElements = geometry.rows(in: visibleRect).flatMap { r -> [NSAccessibilityElement] in
            let row = props.rows[r]
            let text = NSAccessibilityElement()
            text.setAccessibilityRole(.staticText)
            text.setAccessibilityValue(row.offset)
            let cells = NSAccessibilityElement()
            cells.setAccessibilityRole(.unknown)
            cells.setAccessibilityLabel("Byte map row \(row.offset)")
            for (element, rect) in [(text, geometry.offsetRect(row: r)), (cells, geometry.cellsRect(row: r))] {
                element.setAccessibilityParent(self)
                // Relative to this view, so the frames stay right as the map scrolls. Parent space
                // counts from the bottom, whatever `isFlipped` says.
                element.setAccessibilityFrameInParentSpace(
                    CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height))
            }
            return [text, cells]
        }
        return axElements
    }
}
