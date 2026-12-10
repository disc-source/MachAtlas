import MachOCore

/// Everything a user can do in an explorer window. Components emit their own small callbacks;
/// `ExplorerWindow` maps them onto these actions.
public enum ExplorerAction: Hashable, Sendable {
    // Shared chrome
    case selectSlice(Int)
    case selectNode(NodeID)
    case toggle(NodeID)
    case setView(ExplorerView)
    case setQuery(String)
    case back
    case forward
    case toggleSidebar
    case toggleInspector
    /// The inspector column's width, from its divider; clamped to `inspectorWidthRange`.
    case setInspectorWidth(Double)
    // Structure
    case selectField(Int)
    /// Jump to the node whose bytes contain a file offset (FileLayoutStrip).
    case selectOffset(Int)
    // Layout
    case selectSegment(Int)
    case selectCell(offset: Int)
    case setCellSize(CellSize)
    // Symbols
    case setSymbolFilter(SymbolVisibilityFilter)
    case selectSymbol(Int)
    case toggleLibrary(String)
    case setSymbolDetail(SymbolDetailPane)
    /// The symbol table's share of the height, from the divider; clamped to `symbolSplitRange`.
    case setSymbolSplit(Double)
    // Signature
    case selectPage(Int)
    case selectSlot(Int)
    /// Marks every page of the current slice pending; the store then hashes them (side effect).
    case verifySignature
    /// A result from the verification worker.
    case pageChecked(slice: Int, page: Int, PageCheck)
    /// Results for consecutive pages starting at `first`: verification reports in batches, since one
    /// action per page re-rendered the window tens of thousands of times on a large binary.
    case pagesChecked(slice: Int, first: Int, [PageCheck])
}

