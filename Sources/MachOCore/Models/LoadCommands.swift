import Foundation

/// A load command type: its `cmd` value from `<mach-o/loader.h>` and `LC_*` name. Open-ended: a
/// parser can describe commands this file has no constant for.
public struct LoadCommandKind: Hashable, Sendable {
    public let rawValue: UInt32
    /// `LC_*` constant name.
    public let name: String

    public init(rawValue: UInt32, name: String) {
        self.rawValue = rawValue
        self.name = name
    }

    public static let segment64 = LoadCommandKind(rawValue: 0x19, name: "LC_SEGMENT_64")
    public static let symtab = LoadCommandKind(rawValue: 0x2, name: "LC_SYMTAB")
    public static let dysymtab = LoadCommandKind(rawValue: 0xB, name: "LC_DYSYMTAB")
    public static let loadDylib = LoadCommandKind(rawValue: 0xC, name: "LC_LOAD_DYLIB")
    public static let idDylib = LoadCommandKind(rawValue: 0xD, name: "LC_ID_DYLIB")
    public static let loadDylinker = LoadCommandKind(rawValue: 0xE, name: "LC_LOAD_DYLINKER")
    public static let uuid = LoadCommandKind(rawValue: 0x1B, name: "LC_UUID")
    public static let codeSignature = LoadCommandKind(rawValue: 0x1D, name: "LC_CODE_SIGNATURE")
    public static let functionStarts = LoadCommandKind(rawValue: 0x26, name: "LC_FUNCTION_STARTS")
    public static let dataInCode = LoadCommandKind(rawValue: 0x29, name: "LC_DATA_IN_CODE")
    public static let sourceVersion = LoadCommandKind(rawValue: 0x2A, name: "LC_SOURCE_VERSION")
    public static let encryptionInfo64 = LoadCommandKind(rawValue: 0x2C, name: "LC_ENCRYPTION_INFO_64")
    public static let buildVersion = LoadCommandKind(rawValue: 0x32, name: "LC_BUILD_VERSION")
    public static let loadWeakDylib = LoadCommandKind(rawValue: 0x8000_0018, name: "LC_LOAD_WEAK_DYLIB")
    public static let rpath = LoadCommandKind(rawValue: 0x8000_001C, name: "LC_RPATH")
    public static let dyldInfoOnly = LoadCommandKind(rawValue: 0x8000_0022, name: "LC_DYLD_INFO_ONLY")
    public static let main = LoadCommandKind(rawValue: 0x8000_0028, name: "LC_MAIN")
    public static let dyldExportsTrie = LoadCommandKind(rawValue: 0x8000_0033, name: "LC_DYLD_EXPORTS_TRIE")
    public static let dyldChainedFixups = LoadCommandKind(rawValue: 0x8000_0034, name: "LC_DYLD_CHAINED_FIXUPS")
}

/// One load command: its kind, byte range and decoded fields.
public struct LoadCommand: Hashable, Sendable, Identifiable {
    /// Index in the load-command list.
    public let id: Int
    public let kind: LoadCommandKind
    public let offset: Int
    public let size: Int
    /// Short qualifier shown beside the name, e.g. `__TEXT` or `libSystem`.
    public let detail: String?
    /// Index into `Slice.segments` for `LC_SEGMENT_64`.
    public let segmentIndex: Int?
    public let fields: [FieldDescriptor]

    public init(id: Int, kind: LoadCommandKind, offset: Int, size: Int, detail: String?,
                segmentIndex: Int?, fields: [FieldDescriptor]) {
        self.id = id
        self.kind = kind
        self.offset = offset
        self.size = size
        self.detail = detail
        self.segmentIndex = segmentIndex
        self.fields = fields
    }

    public var range: Range<Int> { offset..<(offset + size) }
}

/// `segment_command_64` plus its sections.
public struct Segment: Hashable, Sendable {
    public let name: String
    public let vmAddr: UInt64
    public let vmSize: UInt64
    public let fileOff: Int
    public let fileSize: Int
    public let maxProt: VMProt
    public let initProt: VMProt
    public let flags: [String]
    public let sections: [Section]
    /// Index of the owning load command.
    public let loadCommandIndex: Int

    public init(name: String, vmAddr: UInt64, vmSize: UInt64, fileOff: Int, fileSize: Int,
                maxProt: VMProt, initProt: VMProt, flags: [String], sections: [Section], loadCommandIndex: Int) {
        self.name = name
        self.vmAddr = vmAddr
        self.vmSize = vmSize
        self.fileOff = fileOff
        self.fileSize = fileSize
        self.maxProt = maxProt
        self.initProt = initProt
        self.flags = flags
        self.sections = sections
        self.loadCommandIndex = loadCommandIndex
    }

    public var fileRange: Range<Int> { fileOff..<(fileOff + fileSize) }
    public var vmRange: Range<UInt64> { vmAddr..<(vmAddr + vmSize) }
}

/// `section_64`.
public struct Section: Hashable, Sendable {
    public let name: String
    public let segmentName: String
    public let address: UInt64
    public let size: Int
    public let offset: Int
    public let typeDescription: String
    public let kind: RegionKind
    /// File offset of this `section_64` header inside its segment command.
    public let headerOffset: Int
    /// Size of the header: 80 for `section_64`, 68 for `section`.
    public let headerSize: Int
    public let fields: [FieldDescriptor]

    public init(name: String, segmentName: String, address: UInt64, size: Int, offset: Int,
                typeDescription: String, kind: RegionKind, headerOffset: Int, headerSize: Int = Section.headerSize64,
                fields: [FieldDescriptor]) {
        self.name = name
        self.segmentName = segmentName
        self.address = address
        self.size = size
        self.offset = offset
        self.typeDescription = typeDescription
        self.kind = kind
        self.headerOffset = headerOffset
        self.headerSize = headerSize
        self.fields = fields
    }

    /// Size of a `section_64` header.
    public static let headerSize64 = 80
    public var headerRange: Range<Int> { headerOffset..<(headerOffset + headerSize) }
    public var fileRange: Range<Int> { offset..<(offset + size) }
}

/// A dependent library (`LC_LOAD_DYLIB`).
public struct Dylib: Hashable, Sendable {
    public let path: String
    public let ordinal: Int
    public let currentVersion: String
    public let compatibilityVersion: String

    public init(path: String, ordinal: Int, currentVersion: String, compatibilityVersion: String) {
        self.path = path
        self.ordinal = ordinal
        self.currentVersion = currentVersion
        self.compatibilityVersion = compatibilityVersion
    }

    /// `libSystem.B` from `/usr/lib/libSystem.B.dylib`.
    public var shortName: String {
        let file = (path as NSString).lastPathComponent
        return file.hasSuffix(".dylib") ? String(file.dropLast(6)) : file
    }
}

/// A data blob in `__LINKEDIT` referenced by a `linkedit_data_command` or `LC_SYMTAB`.
public struct LinkeditBlob: Hashable, Sendable {
    public let name: String
    public let offset: Int
    public let size: Int
    public let kind: RegionKind
    public let fields: [FieldDescriptor]

    public init(name: String, offset: Int, size: Int, kind: RegionKind, fields: [FieldDescriptor] = []) {
        self.name = name
        self.offset = offset
        self.size = size
        self.kind = kind
        self.fields = fields
    }

    public var range: Range<Int> { offset..<(offset + size) }
}
