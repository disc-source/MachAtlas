import Foundation

/// The load command types the explorer understands (`cmd` values from `<mach-o/loader.h>`).
public enum LoadCommandKind: UInt32, Hashable, Sendable, CaseIterable {
    case segment64 = 0x19
    case symtab = 0x2
    case dysymtab = 0xB
    case loadDylib = 0xC
    case idDylib = 0xD
    case loadDylinker = 0xE
    case uuid = 0x1B
    case codeSignature = 0x1D
    case functionStarts = 0x26
    case dataInCode = 0x29
    case sourceVersion = 0x2A
    case encryptionInfo64 = 0x2C
    case buildVersion = 0x32
    case loadWeakDylib = 0x8000_0018
    case rpath = 0x8000_001C
    case dyldInfoOnly = 0x8000_0022
    case main = 0x8000_0028
    case dyldExportsTrie = 0x8000_0033
    case dyldChainedFixups = 0x8000_0034

    /// `LC_*` constant name.
    public var name: String {
        switch self {
        case .segment64: "LC_SEGMENT_64"
        case .symtab: "LC_SYMTAB"
        case .dysymtab: "LC_DYSYMTAB"
        case .loadDylib: "LC_LOAD_DYLIB"
        case .idDylib: "LC_ID_DYLIB"
        case .loadDylinker: "LC_LOAD_DYLINKER"
        case .uuid: "LC_UUID"
        case .codeSignature: "LC_CODE_SIGNATURE"
        case .functionStarts: "LC_FUNCTION_STARTS"
        case .dataInCode: "LC_DATA_IN_CODE"
        case .sourceVersion: "LC_SOURCE_VERSION"
        case .encryptionInfo64: "LC_ENCRYPTION_INFO_64"
        case .buildVersion: "LC_BUILD_VERSION"
        case .loadWeakDylib: "LC_LOAD_WEAK_DYLIB"
        case .rpath: "LC_RPATH"
        case .dyldInfoOnly: "LC_DYLD_INFO_ONLY"
        case .main: "LC_MAIN"
        case .dyldExportsTrie: "LC_DYLD_EXPORTS_TRIE"
        case .dyldChainedFixups: "LC_DYLD_CHAINED_FIXUPS"
        }
    }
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
    public let fields: [FieldDescriptor]

    public init(name: String, segmentName: String, address: UInt64, size: Int, offset: Int,
                typeDescription: String, kind: RegionKind, headerOffset: Int, fields: [FieldDescriptor]) {
        self.name = name
        self.segmentName = segmentName
        self.address = address
        self.size = size
        self.offset = offset
        self.typeDescription = typeDescription
        self.kind = kind
        self.headerOffset = headerOffset
        self.fields = fields
    }

    public static let headerSize = 80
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
