import Foundation

/// The design's sample binary: `hello`, a universal (x86_64 + arm64) `printf("Hello, world")` executable.
///
/// Every structure is written into a real byte buffer through `ByteWriter`, so the hex view, field table
/// and byte map are all views of the same bytes, as they will be once a real parser is plugged in.
public enum SampleHello {
    /// The universal file. The arm64 slice matches the design's numbers exactly (33,432 bytes).
    public static let file: MachOFile = {
        let x86 = makeSlice(cpu: .x86_64, page: 0x1000, fileOffset: 0x4000)
        let arm = makeSlice(cpu: .arm64, page: 0x4000, fileOffset: 0xC000)
        let fat = FatHeader(archs: [
            FatArch(cpu: .x86_64, offset: x86.fileOffset, size: x86.size, align: 14),
            FatArch(cpu: .arm64, offset: arm.fileOffset, size: arm.size, align: 14)
        ])
        return MachOFile(name: "hello", fileSize: arm.fileOffset + arm.size, fat: fat, slices: [x86, arm])
    }()

    private static let vmBase: UInt64 = 0x1_0000_0000
    private static let linkeditTail = 0x298

    // MARK: - Slice

    // swiftlint:disable:next function_body_length
    static func makeSlice(cpu: CPUType, page: Int, fileOffset: Int) -> Slice {
        let size = 2 * page + linkeditTail
        var w = ByteWriter(size: size)
        let isArm = cpu == .arm64
        let stubSize = isArm ? 12 : 6

        // Layout of the file.
        let textSects: [(name: String, off: Int, size: Int, align: UInt32, flags: UInt32, r2: UInt32, desc: String)] = [
            ("__text", page - 0xA8, 0x34, 2, 0x8000_0400, 0, "Regular · pure instructions"),
            ("__stubs", page - 0x74, stubSize, isArm ? 2 : 1, 0x8000_0408, UInt32(stubSize), "Symbol stubs · \(stubSize) B each"),
            ("__cstring", page - 0x68, 0xD, 0, 0x2, 0, "C string literals"),
            ("__unwind_info", page - 0x58, 0x58, 2, 0x0, 0, "Regular")
        ]
        let gotOff = page
        let L = 2 * page
        let fixupsOff = L, fixupsSize = 96
        let exportsOff = L + 0x60, exportsSize = 48
        let fstartsOff = L + 0x90, fstartsSize = 8
        let dicOff = L + 0x98
        let symOff = L + 0xA0, nsyms = 3
        let indirectOff = L + 0xD0
        let strOff = L + 0xD8, strSize = 40
        let sigOff = L + 0x100, sigSize = size - (L + 0x100)
        let textAddr = vmBase + UInt64(textSects[0].off)
        let stubAddr = vmBase + UInt64(textSects[1].off)
        let gotAddr = vmBase + UInt64(gotOff)

        // MARK: Header
        w.seek(0)
        let flagNames = ["NOUNDEFS", "DYLDLINK", "TWOLEVEL", "PIE"]
        w.u32(0xFEED_FACF, "uint32_t magic", "Magic", "MH_MAGIC_64")
        w.u32(cpu.rawValue, "cpu_type_t cputype", "CPU Type", isArm ? "CPU_TYPE_ARM64" : "CPU_TYPE_X86_64")
        w.u32(isArm ? 0 : 3, "cpu_subtype_t cpusubtype", "CPU Subtype", "ALL")
        w.u32(2, "uint32_t filetype", "File Type", "MH_EXECUTE")
        w.u32(17, "uint32_t ncmds", "Number of Commands")
        w.u32(1056, "uint32_t sizeofcmds", "Size of Commands", "1,056")
        w.u32(0x0020_0085, "uint32_t flags", "Flags", flagNames.joined(separator: " | "))
        w.u32(0, "uint32_t reserved", "Reserved")
        let header = MachHeader(magic: 0xFEED_FACF, magicName: "MH_MAGIC_64", cpuSubtypeName: "ALL",
                                fileType: "MH_EXECUTE", ncmds: 17, sizeofcmds: 1056, flags: flagNames,
                                fields: w.takeFields())

        // MARK: Load commands
        var commands: [LoadCommand] = []
        var segments: [Segment] = []

        func command(_ kind: LoadCommandKind, size cmdSize: Int, detail: String? = nil, segment: Int? = nil,
                     body: (inout ByteWriter) -> Void) {
            let start = w.cursor
            w.u32(kind.rawValue, "uint32_t cmd", "Command", kind.name)
            w.u32(UInt32(cmdSize), "uint32_t cmdsize", "Command Size")
            body(&w)
            let fields = w.takeFields()
            precondition(w.cursor <= start + cmdSize, "\(kind.name) overflows its cmdsize")
            commands.append(LoadCommand(id: commands.count, kind: kind, offset: start, size: cmdSize,
                                        detail: detail, segmentIndex: segment, fields: fields))
            w.seek(start + cmdSize)
        }

        func segmentCommand(name: String, vmAddr: UInt64, vmSize: UInt64, fileOff: Int, fileSize: Int,
                            prot: VMProt, flags: UInt32,
                            sects: [(name: String, off: Int, size: Int, align: UInt32, flags: UInt32, r2: UInt32,
                                     desc: String, kind: RegionKind)]) {
            let lcIndex = commands.count
            let segIndex = segments.count
            var sections: [Section] = []
            let cmdStart = w.cursor
            command(.segment64, size: 72 + 80 * sects.count, detail: name, segment: segIndex) { w in
                w.chars(name, count: 16, "char segname[16]", "Segment Name")
                w.u64(vmAddr, "uint64_t vmaddr", "VM Address")
                w.u64(vmSize, "uint64_t vmsize", "VM Size", Fmt.size(vmSize))
                w.u64(UInt64(fileOff), "uint64_t fileoff", "File Offset")
                w.u64(UInt64(fileSize), "uint64_t filesize", "File Size", Fmt.size(fileSize))
                w.u32(prot.rawValue, "vm_prot_t maxprot", "Maximum Protection", prot.shortString)
                w.u32(prot.rawValue, "vm_prot_t initprot", "Initial Protection", prot.shortString)
                w.u32(UInt32(sects.count), "uint32_t nsects", "Number of Sections")
                w.u32(flags, "uint32_t flags", "Flags", flags == 0x10 ? "SG_READ_ONLY" : "none")
            }
            // Section headers live inside the command; record them as their own field groups.
            let saved = w.cursor
            w.seek(cmdStart + 72)
            for s in sects {
                let headerOffset = w.cursor
                let addr = vmAddr + UInt64(s.off - fileOff)
                w.chars(s.name, count: 16, "char sectname[16]", "Section Name")
                w.chars(name, count: 16, "char segname[16]", "Segment Name")
                w.u64(addr, "uint64_t addr", "Address")
                w.u64(UInt64(s.size), "uint64_t size", "Size", Fmt.hex(s.size))
                w.u32(UInt32(s.off), "uint32_t offset", "Offset", Fmt.hex(s.off))
                w.u32(s.align, "uint32_t align", "Alignment", "2^\(s.align)")
                w.u32(0, "uint32_t reloff", "Relocations Offset")
                w.u32(0, "uint32_t nreloc", "Number of Relocations")
                w.u32(s.flags, "uint32_t flags", "Flags", Fmt.hex(s.flags))
                w.u32(0, "uint32_t reserved1", "Reserved 1")
                w.u32(s.r2, "uint32_t reserved2", "Reserved 2")
                w.u32(0, "uint32_t reserved3", "Reserved 3")
                sections.append(Section(name: s.name, segmentName: name, address: addr, size: s.size, offset: s.off,
                                        typeDescription: s.desc, kind: s.kind, headerOffset: headerOffset,
                                        fields: w.takeFields()))
            }
            w.seek(saved)
            segments.append(Segment(name: name, vmAddr: vmAddr, vmSize: vmSize, fileOff: fileOff, fileSize: fileSize,
                                    maxProt: prot, initProt: prot, flags: flags == 0x10 ? ["SG_READ_ONLY"] : [],
                                    sections: sections, loadCommandIndex: lcIndex))
        }

        func linkedit(_ kind: LoadCommandKind, off: Int, size blobSize: Int) {
            command(kind, size: 16) { w in
                w.u32(UInt32(off), "uint32_t dataoff", "Data Offset", Fmt.hex(off))
                w.u32(UInt32(blobSize), "uint32_t datasize", "Data Size")
            }
        }

        w.seek(MachHeader.size)
        segmentCommand(name: "__PAGEZERO", vmAddr: 0, vmSize: vmBase, fileOff: 0, fileSize: 0, prot: [], flags: 0,
                       sects: [])
        segmentCommand(name: "__TEXT", vmAddr: vmBase, vmSize: UInt64(page), fileOff: 0, fileSize: page,
                       prot: [.read, .execute], flags: 0,
                       sects: textSects.map { ($0.name, $0.off, $0.size, $0.align, $0.flags, $0.r2, $0.desc, .textSection) })
        segmentCommand(name: "__DATA_CONST", vmAddr: vmBase + UInt64(page), vmSize: UInt64(page), fileOff: page,
                       fileSize: page, prot: [.read, .write], flags: 0x10,
                       sects: [("__got", gotOff, 8, 3, 0x6, 0, "Non-lazy symbol pointers", .dataSection)])
        segmentCommand(name: "__LINKEDIT", vmAddr: vmBase + UInt64(2 * page), vmSize: UInt64(page), fileOff: L,
                       fileSize: size - L, prot: [.read], flags: 0, sects: [])
        linkedit(.dyldChainedFixups, off: fixupsOff, size: fixupsSize)
        linkedit(.dyldExportsTrie, off: exportsOff, size: exportsSize)
        command(.symtab, size: 24) { w in
            w.u32(UInt32(symOff), "uint32_t symoff", "Symbol Table Offset", Fmt.hex(symOff))
            w.u32(UInt32(nsyms), "uint32_t nsyms", "Number of Symbols")
            w.u32(UInt32(strOff), "uint32_t stroff", "String Table Offset", Fmt.hex(strOff))
            w.u32(UInt32(strSize), "uint32_t strsize", "String Table Size")
        }
        command(.dysymtab, size: 80) { w in
            w.u32(0, "uint32_t ilocalsym", "Local Symbols Index")
            w.u32(0, "uint32_t nlocalsym", "Local Symbols")
            w.u32(0, "uint32_t iextdefsym", "Defined External Index")
            w.u32(2, "uint32_t nextdefsym", "Defined External Symbols")
            w.u32(2, "uint32_t iundefsym", "Undefined Index")
            w.u32(1, "uint32_t nundefsym", "Undefined Symbols")
            w.seek(w.cursor + 32)
            w.u32(UInt32(indirectOff), "uint32_t indirectsymoff", "Indirect Symbols Offset", Fmt.hex(indirectOff))
            w.u32(2, "uint32_t nindirectsyms", "Indirect Symbols")
        }
        command(.loadDylinker, size: 32) { w in
            w.u32(12, "lc_str name", "Name Offset")
            w.chars("/usr/lib/dyld", count: 20, "char name[]", "Name")
        }
        command(.uuid, size: 24) { w in
            let uuid: [UInt8] = isArm
                ? [0x3F, 0x2A, 0x91, 0x0C, 0x5D, 0x7E, 0x3B, 0x61, 0x9A, 0x14, 0xC2, 0x0E, 0x6B, 0xD8, 0x47, 0x15]
                : [0x8B, 0x01, 0x4C, 0xE2, 0x19, 0x55, 0x3A, 0x7F, 0xB0, 0x62, 0x0D, 0x94, 0xE1, 0x3C, 0x28, 0x6A]
            // Raw bytes only; the formatted UUID field is attached after all commands are written.
            w.raw(uuid, at: w.cursor)
            w.seek(w.cursor + 16)
        }
        command(.buildVersion, size: 32) { w in
            w.u32(1, "uint32_t platform", "Platform", "MACOS")
            w.u32(0x000E_0000, "uint32_t minos", "Minimum OS", "14.0")
            w.u32(0x000F_0200, "uint32_t sdk", "SDK", "15.2")
            w.u32(1, "uint32_t ntools", "Number of Tools")
            w.u32(3, "uint32_t tool", "Tool", "LD")
            w.u32(0x046D_0000, "uint32_t version", "Tool Version", "1133.0")
        }
        command(.sourceVersion, size: 16) { w in
            w.u64(0, "uint64_t version", "Version", "0.0.0.0.0")
        }
        command(.main, size: 24) { w in
            w.u64(UInt64(textSects[0].off), "uint64_t entryoff", "Entry Offset", Fmt.hex(textSects[0].off))
            w.u64(0, "uint64_t stacksize", "Stack Size", "0")
        }
        command(.loadDylib, size: 56, detail: "libSystem") { w in
            w.u32(24, "lc_str name", "Name Offset")
            w.u32(2, "uint32_t timestamp", "Timestamp")
            w.u32(1351 << 16, "uint32_t current_version", "Current Version", "1351.0.0")
            w.u32(1 << 16, "uint32_t compatibility_version", "Compatibility Version", "1.0.0")
            w.chars("/usr/lib/libSystem.B.dylib", count: 32, "char name[]", "Name")
        }
        linkedit(.functionStarts, off: fstartsOff, size: fstartsSize)
        linkedit(.dataInCode, off: dicOff, size: 0)
        linkedit(.codeSignature, off: sigOff, size: sigSize)
        precondition(w.cursor == MachHeader.size + 1056, "load commands must total sizeofcmds")

        // Replace the UUID command's fields with a proper 16-byte field (written raw above).
        if let i = commands.firstIndex(where: { $0.kind == .uuid }) {
            let c = commands[i]
            let raw = Array(w.bytes[(c.offset + 8)..<(c.offset + 24)])
            let hex = raw.map { Fmt.hexPadded($0, 2) }.joined()
            let uuidText = [hex.prefix(8), hex.dropFirst(8).prefix(4), hex.dropFirst(12).prefix(4),
                            hex.dropFirst(16).prefix(4), hex.dropFirst(20)].map(String.init).joined(separator: "-")
            commands[i] = LoadCommand(id: c.id, kind: c.kind, offset: c.offset, size: c.size, detail: nil,
                                      segmentIndex: nil,
                                      fields: Array(c.fields.prefix(2)) + [FieldDescriptor(
                                        offset: c.offset + 8, size: 16, ctype: "uint8_t uuid[16]", name: "UUID",
                                        display: uuidText, isCharArray: true)])
        }

        // MARK: Section contents
        w.noise(textSects[0].off..<(textSects[0].off + textSects[0].size), seed: isArm ? 11 : 13)
        w.noise(textSects[1].off..<(textSects[1].off + stubSize), seed: 17)
        w.rawString("Hello, world", at: textSects[2].off)
        w.noise(textSects[3].off..<(textSects[3].off + 0x58), seed: 19)
        // __got[0]: chained bind, ordinal 0, next 0.
        w.seek(gotOff)
        w.u64(0x8000_0000_0000_0000, "uint64_t", "__got[0]")
        _ = w.takeFields()

        // MARK: __LINKEDIT blobs
        w.seek(fixupsOff)
        w.u32(0, "uint32_t fixups_version", "Fixups Version")
        w.u32(0x20, "uint32_t starts_offset", "Starts Offset", "0x20")
        w.u32(0x48, "uint32_t imports_offset", "Imports Offset", "0x48")
        w.u32(0x50, "uint32_t symbols_offset", "Symbols Offset", "0x50")
        w.u32(1, "uint32_t imports_count", "Imports Count")
        w.u32(1, "uint32_t imports_format", "Imports Format", "DYLD_CHAINED_IMPORT")
        w.u32(0, "uint32_t symbols_format", "Symbols Format", "uncompressed")
        let fixupFields = w.takeFields()
        w.rawString("_printf", at: fixupsOff + 0x51)

        // Exports trie: root → "_" → { "_mh_execute_header" +0, "main" +entry }.
        w.raw([0x00, 0x01, 0x5F, 0x00, 0x05, 0x00, 0x02], at: exportsOff)
        w.rawString("_mh_execute_header", at: exportsOff + 7)
        w.rawString("main", at: exportsOff + 26)
        w.noise((fstartsOff)..<(fstartsOff + 4), seed: 23)

        // String table.
        let strings: [(Int, String)] = [(0, " "), (2, "__mh_execute_header"), (22, "_main"), (28, "_printf")]
        for (o, s) in strings { w.rawString(s, at: strOff + o) }
        let stringTable = StringTable(offset: strOff, size: strSize, entries: [
            StringTableEntry(offset: 0, text: " \\0"),
            StringTableEntry(offset: 2, text: "__mh_execute_header\\0"),
            StringTableEntry(offset: 22, text: "_main\\0"),
            StringTableEntry(offset: 28, text: "_printf\\0"),
            StringTableEntry(offset: 36, text: "padding ×4", isPadding: true)
        ])

        // Symbol table.
        let symSpecs: [(String, UInt8, UInt8, UInt16, UInt64, Int, SymbolVisibility, Int?, String)] = [
            ("__mh_execute_header", 0x0F, 1, 0x0010, vmBase, 2, .exported, nil, "REFERENCED_DYNAMICALLY"),
            ("_main", 0x0F, 1, 0x0000, textAddr, 22, .exported, nil, "0x0000"),
            ("_printf", 0x01, 0, 0x0100, 0, 28, .imported, 1, "0x0100 (ordinal 1)")
        ]
        var symbols: [Symbol] = []
        w.seek(symOff)
        for (i, s) in symSpecs.enumerated() {
            let entry = w.cursor
            w.u32(UInt32(s.5), "uint32_t n_strx", "String Index", "+\(s.5)")
            w.u8(s.1, "uint8_t n_type", "Type", Fmt.hex(s.1))
            w.u8(s.2, "uint8_t n_sect", "Section", s.2 == 0 ? "NO_SECT" : "\(s.2)")
            w.u16(s.3, "uint16_t n_desc", "Description", s.8)
            w.u64(s.4, "uint64_t n_value", "Value")
            symbols.append(Symbol(id: i, name: s.0, nType: s.1, nSect: s.2, nDesc: s.3, nValue: s.4, nStrx: s.5,
                                  visibility: s.6, libraryOrdinal: s.7, entryOffset: entry, fields: w.takeFields()))
        }
        w.raw([2, 0, 0, 0, 2, 0, 0, 0], at: indirectOff)

        // Code signature: SuperBlob → one CodeDirectory (ad-hoc, linker-signed), big-endian.
        // Written last so the page hashes cover the final bytes of everything before it.
        let signature = writeSignature(&w, sigOff: sigOff, sigSize: sigSize,
                                       execSegLimit: UInt64(page), identifier: "hello")

        let dyldInfo = [
            LinkeditBlob(name: "Chained fixups", offset: fixupsOff, size: fixupsSize, kind: .linkedit, fields: fixupFields),
            LinkeditBlob(name: "Exports trie", offset: exportsOff, size: exportsSize, kind: .linkedit),
            LinkeditBlob(name: "Function starts", offset: fstartsOff, size: fstartsSize, kind: .linkedit)
        ]

        // MARK: Regions
        var regions: [Region] = [
            Region(label: "mach_header_64", range: 0..<MachHeader.size, kind: .header),
            Region(label: "Load commands", range: MachHeader.size..<(MachHeader.size + 1056), kind: .loadCommands),
            Region(label: "Zero fill", range: (MachHeader.size + 1056)..<textSects[0].off, kind: .textPadding)
        ]
        regions += textSects.map { Region(label: $0.name, range: $0.off..<($0.off + $0.size), kind: .textSection) }
        regions += [
            Region(label: "__got", range: gotOff..<(gotOff + 8), kind: .dataSection),
            Region(label: "Zero fill", range: (gotOff + 8)..<L, kind: .dataPadding),
            Region(label: "Chained fixups", range: fixupsOff..<(fixupsOff + fixupsSize), kind: .linkedit),
            Region(label: "Exports trie", range: exportsOff..<(exportsOff + exportsSize), kind: .linkedit),
            Region(label: "Function starts", range: fstartsOff..<(fstartsOff + fstartsSize), kind: .linkedit),
            Region(label: "Symbol table", range: symOff..<(symOff + nsyms * Symbol.entrySize64), kind: .linkedit),
            Region(label: "Indirect symbols", range: indirectOff..<(indirectOff + 8), kind: .linkedit),
            Region(label: "String table", range: strOff..<(strOff + strSize), kind: .linkedit),
            Region(label: "Code signature", range: sigOff..<size, kind: .codeSignature)
        ]
        regions.sort { $0.range.lowerBound < $1.range.lowerBound }

        let fixups = ChainedFixups(offset: fixupsOff, size: fixupsSize, version: 0, pages: [
            ChainedFixupPage(segment: "__DATA_CONST", page: 0, pointerFormat: "DYLD_CHAINED_PTR_64_OFFSET", entries: [
                ChainedFixupEntry(address: gotAddr, raw: 0x8000_0000_0000_0000,
                                  description: "bind · ordinal 0 → _printf · next 0 (end)", bindName: "_printf")
            ])
        ])
        let trie = ExportTrieNode(edge: "", children: [
            ExportTrieNode(edge: "_", children: [
                ExportTrieNode(edge: "_mh_execute_header", terminalOffset: 0),
                ExportTrieNode(edge: "main", terminalOffset: UInt64(textSects[0].off))
            ])
        ])
        _ = stubAddr

        return Slice(cpu: cpu, fileOffset: fileOffset, header: header, loadCommands: commands, segments: segments,
                     symbols: symbols, stringTable: stringTable, indirectSymbols: [2, 2],
                     dylibs: [Dylib(path: "/usr/lib/libSystem.B.dylib", ordinal: 1, currentVersion: "1351.0.0",
                                    compatibilityVersion: "1.0.0")],
                     dylinker: "/usr/lib/dyld", entryPoint: textAddr, platform: "macOS 14.0 · SDK 15.2",
                     dyldInfoBlobs: dyldInfo, codeSignature: signature, chainedFixups: fixups, exportsTrie: trie,
                     regions: regions, bytes: ByteBuffer(w.bytes))
    }

