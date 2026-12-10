import Foundation

/// How a symbol participates in linking.
public enum SymbolVisibility: String, Hashable, Sendable, CaseIterable {
    case exported
    case imported
    case local
}

/// One `nlist_64` entry.
public struct Symbol: Hashable, Sendable, Identifiable {
    public let id: Int
    public let name: String
    public let nType: UInt8
    public let nSect: UInt8
    public let nDesc: UInt16
    public let nValue: UInt64
    public let nStrx: Int
    public let visibility: SymbolVisibility
    /// Ordinal of the library an undefined symbol binds to.
    public let libraryOrdinal: Int?
    /// File offset of this `nlist_64` entry.
    public let entryOffset: Int
    /// Size of the entry: 16 for `nlist_64`, 12 for `nlist`.
    public let entrySize: Int
    public let fields: [FieldDescriptor]

    public init(id: Int, name: String, nType: UInt8, nSect: UInt8, nDesc: UInt16, nValue: UInt64,
                nStrx: Int, visibility: SymbolVisibility, libraryOrdinal: Int?, entryOffset: Int,
                entrySize: Int = Symbol.entrySize64, fields: [FieldDescriptor]) {
        self.id = id
        self.name = name
        self.nType = nType
        self.nSect = nSect
        self.nDesc = nDesc
        self.nValue = nValue
        self.nStrx = nStrx
        self.visibility = visibility
        self.libraryOrdinal = libraryOrdinal
        self.entryOffset = entryOffset
        self.entrySize = entrySize
        self.fields = fields
    }

    /// Size of an `nlist_64` entry.
    public static let entrySize64 = 16
    public var entryRange: Range<Int> { entryOffset..<(entryOffset + entrySize) }

    /// `N_SECT | N_EXT` style decoding of `n_type`.
    public var typeDescription: String {
        let base: String = switch nType & 0x0E {
        case 0x0: "N_UNDF"
        case 0x2: "N_ABS"
        case 0xE: "N_SECT"
        case 0xC: "N_PBUD"
        case 0xA: "N_INDR"
        default: "0x" + String(nType & 0x0E, radix: 16)
        }
        var parts = [base]
        if nType & 0x10 != 0 { parts.append("N_PEXT") }
        if nType & 0x01 != 0 { parts.append("N_EXT") }
        return parts.joined(separator: " | ")
    }
}

/// One NUL-terminated string (or trailing padding) in the string table.
public struct StringTableEntry: Hashable, Sendable {
    public let offset: Int
    public let text: String
    public let isPadding: Bool

    public init(offset: Int, text: String, isPadding: Bool = false) {
        self.offset = offset
        self.text = text
        self.isPadding = isPadding
    }
}

/// The symbol string table.
public struct StringTable: Hashable, Sendable {
    public let offset: Int
    public let size: Int
    public let entries: [StringTableEntry]

    public init(offset: Int, size: Int, entries: [StringTableEntry]) {
        self.offset = offset
        self.size = size
        self.entries = entries
    }
}

/// One fixup in a chained-fixup page chain.
public struct ChainedFixupEntry: Hashable, Sendable {
    public let address: UInt64
    public let raw: UInt64
    public let description: String
    /// The imported symbol a bind fixup points at; nil for rebases and unresolved binds.
    public let bindName: String?

    public init(address: UInt64, raw: UInt64, description: String, bindName: String? = nil) {
        self.address = address
        self.raw = raw
        self.description = description
        self.bindName = bindName
    }
}

/// A page with a fixup chain.
public struct ChainedFixupPage: Hashable, Sendable {
    public let segment: String
    public let page: Int
    public let pointerFormat: String
    public let entries: [ChainedFixupEntry]

    public init(segment: String, page: Int, pointerFormat: String, entries: [ChainedFixupEntry]) {
        self.segment = segment
        self.page = page
        self.pointerFormat = pointerFormat
        self.entries = entries
    }
}

/// `LC_DYLD_CHAINED_FIXUPS` payload.
public struct ChainedFixups: Hashable, Sendable {
    public let offset: Int
    public let size: Int
    public let version: Int
    public let pages: [ChainedFixupPage]

    public init(offset: Int, size: Int, version: Int, pages: [ChainedFixupPage]) {
        self.offset = offset
        self.size = size
        self.version = version
        self.pages = pages
    }
}

/// A node of the exports trie.
public struct ExportTrieNode: Hashable, Sendable {
    /// Edge label leading into this node (empty for the root).
    public let edge: String
    /// Image offset of a terminal export.
    public let terminalOffset: UInt64?
    public let children: [ExportTrieNode]

    public init(edge: String, terminalOffset: UInt64? = nil, children: [ExportTrieNode] = []) {
        self.edge = edge
        self.terminalOffset = terminalOffset
        self.children = children
    }
}