/// The pure state transition function. No SwiftUI, no side effects: fully unit-testable.
public enum ExplorerReducer {
    public static func reduce(_ state: inout ExplorerState, _ action: ExplorerAction, file: MachOFile) {
        guard file.slices.indices.contains(state.sliceIdx) else { return }
        let slice = file.slices[state.sliceIdx]

        switch action {
        case .selectSlice(let i):
            guard file.slices.indices.contains(i), i != state.sliceIdx else { return }
            push(&state)
            state.sliceIdx = i
            let s = file.slices[i]
            state.segIdx = max(0, min(state.segIdx, s.segments.count - 1))
            state.symIdx = max(0, min(state.symIdx, s.symbols.count - 1))
            state.pageIdx = max(0, min(state.pageIdx, s.codeSignature.codeDirectory.nCodeSlots - 1))
            state.slotIdx = nil
            if !exists(state.nodeID, in: s) { state.nodeID = .header }
            state.fieldIdx = min(state.fieldIdx, max(0, fieldCount(state.nodeID, in: s) - 1))

        case .selectNode(let id):
            guard exists(id, in: slice) else { return }
            push(&state)
            if let parent = id.parent { state.expanded.insert(parent) }
            switch (state.view, id) {
            case (.layout, .loadCommand(let i)) where slice.loadCommands[i].segmentIndex != nil:
                state.segIdx = slice.loadCommands[i].segmentIndex!
            case (_, .symbol(let i)):
                state.view = .symbols
                state.symIdx = i
            case (_, .symbolsGroup):
                state.view = .symbols
            case (.signature, .signatureGroup), (.signature, .signatureBlob):
                // Stay in the Signature window; the CodeDirectory blob selects its index row.
                if state.nodeID != id { state.fieldIdx = 0 }
                state.nodeID = id
                if case .signatureBlob(let i) = id {
                    let name = slice.codeSignature.blobs[i].name
                    state.slotIdx = slice.codeSignature.slots.firstIndex { $0.isPresent && $0.name == name }
                }
            default:
                state.view = .structure
                if state.nodeID != id { state.fieldIdx = 0 }
                state.nodeID = id
            }

        case .toggle(let id):
            if state.expanded.contains(id) { state.expanded.remove(id) } else { state.expanded.insert(id) }

        case .setView(let v):
            guard v != state.view else { return }
            push(&state)
            state.view = v

        case .setQuery(let q):
            state.query = q

        case .back:
            guard let loc = state.back.popLast() else { return }
            state.forward.append(state.location)
            apply(loc, to: &state)

        case .forward:
            guard let loc = state.forward.popLast() else { return }
            state.back.append(state.location)
            apply(loc, to: &state)

        case .toggleSidebar:
            state.sidebarOpen.toggle()

        case .toggleInspector:
            state.inspectorOpen.toggle()

        case .setInspectorWidth(let width):
            guard width.isFinite else { return }
            let r = ExplorerState.inspectorWidthRange
            state.inspectorWidth = min(max(width, r.lowerBound), r.upperBound)

        case .selectField(let i):
            guard (0..<fieldCount(state.nodeID, in: slice)).contains(i) else { return }
            state.fieldIdx = i

        case .selectOffset(let offset):
            guard (0..<slice.size).contains(offset) else { return }
            let id = NodeResolver.node(atOffset: offset, in: slice)
            guard id != state.nodeID || state.view != .structure else { return }
            push(&state)
            if let parent = id.parent { state.expanded.insert(parent) }
            state.view = .structure
            state.nodeID = id
            state.fieldIdx = 0

        case .selectSegment(let i):
            guard slice.segments.indices.contains(i) else { return }
            state.segIdx = i

        case .selectCell(let offset):
            if let i = slice.segments.firstIndex(where: { $0.fileSize > 0 && $0.fileRange.contains(offset) }) {
                state.segIdx = i
            }

        case .setCellSize(let size):
            state.cellSize = size

        case .setSymbolFilter(let f):
            state.symbolFilter = f

        case .selectSymbol(let i):
            guard slice.symbols.indices.contains(i) else { return }
            state.symIdx = i

        case .toggleLibrary(let path):
            if state.expandedLibraries.contains(path) {
                state.expandedLibraries.remove(path)
            } else {
                state.expandedLibraries.insert(path)
            }

        case .setSymbolDetail(let pane):
            state.symbolDetail = pane

        case .setSymbolSplit(let fraction):
            guard fraction.isFinite else { return }
            let r = ExplorerState.symbolSplitRange
            state.symbolSplit = min(max(fraction, r.lowerBound), r.upperBound)

        case .selectPage(let i):
            guard (0..<slice.codeSignature.codeDirectory.nCodeSlots).contains(i) else { return }
            state.pageIdx = i

        case .selectSlot(let i):
            guard slice.codeSignature.slots.indices.contains(i) else { return }
            state.slotIdx = i

        case .verifySignature:
            state.pageChecks[state.sliceIdx] = Array(repeating: .pending,
                                                     count: slice.codeSignature.codeDirectory.nCodeSlots)

        case .pageChecked(let sliceIdx, let page, let result):
            guard var checks = state.pageChecks[sliceIdx], checks.indices.contains(page) else { return }
            checks[page] = result
            state.pageChecks[sliceIdx] = checks

        case .pagesChecked(let sliceIdx, let first, let results):
            guard var checks = state.pageChecks[sliceIdx], first >= 0,
                  first + results.count <= checks.count else { return }
            state.pageChecks[sliceIdx] = nil // drop the state's reference so the write below is in place
            checks.replaceSubrange(first..<(first + results.count), with: results)
            state.pageChecks[sliceIdx] = checks
        }
    }

    // MARK: Helpers

    private static func push(_ state: inout ExplorerState) {
        state.back.append(state.location)
        state.forward.removeAll()
    }

    private static func apply(_ loc: NavLocation, to state: inout ExplorerState) {
        state.view = loc.view
        state.sliceIdx = loc.sliceIdx
        state.nodeID = loc.nodeID
        state.fieldIdx = loc.fieldIdx
    }

    /// Whether a node exists in a slice.
    static func exists(_ id: NodeID, in s: Slice) -> Bool {
        switch id {
        case .loadCommand(let i): s.loadCommands.indices.contains(i)
        case .section(let i): s.sections.indices.contains(i)
        case .dyldInfo(let i): s.dyldInfoBlobs.indices.contains(i)
        case .symbol(let i): s.symbols.indices.contains(i)
        case .signatureBlob(let i): s.codeSignature.blobs.indices.contains(i)
        default: true
        }
    }

    /// Number of decoded fields a node shows in the field table.
    static func fieldCount(_ id: NodeID, in s: Slice) -> Int {
        NodeResolver.fields(of: id, in: s).count
    }
}
