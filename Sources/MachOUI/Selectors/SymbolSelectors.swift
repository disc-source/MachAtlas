import MachOCore

/// Selectors of the Symbols view: `selectSymbols`, `selectStringPool`, `selectImports`, `selectFixupChains`,
/// `selectSymbolDetail`, `selectExportTrie`.
public enum SymbolSelectors {
    public static func screen(_ file: MachOFile, _ state: ExplorerState) -> SymbolsScreenProps {
        let s = file.slices[state.sliceIdx]
        let symIdx = min(state.symIdx, s.symbols.count - 1)
        let sym = s.symbols[symIdx]
        let table = symbols(s, filter: state.symbolFilter, query: state.query, selected: symIdx)
        return SymbolsScreenProps(
            filter: SymbolFilterProps(value: state.symbolFilter, counts: counts(s)),
            table: table,
            strings: stringPool(s, selected: sym),
            imports: imports(s, expanded: state.expandedLibraries, selected: sym),
            fixups: fixups(s, selected: sym),
            detail: state.symbolDetail,
            detailTabs: detailTabs(s),
            split: state.symbolSplit,
            inspector: inspector(s, sym),
            references: ReferenceListProps(refs: references(s, sym)),
            trie: ExportTrieProps(rows: trieRows(s.exportsTrie, highlight: sym.name)),
            status: StatusBarProps(items: [StatusItem(sym.name), StatusItem(Fmt.hex(sym.nValue)),
                                           StatusItem("\(table.rows.count) of \(s.symbols.count) symbols", mono: false)],
                                   trailing: "Symbols"))
    }

    static func counts(_ s: Slice) -> [SymbolVisibilityFilter: Int] {
        Dictionary(uniqueKeysWithValues: SymbolVisibilityFilter.allCases.map { f in
            (f, s.symbols.filter { f.includes($0.visibility) }.count)
        })
    }

    static func sectionName(_ s: Slice, _ sym: Symbol) -> (short: String, full: String) {
        guard sym.nSect > 0, s.sections.indices.contains(Int(sym.nSect) - 1) else { return ("NO_SECT", "NO_SECT") }
        let sec = s.sections[Int(sym.nSect) - 1]
        return ("\(sym.nSect) · \(sec.name)", "\(sym.nSect) (\(sec.segmentName),\(sec.name))")
    }

    /// `selectSymbols(slice, filter, query)`.
    static func symbols(_ s: Slice, filter: SymbolVisibilityFilter, query: String, selected: Int) -> SymbolTableProps {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let shown = s.symbols.filter { filter.includes($0.visibility) && (q.isEmpty || $0.name.lowercased().contains(q)) }
        let symoff = s.symbols.first?.entryOffset ?? 0
        return SymbolTableProps(
            caption: "nlist_64 @ \(Fmt.hex(symoff)) · \(s.symbols.count) entries",
            rows: shown.map {
                SymbolRowProps(index: $0.id, name: $0.name, type: $0.typeDescription, section: sectionName(s, $0).short,
                               value: Fmt.hex($0.nValue), strx: "+\($0.nStrx)")
            },
            selectedIndex: shown.contains { $0.id == selected } ? selected : nil)
    }

    /// `selectStringPool(slice, symIdx)`.
    static func stringPool(_ s: Slice, selected: Symbol) -> StringPoolProps {
        StringPoolProps(
            subtitle: "\(Fmt.hex(s.stringTable.offset)) · \(s.stringTable.size) B",
            entries: s.stringTable.entries.map {
                StringChipProps(offset: "+\($0.offset)", text: $0.text,
                                active: !$0.isPadding && $0.offset == selected.nStrx && $0.offset != 0,
                                padding: $0.isPadding || $0.offset == 0)
            })
    }

    /// GOT and stub addresses of the n-th imported symbol.
    static func bindingAddresses(_ s: Slice, importIndex i: Int) -> (got: UInt64?, stub: UInt64?) {
        let got = s.sections.first { $0.name == "__got" }
        let stubs = s.sections.first { $0.name == "__stubs" }
        let stubSize = stubs.flatMap { sec in sec.fields.first { $0.name == "Reserved 2" }.flatMap { Int($0.display) } } ?? 0
        return (got.map { $0.address + UInt64(8 * i) }, stubs.map { $0.address + UInt64(stubSize * i) })
    }

    /// `selectImports(slice)`.
    static func imports(_ s: Slice, expanded: Set<String>, selected: Symbol? = nil) -> ImportsOutlineProps {
        let imported = s.symbols.filter { $0.visibility == .imported }
        let libs = s.dylibs.map { lib -> ImportLibraryProps in
            let syms = imported.enumerated().filter { $0.element.libraryOrdinal == lib.ordinal }.map { i, sym in
                let addr = bindingAddresses(s, importIndex: i)
                return ImportedSymbolProps(name: sym.name, got: "__got \(addr.got.map(Fmt.hex) ?? "—")",
                                           stub: "__stubs \(addr.stub.map(Fmt.hex) ?? "—")",
                                           selected: sym.id == selected?.id)
            }
            return ImportLibraryProps(
                path: lib.path,
                meta: "ordinal \(lib.ordinal) · \(lib.currentVersion) · compat \(lib.compatibilityVersion)",
                expanded: expanded.contains(lib.path), symbols: syms)
        }
        let libWord = s.dylibs.count == 1 ? "library" : "libraries"
        let symWord = imported.count == 1 ? "symbol" : "symbols"
        return ImportsOutlineProps(subtitle: "\(s.dylibs.count) \(libWord) · \(imported.count) \(symWord)",
                                   libraries: libs)
    }

