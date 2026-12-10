import MachOCore
import SwiftUI

/// One coarse region of the strip (adjacent fine regions of the same kind are merged).
public struct StripRegion: Hashable, Sendable {
    public let label: String
    public let start: Int
    public let size: Int
    public let kind: RegionKind
    /// Thin leading marker colour, e.g. `__got` at the start of `__DATA_CONST`.
    public let accent: RegionKind?

    public init(label: String, start: Int, size: Int, kind: RegionKind, accent: RegionKind? = nil) {
        self.label = label
        self.start = start
        self.size = size
        self.kind = kind
        self.accent = accent
    }

    public var range: Range<Int> { start..<(start + size) }
}

/// The bracketed range under the strip: the segment that contains the selected node.
public struct StripFocus: Hashable, Sendable {
    public let start: Int
    public let end: Int
    public let label: String

    public init(start: Int, end: Int, label: String) {
        self.start = start
        self.end = end
        self.label = label
    }
}

/// `__TEXT 0x0 – 0x4000 contains this command at 0x68`.
public struct StripCaption: Hashable, Sendable {
    public let segment: String
    public let range: String
    public let noun: String
    public let offset: String

    public init(segment: String, range: String, noun: String, offset: String) {
        self.segment = segment
        self.range = range
        self.noun = noun
        self.offset = offset
    }
}

/// Props of the file layout strip.
public struct FileLayoutStripProps: Hashable, Sendable {
    public let regions: [StripRegion]
    public let total: Int
    public let focus: StripFocus?
    public let caption: StripCaption?
    /// `0x0 – 0x8298 · small regions drawn at 6 px`.
    public let trailing: String
    public let minPx: CGFloat

    public init(regions: [StripRegion], total: Int, focus: StripFocus?, caption: StripCaption?, trailing: String,
                minPx: CGFloat = 6) {
        self.regions = regions
        self.total = total
        self.focus = focus
        self.caption = caption
        self.trailing = trailing
        self.minPx = minPx
    }
}

/// A one-line map of the whole slice above the field table, with the selected node's segment bracketed.
/// Clicking a region reports its start offset. Pure.
public struct FileLayoutStrip: View, Equatable {
    public let props: FileLayoutStripProps
    public let onSelectOffset: Send<Int>

    public init(props: FileLayoutStripProps, onSelectOffset: Send<Int>) {
        self.props = props
        self.onSelectOffset = onSelectOffset
    }

    static let gap: CGFloat = 1
    static let barHeight: CGFloat = 12
    static let bracketHeight: CGFloat = 6

