import MachOCore

/// `selectChrome(file, ui)`: sidebar and toolbar props shared by every view.
public enum ChromeSelectors {
    public static func sidebar(_ file: MachOFile, _ state: ExplorerState) -> SidebarProps {
        let s = file.slices[state.sliceIdx]
        let slices = file.slices.enumerated().map { i, slice in
            SliceRowProps(id: i, arch: slice.cpu.name, offset: Fmt.hex(slice.fileOffset), selected: i == state.sliceIdx)
        }
        return SidebarProps(slices: slices, outlineTitle: s.cpu.name,
                            rows: outline(s, expanded: state.expanded, selected: selectedNode(file, state),
                                          query: state.query))
    }

    /// The node the sidebar highlights for the current view.
    public static func selectedNode(_ file: MachOFile, _ state: ExplorerState) -> NodeID {
        let s = file.slices[state.sliceIdx]
        switch state.view {
        case .structure: return state.nodeID
        case .layout: return .loadCommand(s.segments[state.segIdx].loadCommandIndex)
        case .symbols: return .symbolsGroup
        case .signature: return .signatureGroup
        }
    }

    /// Flattens the slice into outline rows, honouring expansion and the search query.
    static func outline(_ s: Slice, expanded: Set<NodeID>, selected: NodeID, query: String) -> [OutlineRowProps] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        func matches(_ text: String?) -> Bool { q.isEmpty || (text?.lowercased().contains(q) ?? false) }

        typealias Child = (id: NodeID, label: String, detail: String?)
        struct Group {
            let id: NodeID
            let label: String
            let tag: RegionKind
            let detail: String?
            let detailMono: Bool
            let children: [Child]
            let childrenMono: Bool
        }

        let groups: [Group] = [
            Group(id: .header, label: "Mach Header", tag: .header, detail: "\(MachHeader.size) B", detailMono: false,
                  children: [], childrenMono: false),
            Group(id: .loadCommandsGroup, label: "Load Commands", tag: .loadCommands,
                  detail: "\(s.loadCommands.count)", detailMono: false,
                  children: s.loadCommands.map { (.loadCommand($0.id), $0.kind.name, $0.detail) }, childrenMono: true),
            Group(id: .sectionsGroup, label: "Sections", tag: .textSection, detail: "\(s.sections.count)",
                  detailMono: false,
                  children: s.sections.enumerated().map { (.section($0), $1.name, $1.segmentName) }, childrenMono: true),
            Group(id: .dyldInfoGroup, label: "Dynamic Loader Info", tag: .linkedit, detail: nil, detailMono: false,
                  children: s.dyldInfoBlobs.enumerated().map { (.dyldInfo($0), $1.name, Fmt.size($1.size)) },
                  childrenMono: false),
            Group(id: .symbolsGroup, label: "Symbols", tag: .linkedit, detail: "\(s.symbols.count)", detailMono: false,
                  children: s.symbols.map { (.symbol($0.id), $0.name, nil) }, childrenMono: true),
            Group(id: .signatureGroup, label: "Code Signature", tag: .codeSignature, detail: s.codeSignature.kind,
                  detailMono: false,
                  children: s.codeSignature.blobs.enumerated().map { (.signatureBlob($0), $1.name, Fmt.size($1.size)) },
                  childrenMono: false)
        ]

        var rows: [OutlineRowProps] = []
        for g in groups {
            let groupMatches = matches(g.label)
            let kids = g.children.filter { groupMatches || matches($0.label) || matches($0.detail) }
            guard groupMatches || !kids.isEmpty else { continue }
            let isOpen = !g.children.isEmpty && (expanded.contains(g.id) || !q.isEmpty)
            rows.append(OutlineRowProps(
                id: g.id, label: g.label, detail: g.detail, detailMono: g.detailMono, tag: g.tag, depth: 0,
                disclosure: g.children.isEmpty ? .none : (isOpen ? .expanded : .collapsed),
                selected: g.id == selected))
            guard isOpen else { continue }
            for c in kids {
                rows.append(OutlineRowProps(id: c.id, label: c.label, labelMono: g.childrenMono, detail: c.detail,
                                            detailMono: true, depth: 1, selected: c.id == selected))
            }
        }
        return rows
    }

    /// `selectToolbar(file, ui)`.
    public static func toolbar(_ file: MachOFile, _ state: ExplorerState) -> ToolbarProps {
        let s = file.slices[state.sliceIdx]
        let kind = file.isUniversal ? "Universal" : "Mach-O"
        return ToolbarProps(title: file.name,
                            subtitle: "\(kind) · \(s.cpu.name) · \(Fmt.grouped(s.size)) bytes",
                            view: state.view, canBack: !state.back.isEmpty, canForward: !state.forward.isEmpty,
                            query: state.query, inspectorOpen: state.inspectorOpen, sidebarOpen: state.sidebarOpen)
    }
}
