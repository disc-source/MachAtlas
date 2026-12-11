import Foundation
import MachOCore

/// Selectors of the Layout view: `selectByteMap`, `selectSegments`, `selectSegmentDetail`, `selectSegmentContents`.
public enum LayoutSelectors {
    public static let columns = 32

    public static func screen(_ file: MachOFile, _ state: ExplorerState, byteMap: ByteMapProps? = nil)
        -> LayoutScreenProps {
        let s = file.slices[state.sliceIdx]
        let segIdx = min(state.segIdx, s.segments.count - 1)
        let seg = s.segments[segIdx]
        let map = (byteMap ?? byteMapCells(s, cellSize: state.cellSize)).focused(on: focusRange(s, segIdx: segIdx))
        let cellBytes = state.cellSize.bytes
        let focused = seg.fileSize == 0 ? 0
            : (min(seg.fileOff + seg.fileSize, s.size) - seg.fileOff + cellBytes - 1) / cellBytes
        return LayoutScreenProps(
            map: map,
            legend: legend,
            segments: SegmentTableProps(segments: s.segments.map(segmentRow), selectedIndex: segIdx),
            inspector: SegmentInspectorProps(name: seg.name, rows: [
                KeyValue("File range", fileRange(seg)),
                KeyValue("VM range", Fmt.range(seg.vmAddr, seg.vmAddr + seg.vmSize)),
                KeyValue("Size", seg.fileSize == 0 ? "0 on disk" : "\(Fmt.size(seg.fileSize)) on disk"),
                KeyValue("Flags", seg.flags.isEmpty ? "none" : seg.flags.joined(separator: " "))
            ]),
            protection: ProtectionProps(maxProt: seg.maxProt, initProt: seg.initProt),
            contents: contents(s, seg),
            status: StatusBarProps(items: [StatusItem(seg.name), StatusItem("file \(fileRange(seg))"),
                                           StatusItem("VM \(Fmt.range(seg.vmAddr, seg.vmAddr + seg.vmSize))"),
                                           StatusItem("\(focused) cells", mono: false)],
                                   trailing: "Layout"))
    }

    public static let legend = MapLegendProps(items: [
        LegendItem(.header, "Header"), LegendItem(.loadCommands, "Load commands"),
        LegendItem(.textSection, "__TEXT sections"), LegendItem(.dataSection, "__got"),
        LegendItem(.linkedit, "__LINKEDIT"), LegendItem(.codeSignature, "Code signature"),
        LegendItem(.zeroFill, "Zero fill")
    ])

    /// The map with `segIdx`'s segment in focus: the cached cells plus the focused file range.
    public static func byteMap(_ s: Slice, cellSize: CellSize, focus segIdx: Int) -> ByteMapProps {
        byteMapCells(s, cellSize: cellSize).focused(on: focusRange(s, segIdx: segIdx))
    }

    /// The file range drawn opaque in the 64 B / 256 B maps: the segment's bytes on disk (none for
    /// `__PAGEZERO`, which dims the whole map).
    static func focusRange(_ s: Slice, segIdx: Int) -> Range<Int> {
        let seg = s.segments[min(max(segIdx, 0), s.segments.count - 1)]
        return seg.fileSize > 0 ? seg.fileRange : 0..<0
    }

