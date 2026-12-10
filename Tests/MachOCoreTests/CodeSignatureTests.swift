import Testing
@testable import MachOCore

@Suite("Code signature fixture + verifier")
struct CodeSignatureTests {
    let file = SampleHello.file
    var arm: Slice { file.slices[1] }

    /// Big-endian u32 at an absolute offset of the slice.
    func be32(_ s: Slice, _ o: Int) -> UInt32 {
        s.bytes[o..<(o + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    @Test func superBlobMatchesDesign() {
        let sig = arm.codeSignature
        #expect(sig.offset == 0x8100 && sig.size == 408)
        #expect(sig.length == 402 && sig.count == 1 && sig.padding == 6)
        #expect(be32(arm, 0x8100) == 0xFADE_0CC0)
        #expect(be32(arm, 0x8104) == 402)
        #expect(sig.slots.map(\.slot) == [0, 2, 5, 7, 0x10000])
        #expect(sig.slots.map(\.isPresent) == [true, false, false, false, false])
    }

    @Test func codeDirectoryMatchesDesign() {
        let cd = arm.codeSignature.codeDirectory
        #expect(cd.superBlobOffset == 0x14 && cd.fileOffset == 0x8114 && cd.length == 382)
        #expect(cd.version == 0x20400 && cd.flags == 0x20002)
        #expect(cd.identifier == "hello" && cd.hashOffset == 0x5E)
        #expect(cd.nCodeSlots == 9 && cd.nSpecialSlots == 0 && cd.codeLimit == 0x8100)
        #expect(cd.pageSize == 4096 && cd.hashSize == 32 && cd.hashType == 2)
        #expect(cd.execSegLimit == 0x4000 && cd.execSegFlagNames == ["MAIN_BINARY"])
        #expect(cd.pageRange(8) == 0x8000..<0x8100)
        #expect(cd.hashSlotOffset(1) == 0x7E)
        // The stored bytes agree with the model.
        #expect(be32(arm, cd.fileOffset) == 0xFADE_0C02)
        #expect(Array(arm.bytes[(cd.fileOffset + cd.hashOffset)..<(cd.fileOffset + cd.hashOffset + 32)]) == cd.pageHashes[0])
        #expect(cd.cdHash.count == 20)
        #expect(cd.cdHash == Array(SignatureVerifier.sha256(arm.bytes.data(cd.fileOffset..<(cd.fileOffset + cd.length))).prefix(20)))
    }

    @Test(arguments: [0, 1])
    func everyPageVerifies(slice: Int) {
        let s = file.slices[slice]
        let cd = s.codeSignature.codeDirectory
        #expect(cd.nCodeSlots == (cd.codeLimit + 4095) / 4096)
        for p in 0..<cd.nCodeSlots { #expect(SignatureVerifier.check(s, page: p) == .match) }
    }

    @Test func tamperedPageIsAMismatch() {
        let s = arm
        var bytes = Array(s.bytes)
        bytes[0x3F58] ^= 0xFF   // flip a byte of __text (page 3)
        let tampered = Slice(cpu: s.cpu, fileOffset: s.fileOffset, header: s.header, loadCommands: s.loadCommands,
                             segments: s.segments, symbols: s.symbols, stringTable: s.stringTable,
                             indirectSymbols: s.indirectSymbols, dylibs: s.dylibs, dylinker: s.dylinker,
                             entryPoint: s.entryPoint, platform: s.platform, dyldInfoBlobs: s.dyldInfoBlobs,
                             codeSignature: s.codeSignature, chainedFixups: s.chainedFixups,
                             exportsTrie: s.exportsTrie, regions: s.regions, bytes: ByteBuffer(bytes))
        #expect(SignatureVerifier.check(tampered, page: 3) == .mismatch)
        #expect(SignatureVerifier.check(tampered, page: 2) == .match)
        #expect(SignatureVerifier.check(tampered, page: 99) == .mismatch)
    }
}
