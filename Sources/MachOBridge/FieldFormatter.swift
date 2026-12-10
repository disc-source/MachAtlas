import Foundation
import MachOCore
import MachOParser

/// Turns the parser's raw fields (C name, type, span, value) into the explorer's `FieldDescriptor`s:
/// a readable title and a decoded value, using the same wording as the sample fixture.
enum FieldFormatter {
    /// Formats every field of one struct. `structName` selects struct-specific titles and values;
    /// `cpuType` decodes `cpusubtype`.
    static func descriptors(_ fields: [RawField], struct structName: String, cpuType: Int32 = 0) -> [FieldDescriptor] {
        fields.map { descriptor($0, struct: structName, cpuType: cpuType) }
    }

    static func descriptor(_ f: RawField, struct structName: String, cpuType: Int32 = 0,
                           title: String? = nil) -> FieldDescriptor {
        let isArray: Bool
        switch f.spec.kind {
        case .chars, .bytes: isArray = true
        default: isArray = false
        }
        return FieldDescriptor(offset: f.span.offset, size: f.span.size, ctype: f.declaration,
                               name: title ?? Self.title(f.name, struct: structName),
                               display: display(f, struct: structName, cpuType: cpuType),
                               bigEndian: f.isBigEndian, isCharArray: isArray)
    }

    /// A field for bytes no struct describes, such as the string after a `dylinker_command`.
    static func string(_ text: String, offset: Int, size: Int, name: String = "Name") -> FieldDescriptor {
        FieldDescriptor(offset: offset, size: size, ctype: "char name[]", name: name, display: text, isCharArray: true)
    }

    // MARK: Titles

    private static let titles: [String: String] = [
        // mach_header
        "magic": "Magic", "cputype": "CPU Type", "cpusubtype": "CPU Subtype", "filetype": "File Type",
        "ncmds": "Number of Commands", "sizeofcmds": "Size of Commands", "flags": "Flags", "reserved": "Reserved",
        // load_command
        "cmd": "Command", "cmdsize": "Command Size",
        // segment / section
        "segname": "Segment Name", "vmaddr": "VM Address", "vmsize": "VM Size", "fileoff": "File Offset",
        "filesize": "File Size", "maxprot": "Maximum Protection", "initprot": "Initial Protection",
        "nsects": "Number of Sections", "sectname": "Section Name", "addr": "Address", "size": "Size",
        "offset": "Offset", "align": "Alignment", "reloff": "Relocations Offset", "nreloc": "Number of Relocations",
        "reserved1": "Reserved 1", "reserved2": "Reserved 2", "reserved3": "Reserved 3",
        // symtab / dysymtab
        "symoff": "Symbol Table Offset", "nsyms": "Number of Symbols", "stroff": "String Table Offset",
        "strsize": "String Table Size", "ilocalsym": "Local Symbols Index", "nlocalsym": "Local Symbols",
        "iextdefsym": "Defined External Index", "nextdefsym": "Defined External Symbols",
        "iundefsym": "Undefined Index", "nundefsym": "Undefined Symbols", "tocoff": "Table of Contents Offset",
        "ntoc": "Table of Contents Entries", "modtaboff": "Module Table Offset", "nmodtab": "Module Table Entries",
        "extrefsymoff": "External References Offset", "nextrefsyms": "External References",
        "indirectsymoff": "Indirect Symbols Offset", "nindirectsyms": "Indirect Symbols",
        "extreloff": "External Relocations Offset", "nextrel": "External Relocations",
        "locreloff": "Local Relocations Offset", "nlocrel": "Local Relocations",
        // dylib, dylinker, strings
        "dylib.name": "Name Offset", "dylib.timestamp": "Timestamp", "dylib.current_version": "Current Version",
        "dylib.compatibility_version": "Compatibility Version", "nameoff": "Name Offset", "marker": "Marker",
        "current_version": "Current Version", "compat_version": "Compatibility Version", "name": "Name Offset",
        "path": "Path Offset",
        // linkedit, uuid, versions, entry point
        "dataoff": "Data Offset", "datasize": "Data Size", "uuid": "UUID", "platform": "Platform",
        "minos": "Minimum OS", "sdk": "SDK", "ntools": "Number of Tools", "tool": "Tool", "entryoff": "Entry Offset",
        "stacksize": "Stack Size", "cryptoff": "Encrypted Offset", "cryptsize": "Encrypted Size",
        "cryptid": "Encryption System", "pad": "Padding",
        // dyld_info
        "rebase_off": "Rebase Offset", "rebase_size": "Rebase Size", "bind_off": "Bind Offset",
        "bind_size": "Bind Size", "weak_bind_off": "Weak Bind Offset", "weak_bind_size": "Weak Bind Size",
        "lazy_bind_off": "Lazy Bind Offset", "lazy_bind_size": "Lazy Bind Size", "export_off": "Export Offset",
        "export_size": "Export Size",
        // nlist
        "n_strx": "String Index", "n_type": "Type", "n_sect": "Section", "n_desc": "Description", "n_value": "Value",
        // fat
        "nfat_arch": "Architectures",
        // chained fixups
        "fixups_version": "Fixups Version", "starts_offset": "Starts Offset", "imports_offset": "Imports Offset",
        "symbols_offset": "Symbols Offset", "imports_count": "Imports Count", "imports_format": "Imports Format",
        "symbols_format": "Symbols Format",
        // code signature
        "length": "Length", "count": "Blob Count", "type": "Type", "hashOffset": "Hash Offset",
        "identOffset": "Identifier Offset", "nSpecialSlots": "Special Slots", "nCodeSlots": "Code Slots",
        "codeLimit": "Code Limit", "hashSize": "Hash Size", "hashType": "Hash Type", "pageSize": "Page Size",
        "spare2": "Spare", "scatterOffset": "Scatter Offset", "teamOffset": "Team Offset", "spare3": "Spare",
        "codeLimit64": "Code Limit 64", "execSegBase": "Exec Segment Base", "execSegLimit": "Exec Segment Limit",
        "execSegFlags": "Exec Segment Flags", "runtime": "Runtime", "preEncryptOffset": "Pre-Encrypt Offset",
    ]

