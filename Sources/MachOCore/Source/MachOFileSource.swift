import Foundation

/// Anything that can produce a parsed `MachOFile`. The UI only depends on this protocol, so a real
/// parser (`parseMachO(bytes)` in the design) can replace the sample fixture without touching views.
public protocol MachOFileSource: Sendable {
    func load() throws -> MachOFile
}

/// Serves the built-in `hello` sample binary.
public struct SampleFileSource: MachOFileSource {
    public init() {}
    public func load() throws -> MachOFile { SampleHello.file }
}
