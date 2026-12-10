import Foundation
import MachOCore
import MachOParser

/// Maps one image's `__LINKEDIT` tables and code signature onto the explorer's models. Every table
/// that fails to decode leaves an empty model and a warning instead of failing the whole file.
struct TableMapper {
    let image: MachOImage
    let limits: MachOFileMapper.Limits

    // MARK: - Symbols

    func symbols(_ warnings: inout [String]) -> [MachOCore.Symbol] {
        let table = image.symbolTable()
        if let error = table.error { warnings.append("symbol table: \(error)") }
        let twoLevel = image.header.flags & HeaderFlag.twoLevel != 0
        return table.elements.map { sym in
            let fields = (try? sym.raw.fields(in: image.reader)) ?? []
            let structName = sym.raw.value.layout.structName
            let isImport = sym.kind == .undefined && sym.isExternal
            let ordinal = isImport && twoLevel ? sym.libraryOrdinal : nil
            var descriptors = FieldFormatter.descriptors(fields, struct: structName)
            if let i = descriptors.firstIndex(where: { $0.name == "Description" }) {
                let d = descriptors[i]
                descriptors[i] = FieldDescriptor(offset: d.offset, size: d.size, ctype: d.ctype, name: d.name,
                                                 display: descDisplay(sym, ordinal: ordinal))
            }
            return MachOCore.Symbol(
                id: sym.index, name: sym.name, nType: sym.type, nSect: sym.sectionOrdinal, nDesc: sym.desc,
                nValue: sym.value, nStrx: Int(sym.stringIndex), visibility: visibility(sym),
                libraryOrdinal: ordinal, entryOffset: sym.span.offset, entrySize: sym.span.size, fields: descriptors)
        }
    }

    private func visibility(_ sym: MachOParser.Symbol) -> SymbolVisibility {
        if sym.isDebug || !sym.isExternal { return .local }
        if sym.kind == .undefined { return .imported }
        return sym.isPrivateExternal ? .local : .exported
    }

    /// `0x0100 (ordinal 1)` for imports, `REFERENCED_DYNAMICALLY | WEAK_DEF` style flags otherwise.
    private func descDisplay(_ sym: MachOParser.Symbol, ordinal: Int?) -> String {
        let hex = "0x" + Fmt.hexPadded(sym.desc, 4)
        if let ordinal { return "\(hex) (ordinal \(ordinal))" }
        guard !sym.isDebug else { return hex }
        let names = FieldFormatter.flagNames(UInt32(sym.desc), [
            (0x8, "ARM_THUMB_DEF"), (0x10, "REFERENCED_DYNAMICALLY"), (0x20, "NO_DEAD_STRIP"),
            (0x40, "WEAK_REF"), (0x80, "WEAK_DEF")
        ])
        return names.isEmpty ? hex : names.joined(separator: " | ")
    }

    func stringTable(_ warnings: inout [String]) -> StringTable {
        guard let st = image.symtabCommand, st.strsize > 0 else { return StringTable(offset: 0, size: 0, entries: []) }
        let offset = Int(st.stroff)
        let size = Int(st.strsize)
        guard let data = try? image.reader.data(offset, size) else {
            warnings.append("string table at \(Fmt.hex(offset)) lies outside the image")
            return StringTable(offset: offset, size: size, entries: [])
        }
        let bytes = [UInt8](data)
        var entries: [StringTableEntry] = []
        var i = 0
        while i < bytes.count {
            // A run of NULs after the first string is padding.
            if bytes[i] == 0, i > 0 {
                var j = i
                while j < bytes.count, bytes[j] == 0 { j += 1 }
                if j == bytes.count {
                    entries.append(StringTableEntry(offset: i, text: "padding ×\(j - i)", isPadding: true))
                    break
                }
                if j - i > 1 { entries.append(StringTableEntry(offset: i, text: "padding ×\(j - i)", isPadding: true)) }
                i = j
                if i >= bytes.count { break }
            }
            let end = bytes[i...].firstIndex(of: 0) ?? bytes.count
            entries.append(StringTableEntry(offset: i, text: String(decoding: bytes[i..<end], as: UTF8.self) + "\\0"))
            i = end + 1
            if entries.count >= limits.stringTableEntries, i < bytes.count {
                entries.append(StringTableEntry(offset: i, text: "… \(Fmt.grouped(bytes.count - i)) more bytes", isPadding: true))
                warnings.append("string table: showing the first \(Fmt.grouped(limits.stringTableEntries)) strings")
                break
            }
        }
        return StringTable(offset: offset, size: size, entries: entries)
    }