    /// `selectFixupChains(slice)`.
    /// Fixups that bind `selected` are marked, and the subtitle counts them.
    static func fixups(_ s: Slice, selected: Symbol? = nil) -> FixupChainProps {
        let f = s.chainedFixups
        let target = selected.flatMap { $0.visibility == .imported ? $0.name : nil }
        var binds = 0
        let pages = f.pages.flatMap { page in
            page.entries.map { e -> FixupPageProps in
                let hit = target != nil && e.bindName == target
                if hit { binds += 1 }
                return FixupPageProps(page: "\(page.segment) · page \(page.page)", format: page.pointerFormat,
                                      address: Fmt.hex(e.address), raw: "raw 0x" + Fmt.hexPadded(e.raw, 16),
                                      description: e.description, selected: hit)
            }
        }
        var subtitle = "\(Fmt.hex(f.offset)) · \(f.size) B · version \(f.version)"
        if binds > 0 { subtitle += " · \(binds) \(binds == 1 ? "binds" : "bind") the selected symbol" }
        return FixupChainProps(subtitle: subtitle, pages: pages)
    }

    /// The detail tabs, each with how many entries it lists.
    static func detailTabs(_ s: Slice) -> [SegmentOption<SymbolDetailPane>] {
        let counts: [SymbolDetailPane: Int] = [
            .strings: s.stringTable.entries.count,
            .imports: s.symbols.filter { $0.visibility == .imported }.count,
            .fixups: s.chainedFixups.pages.reduce(0) { $0 + $1.entries.count }
        ]
        return SymbolDetailPane.allCases.map { SegmentOption($0, "\($0.title) \(Fmt.grouped(counts[$0] ?? 0))") }
    }

    /// `selectSymbolDetail` (inspector half).
    static func inspector(_ s: Slice, _ sym: Symbol) -> SymbolInspectorProps {
        let desc = sym.fields.first { $0.name == "Description" }?.display ?? Fmt.hex(sym.nDesc)
        let lib = sym.libraryOrdinal.flatMap { o in s.dylibs.first { $0.ordinal == o }?.shortName } ?? "—"
        return SymbolInspectorProps(name: sym.name, rows: [
            KeyValue("n_type", sym.typeDescription),
            KeyValue("n_sect", sectionName(s, sym).full),
            KeyValue("n_desc", desc),
            KeyValue("n_value", Fmt.hex(sym.nValue)),
            KeyValue("n_strx", "\(sym.nStrx)"),
            KeyValue("Library", lib)
        ])
    }

    /// `selectSymbolDetail` (references half): cross-references derived from the model.
    static func references(_ s: Slice, _ sym: Symbol) -> [String] {
        var refs: [String] = []
        if sym.visibility == .imported {
            let i = s.symbols.filter { $0.visibility == .imported }.firstIndex { $0.id == sym.id } ?? 0
            let addr = bindingAddresses(s, importIndex: i)
            if let got = addr.got { refs.append("__got[\(i)] @ \(Fmt.hex(got)), chained bind") }
            if let stub = addr.stub { refs.append("__stubs[\(i)] @ \(Fmt.hex(stub))") }
            let ind = s.indirectSymbols.enumerated().filter { $0.element == sym.id }.map { "#\($0.offset)" }
            if !ind.isEmpty { refs.append("Indirect symbols \(ind.joined(separator: " and "))") }
            return refs
        }
        let textBase = s.segments.first { $0.name == "__TEXT" }?.vmAddr ?? 0
        if sym.nValue == s.entryPoint { refs.append("LC_MAIN entryoff \(Fmt.hex(sym.nValue - textBase))") }
        if let off = trieOffset(s.exportsTrie, name: sym.name) {
            refs.append("Exports trie: \"\(sym.name)\" → +\(Fmt.hex(off))")
        }
        if sym.nValue == s.entryPoint { refs.append("Function starts: first entry") }
        if sym.nValue == textBase { refs.append("Used by dyld as the image base") }
        return refs.isEmpty ? ["No references"] : refs
    }

    static func trieOffset(_ node: ExportTrieNode, name: String, prefix: String = "") -> UInt64? {
        let full = prefix + node.edge
        if full == name, let off = node.terminalOffset { return off }
        for child in node.children where name.hasPrefix(full + child.edge) || (full + child.edge).hasPrefix(name) {
            if let off = trieOffset(child, name: name, prefix: full) { return off }
        }
        return nil
    }

    /// `selectExportTrie(slice, symIdx)`: flattened rows with the terminal for `highlight` marked.
    static func trieRows(_ root: ExportTrieNode, highlight: String) -> [TrieRowProps] {
        var rows = [TrieRowProps(label: "root", detail: nil, depth: 0, highlighted: false, isRoot: true)]
        func walk(_ node: ExportTrieNode, prefix: String, depth: Int) {
            for child in node.children {
                let full = prefix + child.edge
                let detail = child.terminalOffset.map { "+\(Fmt.hex($0))" } ?? "non-terminal"
                rows.append(TrieRowProps(label: "\"\(child.edge)\"", detail: detail, depth: depth,
                                         highlighted: child.terminalOffset != nil && full == highlight))
                walk(child, prefix: full, depth: depth + 1)
            }
        }
        walk(root, prefix: "", depth: 1)
        return rows
    }
}
