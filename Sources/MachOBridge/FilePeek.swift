import Foundation
import MachOParser

/// A quick look at a file before it is opened: reads only the fat header, so the welcome window can
/// ask which slice of a universal binary to open without parsing the whole file.
public enum FilePeek {
    /// Architecture names of a universal binary's slices, in file order. Empty for a thin file or
    /// one that cannot be read; those open without asking. Bundles resolve to their main binary.
    public static func sliceArchs(of url: URL) -> [String] {
        let resolved = BinaryFile.resolveBundle(url)
        guard let handle = try? FileHandle(forReadingFrom: resolved) else { return [] }
        defer { try? handle.close() }
        // 8-byte header + at most 44 entries of 32 bytes (see `BinaryFile`'s Java class check).
        guard let head = try? handle.read(upToCount: 8 + 44 * 32) else { return [] }
        return sliceArchs(in: head)
    }

    /// `sliceArchs(of:)` on bytes already read from the start of a file.
    public static func sliceArchs(in head: Data) -> [String] {
        let r = ByteReader(head)
        guard let header = try? Raw.FatHeader.decode(from: r, at: 0) else { return [] }
        let magic = header.value.magic
        guard magic == Magic.fat || magic == Magic.fat64 else { return [] }
        let count = Int(header.value.nfat_arch)
        guard count > 0, count < 45 else { return [] }
        let is64 = magic == Magic.fat64
        let entrySize = is64 ? Raw.FatArch64.byteSize : Raw.FatArch.byteSize
        var names: [String] = []
        for i in 0..<count {
            let o = Raw.FatHeader.byteSize + i * entrySize
            if is64 {
                guard let a = try? Raw.FatArch64.decode(from: r, at: o) else { break }
                names.append(Raw.FatArchVariant.arch64(a.value).name)
            } else {
                guard let a = try? Raw.FatArch.decode(from: r, at: o) else { break }
                names.append(Raw.FatArchVariant.arch32(a.value).name)
            }
        }
        return names
    }
}
