import CryptoKit
import Foundation

/// Re-hashes code pages and compares them with the CodeDirectory. Pure and thread-safe: the UI runs
/// it off the main actor and feeds the results back as actions.
public enum SignatureVerifier {
    public static func sha256(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        Array(SHA256.hash(data: Data(bytes)))
    }

    public static func sha256(_ data: Data) -> [UInt8] {
        Array(SHA256.hash(data: data))
    }

    /// The digest of `data` with a CodeDirectory `hashType` (1 SHA-1, 2/3 SHA-256, 4 SHA-384).
    public static func digest(_ data: Data, hashType: UInt8) -> [UInt8]? {
        switch hashType {
        case 1: Array(Insecure.SHA1.hash(data: data))
        case 2, 3: Array(SHA256.hash(data: data))
        case 4: Array(SHA384.hash(data: data))
        default: nil
        }
    }

    /// Checks one code slot of a slice.
    public static func check(_ slice: Slice, page: Int) -> PageCheck {
        let cd = slice.codeSignature.codeDirectory
        guard cd.pageHashes.indices.contains(page), cd.pageSize > 0 else { return .mismatch }
        let range = cd.pageRange(page)
        guard !range.isEmpty, range.upperBound <= slice.bytes.count,
              let digest = digest(slice.bytes.data(range), hashType: cd.hashType) else { return .mismatch }
        return Array(digest.prefix(cd.hashSize)) == cd.pageHashes[page] ? .match : .mismatch
    }
}
