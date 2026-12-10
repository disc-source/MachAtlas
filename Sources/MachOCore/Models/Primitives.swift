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

/// CPU architecture of a slice.
public enum CPUType: Hashable, Sendable {
    case arm64
    case x86_64

    /// Name shown in the sidebar and toolbar.
    public var name: String {
        switch self {
        case .arm64: "arm64"
        case .x86_64: "x86_64"
        }
    }

    /// `cputype` field value.
    public var rawValue: UInt32 {
        switch self {
        case .arm64: 0x0100_000C
        case .x86_64: 0x0100_0007
        }
    }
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