    // MARK: - Code signature

    /// Writes an ad-hoc `SuperBlob` holding one version-0x20400 CodeDirectory whose code slots are the
    /// real SHA-256 of each 4 KiB page up to `sigOff`, and returns the decoded model.
    static func writeSignature(_ w: inout ByteWriter, sigOff: Int, sigSize: Int, execSegLimit: UInt64,
                               identifier: String) -> CodeSignature {
        let pageLog2: UInt8 = 12, pageSize = 1 << 12, hashSize = 32
        let codeLimit = sigOff
        let nCodeSlots = (codeLimit + pageSize - 1) / pageSize
        let cdOff = 0x14                                    // 12 B header + one 8 B index entry
        let identOffset = 0x58                              // end of the 0x20400 header
        let hashOffset = identOffset + identifier.utf8.count + 1
        let cdLength = hashOffset + nCodeSlots * hashSize
        let superLength = cdOff + cdLength
        precondition(superLength <= sigSize, "signature must fit LC_CODE_SIGNATURE datasize")

        let hashes = (0..<nCodeSlots).map { i in
            SignatureVerifier.sha256(w.bytes[(i * pageSize)..<min((i + 1) * pageSize, codeLimit)])
        }
        let short = { (h: [UInt8]) in h.prefix(8).map { Fmt.hexPadded($0, 2) }.joined() + "…" }

        w.seek(sigOff)
        w.be32(0xFADE_0CC0, "uint32_t magic", "Magic", "CSMAGIC_EMBEDDED_SIGNATURE")
        w.be32(UInt32(superLength), "uint32_t length", "Length", "\(superLength)")
        w.be32(1, "uint32_t count", "Blob Count", "1")
        w.be32(0, "uint32_t type", "Slot 0 Type", "CSSLOT_CODEDIRECTORY")
        w.be32(UInt32(cdOff), "uint32_t offset", "Slot 0 Offset", Fmt.hex(cdOff))
        let superFields = w.takeFields()

        let cdStart = w.cursor
        w.be32(0xFADE_0C02, "uint32_t magic", "Magic", "CSMAGIC_CODEDIRECTORY")
        w.be32(UInt32(cdLength), "uint32_t length", "Length", "\(cdLength)")
        w.be32(0x0002_0400, "uint32_t version", "Version", "0x20400")
        w.be32(0x0002_0002, "uint32_t flags", "Flags", "ADHOC | LINKER_SIGNED")
        w.be32(UInt32(hashOffset), "uint32_t hashOffset", "Hash Offset", Fmt.hex(hashOffset))
        w.be32(UInt32(identOffset), "uint32_t identOffset", "Identifier Offset", Fmt.hex(identOffset))
        w.be32(0, "uint32_t nSpecialSlots", "Special Slots", "0")
        w.be32(UInt32(nCodeSlots), "uint32_t nCodeSlots", "Code Slots", "\(nCodeSlots)")
        w.be32(UInt32(codeLimit), "uint32_t codeLimit", "Code Limit", Fmt.hex(codeLimit))
        w.u8(UInt8(hashSize), "uint8_t hashSize", "Hash Size", "\(hashSize)")
        w.u8(2, "uint8_t hashType", "Hash Type", "SHA-256 (2)")
        w.u8(0, "uint8_t platform", "Platform", "0")
        w.u8(pageLog2, "uint8_t pageSize", "Page Size", "2^12 · 4 KiB")
        w.be32(0, "uint32_t spare2", "Spare", "0")
        w.be32(0, "uint32_t scatterOffset", "Scatter Offset", "none")
        w.be32(0, "uint32_t teamOffset", "Team Offset", "none")
        w.be32(0, "uint32_t spare3", "Spare", "0")
        w.be64(0, "uint64_t codeLimit64", "Code Limit 64", "0")
        w.be64(0, "uint64_t execSegBase", "Exec Segment Base", "0x0")
        w.be64(execSegLimit, "uint64_t execSegLimit", "Exec Segment Limit", Fmt.hex(execSegLimit))
        w.be64(1, "uint64_t execSegFlags", "Exec Segment Flags", "MAIN_BINARY")
        precondition(w.cursor - cdStart == identOffset)
        w.chars(identifier, count: identifier.utf8.count + 1, "char identifier[]", "Identifier")
        for (i, h) in hashes.enumerated() {
            w.bytesField(h, "uint8_t hash[32]", "Code Slot \(i)", short(h))
        }
        let cdFields = w.takeFields()
        precondition(w.cursor - cdStart == cdLength)
        let cdHash = Array(SignatureVerifier.sha256(w.bytes[cdStart..<(cdStart + cdLength)]).prefix(20))

        let cd = CodeDirectory(
            fileOffset: cdStart, superBlobOffset: cdOff, length: cdLength, version: 0x0002_0400, flags: 0x0002_0002,
            flagNames: ["ADHOC", "LINKER_SIGNED"], hashOffset: hashOffset, identOffset: identOffset,
            identifier: identifier, teamID: nil, nSpecialSlots: 0, nCodeSlots: nCodeSlots, codeLimit: codeLimit,
            hashSize: hashSize, hashType: 2, pageSizeLog2: pageLog2, execSegBase: 0, execSegLimit: execSegLimit,
            execSegFlags: 1, execSegFlagNames: ["MAIN_BINARY"], pageHashes: hashes, cdHash: cdHash)
        return CodeSignature(
            kind: "ad-hoc", kindDescription: "Ad-hoc, no certificate", signer: "Linker (ld)",
            offset: sigOff, size: sigSize, magic: 0xFADE_0CC0, length: superLength, count: 1,
            slots: [
                BlobIndexEntry(slot: 0, name: "CodeDirectory", magic: 0xFADE_0C02, offset: cdOff, length: cdLength),
                BlobIndexEntry(slot: 2, name: "Requirements", magic: 0xFADE_0C01),
                BlobIndexEntry(slot: 5, name: "Entitlements", magic: 0xFADE_7171),
                BlobIndexEntry(slot: 7, name: "DER Entitlements", magic: 0xFADE_7172),
                BlobIndexEntry(slot: 0x10000, name: "CMS Signature", magic: 0xFADE_0B01, note: "no certificate")
            ],
            codeDirectory: cd,
            blobs: [
                LinkeditBlob(name: "SuperBlob", offset: sigOff, size: cdOff, kind: .codeSignature, fields: superFields),
                LinkeditBlob(name: "CodeDirectory", offset: cdStart, size: cdLength, kind: .codeSignature, fields: cdFields)
            ])
    }
}
