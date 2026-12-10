import Foundation

/// Result of re-hashing one code page and comparing it with its CodeDirectory slot.
public enum PageCheck: Hashable, Sendable {
    case pending, match, mismatch
}

/// One entry of the SuperBlob index, or a well-known slot that is absent.
public struct BlobIndexEntry: Hashable, Sendable {
    /// Slot type: 0 CodeDirectory, 2 Requirements, 5 Entitlements, 7 DER Entitlements, 0x10000 CMS.
    public let slot: UInt32
    public let name: String
    public let magic: UInt32
    /// Offset from the start of the SuperBlob; nil when the slot is absent.
    public let offset: Int?
    public let length: Int?
    /// Extra status text for absent slots ("no certificate").
    public let note: String?

    public init(slot: UInt32, name: String, magic: UInt32, offset: Int? = nil, length: Int? = nil, note: String? = nil) {
        self.slot = slot
        self.name = name
        self.magic = magic
        self.offset = offset
        self.length = length
        self.note = note
    }

    public var isPresent: Bool { offset != nil }
}

/// A decoded `CS_CodeDirectory` (version 0x20400 layout).
public struct CodeDirectory: Hashable, Sendable {
    /// Absolute offset of the blob in the slice, and its offset inside the SuperBlob.
    public let fileOffset: Int
    public let superBlobOffset: Int
    public let length: Int
    public let version: UInt32
    public let flags: UInt32
    public let flagNames: [String]
    public let hashOffset: Int
    public let identOffset: Int
    public let identifier: String
    public let teamID: String?
    public let nSpecialSlots: Int
    public let nCodeSlots: Int
    public let codeLimit: Int
    public let hashSize: Int
    public let hashType: UInt8
    public let pageSizeLog2: UInt8
    public let execSegBase: UInt64
    public let execSegLimit: UInt64
    public let execSegFlags: UInt64
    public let execSegFlagNames: [String]
    /// Stored hash of each code page, in slot order.
    public let pageHashes: [[UInt8]]
    /// SHA-256 of the CodeDirectory blob, truncated to 20 bytes.
    public let cdHash: [UInt8]

    public init(fileOffset: Int, superBlobOffset: Int, length: Int, version: UInt32, flags: UInt32,
                flagNames: [String], hashOffset: Int, identOffset: Int, identifier: String, teamID: String?,
                nSpecialSlots: Int, nCodeSlots: Int, codeLimit: Int, hashSize: Int, hashType: UInt8,
                pageSizeLog2: UInt8, execSegBase: UInt64, execSegLimit: UInt64, execSegFlags: UInt64,
                execSegFlagNames: [String], pageHashes: [[UInt8]], cdHash: [UInt8]) {
        self.fileOffset = fileOffset
        self.superBlobOffset = superBlobOffset
        self.length = length
        self.version = version
        self.flags = flags
        self.flagNames = flagNames
        self.hashOffset = hashOffset
        self.identOffset = identOffset
        self.identifier = identifier
        self.teamID = teamID
        self.nSpecialSlots = nSpecialSlots
        self.nCodeSlots = nCodeSlots
        self.codeLimit = codeLimit
        self.hashSize = hashSize
        self.hashType = hashType
        self.pageSizeLog2 = pageSizeLog2
        self.execSegBase = execSegBase
        self.execSegLimit = execSegLimit
        self.execSegFlags = execSegFlags
        self.execSegFlagNames = execSegFlagNames
        self.pageHashes = pageHashes
        self.cdHash = cdHash
    }

    public var pageSize: Int { 1 << Int(pageSizeLog2) }

    /// File range hashed by code slot `i` (the last page stops at `codeLimit`).
    public func pageRange(_ i: Int) -> Range<Int> {
        let start = i * pageSize
        return start..<min(start + pageSize, codeLimit)
    }

    /// Offset of hash slot `i` from the start of the CodeDirectory.
    public func hashSlotOffset(_ i: Int) -> Int { hashOffset + i * hashSize }

    public var hashTypeName: String {
        switch hashType {
        case 1: "SHA-1"
        case 2: "SHA-256"
        case 3: "SHA-256 (truncated)"
        case 4: "SHA-384"
        default: "unknown"
        }
    }
}

/// The embedded code signature: the `SuperBlob`, its index and the decoded CodeDirectory.
public struct CodeSignature: Hashable, Sendable {
    /// `ad-hoc`, `Developer ID`, ...
    public let kind: String
    /// Long form for the inspector ("Ad-hoc, no certificate").
    public let kindDescription: String
    public let signer: String
    /// `LC_CODE_SIGNATURE` dataoff / datasize.
    public let offset: Int
    public let size: Int
    public let magic: UInt32
    /// SuperBlob `length` (the rest of `size` is zero padding).
    public let length: Int
    public let count: Int
    /// The SuperBlob index plus the well-known slots that are absent.
    public let slots: [BlobIndexEntry]
    public let codeDirectory: CodeDirectory
    /// Byte ranges shown as outline children (SuperBlob header, CodeDirectory, ...).
    public let blobs: [LinkeditBlob]

    public init(kind: String, kindDescription: String, signer: String, offset: Int, size: Int, magic: UInt32,
                length: Int, count: Int, slots: [BlobIndexEntry], codeDirectory: CodeDirectory, blobs: [LinkeditBlob]) {
        self.kind = kind
        self.kindDescription = kindDescription
        self.signer = signer
        self.offset = offset
        self.size = size
        self.magic = magic
        self.length = length
        self.count = count
        self.slots = slots
        self.codeDirectory = codeDirectory
        self.blobs = blobs
    }

    public var padding: Int { size - length }

    /// Whether the slice has an `LC_CODE_SIGNATURE` at all.
    public var isPresent: Bool { size > 0 }

    /// The value for a slice without a code signature.
    public static let unsigned = CodeSignature(
        kind: "unsigned", kindDescription: "Not signed", signer: "none", offset: 0, size: 0, magic: 0,
        length: 0, count: 0, slots: [],
        codeDirectory: CodeDirectory(
            fileOffset: 0, superBlobOffset: 0, length: 0, version: 0, flags: 0, flagNames: [], hashOffset: 0,
            identOffset: 0, identifier: "", teamID: nil, nSpecialSlots: 0, nCodeSlots: 0, codeLimit: 0,
            hashSize: 0, hashType: 0, pageSizeLog2: 0, execSegBase: 0, execSegLimit: 0, execSegFlags: 0,
            execSegFlagNames: [], pageHashes: [], cdHash: []),
        blobs: [])
}
