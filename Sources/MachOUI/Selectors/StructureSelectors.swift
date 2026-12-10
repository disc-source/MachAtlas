import MachOCore

/// Selectors of the Structure view: `resolveNode`, `selectHexWindow`, `selectField`, `selectProtection`,
/// `selectSummary`, `selectLibraries`.
public enum StructureSelectors {
    public static func screen(_ file: MachOFile, _ state: ExplorerState) -> StructureScreenProps {
        let s = file.slices[state.sliceIdx]
        let node = NodeResolver.resolve(state.nodeID, in: s)
        let field = node.fields.indices.contains(state.fieldIdx) ? node.fields[state.fieldIdx] : nil
        let selection = field?.range ?? node.range.lowerBound..<min(node.range.upperBound, node.range.lowerBound + 1)

        return StructureScreenProps(
            path: pathBar(file, s, node),
            strip: fileStrip(s, nodeID: state.nodeID),
            fields: fieldTable(s, node, selectedIndex: field == nil ? nil : state.fieldIdx),
            sections: sectionTable(node),
            hex: hexWindow(s, node: node, selection: selection),
            field: field.map { fieldInspector(s, $0) },
            protection: node.segment.map { ProtectionProps(maxProt: $0.maxProt, initProt: $0.initProt) },
            summary: summary(s),
            libraries: libraries(s),
            status: status(s, selection: selection, hasField: field != nil))
    }

    static func pathBar(_ file: MachOFile, _ s: Slice, _ node: NodeDetail) -> PathBarProps {
        var crumbs = [Crumb(file.name), Crumb(s.cpu.name)]
        if let g = node.groupTitle { crumbs.append(Crumb(g)) }
        crumbs.append(Crumb(node.title, tag: node.tag, emphasized: true))
        return PathBarProps(crumbs: crumbs,
                            trailing: "\(Fmt.hex(node.range.lowerBound)) · \(Fmt.grouped(node.range.count)) B")
    }

    /// `selectFileStrip(slice, nodeId)`: coarse regions of the whole slice plus the bracket around the
    /// segment that contains the selected node.
    public static func fileStrip(_ s: Slice, nodeID: NodeID) -> FileLayoutStripProps {
        let node = NodeResolver.resolve(nodeID, in: s)
        let seg = s.segment(containingFileOffset: node.range.lowerBound)
        return FileLayoutStripProps(
            regions: stripRegions(s),
            total: s.size,
            focus: seg.map { StripFocus(start: $0.fileOff, end: $0.fileOff + $0.fileSize, label: $0.name) },
            caption: seg.map {
                StripCaption(segment: $0.name, range: Fmt.range($0.fileOff, $0.fileOff + $0.fileSize),
                             noun: NodeResolver.noun(for: nodeID), offset: Fmt.hex(node.range.lowerBound))
            },
            trailing: "\(Fmt.range(0, s.size)) · small regions drawn at 6 px")
    }

