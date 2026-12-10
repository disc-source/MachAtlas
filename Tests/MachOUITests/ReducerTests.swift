import MachOCore
import Testing
@testable import MachOUI

@Suite("Explorer reducer")
struct ReducerTests {
    let file = SampleHello.file

    func run(_ actions: ExplorerAction..., from start: ExplorerState? = nil) -> ExplorerState {
        var state = start ?? ExplorerState(file: file)
        for a in actions { ExplorerReducer.reduce(&state, a, file: file) }
        return state
    }

    @Test func initialStateMatchesDesign() {
        let s = ExplorerState(file: file)
        #expect(s.view == .structure)
        #expect(s.sliceIdx == 1)
        #expect(s.nodeID == .loadCommand(1))
        #expect(s.fieldIdx == 2)
        #expect(s.segIdx == 1)
        #expect(s.symIdx == 2)
    }

    @Test func selectingANodeResetsFieldAndPushesHistory() {
        let s = run(.selectNode(.header))
        #expect(s.nodeID == .header)
        #expect(s.fieldIdx == 0)
        #expect(s.back.count == 1)
        #expect(s.forward.isEmpty)
    }

    @Test func backAndForwardRestoreLocations() {
        let s1 = run(.selectNode(.header), .setView(.layout))
        let s2 = run(.back, from: s1)
        #expect(s2.view == .structure && s2.nodeID == .header)
        let s3 = run(.back, from: s2)
        #expect(s3.nodeID == .loadCommand(1))
        let s4 = run(.forward, .forward, from: s3)
        #expect(s4.view == .layout)
        #expect(s4.forward.isEmpty)
    }

    @Test func selectingSymbolNodeSwitchesToSymbolsView() {
        let s = run(.selectNode(.symbol(0)))
        #expect(s.view == .symbols)
        #expect(s.symIdx == 0)
        #expect(s.expanded.contains(.symbolsGroup))
    }

    @Test func segmentCommandInLayoutFocusesSegment() {
        let s = run(.setView(.layout), .selectNode(.loadCommand(3)))
        #expect(s.view == .layout)
        #expect(s.segIdx == 3)
    }

    @Test func cellClickFocusesContainingSegment() {
        #expect(run(.selectCell(offset: 0x4010)).segIdx == 2)
        #expect(run(.selectCell(offset: 0x8200)).segIdx == 3)
    }

    @Test func symbolDetailPaneAndSplit() {
        let start = ExplorerState(file: file)
        #expect(start.symbolDetail == .strings && start.symbolSplit == ExplorerState.defaultSymbolSplit)
        let s = run(.setSymbolDetail(.fixups), .setSymbolSplit(0.4))
        #expect(s.symbolDetail == .fixups && s.symbolSplit == 0.4)
        // Not navigation: no history entries.
        #expect(s.back.isEmpty)
        // The divider is clamped, and nonsense is ignored.
        #expect(run(.setSymbolSplit(0.01)).symbolSplit == ExplorerState.symbolSplitRange.lowerBound)
        #expect(run(.setSymbolSplit(5)).symbolSplit == ExplorerState.symbolSplitRange.upperBound)
        #expect(run(.setSymbolSplit(0.4), .setSymbolSplit(.nan)).symbolSplit == 0.4)
    }

    @Test func inspectorWidth() {
        #expect(ExplorerState(file: file).inspectorWidth == ExplorerState.defaultInspectorWidth)
        let s = run(.setInspectorWidth(400))
        #expect(s.inspectorWidth == 400 && s.back.isEmpty)
        #expect(run(.setInspectorWidth(10)).inspectorWidth == ExplorerState.inspectorWidthRange.lowerBound)
        #expect(run(.setInspectorWidth(5_000)).inspectorWidth == ExplorerState.inspectorWidthRange.upperBound)
        #expect(run(.setInspectorWidth(400), .setInspectorWidth(.infinity)).inspectorWidth == 400)
    }

    @Test func outOfRangeActionsAreIgnored() {
        let start = ExplorerState(file: file)
        #expect(run(.selectField(99), .selectSegment(-1), .selectSymbol(42), .selectSlice(7)) == start)
    }

    @Test func togglesFlip() {
        let s = run(.toggle(.loadCommandsGroup), .toggleSidebar, .toggleInspector, .toggleLibrary("/usr/lib/libSystem.B.dylib"))
        #expect(!s.expanded.contains(.loadCommandsGroup))
        #expect(!s.sidebarOpen && !s.inspectorOpen)
        #expect(s.expandedLibraries.isEmpty)
    }
}