    func indirectSymbols(_ warnings: inout [String]) -> [Int] {
        let table = image.indirectSymbolTable()
        if let error = table.error { warnings.append("indirect symbol table: \(error)") }
        return table.elements.map { Int($0.value) }
    }

    // MARK: - __LINKEDIT blobs

    /// The dyld tables in `__LINKEDIT` (chained fixups, exports, function starts, opcodes, …): every
    /// region a load command points at except the symbol tables and the code signature, which have
    /// their own outline groups.
    func dyldInfoBlobs() -> [LinkeditBlob] {
        image.linkeditRegions().compactMap { r -> LinkeditBlob? in
            guard r.kind == .data, let index = r.commandIndex, image.loadCommands.indices.contains(index) else { return nil }
            let command = image.loadCommands[index].value
            switch command.payload {
            case .symtab, .dysymtab: return nil
            default: break
            }
            if command.cmd == LC.codeSignature { return nil }
            var fields: [FieldDescriptor] = []
            if command.cmd == LC.dyldChainedFixups,
               let raw = try? Raw.DyldChainedFixupsHeader.layout.decode(from: image.reader, at: r.span.offset) {
                fields = FieldFormatter.descriptors(raw, struct: Raw.DyldChainedFixupsHeader.layout.structName)
            }
            return LinkeditBlob(name: r.name, offset: r.span.offset, size: r.span.size, kind: .linkedit, fields: fields)
        }
    }

    // MARK: - Chained fixups

    func chainedFixups(_ warnings: inout [String]) -> MachOCore.ChainedFixups {
        guard let cmd = image.linkeditData(LC.dyldChainedFixups) else {
            return MachOCore.ChainedFixups(offset: 0, size: 0, version: 0, pages: [])
        }
        let fixups: MachOParser.ChainedFixups
        do {
            guard let parsed = try image.chainedFixups() else {
                return MachOCore.ChainedFixups(offset: Int(cmd.dataoff), size: Int(cmd.datasize), version: 0, pages: [])
            }
            fixups = parsed
        } catch {
            warnings.append("chained fixups: \(error)")
            return MachOCore.ChainedFixups(offset: Int(cmd.dataoff), size: Int(cmd.datasize), version: 0, pages: [])
        }
        warnings += fixups.problems.map { "chained fixups: \($0)" }

        let resolver = PointerResolver(image: image)
        var pages: [ChainedFixupPage] = []
        var total = 0
        outer: for seg in fixups.segments {
            let name = image.segments.indices.contains(seg.segmentIndex) ? image.segments[seg.segmentIndex].value.name : "segment \(seg.segmentIndex)"
            let format = MachOParser.ChainedFixups.SegmentStarts.pointerFormatName(seg.pointerFormat)
            for page in 0..<seg.pageStarts.count {
                let locations = image.chainedFixupLocations(seg, page: page, resolver: resolver)
                guard !locations.isEmpty else { continue }
                let room = limits.fixupEntries - total
                let shown = locations.prefix(room)
                pages.append(ChainedFixupPage(segment: name, page: page, pointerFormat: format, entries: shown.map {
                    ChainedFixupEntry(address: $0.address, raw: $0.rawValue, description: describe($0),
                                      bindName: bindName($0))
                }))
                total += shown.count
                if total >= limits.fixupEntries {
                    warnings.append("chained fixups: showing the first \(Fmt.grouped(limits.fixupEntries)) fixups")
                    break outer
                }
            }
        }
        return MachOCore.ChainedFixups(offset: Int(cmd.dataoff), size: Int(cmd.datasize),
                                       version: Int(fixups.version), pages: pages)
    }