    /// Merges the slice's fine regions into the strip's coarse ones and closes gaps, so the strip
    /// covers the file end to end.
    static func stripRegions(_ s: Slice) -> [StripRegion] {
        func coarse(_ r: Region) -> (key: String, label: String, kind: RegionKind, accent: RegionKind?) {
            switch r.kind {
            case .header: return ("header", s.header.structName, .header, nil)
            case .loadCommands: return ("lc", "Load commands", .loadCommands, nil)
            case .textPadding, .zeroFill: return ("pad", "Zero fill", .textPadding, nil)
            case .textSection: return ("text", "__TEXT sections", .textSection, nil)
            case .dataSection, .dataPadding:
                let name = s.segment(containingFileOffset: r.range.lowerBound)?.name ?? "__DATA"
                return ("seg:" + name, name, .dataPadding, .dataSection)
            case .linkedit: return ("linkedit", "__LINKEDIT", .linkedit, nil)
            case .codeSignature: return ("sig", "Code signature", .codeSignature, nil)
            }
        }
        var out: [(key: String, region: StripRegion)] = []
        for r in s.regions.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let c = coarse(r)
            if let last = out.last {
                // Extend the previous region over any unlabelled gap.
                let end = c.key == last.key ? r.range.upperBound : r.range.lowerBound
                out[out.count - 1].region = StripRegion(label: last.region.label, start: last.region.start,
                                                        size: end - last.region.start, kind: last.region.kind,
                                                        accent: last.region.accent)
                if c.key == last.key { continue }
            }
            out.append((c.key, StripRegion(label: c.label, start: r.range.lowerBound, size: r.range.count,
                                           kind: c.kind, accent: c.accent)))
        }
        if let last = out.last, last.region.range.upperBound < s.size {
            out[out.count - 1].region = StripRegion(label: last.region.label, start: last.region.start,
                                                    size: s.size - last.region.start, kind: last.region.kind,
                                                    accent: last.region.accent)
        }
        return out.map(\.region)
    }

    static func fieldTable(_ s: Slice, _ node: NodeDetail, selectedIndex: Int?) -> FieldTableProps {
        FieldTableProps(
            fields: node.fields.map {
                FieldRowProps(offset: Fmt.hex($0.offset), data: rawData($0, in: s), name: $0.name, value: $0.display)
            },
            selectedIndex: selectedIndex,
            emptyMessage: node.emptyMessage)
    }

    /// The Data column: the integer as stored, or grouped raw bytes for character arrays.
    static func rawData(_ f: FieldDescriptor, in s: Slice) -> String {
        let bytes = Array(s.bytes[f.range])
        if f.isCharArray {
            let shown = bytes.prefix(8)
            let groups = stride(from: 0, to: shown.count, by: 4).map { i in
                shown[i..<min(i + 4, shown.count)].map { Fmt.hexPadded($0, 2) }.joined()
            }
            return groups.joined(separator: " ") + (bytes.count > 8 ? " …" : "")
        }
        let ordered = f.bigEndian ? bytes : bytes.reversed()
        return ordered.map { Fmt.hexPadded($0, 2) }.joined()
    }

    static func sectionTable(_ node: NodeDetail) -> SectionTableProps? {
        guard !node.sections.isEmpty else { return nil }
        return SectionTableProps(
            subtitle: "\(node.sections.count) × section_64",
            sections: node.sections.map {
                SectionRowProps(name: $0.name, address: Fmt.hex($0.address), size: Fmt.hex($0.size),
                                offset: Fmt.hex($0.offset), kind: $0.typeDescription)
            })
    }

    /// `selectHexWindow`: seven rows around the selection, clamped to the node's first row.
    public static func hexWindow(_ s: Slice, node: NodeDetail, selection: Range<Int>, rows rowCount: Int = 7)
        -> HexViewProps {
        let nodeStart = node.range.lowerBound & ~0xF
        let selStart = selection.lowerBound & ~0xF
        let lastRow = max(0, (s.size - 1) & ~0xF)
        let base = min(max(nodeStart, selStart - 32), max(0, lastRow - (rowCount - 1) * 16))
        var rows: [HexRowProps] = []
        for r in 0..<rowCount {
            let rowStart = base + r * 16
            guard rowStart < s.size else { break }
            let bytes: [HexByte] = (0..<16).map { c in
                let addr = rowStart + c
                guard addr < s.size else { return HexByte(hex: "  ", ascii: " ", style: .plain) }
                let v = s.bytes[addr]
                let style: HexByteStyle
                if selection.contains(addr) {
                    style = .selected
                } else if let tint = node.tints.last(where: { $0.range.contains(addr) }) {
                    style = .tinted(tint.kind)
                } else {
                    style = v == 0 ? .zero : .plain
                }
                let ascii = (0x20..<0x7F).contains(v) ? String(UnicodeScalar(v)) : "."
                return HexByte(hex: Fmt.hexPadded(v, 2), ascii: ascii, style: style)
            }
            rows.append(HexRowProps(id: rowStart, offset: Fmt.hexPadded(rowStart, 8), bytes: bytes))
        }
        let end = min(s.size, base + rowCount * 16) - 1
        return HexViewProps(subtitle: "\(Fmt.range(base, end)) · little-endian", rows: rows)
    }

    /// `selectField`.
    static func fieldInspector(_ s: Slice, _ f: FieldDescriptor) -> FieldInspectorProps {
        FieldInspectorProps(
            name: f.name, ctype: f.ctype,
            range: "\(Fmt.range(f.offset, f.offset + f.size - 1)) (\(f.size) B)",
            vmAddress: s.vmAddress(forFileOffset: f.offset).map(Fmt.hex) ?? "—",
            value: f.display)
    }

    /// `selectSummary`.
    static func summary(_ s: Slice) -> KeyValueGroupProps {
        let h = s.header
        return KeyValueGroupProps(title: "Slice", rows: [
            KeyValue("Magic", h.magicName),
            KeyValue("CPU", "\(s.cpu.name.uppercased()) · \(h.cpuSubtypeName)"),
            KeyValue("File Type", h.fileType),
            KeyValue("Commands", "\(h.ncmds) · \(Fmt.grouped(h.sizeofcmds)) B"),
            KeyValue("Entry Point", Fmt.hex(s.entryPoint)),
            KeyValue("Platform", s.platform, mono: false),
            KeyValue("Flags", h.flags.joined(separator: " "), small: true)
        ])
    }

    /// `selectLibraries`.
    static func libraries(_ s: Slice) -> KeyValueGroupProps {
        KeyValueGroupProps(title: "Libraries",
                           rows: s.dylibs.map { KeyValue($0.shortName, $0.currentVersion) } + [KeyValue("Loader", s.dylinker)],
                           isLast: true)
    }

    static func status(_ s: Slice, selection: Range<Int>, hasField: Bool) -> StatusBarProps {
        let seg = s.segment(containingFileOffset: selection.lowerBound)
        let va = s.vmAddress(forFileOffset: selection.lowerBound).map(Fmt.hex) ?? "—"
        return StatusBarProps(
            items: [StatusItem("Offset \(Fmt.hex(selection.lowerBound))"), StatusItem("VA \(va)"),
                    StatusItem(hasField ? "\(selection.count) B selected" : "No field selected", mono: false)],
            trailing: seg.map { "\($0.name) · \($0.initProt.shortString)" } ?? "")
    }
}
