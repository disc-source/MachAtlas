import Foundation
import MachOCore
import Testing
@testable import MachOUI

@Suite("Selectors")
struct SelectorTests {
    let file = SampleHello.file
    var state: ExplorerState { ExplorerState(file: file) }

    @Test func structureFieldTableMatchesDesign() {
        let p = StructureSelectors.screen(file, state)
        let rows = p.fields.fields
        #expect(rows.count == 11)
        #expect(rows[0] == FieldRowProps(offset: "0x68", data: "00000019", name: "Command", value: "LC_SEGMENT_64"))
        #expect(rows[1].data == "00000188" && rows[1].value == "392")
        #expect(rows[2].data == "5F5F5445 58540000 …" && rows[2].value == "__TEXT")
        #expect(rows[3].data == "0000000100000000" && rows[3].value == "0x100000000")
        #expect(rows[4].value == "16 KiB")
        #expect(rows[7].value == "r-x")
        #expect(p.fields.selectedIndex == 2)
        #expect(p.sections?.sections.map(\.name) == ["__text", "__stubs", "__cstring", "__unwind_info"])
        #expect(p.path.trailing == "0x68 · 392 B")
    }

    @Test func fieldInspectorAndStatus() throws {
        let p = StructureSelectors.screen(file, state)
        let f = try #require(p.field)
        #expect(f.name == "Segment Name")
        #expect(f.ctype == "char segname[16]")
        #expect(f.range == "0x70 – 0x7F (16 B)")
        #expect(f.vmAddress == "0x100000070")
        #expect(p.status.items.map(\.text) == ["Offset 0x70", "VA 0x100000070", "16 B selected"])
        #expect(p.status.trailing == "__TEXT · r-x")
        #expect(p.protection == ProtectionProps(maxProt: [.read, .execute], initProt: [.read, .execute]))
    }

    @Test func hexWindowHighlightsSelection() {
        let p = StructureSelectors.screen(file, state).hex
        #expect(p.subtitle == "0x60 – 0xCF · little-endian")
        #expect(p.rows.count == 7)
        let row = p.rows[1] // 0x70
        #expect(row.offset == "00000070")
        #expect(row.bytes.allSatisfy { $0.style == .selected })
        #expect(row.bytes[0].hex == "5F" && row.bytes[0].ascii == "_")
        #expect(p.rows[0].bytes[8].style == .tinted(.loadCommands)) // 0x68 is inside the command
    }

    @Test func sidebarOutline() {
        let p = ChromeSelectors.sidebar(file, state)
        #expect(p.slices.map(\.offset) == ["0x4000", "0xC000"])
        #expect(p.rows.first { $0.selected }?.id == .loadCommand(1))
        #expect(p.rows.filter { $0.depth == 1 }.count == 17)
        var s = state
        s.query = "dylib"
        let filtered = ChromeSelectors.sidebar(file, s).rows.filter { $0.depth == 1 }.map(\.label)
        #expect(filtered.contains("LC_LOAD_DYLIB"))
        #expect(!filtered.contains("LC_UUID"))
    }

    @Test func toolbarSubtitle() {
        #expect(ChromeSelectors.toolbar(file, state).subtitle == "Universal · arm64 · 33,432 bytes")
    }

    @Test func byteMapCellsAndFocus() {
        let s = file.slices[1]
        let map = LayoutSelectors.byteMap(s, cellSize: .b64, focus: 1)
        let cells = map.rows.flatMap(\.cells)
        #expect(cells.count == 523)
        #expect(map.rows.count == 17)
        #expect(cells[0].kind == .header)
        #expect(cells[1].kind == .loadCommands)
        #expect(cells[0x3F40 / 64].kind == .textSection)
        #expect(cells[0x8100 / 64].kind == .codeSignature)
        #expect(map.opacity(cells[0], at: 0) == 1 && map.opacity(cells[0x4000 / 64], at: 0x4000) < 1)
        // The cells do not depend on the focus; only the focused range does.
        let other = LayoutSelectors.byteMap(s, cellSize: .b64, focus: 2)
        #expect(other.rows == map.rows && other.focus != map.focus)
        #expect(LayoutSelectors.byteMap(s, cellSize: .entropy, focus: 1).focus == nil)
        #expect(map.rows[8].label == "__DATA_CONST" && map.rows[16].label == "__LINKEDIT")
        #expect(LayoutSelectors.byteMap(s, cellSize: .b256, focus: 1).rows.flatMap(\.cells).count == 131)
    }