    /// `bind · ordinal 0 → _printf · next 0 (end)` / `rebase → 0x100003F58 · next 2`.
    private func describe(_ location: ChainedFixupLocation) -> String {
        let next = location.pointer.next
        let tail = next == 0 ? "next 0 (end)" : "next \(next)"
        let auth = location.isAuthenticated ? "auth " : ""
        switch location.target {
        case let .bind(name)?:
            return "\(auth)bind · ordinal \(ordinal(location.pointer)) → \(name) · \(tail)"
        case let .address(address)?:
            return "\(auth)rebase → \(Fmt.hex(address)) · \(tail)"
        case nil:
            return location.isBind ? "\(auth)bind · ordinal \(ordinal(location.pointer)) (out of range) · \(tail)"
                : "raw · \(tail)"
        }
    }

    private func bindName(_ location: ChainedFixupLocation) -> String? {
        if case let .bind(name)? = location.target { return name }
        return nil
    }

    private func ordinal(_ p: Raw.DyldChainedPtr) -> UInt32 {
        switch p {
        case let .ptr64Bind(b): b.ordinal
        case let .arm64eBind(b): UInt32(b.ordinal)
        case let .arm64eAuthBind(b): UInt32(b.ordinal)
        case let .arm64eBind24(b): b.ordinal
        case let .arm64eAuthBind24(b): b.ordinal
        case let .ptr32Bind(b): b.ordinal
        default: 0
        }
    }

    // MARK: - Exports trie

    /// Rebuilds the trie as a tree. Uses `MachOWalker`'s export scope: the trie is the one table the
    /// parser only exposes as a stream of nodes.
    func exportsTrie(_ warnings: inout [String]) -> MachOCore.ExportTrieNode {
        struct Collector: MachOVisitor {
            var nodes: [String: MachOParser.ExportTrieNode] = [:]
            var error: MachOError?
            mutating func visitExportTrieNode(_ node: MachOParser.ExportTrieNode, context: MachOContext) -> WalkControl {
                if nodes[node.prefix] == nil { nodes[node.prefix] = node }
                return .continue
            }
            mutating func visitError(_ error: MachOError, during scope: WalkScope, context: MachOContext) {
                self.error = error
            }
        }
        var collector = Collector()
        MachOWalker.walk(image, scope: .exports, visitor: &collector)
        if let error = collector.error { warnings.append("exports trie: \(error)") }

        var budget = 100_000
        func build(_ prefix: String, edge: String, depth: Int) -> MachOCore.ExportTrieNode {
            guard let node = collector.nodes[prefix] else { return MachOCore.ExportTrieNode(edge: edge) }
            budget -= 1
            let children = depth > 256 || budget <= 0 ? [] : node.edgeLabels.map { label in
                build(prefix + label, edge: label, depth: depth + 1)
            }
            return MachOCore.ExportTrieNode(edge: edge, terminalOffset: node.terminal?.offset, children: children)
        }
        return build("", edge: "", depth: 0)
    }

    // MARK: - Code signature