    /// `selectByteMap(slice, cellSize)`: the expensive selector, memoized by the store. Independent of
    /// the focused segment, so a segment click does not rebuild millions of cells.
    public static func byteMapCells(_ s: Slice, cellSize: CellSize) -> ByteMapProps {
        let cellBytes = cellSize.bytes
        let count = (s.size + cellBytes - 1) / cellBytes
        let rowCount = (count + columns - 1) / columns
        var rows: [ByteMapRowProps] = []
        rows.reserveCapacity(rowCount)
        var sweep = RegionSweep(s)
        let entropies = cellSize == .entropy ? cellEntropies(s, cellBytes: cellBytes) : []
        for r in 0..<rowCount {
            let rowStart = r * columns * cellBytes
            let rowRange = rowStart..<(rowStart + columns * cellBytes)
            var cells: [ByteMapCell] = []
            for c in 0..<columns {
                let i = r * columns + c
                guard i < count else { break }
                let start = i * cellBytes
                let range = start..<min(s.size, start + cellBytes)
                let opacity = cellSize == .entropy ? max(0.12, entropies[i] / 8) : 1
                cells.append(ByteMapCell(kind: sweep.kind(of: range), opacity: opacity))
            }
            let label = s.segments.first { $0.fileSize > 0 && rowRange.contains($0.fileOff) }?.name ?? ""
            rows.append(ByteMapRowProps(id: r, offset: "0x" + Fmt.hexPadded(rowStart, 4), startOffset: rowStart,
                                        cells: cells, label: label))
        }
        let shade = cellSize == .entropy ? "shade = entropy" : "1 cell = \(cellBytes) B"
        return ByteMapProps(subtitle: "\(s.cpu.name) · \(Fmt.grouped(s.size)) B · \(shade)", cellBytes: cellBytes,
                            rows: rows, cellSize: cellSize)
    }

    /// The most meaningful region overlapping a cell: content beats padding, and among equals the
    /// region listed first wins.
    static func kind(of range: Range<Int>, in s: Slice) -> RegionKind {
        var sweep = RegionSweep(s)
        return sweep.kind(of: range)
    }

    static let padding: Set<RegionKind> = [.textPadding, .dataPadding, .zeroFill]

    /// Answers `kind(of:in:)` for cells visited in increasing offset order, in one pass over the
    /// regions sorted by start. Filtering every region for every cell took minutes on a 180 MB slice
    /// (millions of cells) and froze the window.
    struct RegionSweep {
        let slice: Slice
        /// Non-empty regions with their position in `slice.regions`, sorted by start offset.
        let sorted: [(index: Int, region: Region)]
        var next = 0
        /// Regions that started before the last cell's end and may still overlap later cells.
        var active: [(index: Int, region: Region)] = []

        init(_ s: Slice) {
            slice = s
            sorted = s.regions.enumerated().filter { !$0.element.range.isEmpty }
                .map { (index: $0.offset, region: $0.element) }
                .sorted { ($0.region.range.lowerBound, $0.index) < ($1.region.range.lowerBound, $1.index) }
        }

        /// `range` must not start before the previous call's range did.
        mutating func kind(of range: Range<Int>) -> RegionKind {
            while next < sorted.count, sorted[next].region.range.lowerBound < range.upperBound {
                active.append(sorted[next])
                next += 1
            }
            active.removeAll { $0.region.range.upperBound <= range.lowerBound }
            var content: (index: Int, kind: RegionKind)?
            var pad: (index: Int, kind: RegionKind)?
            for (i, r) in active where r.range.overlaps(range) {
                if LayoutSelectors.padding.contains(r.kind) {
                    if pad == nil || i < pad!.index { pad = (i, r.kind) }
                } else if content == nil || i < content!.index {
                    content = (i, r.kind)
                }
            }
            if let k = content ?? pad { return k.kind }
            switch slice.segment(containingFileOffset: range.lowerBound)?.name {
            case "__TEXT": return .textPadding
            case "__LINKEDIT": return .linkedit
            default: return .dataPadding
            }
        }
    }

