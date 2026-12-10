import Foundation
import MachOCore
import MachOParser

/// Loads a file from disk through MachOParser. The file is memory-mapped; slices share its bytes.
/// `load()` does all the parsing, so call it off the main actor.
public struct ParserFileSource: MachOFileSource {
    public let url: URL
    public var limits: MachOFileMapper.Limits

    public init(url: URL, limits: MachOFileMapper.Limits = MachOFileMapper.Limits()) {
        self.url = url
        self.limits = limits
    }

    public func load() throws -> MachOFile {
        let file = try BinaryFile(contentsOf: url)
        // Bundles resolve to their main binary; show the bundle's name with the binary's.
        let resolved = URL(fileURLWithPath: file.path)
        let name = resolved.lastPathComponent == url.lastPathComponent
            ? url.lastPathComponent
            : "\(url.lastPathComponent) › \(resolved.lastPathComponent)"
        return try MachOFileMapper.map(file, name: name, limits: limits)
    }
}