    func codeSignature(_ warnings: inout [String]) -> MachOCore.CodeSignature {
        guard let cmd = image.linkeditData(LC.codeSignature), cmd.datasize > 0 else { return .unsigned }
        let sig: MachOParser.CodeSignature
        do {
            guard let parsed = try image.codeSignature() else { return .unsigned }
            sig = parsed
        } catch {
            warnings.append("code signature: \(error)")
            return .unsigned
        }
        // The page hashes the explorer re-checks: prefer the SHA-256 directory.
        guard let cd = sig.codeDirectories.first(where: { $0.hashType == 2 }) ?? sig.codeDirectories.first else {
            warnings.append("code signature: no CodeDirectory")
            return .unsigned
        }
        let offset = Int(cmd.dataoff)
        let blobOffset = { (slot: UInt32) in sig.blobs.first { $0.slot == slot }.map { Int($0.offset) } }

        let flagNames = FieldFormatter.flagNames(cd.flags, FieldFormatter.csFlags)
        let directory = MachOCore.CodeDirectory(
            fileOffset: cd.raw.span.offset, superBlobOffset: blobOffset(cd.slot) ?? 0,
            length: Int(cd.raw.value.length), version: cd.version, flags: cd.flags, flagNames: flagNames,
            hashOffset: Int(cd.raw.value.hashOffset), identOffset: Int(cd.raw.value.identOffset),
            identifier: cd.identifier, teamID: cd.teamID, nSpecialSlots: Int(cd.specialSlotCount),
            nCodeSlots: cd.codeSlots.count, codeLimit: Int(clamping: cd.codeLimit), hashSize: Int(cd.hashSize),
            hashType: cd.hashType, pageSizeLog2: cd.raw.value.pageSize,
            execSegBase: cd.execSegmentBase ?? 0, execSegLimit: cd.execSegmentLimit ?? 0,
            execSegFlags: cd.execSegmentFlags ?? 0,
            execSegFlagNames: FieldFormatter.execSegFlags.filter { (cd.execSegmentFlags ?? 0) & $0.0 != 0 }.map(\.1),
            pageHashes: cd.codeSlots.map { [UInt8]($0.digest) },
            cdHash: bytes(fromHex: cd.cdHash ?? ""))
        if cd.codeSlots.count != Int(cd.codeSlotCount) {
            warnings.append("code signature: \(cd.codeSlotCount) code slots declared, \(cd.codeSlots.count) readable")
        }

        let kind: String
        let description: String
        let signer: String
        if sig.isAdHoc {
            kind = "ad-hoc"
            description = "Ad-hoc, no certificate"
            signer = cd.flags & 0x20000 != 0 ? "Linker (ld)" : "Ad hoc"
        } else {
            let leaf = sig.leafCertificate?.commonName ?? ""
            kind = switch leaf {
            case let n where n.hasPrefix("Developer ID"): "Developer ID"
            case let n where n.hasPrefix("Apple Development"): "Development"
            case let n where n.hasPrefix("Apple Distribution"), let n where n.hasPrefix("iPhone Distribution"): "Distribution"
            case let n where n.hasSuffix("Software Signing"): "Apple"
            default: "signed"
            }
            description = "\(kind) · \(sig.certificates.count) certificate\(sig.certificates.count == 1 ? "" : "s")"
            signer = sig.signingIdentity
        }

        return MachOCore.CodeSignature(
            kind: kind, kindDescription: description, signer: signer, offset: offset, size: Int(cmd.datasize),
            magic: sig.rawSuperBlob.value.magic, length: Int(sig.length), count: Int(sig.rawSuperBlob.value.count),
            slots: slots(sig), codeDirectory: directory, blobs: blobs(sig, offset: offset))
    }

    private static let wellKnownSlots: [(UInt32, String, UInt32)] = [
        (0, "CodeDirectory", 0xFADE_0C02), (2, "Requirements", 0xFADE_0C01), (5, "Entitlements", 0xFADE_7171),
        (7, "DER Entitlements", 0xFADE_7172), (0x10000, "CMS Signature", 0xFADE_0B01),
    ]

    static func slotTitle(_ slot: UInt32) -> String {
        if let known = wellKnownSlots.first(where: { $0.0 == slot }) { return known.1 }
        switch slot {
        case 1: return "Info.plist"
        case 3: return "Resources"
        case 4: return "Application"
        case 8: return "Launch Constraint (self)"
        case 9: return "Launch Constraint (parent)"
        case 10: return "Launch Constraint (responsible)"
        case 11: return "Library Constraint"
        case 0x1000...0x1004: return "Alternate CodeDirectory \(slot - 0x1000)"
        default: return "Slot \(Fmt.hex(slot))"
        }
    }

