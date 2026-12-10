import Foundation

/// A parsed Mach-O file: an optional fat header plus one or more slices. Immutable.
public struct MachOFile: Hashable, Sendable {
    public let name: String
    public let fileSize: Int
    public let fat: FatHeader?
    public let slices: [Slice]

    public init(name: String, fileSize: Int, fat: FatHeader?, slices: [Slice]) {
        self.name = name
        self.fileSize = fileSize
        self.fat = fat
        self.slices = slices
    }

    public var isUniversal: Bool { fat != nil }
}

/// `fat_header` and its `fat_arch` entries (big-endian on disk).
public struct FatHeader: Hashable, Sendable {
    public let archs: [FatArch]
    public init(archs: [FatArch]) { self.archs = archs }
}

/// One `fat_arch` entry.
public struct FatArch: Hashable, Sendable {
    public let cpu: CPUType
    public let offset: Int
    public let size: Int
    /// Alignment as a power of two.
    public let align: Int

    public init(cpu: CPUType, offset: Int, size: Int, align: Int) {
        self.cpu = cpu
        self.offset = offset
        self.size = size
        self.align = align
    }
}

/// One architecture's complete Mach-O image. Offsets in every child model are relative to the slice.
public struct Slice: Hashable, Sendable {
    public let cpu: CPUType
    /// Offset of the slice inside the (fat) file.
    public let fileOffset: Int
    public let header: MachHeader
    public let loadCommands: [LoadCommand]
    public let segments: [Segment]
    public let symbols: [Symbol]
    public let stringTable: StringTable
    public let indirectSymbols: [Int]
    public let dylibs: [Dylib]
    public let dylinker: String
    public let entryPoint: UInt64
    public let platform: String
    public let dyldInfoBlobs: [LinkeditBlob]
    public let codeSignature: CodeSignature
    public let chainedFixups: ChainedFixups
    public let exportsTrie: ExportTrieNode
    /// Every byte range with a known meaning, sorted by start.
    public let regions: [Region]
    public let bytes: [UInt8]

    public init(cpu: CPUType, fileOffset: Int, header: MachHeader, loadCommands: [LoadCommand],
                segments: [Segment], symbols: [Symbol], stringTable: StringTable, indirectSymbols: [Int],
                dylibs: [Dylib], dylinker: String, entryPoint: UInt64, platform: String,
                dyldInfoBlobs: [LinkeditBlob], codeSignature: CodeSignature, chainedFixups: ChainedFixups,
                exportsTrie: ExportTrieNode, regions: [Region], bytes: [UInt8]) {
        self.cpu = cpu
        self.fileOffset = fileOffset
        self.header = header
        self.loadCommands = loadCommands
        self.segments = segments
        self.symbols = symbols
        self.stringTable = stringTable
        self.indirectSymbols = indirectSymbols
        self.dylibs = dylibs
        self.dylinker = dylinker
        self.entryPoint = entryPoint
        self.platform = platform
        self.dyldInfoBlobs = dyldInfoBlobs
        self.codeSignature = codeSignature
        self.chainedFixups = chainedFixups
        self.exportsTrie = exportsTrie
        self.regions = regions
        self.bytes = bytes
    }

    public var size: Int { bytes.count }

    /// All sections across all segments, in load-command order.
    public var sections: [Section] { segments.flatMap(\.sections) }

    /// The segment whose file range contains `offset`.
    public func segment(containingFileOffset offset: Int) -> Segment? {
        segments.first { $0.fileSize > 0 && $0.fileRange.contains(offset) }
    }

    /// Maps a file offset to its VM address through the containing segment.
    public func vmAddress(forFileOffset offset: Int) -> UInt64? {
        guard let seg = segment(containingFileOffset: offset) else { return nil }
        return seg.vmAddr + UInt64(offset - seg.fileOff)
    }
}

/// `mach_header_64`.
public struct MachHeader: Hashable, Sendable {
    public let magic: UInt32
    public let magicName: String
    public let cpuSubtypeName: String
    public let fileType: String
    public let ncmds: Int
    public let sizeofcmds: Int
    public let flags: [String]
    public let fields: [FieldDescriptor]

    public init(magic: UInt32, magicName: String, cpuSubtypeName: String, fileType: String,
                ncmds: Int, sizeofcmds: Int, flags: [String], fields: [FieldDescriptor]) {
        self.magic = magic
        self.magicName = magicName
        self.cpuSubtypeName = cpuSubtypeName
        self.fileType = fileType
        self.ncmds = ncmds
        self.sizeofcmds = sizeofcmds
        self.flags = flags
        self.fields = fields
    }

    public static let size = 32
}
