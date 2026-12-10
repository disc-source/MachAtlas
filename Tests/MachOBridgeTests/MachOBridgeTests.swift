import Foundation
import MachOBridge
import MachOCore
@testable import MachOUI
import Testing

// MARK: - Helpers

private func tempDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("MachOBridgeTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// Runs `xcrun <tool> args`; false if the tool is unavailable or fails.
@discardableResult
private func xcrun(_ args: [String]) -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    p.arguments = args
    p.standardError = FileHandle.nullDevice
    p.standardOutput = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

/// Compiles C source with clang; nil when no compiler is available.
private func compile(_ source: String, args: [String], in dir: URL, name: String) throws -> URL? {
    let src = dir.appendingPathComponent(name + ".c")
    try source.write(to: src, atomically: true, encoding: .utf8)
    let out = dir.appendingPathComponent(name)
    return xcrun(["clang"] + args + [src.path, "-o", out.path]) ? out : nil
}

private let helloSource = """
#include <stdio.h>
int main(void) { printf("Hello, world\\n"); return 0; }
"""

/// Regions must be sorted, non-overlapping, inside the slice, and cover it end to end.
private func expectRegionsTile(_ s: Slice, sourceLocation: SourceLocation = #_sourceLocation) {
    var cursor = 0
    for r in s.regions {
        #expect(r.range.lowerBound == cursor, "gap or overlap before \(r.label) at \(r.range)", sourceLocation: sourceLocation)
        #expect(!r.range.isEmpty, sourceLocation: sourceLocation)
        cursor = r.range.upperBound
    }
    #expect(cursor == s.size, sourceLocation: sourceLocation)
}

/// Runs every view's selectors and resolves every outline node of every slice: the whole UI layer,
/// minus SwiftUI, over a real file.
@MainActor
private func exerciseUI(_ file: MachOFile, sourceLocation: SourceLocation = #_sourceLocation) {
    for sliceIdx in file.slices.indices {
        var state = ExplorerState(file: file)
        ExplorerReducer.reduce(&state, .selectSlice(sliceIdx), file: file)
        #expect(state.sliceIdx == sliceIdx, sourceLocation: sourceLocation)
        let s = file.slices[sliceIdx]

        for view in ExplorerView.allCases {
            ExplorerReducer.reduce(&state, .setView(view), file: file)
            _ = ChromeSelectors.sidebar(file, state)
            _ = ChromeSelectors.toolbar(file, state)
            guard ChromeSelectors.unavailableMessage(file, state) == nil else { continue }
            switch view {
            case .structure: _ = StructureSelectors.screen(file, state)
            case .layout: _ = LayoutSelectors.screen(file, state)
            case .symbols: _ = SymbolSelectors.screen(file, state)
            case .signature: _ = SignatureSelectors.screen(file, state)
            }
        }

        var nodes: [NodeID] = [.header, .loadCommandsGroup, .sectionsGroup, .dyldInfoGroup, .symbolsGroup, .signatureGroup]
        nodes += s.loadCommands.map { .loadCommand($0.id) }
        nodes += s.sections.indices.map { .section($0) }
        nodes += s.dyldInfoBlobs.indices.map { .dyldInfo($0) }
        nodes += s.symbols.prefix(200).map { .symbol($0.id) }
        nodes += s.codeSignature.blobs.indices.map { .signatureBlob($0) }
        ExplorerReducer.reduce(&state, .setView(.structure), file: file)
        for node in nodes {
            let detail = NodeResolver.resolve(node, in: s)
            for field in detail.fields {
                #expect(field.range.upperBound <= s.size, "\(node) field \(field.name) past the end",
                        sourceLocation: sourceLocation)
            }
            ExplorerReducer.reduce(&state, .selectNode(node), file: file)
            if state.view == .structure {
                for i in detail.fields.indices.prefix(40) {
                    ExplorerReducer.reduce(&state, .selectField(i), file: file)
                    _ = StructureSelectors.screen(file, state)
                }
            }
            ExplorerReducer.reduce(&state, .setView(.structure), file: file)
        }
        for offset in stride(from: 0, to: s.size, by: max(1, s.size / 64)) {
            ExplorerReducer.reduce(&state, .selectOffset(offset), file: file)
            _ = StructureSelectors.screen(file, state)
        }
    }
}

// MARK: - Tests