    /// The sweep gives every cell the kind a plain per-cell filter over all regions gives.
    @Test func byteMapSweepMatchesPerCellLookup() {
        func reference(_ range: Range<Int>, _ s: Slice) -> RegionKind {
            let overlapping = s.regions.filter { $0.range.overlaps(range) }
            if let content = overlapping.first(where: { !LayoutSelectors.padding.contains($0.kind) }) { return content.kind }
            if let pad = overlapping.first { return pad.kind }
            switch s.segment(containingFileOffset: range.lowerBound)?.name {
            case "__TEXT": return .textPadding
            case "__LINKEDIT": return .linkedit
            default: return .dataPadding
            }
        }
        for s in file.slices {
            for size in [CellSize.b64, .b256] {
                let cells = LayoutSelectors.byteMap(s, cellSize: size, focus: 0).rows.flatMap(\.cells)
                let expected = cells.indices.map { i in
                    reference(i * size.bytes..<min(s.size, (i + 1) * size.bytes), s)
                }
                #expect(cells.map(\.kind) == expected)
            }
        }
    }

    /// The fast per-cell entropy agrees with the plain formula.
    @Test func cellEntropiesMatchReference() {
        for s in file.slices {
            for cellBytes in [64, 256] {
                let fast = LayoutSelectors.cellEntropies(s, cellBytes: cellBytes)
                let reference = stride(from: 0, to: s.size, by: cellBytes).map {
                    LayoutSelectors.entropy(s.bytes[$0..<min(s.size, $0 + cellBytes)])
                }
                #expect(fast.count == reference.count)
                #expect(zip(fast, reference).allSatisfy { abs($0 - $1) < 1e-9 })
            }
        }
    }

    /// Drawing, clicks and accessibility share one geometry: rows from a rect, and the cell under a point.
    @Test func byteMapGeometry() {
        let g = ByteMapGeometry(rowCount: 89_102, offsetChars: 9, labelChars: 12)
        let pitch = ByteMapGeometry.pitch
        #expect(g.rows(in: CGRect(x: 0, y: 0, width: 100, height: 800)) == 0..<50)
        #expect(g.rows(in: CGRect(x: 0, y: 12 + 50_000 * pitch, width: 100, height: 160)) == 50_000..<50_010)
        #expect(g.rows(in: CGRect(x: 0, y: g.size.height - 20, width: 100, height: 40)) == 89_101..<89_102)
        #expect(ByteMapGeometry(rowCount: 0, offsetChars: 0, labelChars: 0).rows(in: .infinite).isEmpty)
        // Row 0x4000 / 512 = 32, cell 5 (the flows click at minX + 5 * 16 + 7).
        let row = g.cellsRect(row: 32)
        #expect(g.cell(at: CGPoint(x: row.minX + 5 * 16 + 7, y: row.midY))! == (32, 5))
        #expect(g.cell(at: CGPoint(x: row.maxX + 1, y: row.midY)) == nil)       // past the last column
        #expect(g.cell(at: CGPoint(x: row.minX + 7, y: row.maxY + 1)) == nil)    // in the gap under a row
        #expect(g.offsetWidth == 63 && ByteMapGeometry.offsetWidth(characters: 6) == 48)
    }

    @Test func exportTrieIndentStopsGrowing() {
        #expect(ExportTrieView.indent(depth: 0) == 0)
        #expect(ExportTrieView.indent(depth: 3) == 36)
        #expect(ExportTrieView.indent(depth: 40) == ExportTrieView.indent(depth: ExportTrieView.maxIndentDepth))
    }

