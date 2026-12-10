import CoreGraphics
import MachOCore
import Testing
@testable import MachOUI

@Suite("File layout strip")
struct FileLayoutStripTests {
    let file = SampleHello.file
    var arm: Slice { file.slices[1] }

    @Test func coarseRegionsMatchDesign() {
        let r = StructureSelectors.stripRegions(arm)
        #expect(r.map(\.label) == ["mach_header_64", "Load commands", "Zero fill", "__TEXT sections",
                                   "__DATA_CONST", "__LINKEDIT", "Code signature"])
        #expect(r.map(\.size) == [32, 1056, 15128, 168, 16384, 256, 408])
        #expect(r[4].accent == .dataSection)
        // Covers the slice end to end without gaps.
        #expect(r.first?.start == 0 && r.last?.range.upperBound == arm.size)
        for (a, b) in zip(r, r.dropFirst()) { #expect(a.range.upperBound == b.start) }
    }

    @Test func focusAndCaptionFollowTheSelectedNode() {
        let text = StructureSelectors.fileStrip(arm, nodeID: .loadCommand(1))
        #expect(text.focus == StripFocus(start: 0, end: 0x4000, label: "__TEXT"))
        #expect(text.caption == StripCaption(segment: "__TEXT", range: "0x0 – 0x4000", noun: "command", offset: "0x68"))
        #expect(text.trailing == "0x0 – 0x8298 · small regions drawn at 6 px")

        let sym = StructureSelectors.fileStrip(arm, nodeID: .symbol(0))
        #expect(sym.focus?.label == "__LINKEDIT")
        #expect(sym.caption?.noun == "symbol" && sym.caption?.offset == "0x80A0")
    }

    @Test func geometryHonoursMinimumWidth() {
        let sizes = [32, 1056, 15128, 168, 16384, 256, 408]
        let frames = StripGeometry.frames(sizes: sizes, width: 760, minPx: 6, gap: 1)
        #expect(frames.count == sizes.count)
        #expect(frames.allSatisfy { $0.width >= 6 - 1e-9 })
        #expect(abs((frames.last?.maxX ?? 0) - 760) < 0.001)
        #expect(frames[4].width > frames[2].width) // proportional among the large regions
        for (a, b) in zip(frames, frames.dropFirst()) { #expect(abs(b.minX - a.maxX - 1) < 0.001) }
    }

    @Test func offsetJumpsToTheMostSpecificNode() {
        #expect(NodeResolver.node(atOffset: 0x10, in: arm) == .header)
        #expect(NodeResolver.node(atOffset: 0x20, in: arm) == .loadCommand(0))
        #expect(NodeResolver.node(atOffset: 0x3F58, in: arm) == .section(0))
        #expect(NodeResolver.node(atOffset: 0x4000, in: arm) == .section(4)) // __got
        #expect(NodeResolver.node(atOffset: 0x5000, in: arm) == .loadCommand(2)) // __DATA_CONST padding
        #expect(NodeResolver.node(atOffset: 0x8000, in: arm) == .dyldInfo(0))
        #expect(NodeResolver.node(atOffset: 0x8100, in: arm) == .signatureGroup)
    }

    @Test func selectOffsetNavigatesAndRecordsHistory() {
        var s = ExplorerState(file: file)
        s.view = .layout
        ExplorerReducer.reduce(&s, .selectOffset(0x3F58), file: file)
        #expect(s.view == .structure)
        #expect(s.nodeID == .section(0))
        #expect(s.expanded.contains(.sectionsGroup))
        #expect(s.back.count == 1)
        let before = s
        ExplorerReducer.reduce(&s, .selectOffset(arm.size + 10), file: file)
        #expect(s == before)
    }
}