@Suite("Parser bridge")
@MainActor
struct MachOBridgeTests {
    @Test func compiledHelloHasTheSampleShape() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let exe = try compile(helloSource, args: ["-arch", "arm64"], in: dir, name: "hello") else { return }
        let file = try ParserFileSource(url: exe).load()

        #expect(file.name == "hello")
        #expect(!file.isUniversal)
        #expect(file.warnings.isEmpty, "\(file.warnings)")
        let s = try #require(file.slices.first)
        #expect(s.cpu.name == "arm64")
        #expect(s.header.is64Bit && s.header.fileType == "MH_EXECUTE")
        #expect(s.header.fields.map(\.name) == ["Magic", "CPU Type", "CPU Subtype", "File Type",
                                                 "Number of Commands", "Size of Commands", "Flags", "Reserved"])
        #expect(s.header.fields.first?.display == "MH_MAGIC_64")
        #expect(s.segments.map(\.name).starts(with: ["__PAGEZERO", "__TEXT"]))
        #expect(s.segments.last?.name == "__LINKEDIT")
        #expect(s.sections.contains { $0.name == "__text" && $0.kind == .textSection })
        #expect(s.symbols.contains { $0.name == "_main" && $0.visibility == .exported })
        #expect(s.symbols.contains { $0.name == "_printf" && $0.visibility == .imported && $0.libraryOrdinal == 1 })
        #expect(s.dylibs.map(\.path) == ["/usr/lib/libSystem.B.dylib"])
        #expect(s.dylinker == "/usr/lib/dyld")
        #expect(s.platform.hasPrefix("macOS"))
        #expect(s.entryPoint == s.symbols.first { $0.name == "_main" }?.nValue)

        // Load commands carry their trailing strings and readable values.
        let dylib = try #require(s.loadCommands.first { $0.kind.name == "LC_LOAD_DYLIB" })
        #expect(dylib.fields.contains { $0.name == "Name" && $0.display == "/usr/lib/libSystem.B.dylib" })
        #expect(dylib.fields.contains { $0.name == "Command" && $0.display == "LC_LOAD_DYLIB" })
        let text = try #require(s.segments.first { $0.name == "__TEXT" })
        #expect(s.loadCommands[text.loadCommandIndex].fields.contains { $0.name == "Segment Name" && $0.display == "__TEXT" })
        #expect(text.maxProt == [.read, .execute])

        // Linker-signed, ad-hoc, and every page verifies.
        let sig = s.codeSignature
        #expect(sig.isPresent && sig.kind == "ad-hoc" && sig.signer == "Linker (ld)")
        #expect(sig.codeDirectory.identifier == "hello")
        #expect(sig.codeDirectory.cdHash.count == 20)
        #expect(sig.slots.contains { $0.slot == 0 && $0.isPresent })
        #expect(sig.slots.contains { $0.slot == 0x10000 && !$0.isPresent })
        for page in 0..<sig.codeDirectory.nCodeSlots {
            #expect(SignatureVerifier.check(s, page: page) == .match)
        }

        // Chained fixups bind _printf; the exports trie holds _main.
        #expect(s.chainedFixups.pages.flatMap(\.entries).contains { $0.description.contains("_printf") })
        #expect(SymbolSelectors.trieOffset(s.exportsTrie, name: "_main") != nil)
        #expect(s.dyldInfoBlobs.map(\.name).contains("Chained fixups"))

        expectRegionsTile(s)
        exerciseUI(file)
    }

    @Test func universalSystemBinaryVerifies() throws {
        let file = try ParserFileSource(url: URL(fileURLWithPath: "/bin/ls")).load()
        #expect(file.warnings.isEmpty, "\(file.warnings)")
        guard file.isUniversal else { return }
        #expect(file.slices.count == file.fat?.archs.count)
        #expect(Set(file.slices.map(\.cpu.name)).isSuperset(of: ["x86_64", "arm64e"]))
        for s in file.slices {
            #expect(s.codeSignature.kind == "Apple")
            #expect(s.codeSignature.codeDirectory.identifier == "com.apple.ls")
            for page in 0..<s.codeSignature.codeDirectory.nCodeSlots {
                #expect(SignatureVerifier.check(s, page: page) == .match, "\(s.cpu.name) page \(page)")
            }
            expectRegionsTile(s)
        }
        exerciseUI(file)
    }

    @Test func bindFixupsNameTheirSymbol() throws {
        // /bin/ls uses chained fixups on arm64e; each bind names an imported symbol of the slice.
        let file = try ParserFileSource(url: URL(fileURLWithPath: "/bin/ls")).load()
        let entries = file.slices.flatMap { s in s.chainedFixups.pages.flatMap(\.entries).map { (s, $0) } }
        let binds = entries.filter { $0.1.bindName != nil }
        guard !binds.isEmpty else { return } // no chained binds on this macOS's /bin/ls
        for (s, e) in binds {
            let name = try #require(e.bindName)
            #expect(e.description.contains("→ \(name) ·"), "\(e.description)")
            #expect(s.symbols.contains { $0.visibility == .imported && $0.name == name }, "\(name)")
        }
        #expect(entries.filter { $0.1.description.contains("rebase") }.allSatisfy { $0.1.bindName == nil })
    }

    @Test func truncatedFileLoadsWithWarnings() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let exe = try compile(helloSource, args: ["-arch", "arm64"], in: dir, name: "hello") else { return }
        let full = try Data(contentsOf: exe)
        let original = try ParserFileSource(url: exe).load()
        let sig = try #require(original.slices.first).codeSignature
        // Cut the file inside __LINKEDIT, before the symbol table ends and the signature starts.
        let symbolEnd = try #require(original.slices.first?.symbols.last).entryRange.upperBound
        let cut = dir.appendingPathComponent("hello-cut")
        try full.prefix(min(symbolEnd - 8, sig.offset)).write(to: cut)

        let file = try ParserFileSource(url: cut).load()
        #expect(!file.warnings.isEmpty)
        let s = try #require(file.slices.first)
        #expect(s.symbols.count < original.slices[0].symbols.count)
        expectRegionsTile(s)
        exerciseUI(file)
    }

    @Test func objectFileHasNoSignatureView() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let obj = try compile(helloSource, args: ["-arch", "x86_64", "-c"], in: dir, name: "hello.o") else { return }
        let file = try ParserFileSource(url: obj).load()
        let s = try #require(file.slices.first)
        #expect(s.header.fileType == "MH_OBJECT")
        #expect(!s.codeSignature.isPresent)
        var state = ExplorerState(file: file)
        #expect(state.nodeID == .header || s.segments.contains { $0.name == "__TEXT" })
        ExplorerReducer.reduce(&state, .setView(.signature), file: file)
        #expect(ChromeSelectors.unavailableMessage(file, state) != nil)
        expectRegionsTile(s)
        exerciseUI(file)
    }

    @Test func staticArchiveIsReportedNotShown() throws {
        let dir = try tempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        guard let obj = try compile(helloSource, args: ["-c"], in: dir, name: "hello.o") else { return }
        let archive = dir.appendingPathComponent("libhello.a")
        guard xcrun(["libtool", "-static", "-o", archive.path, obj.path]) else { return }
        #expect(throws: MachOBridgeError.self) { try ParserFileSource(url: archive).load() }
    }

    @Test func bundlesOpenTheirExecutable() throws {
        let url = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let file = try ParserFileSource(url: url).load()
        #expect(file.name == "Calculator.app › Calculator")
        #expect(!file.slices.isEmpty)
    }
}