    /// Shannon entropy of each `cellBytes` cell of the slice, in bits per byte. Works on the raw
    /// bytes with one reused count table, summing only the byte values a cell contains, with
    /// `c·log2 c` looked up: per cell, a fresh 256-entry table and a pass over all of it took 2.3 s on
    /// a 180 MB slice.
    static func cellEntropies(_ s: Slice, cellBytes: Int) -> [Double] {
        guard s.size > 0, cellBytes > 0 else { return [] }
        let cLogC = (0...cellBytes).map { c in c == 0 ? 0 : Double(c) * log2(Double(c)) }
        let cells = (s.size + cellBytes - 1) / cellBytes
        let size = s.size
        return [Double](unsafeUninitializedCapacity: cells) { out, initialized in
            s.bytes.data(0..<size).withUnsafeBytes { (all: UnsafeRawBufferPointer) in
                // Chunks of cells run in parallel, each with its own counts; raw pointers throughout,
                // since array accesses in this loop (182 M bytes for Zed) cost more than the counting.
                nonisolated(unsafe) let bytes = all.bindMemory(to: UInt8.self)
                nonisolated(unsafe) let out = out
                let chunk = 4096
                DispatchQueue.concurrentPerform(iterations: (cells + chunk - 1) / chunk) { c in
                    let counts = UnsafeMutablePointer<Int32>.allocate(capacity: 256)
                    let seen = UnsafeMutablePointer<UInt8>.allocate(capacity: 256)
                    counts.initialize(repeating: 0, count: 256)
                    defer { counts.deallocate(); seen.deallocate() }
                    for cell in (c * chunk)..<min(cells, (c + 1) * chunk) {
                        let start = cell * cellBytes, end = min(size, start + cellBytes)
                        var distinct = 0
                        for i in start..<end {
                            let b = bytes[i]
                            if counts[Int(b)] == 0 {
                                seen[distinct] = b
                                distinct += 1
                            }
                            counts[Int(b)] += 1
                        }
                        var sum = 0.0
                        for k in 0..<distinct {
                            let b = Int(seen[k])
                            sum += cLogC[Int(counts[b])]
                            counts[b] = 0
                        }
                        let n = Double(end - start)
                        // H = -Σ (c/n)·log2(c/n) = log2 n - Σ c·log2 c / n
                        out[cell] = max(0, log2(n) - sum / n)
                    }
                }
            }
            initialized = cells
        }
    }

    /// Shannon entropy in bits per byte (0…8).
    static func entropy<C: Collection<UInt8>>(_ bytes: C) -> Double {
        guard !bytes.isEmpty else { return 0 }
        var counts = [Int](repeating: 0, count: 256)
        for b in bytes { counts[Int(b)] += 1 }
        let n = Double(bytes.count)
        return counts.reduce(0) { acc, c in
            guard c > 0 else { return acc }
            let p = Double(c) / n
            return acc - p * log2(p)
        }
    }

    static func fileRange(_ seg: Segment) -> String {
        seg.fileSize == 0 ? "not on disk" : Fmt.range(seg.fileOff, seg.fileOff + seg.fileSize)
    }

    static func segmentRow(_ seg: Segment) -> SegmentRowProps {
        SegmentRowProps(name: seg.name, fileRange: fileRange(seg),
                        vmRange: Fmt.range(seg.vmAddr, seg.vmAddr + seg.vmSize),
                        fileSize: seg.fileSize == 0 ? "0" : Fmt.size(seg.fileSize), vmSize: Fmt.size(seg.vmSize),
                        maxProt: seg.maxProt.shortString, initProt: seg.initProt.shortString)
    }

    /// `selectSegmentContents`.
    static func contents(_ s: Slice, _ seg: Segment) -> RegionBreakdownProps {
        guard seg.fileSize > 0 else {
            return RegionBreakdownProps(items: [], emptyMessage:
                "No bytes on disk. This segment only reserves \(Fmt.size(seg.vmSize)) of address space so that NULL dereferences fault.")
        }
        let regions = s.regions.filter { seg.fileRange.contains($0.range.lowerBound) }
        let maxSize = Double(regions.map(\.range.count).max() ?? 1)
        let padding: Set<RegionKind> = [.textPadding, .dataPadding]
        return RegionBreakdownProps(items: regions.map {
            RegionBarProps(label: $0.label, offset: Fmt.hex($0.range.lowerBound),
                           size: "\(Fmt.grouped($0.range.count)) B",
                           kind: padding.contains($0.kind) ? .zeroFill : $0.kind,
                           ratio: Double($0.range.count) / maxSize)
        }, emptyMessage: nil)
    }
}