    @Test func layoutContentsAndPageZero() {
        let p = LayoutSelectors.screen(file, state)
        #expect(p.contents.items.map(\.label).prefix(3) == ["mach_header_64", "Load commands", "Zero fill"])
        #expect(p.contents.items[2].kind == .zeroFill)
        #expect(p.contents.items[2].size == "15,128 B")
        #expect(p.status.items.last?.text == "256 cells")
        var s = state
        s.segIdx = 0
        let zero = LayoutSelectors.screen(file, s)
        #expect(zero.contents.items.isEmpty)
        #expect(zero.contents.emptyMessage?.contains("4 GiB") == true)
        #expect(zero.segments.segments[0].fileRange == "not on disk")
    }

    @Test func symbolFilterCountsAndRows() {
        let p = SymbolSelectors.screen(file, state)
        #expect(p.filter.counts == [.all: 3, .exported: 2, .imported: 1, .local: 0])
        #expect(p.table.rows.map(\.name) == ["__mh_execute_header", "_main", "_printf"])
        #expect(p.table.caption == "nlist_64 @ 0x80A0 · 3 entries")
        var s = state
        s.symbolFilter = .exported
        let exported = SymbolSelectors.screen(file, s)
        #expect(exported.table.rows.count == 2)
        #expect(exported.table.selectedIndex == nil) // _printf is filtered out
        #expect(exported.status.items.last?.text == "2 of 3 symbols")
    }

    @Test func selectedSymbolDrivesStringsTrieAndRefs() {
        var s = state
        let printf = SymbolSelectors.screen(file, s)
        #expect(printf.strings.entries.filter(\.active).map(\.text) == ["_printf\\0"])
        #expect(printf.references.refs.first == "__got[0] @ 0x100004000, chained bind")
        #expect(printf.inspector.rows.last == KeyValue("Library", "libSystem.B"))
        #expect(!printf.trie.rows.contains { $0.highlighted })

        s.symIdx = 1
        let main = SymbolSelectors.screen(file, s)
        #expect(main.trie.rows.filter(\.highlighted).map(\.label) == ["\"main\""])
        #expect(main.references.refs.contains("Exports trie: \"_main\" → +0x3F58"))
        #expect(main.references.refs.first == "LC_MAIN entryoff 0x3F58")
    }

    @Test func importsAndFixups() {
        let p = SymbolSelectors.screen(file, state)
        #expect(p.imports.subtitle == "1 library · 1 symbol")
        #expect(p.imports.libraries[0].symbols == [
            ImportedSymbolProps(name: "_printf", got: "__got 0x100004000", stub: "__stubs 0x100003F8C", selected: true)
        ])
        #expect(p.fixups.pages[0].raw == "raw 0x8000000000000000")
        #expect(p.fixups.subtitle == "0x8000 · 96 B · version 0 · 1 binds the selected symbol")
    }

    @Test func detailPaneFollowsTheSelectedSymbol() {
        // _printf (imported, the default) is marked in Imports and in the fixup that binds it.
        let printf = SymbolSelectors.screen(file, state)
        #expect(printf.imports.libraries[0].symbols.map(\.selected) == [true])
        #expect(printf.fixups.pages.map(\.selected) == [true])
        // _main is defined here: nothing to mark, and the subtitle drops the count.
        var s = state
        s.symIdx = 1
        let main = SymbolSelectors.screen(file, s)
        #expect(main.imports.libraries[0].symbols.map(\.selected) == [false])
        #expect(main.fixups.pages.map(\.selected) == [false])
        #expect(main.fixups.subtitle == "0x8000 · 96 B · version 0")
    }

    @Test func detailTabsCountTheirEntries() {
        var s = state
        s.symbolDetail = .imports
        s.symbolSplit = 0.4
        let p = SymbolSelectors.screen(file, s)
        #expect(p.detailTabs.map(\.label) == ["Strings \(file.slices[1].stringTable.entries.count)", "Imports 1", "Fixups 1"])
        #expect(p.detailTabs.map(\.id) == SymbolDetailPane.allCases)
        #expect(p.detail == .imports && p.split == 0.4)
    }

    @Test @MainActor func storeOnlyPublishesRealChanges() {
        let store = ExplorerStore(file: file)
        let before = store.state
        store.send(.selectField(99))
        #expect(store.state == before)
        store.send(.selectField(0))
        #expect(store.state.fieldIdx == 0)
    }
}