    public var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            header
            GeometryReader { geo in
                let frames = StripGeometry.frames(sizes: props.regions.map(\.size), width: geo.size.width,
                                                  minPx: props.minPx, gap: Self.gap)
                ZStack(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(props.regions.enumerated()), id: \.offset) { i, region in
                            regionView(region)
                                .frame(width: frames[i].width, height: Self.barHeight)
                                .offset(x: frames[i].minX)
                        }
                    }
                    .frame(width: geo.size.width, height: Self.barHeight, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    if let bracket = bracketFrame(frames) {
                        UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4)
                            .stroke(Theme.accent, lineWidth: 1.5)
                            .mask(Rectangle().padding(.top, 1.5)) // open top: hide the top edge
                            .frame(width: bracket.width, height: Self.bracketHeight)
                            .offset(x: bracket.minX, y: Self.barHeight + 2)
                            .accessibilityHidden(true)
                    }
                }
                // Offsets don't affect ZStack sizing, so pin it to the full strip before clipping.
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .clipShape(Rectangle())
            }
            .frame(height: Self.barHeight + 2 + Self.bracketHeight)
        }
        .padding(EdgeInsets(top: 7, leading: 12, bottom: 6, trailing: 12))
        .overlay(alignment: .bottom) { Theme.separator.frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("File layout")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("File Layout").font(Theme.Font.captionStrong).foregroundStyle(Theme.textSecondary)
            if let c = props.caption {
                (Text(c.segment).font(Theme.Font.mono(11.5))
                    + Text(" \(c.range) contains this \(c.noun) at ")
                    + Text(c.offset).font(Theme.Font.mono(11.5)))
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.stubText)
            }
            Spacer(minLength: 8)
            Text(props.trailing).font(Theme.Font.mono(11)).foregroundStyle(Theme.textTertiary)
        }
        .lineLimit(1)
    }

    private func regionView(_ region: StripRegion) -> some View {
        Button { onSelectOffset(region.start) } label: {
            Rectangle()
                .fill(Theme.region(region.kind))
                .overlay(alignment: .leading) {
                    if let accent = region.accent { Theme.region(accent).frame(width: 6) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(region.label) · \(Fmt.hex(region.start)) · \(Fmt.grouped(region.size)) B")
        .accessibilityLabel("\(region.label), \(Fmt.grouped(region.size)) bytes")
    }

    /// Spans every region overlapping the focus range.
    private func bracketFrame(_ frames: [CGRect]) -> CGRect? {
        guard let focus = props.focus else { return nil }
        let hit = props.regions.indices.filter { props.regions[$0].range.overlaps(focus.start..<focus.end) }
        guard let first = hit.first, let last = hit.last else { return nil }
        return CGRect(x: frames[first].minX, y: 0, width: frames[last].maxX - frames[first].minX, height: 0)
    }

    public nonisolated static func == (l: Self, r: Self) -> Bool { l.props == r.props }
}

/// Pure geometry of the strip, separated so it can be unit-tested.
public enum StripGeometry {
    /// Splits `width` among regions proportionally to `sizes`, giving each at least `minPx`
    /// (the design's "small regions drawn at 6 px") and `gap` between neighbours.
    public static func frames(sizes: [Int], width: CGFloat, minPx: CGFloat, gap: CGFloat) -> [CGRect] {
        guard !sizes.isEmpty else { return [] }
        let usable = max(0, width - gap * CGFloat(sizes.count - 1))
        var pinned = Set<Int>()
        var widths = [CGFloat](repeating: 0, count: sizes.count)
        // Pin regions that would fall under the minimum, then share the rest proportionally; repeat
        // until stable (pinning can push further regions under the minimum).
        while true {
            let free = usable - minPx * CGFloat(pinned.count)
            let freeTotal = sizes.indices.filter { !pinned.contains($0) }.map { CGFloat(sizes[$0]) }.reduce(0, +)
            var changed = false
            for i in sizes.indices {
                if pinned.contains(i) {
                    widths[i] = minPx
                } else {
                    let w = freeTotal > 0 ? free * CGFloat(sizes[i]) / freeTotal : 0
                    if w < minPx { pinned.insert(i); changed = true }
                    widths[i] = w
                }
            }
            if !changed { break }
        }
        var x: CGFloat = 0
        return widths.map { w in
            defer { x += w + gap }
            return CGRect(x: x, y: 0, width: w, height: 0)
        }
    }
}

#if DEBUG
struct FileLayoutStrip_Previews: PreviewProvider {
    static var previews: some View {
        FileLayoutStrip(props: FileLayoutStripProps(
            regions: [
                StripRegion(label: "mach_header_64", start: 0, size: 32, kind: .header),
                StripRegion(label: "Load commands", start: 0x20, size: 1056, kind: .loadCommands),
                StripRegion(label: "Zero fill", start: 0x440, size: 15128, kind: .textPadding),
                StripRegion(label: "__TEXT sections", start: 0x3F58, size: 168, kind: .textSection),
                StripRegion(label: "__DATA_CONST", start: 0x4000, size: 16384, kind: .dataPadding, accent: .dataSection),
                StripRegion(label: "__LINKEDIT", start: 0x8000, size: 256, kind: .linkedit),
                StripRegion(label: "Code signature", start: 0x8100, size: 408, kind: .codeSignature)
            ],
            total: 33_432,
            focus: StripFocus(start: 0, end: 0x4000, label: "__TEXT"),
            caption: StripCaption(segment: "__TEXT", range: "0x0 – 0x4000", noun: "command", offset: "0x68"),
            trailing: "0x0 – 0x8298 · small regions drawn at 6 px"), onSelectOffset: .noop)
            .frame(width: 760)
    }
}
#endif
