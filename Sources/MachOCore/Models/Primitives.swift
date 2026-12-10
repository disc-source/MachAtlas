import Foundation

/// VM protection bits of a segment (`vm_prot_t`): r = 1, w = 2, x = 4.
public struct VMProt: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let read = VMProt(rawValue: 1)
    public static let write = VMProt(rawValue: 2)
    public static let execute = VMProt(rawValue: 4)

    /// `r-x` style rendering.
    public var shortString: String {
        (contains(.read) ? "r" : "-") + (contains(.write) ? "w" : "-") + (contains(.execute) ? "x" : "-")
    }
}

/// CPU architecture of a slice: the `cputype` / `cpusubtype` pair from the header and its display name.
public struct CPUType: Hashable, Sendable {
    /// `cputype` (`cpu_type_t`).
    public let type: Int32
    /// `cpusubtype` with the capability bits masked off.
    public let subtype: Int32
    /// Name shown in the sidebar and toolbar, e.g. `arm64e`.
    public let name: String

    public init(type: Int32, subtype: Int32, name: String) {
        self.type = type
        self.subtype = subtype
        self.name = name
    }

    public static let arm64 = CPUType(type: 0x0100_000C, subtype: 0, name: "arm64")
    public static let x86_64 = CPUType(type: 0x0100_0007, subtype: 3, name: "x86_64")

    /// `cputype` field value.
    public var rawValue: UInt32 { UInt32(bitPattern: type) }
}

/// The bytes of a slice. Shares its storage (usually a memory-mapped file) instead of copying it,
/// and compares by identity: two buffers are equal when they are views of the same load.
public struct ByteBuffer: RandomAccessCollection, Hashable, Sendable {
    private final class Token: Sendable {}

    /// May be a slice of a larger `Data` (one architecture of a fat file); indices are rebased so
    /// that the buffer always counts from zero.
    private let storage: Data
    private let token: Token

    public init(_ data: Data) {
        storage = data
        token = Token()
    }

    public init(_ bytes: [UInt8]) { self.init(Data(bytes)) }

    public var startIndex: Int { 0 }
    public var endIndex: Int { storage.count }
    public subscript(i: Int) -> UInt8 { storage[storage.startIndex + i] }

    /// The bytes in `range`, sharing storage.
    public func data(_ range: Range<Int>) -> Data {
        storage[(storage.startIndex + range.lowerBound)..<(storage.startIndex + range.upperBound)]
    }

    public static func == (a: ByteBuffer, b: ByteBuffer) -> Bool { a.token === b.token }
    public func hash(into h: inout Hasher) { h.combine(ObjectIdentifier(token)) }
}

/// The kind of byte range a region of the file belongs to. Drives the colour tags across all views.
public enum RegionKind: String, Hashable, Sendable, CaseIterable {
    case header
    case loadCommands
    case textSection
    case dataSection
    case linkedit
    case codeSignature
    case zeroFill
    /// Alignment padding inside `__TEXT`.
    case textPadding
    /// Unused space inside `__DATA*`.
    case dataPadding
}

/// One decoded field of an on-disk structure: what the Structure view's field table lists.
public struct FieldDescriptor: Hashable, Sendable {
    /// File offset within the slice.
    public let offset: Int
    public let size: Int
    /// C declaration, e.g. `uint32_t cmdsize`.
    public let ctype: String
    /// Human name, e.g. `Command Size`.
    public let name: String
    /// Decoded value, e.g. `392` or `LC_SEGMENT_64`.
    public let display: String
    /// Stored big-endian (fat header, code signature).
    public let bigEndian: Bool
    /// Raw character array (shown as grouped bytes instead of an integer).
    public let isCharArray: Bool

    public init(offset: Int, size: Int, ctype: String, name: String, display: String,
                bigEndian: Bool = false, isCharArray: Bool = false) {
        self.offset = offset
        self.size = size
        self.ctype = ctype
        self.name = name
        self.display = display
        self.bigEndian = bigEndian
        self.isCharArray = isCharArray
    }

    public var range: Range<Int> { offset..<(offset + size) }
}

/// A contiguous labelled byte range of a slice. Used for the byte map, hex tinting and breakdowns.
public struct Region: Hashable, Sendable {
    public let label: String
    public let range: Range<Int>
    public let kind: RegionKind

    public init(label: String, range: Range<Int>, kind: RegionKind) {
        self.label = label
        self.range = range
        self.kind = kind
    }
}
