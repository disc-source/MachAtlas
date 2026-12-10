import MachOCore
import Testing
@testable import MachOUI

@Suite("Signature window")
struct SignatureTests {
    let file = SampleHello.file

    func run(_ actions: ExplorerAction..., from start: ExplorerState? = nil) -> ExplorerState {
        var state = start ?? ExplorerState(file: file)
        for a in actions { ExplorerReducer.reduce(&state, a, file: file) }
        return state
    }

    // MARK: Reducer

    @Test func pageAndSlotSelection() {
        let s = run(.setView(.signature), .selectPage(8), .selectSlot(0))
        #expect(s.pageIdx == 8 && s.slotIdx == 0)
        let out = run(.selectPage(9), .selectPage(-1), .selectSlot(5))
        #expect(out.pageIdx == 0 && out.slotIdx == nil)
        #expect(run(.selectPage(4)).back.isEmpty)       // selection inside a view adds no history
    }

    @Test func verificationLifecycle() {
        var s = run(.verifySignature)
        #expect(s.pageChecks[1] == Array(repeating: .pending, count: 9))
        s = run(.pageChecked(slice: 1, page: 3, .match), .pageChecked(slice: 1, page: 4, .mismatch),
                .pageChecked(slice: 1, page: 42, .match), .pageChecked(slice: 0, page: 0, .match), from: s)
        #expect(s.pageChecks[1]?[3] == .match && s.pageChecks[1]?[4] == .mismatch)
        #expect(s.pageChecks[0] == nil)                 // results for an unverified slice are dropped
    }

    @Test func batchedResults() {
        var s = run(.verifySignature)
        s = run(.pagesChecked(slice: 1, first: 2, [.match, .mismatch, .match]), from: s)
        #expect(s.pageChecks[1] == [.pending, .pending, .match, .mismatch, .match, .pending, .pending, .pending, .pending])
        let before = s
        s = run(.pagesChecked(slice: 1, first: 8, [.match, .match]),   // runs past the last page
                .pagesChecked(slice: 1, first: -1, [.match]),
                .pagesChecked(slice: 0, first: 0, [.match]), from: s)  // slice not being verified
        #expect(s == before)
    }

    @Test func switchingSliceClampsPage() {
        let s = run(.selectPage(8), .selectSlot(0), .selectSlice(0))
        #expect(s.pageIdx == 2)                          // x86_64 has 3 code pages
        #expect(s.slotIdx == nil)
    }

    @Test func sidebarSignatureNodesStayInSignatureWindow() {
        let s = run(.setView(.signature), .selectNode(.signatureBlob(1)))
        #expect(s.view == .signature)
        #expect(s.slotIdx == 0)                          // CodeDirectory blob → slot 0 row
        #expect(run(.setView(.signature), .selectNode(.signatureGroup)).view == .signature)
        #expect(run(.setView(.signature), .selectNode(.loadCommand(12))).view == .structure)
        #expect(run(.selectNode(.signatureBlob(1))).view == .structure)
    }

    // MARK: Selectors

    @Test func screenMatchesDesign() {
        var state = run(.setView(.signature), .verifySignature)
        for p in 0..<9 { ExplorerReducer.reduce(&state, .pageChecked(slice: 1, page: p, .match), file: file) }
        let p = SignatureSelectors.screen(file, state)
        #expect(p.header.badges.map(\.text) == ["ad-hoc", "linker-signed"])
        #expect(p.header.verdict == Badge("valid · 9/9 pages", .positive))
        #expect(p.header.trailing == "LC_CODE_SIGNATURE · 0x8100 · 408 B · big-endian")
        #expect(p.blobs.detail == "magic 0xFADE0CC0 · length 402 · count 1 · padding 6 B")
        #expect(p.blobs.table.rows.map { $0.cells[0].text } == ["0", "2", "5", "7", "0x10000"])
        #expect(p.blobs.table.rows[0].cells.map(\.text) == ["0", "CodeDirectory", "FADE0C02", "0x14", "382 B", "present"])
        #expect(p.blobs.table.rows[4].cells[5].text == "absent · no certificate")
        #expect(p.codeDirectory.detail == "version 0x20400 · @0x14")
        #expect(p.codeDirectory.fields.map(\.value) == ["0x20002", "hello", "SHA-256 (2)", "32", "2^12 · 4 KiB",
                                                        "0x8100", "9", "0", "0x5E"])
        #expect(p.strip.detail == "click a page · hashes cover 0x0 – 0x80FF")
        #expect(p.strip.bands.map(\.label) == ["__TEXT · pages 0–3", "__DATA_CONST · 4–7", "__LINKEDIT · 8"])
        #expect(p.strip.pages.map(\.size).last == 256)
        #expect(p.strip.bands.map(\.pageCount) == [4, 4, 1])  // sets band widths when the strip scrolls
        #expect(p.hashes.rows.count == 9)
        #expect(p.hashes.rows[8].cells[1].text == "0x8000 – 0x80FF")
        #expect(p.hashes.rows.allSatisfy { $0.cells[4].text == "✓ match" })
        #expect(p.summary.rows.last?.value == "Valid · 9 of 9 pages")
        #expect(p.page.heading == "Page 0")
        #expect(p.page.rows.map(\.value).prefix(4) == ["0x0000 – 0x0FFF", "4,096 B", "__TEXT", "CD + 0x5E"])
        #expect(p.execSegment.rows.map(\.value) == ["0x0", "0x4000", "MAIN_BINARY"])
        #expect(p.status.items.map(\.text) == ["Page 0", "0x0000 – 0x0FFF", "__TEXT"])
        #expect(p.status.trailing == "Code signature · SHA-256")
    }

    @Test func verdictWording() {
        #expect(SignatureSelectors.verdict(nil, total: 9).badge.text == "not verified")
        let pending = SignatureSelectors.verdict([.match, .pending, .pending], total: 3)
        #expect(pending.badge == Badge("verifying · 1/3 pages", .pending))
        let bad = SignatureSelectors.verdict([.match, .mismatch, .match], total: 3)
        #expect(bad.badge.style == .negative && bad.text == "Invalid · 2 of 3 pages" && bad.tone == .negative)
    }

    @Test func weightedWidthsPinSmallBands() {
        let w = WeightedHStack.widths(weights: [16384, 16384, 256], minWidths: [104, 104, 104], spacing: 2, total: 1004)
        #expect(w[2] == 104)
        #expect(abs(w.reduce(0, +) + 4 - 1004) < 0.001)
        #expect(abs(w[0] - w[1]) < 0.001)
        #expect(WeightedHStack.widths(weights: [], minWidths: [], spacing: 2, total: 100).isEmpty)
    }

    // MARK: Store side effect

    @MainActor @Test func storeVerifiesWhenSignatureWindowOpens() async {
        let store = ExplorerStore(file: file)
        #expect(store.state.pageChecks.isEmpty)          // nothing hashed until the window is shown
        store.send(.setView(.signature))
        await store.awaitVerification()
        #expect(store.state.pageChecks[1] == Array(repeating: .match, count: 9))
        store.send(.selectSlice(0))
        await store.awaitVerification()
        #expect(store.state.pageChecks[0] == Array(repeating: .match, count: 3))
    }
}
