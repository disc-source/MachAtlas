import Testing
@testable import MachOCore

@Suite("Sample hello fixture")
struct SampleHelloTests {
    let file = SampleHello.file
    var arm: Slice { file.slices[1] }

    @Test func universalLayoutMatchesDesign() {
        #expect(file.isUniversal)
        #expect(file.slices.map(\.cpu) == [.x86_64, .arm64])
        #expect(file.slices.map(\.fileOffset) == [0x4000, 0xC000])
        #expect(arm.size == 33_432)
    }

    @Test(arguments: [0, 1])
    func loadCommandsTotalSizeofcmds(slice: Int) {
        let s = file.slices[slice]
        #expect(s.loadCommands.count == s.header.ncmds)
        #expect(s.loadCommands.map(\.size).reduce(0, +) == s.header.sizeofcmds)
        // Commands are contiguous, starting right after the header.
        var cursor = MachHeader.size
        for c in s.loadCommands {
            #expect(c.offset == cursor)
            cursor += c.size
        }
    }

    @Test func textSegmentCommandMatchesDesign() throws {
        let text = try #require(arm.loadCommands.first { $0.detail == "__TEXT" })
        #expect(text.offset == 0x68)
        #expect(text.size == 392)
        #expect(text.fields.map(\.name) == [
            "Command", "Command Size", "Segment Name", "VM Address", "VM Size", "File Offset", "File Size",
            "Maximum Protection", "Initial Protection", "Number of Sections", "Flags"
        ])
        #expect(text.fields[2].offset == 0x70)
        #expect(arm.bytes[0x6C] == 0x88 && arm.bytes[0x6D] == 0x01) // cmdsize 392, little-endian
    }

    @Test(arguments: [0, 1])
    func sectionsLieInsideTheirSegments(slice: Int) {
        for seg in file.slices[slice].segments {
            for sec in seg.sections {
                #expect(seg.fileRange.contains(sec.offset))
                #expect(seg.vmRange.contains(sec.address))
            }
        }
    }

    @Test func vmMappingThroughSegments() {
        #expect(arm.vmAddress(forFileOffset: 0x70) == 0x1_0000_0070)
        #expect(arm.vmAddress(forFileOffset: 0x4000) == 0x1_0000_4000)
        #expect(arm.segment(containingFileOffset: 0x8100)?.name == "__LINKEDIT")
    }

    @Test func stringTableMatchesSymbols() {
        for sym in arm.symbols {
            let start = arm.stringTable.offset + sym.nStrx
            let bytes = arm.bytes[start...].prefix { $0 != 0 }
            #expect(String(decoding: bytes, as: UTF8.self) == sym.name)
        }
    }

    @Test func regionsAreSortedAndDisjoint() {
        for (a, b) in zip(arm.regions, arm.regions.dropFirst()) {
            #expect(a.range.upperBound <= b.range.lowerBound)
        }
        #expect(arm.regions.last?.range.upperBound == arm.size)
    }

    @Test func formatting() {
        #expect(Fmt.size(16_384) == "16 KiB")
        #expect(Fmt.size(664) == "664 B")
        #expect(Fmt.size(UInt64(1) << 32) == "4 GiB")
        #expect(Fmt.grouped(33_432) == "33,432")
        #expect(Fmt.hex(0x3F58) == "0x3F58")
        #expect(VMProt([.read, .execute]).shortString == "r-x")
    }
}