    static func title(_ name: String, struct structName: String) -> String {
        switch (structName, name) {
        case ("source_version_command", "version"), ("CS_CodeDirectory", "version"): return "Version"
        case ("build_tool_version", "version"): return "Tool Version"
        case ("version_min_command", "version"): return "Minimum OS"
        case (_, "flags") where structName.hasPrefix("dylib_use"): return "Use Flags"
        default: break
        }
        if let t = titles[name] { return t }
        // Fallback: `init_address` → `Init Address`, `linkageHashType` → `Linkage Hash Type`.
        var words: [String] = []
        var current = ""
        for c in name.replacingOccurrences(of: ".", with: "_") {
            if c == "_" {
                if !current.isEmpty { words.append(current) }
                current = ""
            } else if c.isUppercase, !current.isEmpty {
                words.append(current)
                current = String(c)
            } else {
                current.append(c)
            }
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    // MARK: Values

    static func display(_ f: RawField, struct structName: String, cpuType: Int32) -> String {
        switch f.value {
        case let .chars(text):
            return text
        case let .bytes(bytes):
            return f.name == "uuid" ? uuidString(bytes) : bytes.map { Fmt.hexPadded($0, 2) }.joined(separator: " ")
        case .unsigned, .signed:
            break
        }
        let v = f.value.integer ?? 0
        let v32 = UInt32(truncatingIfNeeded: v)
        if let named = symbolic(f.name, v, struct: structName, cpuType: cpuType) { return named }
        if f.name.hasSuffix("off") || f.name.hasSuffix("_off") || f.name.hasSuffix("offset")
            || f.name.hasSuffix("Offset") || f.name.hasSuffix("addr") || f.name == "fileoff" {
            return Fmt.hex(v)
        }
        if case let .signed(s) = f.value { return String(s) }
        return f.span.size > 4 ? Fmt.hex(v) : String(v32)
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    private static func symbolic(_ name: String, _ v: UInt64, struct structName: String, cpuType: Int32) -> String? {
        let v32 = UInt32(truncatingIfNeeded: v)
        switch (structName, name) {
        case ("mach_header", "magic"), ("mach_header_64", "magic"):
            return [0xFEED_FACE: "MH_MAGIC", 0xFEED_FACF: "MH_MAGIC_64"][v32] ?? Fmt.hex(v)
        case ("fat_header", "magic"):
            return [0xCAFE_BABE: "FAT_MAGIC", 0xCAFE_BABF: "FAT_MAGIC_64"][v32] ?? Fmt.hex(v)
        case (_, "magic") where structName.hasPrefix("CS_"):
            return csMagicName(v32)
        case (_, "cputype"):
            return cpuTypeName(Int32(bitPattern: v32))
        case (_, "cpusubtype"):
            return cpuSubtypeName(type: cpuType, subtype: Int32(bitPattern: v32))
        case (_, "filetype"):
            return "MH_" + FileType.name(v32)
        case ("mach_header", "flags"), ("mach_header_64", "flags"):
            return flagList(v32, HeaderFlag.table)
        case (_, "cmd"):
            return LC.name(v32)
        case (_, "vmsize"), (_, "filesize"):
            return Fmt.size(v)
        case (_, "maxprot"), (_, "initprot"):
            return VMProt(rawValue: v32 & 0x7).shortString
        case ("segment_command", "flags"), ("segment_command_64", "flags"):
            return v32 == 0 ? "none" : flagList(v32, SegmentFlag.table.map { ($0.0, "SG_" + $0.1) })
        case ("section", "size"), ("section_64", "size"):
            return Fmt.hex(v)
        case ("section", "align"), ("section_64", "align"):
            return "2^\(v32)"
        case ("section", "flags"), ("section_64", "flags"):
            return Fmt.hex(v)
        case (_, "platform") where structName != "CS_CodeDirectory":
            return Platform.name(v32).uppercased()
        case (_, "minos"), (_, "sdk"), ("version_min_command", "version"):
            return PackedVersion(v32).short
        case ("build_tool_version", "tool"):
            return BuildTool.name(v32).uppercased()
        case ("build_tool_version", "version"):
            return PackedVersion(v32).short
        case ("source_version_command", "version"):
            return SourceVersion(v).description
        case (_, "dylib.current_version"), (_, "dylib.compatibility_version"),
             (_, "current_version"), (_, "compat_version"):
            return PackedVersion(v32).description
        case (_, "n_strx"):
            return "+\(v32)"
        case (_, "n_type"):
            return Fmt.hex(v)
        case (_, "n_sect"):
            return v == 0 ? "NO_SECT" : "\(v)"
        case ("dyld_chained_fixups_header", "imports_format"):
            return [1: "DYLD_CHAINED_IMPORT", 2: "DYLD_CHAINED_IMPORT_ADDEND",
                    3: "DYLD_CHAINED_IMPORT_ADDEND64"][v32] ?? "\(v32)"
        case ("dyld_chained_fixups_header", "symbols_format"):
            return v32 == 0 ? "uncompressed" : v32 == 1 ? "zlib" : "\(v32)"
        case ("dyld_chained_starts_in_segment", "pointer_format"):
            return ChainedFixups.SegmentStarts.pointerFormatName(UInt16(truncatingIfNeeded: v))
        case ("CS_CodeDirectory", "flags"):
            return flagList(v32, csFlags)
        case ("CS_CodeDirectory", "version"):
            return Fmt.hex(v)
        case ("CS_CodeDirectory", "hashType"):
            return "\(hashTypeName(UInt8(truncatingIfNeeded: v))) (\(v))"
        case ("CS_CodeDirectory", "pageSize"):
            return v == 0 ? "0 · infinite" : "2^\(v) · \(Fmt.size(UInt64(1) << min(v, 62)))"
        case ("CS_CodeDirectory", "execSegFlags"):
            return v == 0 ? "none" : flagList64(v, execSegFlags)
        case ("CS_CodeDirectory", "scatterOffset"), ("CS_CodeDirectory", "teamOffset"):
            return v == 0 ? "none" : Fmt.hex(v)
        case ("CS_BlobIndex", "type"):
            return slotName(v32)
        default:
            return nil
        }
    }

    // MARK: Name tables

    static func cpuTypeName(_ type: Int32) -> String {
        switch type {
        case CPU.arm64: "CPU_TYPE_ARM64"
        case CPU.arm64_32: "CPU_TYPE_ARM64_32"
        case CPU.arm: "CPU_TYPE_ARM"
        case CPU.x86_64: "CPU_TYPE_X86_64"
        case CPU.x86: "CPU_TYPE_X86"
        case CPU.powerPC: "CPU_TYPE_POWERPC"
        case CPU.powerPC64: "CPU_TYPE_POWERPC64"
        default: Fmt.hex(UInt32(bitPattern: type))
        }
    }

    /// `ALL`, `E`, `H`, `V7`, … with any capability bits after it.
    static func cpuSubtypeName(type: Int32, subtype: Int32) -> String {
        let sub = subtype & 0x00FF_FFFF
        let base: String = switch (type, sub) {
        case (CPU.arm64, 0), (CPU.x86_64, 3), (CPU.x86, 3), (CPU.arm, 0): "ALL"
        case (CPU.arm64, 1): "V8"
        case (CPU.arm64, 2): "E"
        case (CPU.x86_64, 8): "H"
        default: CPU.name(type: type, subtype: subtype).uppercased()
        }
        if let caps = CPU.subtypeCapabilities(type: type, subtype: subtype) { return "\(base) · \(caps)" }
        return base
    }

    static func flagList(_ value: UInt32, _ table: [(UInt32, String)]) -> String {
        var names = table.filter { value & $0.0 != 0 }.map(\.1)
        let known = table.reduce(UInt32(0)) { $0 | $1.0 }
        if value & ~known != 0 { names.append(Fmt.hex(value & ~known)) }
        return names.isEmpty ? "0" : names.joined(separator: " | ")
    }

    static func flagNames(_ value: UInt32, _ table: [(UInt32, String)]) -> [String] {
        table.filter { value & $0.0 != 0 }.map(\.1)
    }

    static func flagList64(_ value: UInt64, _ table: [(UInt64, String)]) -> String {
        let names = table.filter { value & $0.0 != 0 }.map(\.1)
        return names.isEmpty ? Fmt.hex(value) : names.joined(separator: " | ")
    }

    /// `CS_*` CodeDirectory flags (cs_blobs.h), without the prefix.
    static let csFlags: [(UInt32, String)] = [
        (0x1, "VALID"), (0x2, "ADHOC"), (0x4, "GET_TASK_ALLOW"), (0x8, "INSTALLER"), (0x10, "FORCED_LV"),
        (0x20, "INVALID_ALLOWED"), (0x100, "HARD"), (0x200, "KILL"), (0x400, "CHECK_EXPIRATION"),
        (0x800, "RESTRICT"), (0x1000, "ENFORCEMENT"), (0x2000, "REQUIRE_LV"), (0x4000, "ENTITLEMENTS_VALIDATED"),
        (0x8000, "NVRAM_UNRESTRICTED"), (0x10000, "RUNTIME"), (0x20000, "LINKER_SIGNED"),
    ]

    /// `CS_EXECSEG_*` flags, without the prefix.
    static let execSegFlags: [(UInt64, String)] = [
        (0x1, "MAIN_BINARY"), (0x10, "ALLOW_UNSIGNED"), (0x20, "DEBUGGER"), (0x40, "JIT"),
        (0x80, "SKIP_LV"), (0x100, "CAN_LOAD_CDHASH"), (0x200, "CAN_EXEC_CDHASH"),
    ]

    static func csMagicName(_ magic: UInt32) -> String {
        [0xFADE_0CC0: "CSMAGIC_EMBEDDED_SIGNATURE", 0xFADE_0C02: "CSMAGIC_CODEDIRECTORY",
         0xFADE_0C01: "CSMAGIC_REQUIREMENTS", 0xFADE_7171: "CSMAGIC_EMBEDDED_ENTITLEMENTS",
         0xFADE_7172: "CSMAGIC_EMBEDDED_DER_ENTITLEMENTS", 0xFADE_0B01: "CSMAGIC_BLOBWRAPPER",
         0xFADE_0C00: "CSMAGIC_REQUIREMENT", 0xFADE_8001: "CSMAGIC_LAUNCH_CONSTRAINT"][magic] ?? Fmt.hex(magic)
    }

    /// `CSSLOT_*` names.
    static func slotName(_ slot: UInt32) -> String {
        switch slot {
        case 0: "CSSLOT_CODEDIRECTORY"
        case 1: "CSSLOT_INFOSLOT"
        case 2: "CSSLOT_REQUIREMENTS"
        case 3: "CSSLOT_RESOURCEDIR"
        case 4: "CSSLOT_APPLICATION"
        case 5: "CSSLOT_ENTITLEMENTS"
        case 7: "CSSLOT_DER_ENTITLEMENTS"
        case 8: "CSSLOT_LAUNCH_CONSTRAINT_SELF"
        case 9: "CSSLOT_LAUNCH_CONSTRAINT_PARENT"
        case 10: "CSSLOT_LAUNCH_CONSTRAINT_RESPONSIBLE"
        case 11: "CSSLOT_LIBRARY_CONSTRAINT"
        case 0x1000...0x1004: "CSSLOT_ALTERNATE_CODEDIRECTORY_\(slot - 0x1000)"
        case 0x10000: "CSSLOT_SIGNATURESLOT"
        default: Fmt.hex(slot)
        }
    }

    static func hashTypeName(_ type: UInt8) -> String {
        switch type {
        case 1: "SHA-1"
        case 2: "SHA-256"
        case 3: "SHA-256 (truncated)"
        case 4: "SHA-384"
        default: "unknown"
        }
    }

    static func uuidString(_ bytes: [UInt8]) -> String {
        let hex = bytes.map { Fmt.hexPadded($0, 2) }.joined()
        guard hex.count == 32 else { return hex }
        return [hex.prefix(8), hex.dropFirst(8).prefix(4), hex.dropFirst(12).prefix(4),
                hex.dropFirst(16).prefix(4), hex.dropFirst(20)].map(String.init).joined(separator: "-")
    }
}
