import MachOCore

/// What a sidebar node resolves to: its byte range, decoded fields and how to tint it.
public struct NodeDetail: Hashable, Sendable {
    /// Last breadcrumb, e.g. `LC_SEGMENT_64 (__TEXT)`.
    public let title: String
    /// Breadcrumb of the group it lives in (nil for top-level nodes).
    public let groupTitle: String?
    public let tag: RegionKind?
    public let range: Range<Int>
    public let fields: [FieldDescriptor]
    /// Tinted sub-ranges for the hex view.
    public let tints: [Region]
    /// Sections when the node is a segment command.
    public let sections: [Section]
    /// The segment when the node is a segment command.
    public let segment: Segment?
    public let emptyMessage: String?
}

/// `resolveNode(slice, nodeId)` from the design: pure lookup of a node's detail.
public enum NodeResolver {
    public static func fields(of id: NodeID, in s: Slice) -> [FieldDescriptor] {
        resolve(id, in: s).fields
    }

    public static func resolve(_ id: NodeID, in s: Slice) -> NodeDetail {
        let lcRange = MachHeader.size..<(MachHeader.size + s.header.sizeofcmds)
        switch id {
        case .header:
            return NodeDetail(title: "Mach Header", groupTitle: nil, tag: .header, range: 0..<MachHeader.size,
                              fields: s.header.fields,
                              tints: [Region(label: "", range: 0..<MachHeader.size, kind: .textSection)],
                              sections: [], segment: nil, emptyMessage: nil)

        case .loadCommandsGroup:
            return group("Load Commands", tag: .loadCommands, range: lcRange,
                         message: "\(s.loadCommands.count) load commands. Select one to decode its fields.")

        case .loadCommand(let i):
            let c = s.loadCommands[i]
            let seg = c.segmentIndex.map { s.segments[$0] }
            let title = c.detail.map { "\(c.kind.name) (\($0))" } ?? c.kind.name
            var tints = [Region(label: "", range: c.range, kind: .loadCommands)]
            tints += (seg?.sections ?? []).map {
                Region(label: $0.name, range: $0.headerOffset..<($0.headerOffset + Section.headerSize), kind: .textSection)
            }
            return NodeDetail(title: title, groupTitle: "Load Commands", tag: .loadCommands, range: c.range,
                              fields: c.fields, tints: tints, sections: seg?.sections ?? [], segment: seg,
                              emptyMessage: nil)

        case .sectionsGroup:
            let first = s.sections.first
            let range = first.map { $0.headerOffset..<($0.headerOffset + Section.headerSize) } ?? lcRange
            return group("Sections", tag: .textSection, range: range,
                         message: "\(s.sections.count) sections. Select one to decode its section_64 header.")

        case .section(let i):
            let sec = s.sections[i]
            let range = sec.headerOffset..<(sec.headerOffset + Section.headerSize)
            return NodeDetail(title: "\(sec.segmentName),\(sec.name)", groupTitle: "Sections", tag: .textSection,
                              range: range, fields: sec.fields,
                              tints: [Region(label: "", range: range, kind: .textSection)],
                              sections: [], segment: nil, emptyMessage: nil)

        case .dyldInfoGroup:
            let lo = s.dyldInfoBlobs.map(\.offset).min() ?? 0
            let hi = s.dyldInfoBlobs.map { $0.offset + $0.size }.max() ?? 0
            return group("Dynamic Loader Info", tag: .linkedit, range: lo..<hi,
                         message: "Chained fixups, exports trie and function starts in __LINKEDIT.")

        case .dyldInfo(let i):
            let b = s.dyldInfoBlobs[i]
            return blob(b, group: "Dynamic Loader Info")

        case .symbolsGroup:
            let lo = s.symbols.first?.entryOffset ?? 0
            return group("Symbols", tag: .linkedit, range: lo..<(lo + s.symbols.count * Symbol.entrySize),
                         message: "\(s.symbols.count) symbols. Open the Symbols view for the full table.")

        case .symbol(let i):
            let sym = s.symbols[i]
            let range = sym.entryOffset..<(sym.entryOffset + Symbol.entrySize)
            return NodeDetail(title: sym.name, groupTitle: "Symbols", tag: .linkedit, range: range,
                              fields: sym.fields, tints: [Region(label: "", range: range, kind: .loadCommands)],
                              sections: [], segment: nil, emptyMessage: nil)

        case .signatureGroup:
            let sig = s.codeSignature
            let fields = sig.blobs.first?.fields ?? []
            let range = sig.offset..<(sig.offset + sig.size)
            return NodeDetail(title: "Code Signature", groupTitle: nil, tag: .codeSignature, range: range,
                              fields: fields, tints: [Region(label: "", range: range, kind: .loadCommands)],
                              sections: [], segment: nil, emptyMessage: nil)

        case .signatureBlob(let i):
            return blob(s.codeSignature.blobs[i], group: "Code Signature")
        }
    }

    /// The most specific outline node whose bytes contain `offset` (FileLayoutStrip jumps).
    public static func node(atOffset offset: Int, in s: Slice) -> NodeID {
        if offset < MachHeader.size { return .header }
        if let c = s.loadCommands.first(where: { $0.range.contains(offset) }) { return .loadCommand(c.id) }
        if let i = s.sections.firstIndex(where: { $0.fileRange.contains(offset) }) { return .section(i) }
        if let i = s.dyldInfoBlobs.firstIndex(where: { $0.range.contains(offset) }) { return .dyldInfo(i) }
        if let sym = s.symbols.first(where: { ($0.entryOffset..<($0.entryOffset + Symbol.entrySize)).contains(offset) }) {
            return .symbol(sym.id)
        }
        let sig = s.codeSignature
        if (sig.offset..<(sig.offset + sig.size)).contains(offset) { return .signatureGroup }
        if let seg = s.segment(containingFileOffset: offset) { return .loadCommand(seg.loadCommandIndex) }
        return .header
    }

    /// Word used in the strip caption: "contains this <noun> at …".
    public static func noun(for id: NodeID) -> String {
        switch id {
        case .header: "header"
        case .loadCommandsGroup: "command list"
        case .loadCommand: "command"
        case .sectionsGroup, .section: "section header"
        case .dyldInfoGroup, .dyldInfo, .signatureBlob: "blob"
        case .symbolsGroup: "symbol table"
        case .symbol: "symbol"
        case .signatureGroup: "signature"
        }
    }

    private static func group(_ title: String, tag: RegionKind, range: Range<Int>, message: String) -> NodeDetail {
        NodeDetail(title: title, groupTitle: nil, tag: tag, range: range, fields: [],
                   tints: [Region(label: "", range: range, kind: .loadCommands)], sections: [], segment: nil,
                   emptyMessage: message)
    }

    private static func blob(_ b: LinkeditBlob, group: String) -> NodeDetail {
        NodeDetail(title: b.name, groupTitle: group, tag: b.kind, range: b.range, fields: b.fields,
                   tints: [Region(label: "", range: b.range, kind: .loadCommands)], sections: [], segment: nil,
                   emptyMessage: b.fields.isEmpty ? "\(Fmt.grouped(b.size)) B of encoded data. See the hex below." : nil)
    }
}
