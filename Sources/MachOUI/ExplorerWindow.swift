import MachOCore
import SwiftUI

/// The only stateful view. It owns the store, runs the selectors and passes props down; every
/// component below it is a pure function of its props. Events come back as callbacks that are
/// mapped onto `ExplorerAction`s and dispatched.
public struct ExplorerWindow: View {
    @State private var store: ExplorerStore

    public init(store: ExplorerStore) {
        _store = State(initialValue: store)
    }

    public var body: some View {
        let file = store.file
        let state = store.state
        let send = Send<ExplorerAction> { store.send($0) }

        HStack(spacing: 0) {
            if state.sidebarOpen {
                Sidebar(props: ChromeSelectors.sidebar(file, state),
                        onSelectSlice: send.map { .selectSlice($0) },
                        onSelectNode: send.map { .selectNode($0) },
                        onToggle: send.map { .toggle($0) },
                        onHide: send.map { .toggleSidebar })
                    .equatable()
                    .frame(width: Theme.Metric.sidebarWidth)
            }
            VStack(spacing: 0) {
                Toolbar(props: ChromeSelectors.toolbar(file, state), send: send.map(Self.toolbarAction))
                    .equatable()
                content(file, state, send)
            }
        }
        .background(Theme.content)
        .ignoresSafeArea()
        .frame(minWidth: 980, minHeight: 600)
    }

    /// Runs the selectors for the active view and lays out main + inspector + status bar.
    @ViewBuilder
    private func content(_ file: MachOFile, _ state: ExplorerState, _ send: Send<ExplorerAction>) -> some View {
        if let message = ChromeSelectors.unavailableMessage(file, state) {
            frame(status: StatusBarProps(items: [StatusItem(file.slices[state.sliceIdx].cpu.name)],
                                         trailing: state.view.title),
                  inspectorOpen: false) {
                EmptyMessage(message)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } inspector: {
                EmptyView()
            }
        } else {
            screen(file, state, send)
        }
    }

    @ViewBuilder
    private func screen(_ file: MachOFile, _ state: ExplorerState, _ send: Send<ExplorerAction>) -> some View {
        switch state.view {
        case .structure:
            let props = StructureSelectors.screen(file, state)
            frame(status: props.status, inspectorOpen: state.inspectorOpen) {
                StructureScreen(props: props, send: send.map(Self.structureAction)).equatable()
            } inspector: {
                StructureInspector(props: props).equatable()
            }
        case .layout:
            let slice = file.slices[state.sliceIdx]
            let map = store.cache.memo(ByteMapKey(slice: state.sliceIdx, cellSize: state.cellSize, seg: state.segIdx)) {
                LayoutSelectors.byteMap(slice, cellSize: state.cellSize, focus: state.segIdx)
            }
            let props = LayoutSelectors.screen(file, state, byteMap: map)
            frame(status: props.status, inspectorOpen: state.inspectorOpen) {
                LayoutScreen(props: props, send: send.map(Self.layoutAction)).equatable()
            } inspector: {
                LayoutInspector(props: props).equatable()
            }
        case .symbols:
            let props = SymbolSelectors.screen(file, state)
            frame(status: props.status, inspectorOpen: state.inspectorOpen) {
                SymbolsScreen(props: props, send: send.map(Self.symbolsAction)).equatable()
            } inspector: {
                SymbolsInspector(props: props).equatable()
            }
        case .signature:
            let props = SignatureSelectors.screen(file, state)
            frame(status: props.status, inspectorOpen: state.inspectorOpen) {
                SignatureScreen(props: props, send: send.map(Self.signatureAction)).equatable()
            } inspector: {
                SignatureInspector(props: props).equatable()
            }
        }
    }

    private func frame<Main: View, Inspector: View>(status: StatusBarProps, inspectorOpen: Bool,
                                                    @ViewBuilder main: () -> Main,
                                                    @ViewBuilder inspector: () -> Inspector) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                main()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(Theme.content)
                if inspectorOpen {
                    // Content is pinned to the column's width: wider content (a deep exports trie)
                    // otherwise widened the scroll content, which centred it over the main view.
                    ScrollView(.vertical) { inspector().frame(width: Theme.Metric.inspectorWidth) }
                        .frame(width: Theme.Metric.inspectorWidth)
                        .clipped()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(Theme.inspector)
                        .overlay(alignment: .leading) { Theme.separator.frame(width: 1) }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Inspector")
                }
            }
            StatusBar(props: status).equatable()
        }
    }

    // MARK: Event → action mapping

    private static func toolbarAction(_ e: ToolbarEvent) -> ExplorerAction {
        switch e {
        case .back: .back
        case .forward: .forward
        case .view(let v): .setView(v)
        case .query(let q): .setQuery(q)
        case .toggleInspector: .toggleInspector
        case .showSidebar: .toggleSidebar
        }
    }

    private static func structureAction(_ e: StructureEvent) -> ExplorerAction {
        switch e {
        case .selectField(let i): .selectField(i)
        case .selectOffset(let o): .selectOffset(o)
        }
    }

    private static func layoutAction(_ e: LayoutEvent) -> ExplorerAction {
        switch e {
        case .selectSegment(let i): .selectSegment(i)
        case .selectCell(let o): .selectCell(offset: o)
        case .cellSize(let c): .setCellSize(c)
        }
    }

    private static func signatureAction(_ e: SignatureEvent) -> ExplorerAction {
        switch e {
        case .selectPage(let i): .selectPage(i)
        case .selectSlot(let i): .selectSlot(i)
        case .verify: .verifySignature
        }
    }

    private static func symbolsAction(_ e: SymbolsEvent) -> ExplorerAction {
        switch e {
        case .filter(let f): .setSymbolFilter(f)
        case .selectSymbol(let i): .selectSymbol(i)
        case .toggleLibrary(let p): .toggleLibrary(p)
        case .detail(let pane): .setSymbolDetail(pane)
        case .split(let f): .setSymbolSplit(f)
        }
    }
}

/// Memo key of the byte-map selector.
struct ByteMapKey: Hashable {
    let slice: Int
    let cellSize: CellSize
    let seg: Int
}

#if DEBUG
struct Explorerwindow_Previews: PreviewProvider {
    static var previews: some View {
        ExplorerWindow(store: ExplorerStore(file: SampleHello.file))
            .frame(width: 1280, height: 832)
    }
}
#endif
