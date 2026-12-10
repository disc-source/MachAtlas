import CryptoKit
import Foundation

/// Re-hashes code pages and compares them with the CodeDirectory. Pure and thread-safe: the UI runs
/// it off the main actor and feeds the results back as actions.
public enum SignatureVerifier {
    public static func sha256(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        Array(SHA256.hash(data: Data(bytes)))
    }

    /// Checks one code slot of a slice.
    public static func check(_ slice: Slice, page: Int) -> PageCheck {
        let cd = slice.codeSignature.codeDirectory
        guard cd.pageHashes.indices.contains(page) else { return .mismatch }
        let range = cd.pageRange(page)
        guard range.upperBound <= slice.bytes.count else { return .mismatch }
        let digest = sha256(slice.bytes[range])
        return Array(digest.prefix(cd.hashSize)) == cd.pageHashes[page] ? .match : .mismatch
    }
}