// MARK: - File peek

@Suite("File peek")
struct FilePeekTests {
    @Test func readsUniversalArchs() {
        var bytes: [UInt8] = []
        func be32(_ v: UInt32) { bytes += withUnsafeBytes(of: v.bigEndian, Array.init) }
        be32(0xCAFE_BABE); be32(2)
        be32(0x0100_0007); be32(3); be32(0x4000); be32(0x100); be32(14) // x86_64
        be32(0x0100_000C); be32(0); be32(0x8000); be32(0x100); be32(14) // arm64
        #expect(FilePeek.sliceArchs(in: Data(bytes)) == ["x86_64", "arm64"])
    }

    @Test func thinOrUnreadableIsEmpty() {
        #expect(FilePeek.sliceArchs(in: Data([0xCF, 0xFA, 0xED, 0xFE, 0, 0, 0, 0])).isEmpty)
        #expect(FilePeek.sliceArchs(in: Data([1, 2])).isEmpty)
        #expect(FilePeek.sliceArchs(of: URL(fileURLWithPath: "/nonexistent/file")).isEmpty)
    }

    @Test func realUniversalBinary() {
        let archs = FilePeek.sliceArchs(of: URL(fileURLWithPath: "/usr/bin/true"))
        // System binaries are universal on current macOS; skip quietly where they are not.
        if !archs.isEmpty { #expect(archs.count > 1) }
    }
}