    /// The SuperBlob index plus the well-known slots that are absent, ordered by slot.
    private func slots(_ sig: MachOParser.CodeSignature) -> [BlobIndexEntry] {
        var entries = sig.blobs.map {
            BlobIndexEntry(slot: $0.slot, name: Self.slotTitle($0.slot), magic: $0.magic,
                           offset: Int($0.offset), length: Int($0.length))
        }
        for (slot, name, magic) in Self.wellKnownSlots where !entries.contains(where: { $0.slot == slot }) {
            entries.append(BlobIndexEntry(slot: slot, name: name, magic: magic,
                                          note: slot == 0x10000 ? "no certificate" : nil))
        }
        return entries.sorted { $0.slot < $1.slot }
    }

    /// Outline children: the SuperBlob header with its index, then each blob.
    private func blobs(_ sig: MachOParser.CodeSignature, offset: Int) -> [LinkeditBlob] {
        var superFields = (try? sig.rawSuperBlob.fields(in: image.reader)).map {
            FieldFormatter.descriptors($0, struct: Raw.CSSuperBlob.layout.structName)
        } ?? []
        for (i, blob) in sig.blobs.enumerated() {
            let index = (try? blob.indexEntry.fields(in: image.reader)) ?? []
            superFields += index.map { f in
                FieldFormatter.descriptor(f, struct: Raw.CSBlobIndex.layout.structName,
                                          title: f.name == "type" ? "Slot \(i) Type" : "Slot \(i) Offset")
            }
        }
        let headerSize = Raw.CSSuperBlob.byteSize + sig.blobs.count * Raw.CSBlobIndex.byteSize
        var result = [LinkeditBlob(name: "SuperBlob", offset: offset, size: headerSize, kind: .codeSignature, fields: superFields)]

        for blob in sig.blobs {
            var fields: [FieldDescriptor]
            if let cd = sig.codeDirectories.first(where: { $0.slot == blob.slot }) {
                fields = codeDirectoryFields(cd)
            } else {
                fields = ((try? blob.header.fields(in: image.reader)) ?? []).map {
                    FieldFormatter.descriptor($0, struct: Raw.CSGenericBlob.layout.structName)
                }
            }
            result.append(LinkeditBlob(name: Self.slotTitle(blob.slot), offset: blob.span.offset, size: blob.span.size,
                                       kind: .codeSignature, fields: fields))
        }
        return result
    }

    private func codeDirectoryFields(_ cd: MachOParser.CodeDirectory) -> [FieldDescriptor] {
        let raw = (try? cd.raw.value.layout.decode(from: image.reader, at: cd.raw.span.offset)) ?? []
        var fields = FieldFormatter.descriptors(raw, struct: "CS_CodeDirectory")
        if let span = cd.identifierSpan {
            fields.append(FieldDescriptor(offset: span.offset, size: span.size, ctype: "char identifier[]",
                                          name: "Identifier", display: cd.identifier, isCharArray: true))
        }
        if let team = cd.teamID, let span = cd.teamIDSpan {
            fields.append(FieldDescriptor(offset: span.offset, size: span.size, ctype: "char teamID[]",
                                          name: "Team ID", display: team, isCharArray: true))
        }
        let size = Int(cd.hashSize)
        for slot in cd.specialSlots {
            fields.append(hashField(slot, name: "Special Slot \(slot.slotIndex)", size: size))
        }
        for slot in cd.codeSlots.prefix(limits.hashSlotFields) {
            fields.append(hashField(slot, name: "Code Slot \(slot.slotIndex)", size: size))
        }
        return fields
    }

    private func hashField(_ slot: MachOParser.CodeDirectory.HashSlot, name: String, size: Int) -> FieldDescriptor {
        let short = slot.digest.prefix(8).map { Fmt.hexPadded($0, 2) }.joined() + "…"
        return FieldDescriptor(offset: slot.span.offset, size: slot.span.size, ctype: "uint8_t hash[\(size)]",
                               name: name, display: short, bigEndian: true, isCharArray: true)
    }

    private func bytes(fromHex hex: String) -> [UInt8] {
        var out: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex, let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) {
            guard let b = UInt8(hex[index..<next], radix: 16) else { return out }
            out.append(b)
            index = next
        }
        return out
    }
}
