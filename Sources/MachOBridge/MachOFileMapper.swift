import Foundation
import MachOCore
import MachOParser

/// Why a file could not be shown.
public enum MachOBridgeError: Error, Equatable, CustomStringConvertible {
    /// The file parsed, but has no Mach-O image the explorer can show (for example a static
    /// archive, or a fat file whose every slice failed).
    case nothingToShow(String)

    public var description: String {
        switch self {
        case let .nothingToShow(reason): reason
        }
    }
}

/// Builds the explorer's immutable `MachOFile` from a parsed `BinaryFile`.
///
/// Reads `MachOImage`'s direct accessors (load commands, segments, tables) rather than walking with
/// `MachOWalker`: the explorer needs a complete, indexed snapshot, which those accessors already are.
public enum MachOFileMapper {
    /// Caps that keep huge binaries responsive: tables past these sizes are shown truncated and a
    /// warning says so.
    public struct Limits: Sendable {
        public var stringTableEntries = 5_000
        public var fixupEntries = 5_000
        public var hashSlotFields = 256

        public init() {}
    }

    public static func map(_ file: BinaryFile, name: String, limits: Limits = Limits()) throws -> MachOFile {
        var warnings: [String] = []
        var slices: [Slice] = []
        var archs: [FatArch] = []
        for s in file.slices {
            let label = file.slices.count > 1 ? "\(s.archName) slice: " : ""
            switch s.content {
            case let .machO(image):
                var sliceWarnings: [String] = []
                let slice = map(image, fileOffset: s.offset, limits: limits, warnings: &sliceWarnings)
                warnings += sliceWarnings.map { label + $0 }
                slices.append(slice)
                if let arch = s.rawArch?.value {
                    archs.append(FatArch(cpu: slice.cpu, offset: s.offset, size: s.size, align: Int(arch.alignment)))
                }
            case let .archive(archive):
                let images = archive.members.filter { $0.image != nil }.count
                warnings.append(label + "static archive with \(archive.members.count) members (\(images) object files) is not shown")
            case let .failed(error):
                warnings.append(label + "could not be read: \(error)")
            }
        }
        guard !slices.isEmpty else {
            let reason: String
            if file.format == .archive {
                reason = "\(name) is a static library (ar archive). Opening archive members is not supported yet."
            } else {
                reason = "\(name) has no Mach-O slice that could be read." +
                    (warnings.isEmpty ? "" : " " + warnings.joined(separator: "; "))
            }
            throw MachOBridgeError.nothingToShow(reason)
        }
        let fat: FatHeader? = if case .universal = file.format { FatHeader(archs: archs) } else { nil }
        return MachOFile(name: name, fileSize: file.size, fat: fat, slices: slices, warnings: warnings)
    }

    // MARK: - Slice

    static func map(_ image: MachOImage, fileOffset: Int, limits: Limits, warnings: inout [String]) -> Slice {
        warnings += image.warnings
        let raw = image.header
        let cpu = CPUType(type: raw.cpuType, subtype: raw.cpuSubtype & 0x00FF_FFFF, name: raw.cpuName)
        let header = mapHeader(image)
        let (commands, segments) = mapCommands(image)
        let tables = TableMapper(image: image, limits: limits)
        let symbols = tables.symbols(&warnings)
        let codeSignature = tables.codeSignature(&warnings)
        return Slice(
            cpu: cpu,
            fileOffset: fileOffset,
            header: header,
            loadCommands: commands,
            segments: segments,
            symbols: symbols,
            stringTable: tables.stringTable(&warnings),
            indirectSymbols: tables.indirectSymbols(&warnings),
            dylibs: image.linkedLibraries.enumerated().map { i, lib in
                Dylib(path: lib.path, ordinal: i + 1, currentVersion: lib.currentVersion.description,
                      compatibilityVersion: lib.compatibilityVersion.description)
            },
            dylinker: image.dylinker ?? "",
            entryPoint: image.entryPoint ?? 0,
            platform: platform(image),
            dyldInfoBlobs: tables.dyldInfoBlobs(),
            codeSignature: codeSignature,
            chainedFixups: tables.chainedFixups(&warnings),
            exportsTrie: tables.exportsTrie(&warnings),
            regions: regions(image, segments: segments, header: header),
            bytes: ByteBuffer(image.reader.allData))
    }

    // MARK: - Header and load commands

    static func mapHeader(_ image: MachOImage) -> MachHeader {
        let raw = image.header
        let layout = raw.layout
        let fields = (try? image.rawHeader.fields(in: image.reader)) ?? []
        return MachHeader(
            magic: raw.magic,
            magicName: raw.is64Bit ? "MH_MAGIC_64" : "MH_MAGIC",
            cpuSubtypeName: FieldFormatter.cpuSubtypeName(type: raw.cpuType, subtype: raw.cpuSubtype),
            fileType: "MH_" + raw.fileTypeName,
            ncmds: Int(raw.commandCount),
            sizeofcmds: Int(raw.commandsSize),
            flags: FieldFormatter.flagNames(raw.flags, HeaderFlag.table),
            fields: FieldFormatter.descriptors(fields, struct: layout.structName, cpuType: raw.cpuType),
            size: raw.byteSize)
    }

    static func mapCommands(_ image: MachOImage) -> ([LoadCommand], [Segment]) {
        var commands: [LoadCommand] = []
        var segments: [Segment] = []
        for spanned in image.loadCommands {
            let c = spanned.value
            var segmentIndex: Int?
            var detail: String?
            var fields = FieldFormatter.descriptors(spanned.fields(in: image.reader), struct: c.layout.structName)
            fields += trailingFields(spanned, image: image)

            switch c.payload {
            case let .segment(seg):
                segmentIndex = segments.count
                detail = seg.name
                segments.append(mapSegment(seg, commandIndex: c.index, image: image))
            case let .dylib(_, path), let .dylibUse(_, path):
                detail = Dylib(path: path, ordinal: 0, currentVersion: "", compatibilityVersion: "").shortName
            case let .rpath(_, path):
                detail = path
            case let .linkeditData(d) where d.datasize > 0:
                detail = Fmt.size(d.datasize)
            default:
                break
            }
            commands.append(LoadCommand(
                id: c.index, kind: LoadCommandKind(rawValue: c.cmd, name: LC.name(c.cmd)),
                offset: spanned.span.offset, size: spanned.span.size, detail: detail,
                segmentIndex: segmentIndex, fields: fields))
        }
        return (commands, segments)
    }

    /// Fields after a command's fixed struct: its `lc_str` string, or build tool entries.
    static func trailingFields(_ spanned: Spanned<Raw.LoadCommand>, image: MachOImage) -> [FieldDescriptor] {
        let c = spanned.value
        let start = spanned.span.offset
        let size = spanned.span.size
        switch c.payload {
        case let .buildVersion(_, tools):
            return tools.flatMap { tool in
                (try? tool.fields(in: image.reader)).map {
                    FieldFormatter.descriptors($0, struct: Raw.BuildToolVersion.layout.structName)
                } ?? []
            }
        case let .dylib(d, text):
            return string(text, at: Int(d.dylib.name), start: start, size: size)
        case let .dylibUse(d, text):
            return string(text, at: Int(d.nameoff), start: start, size: size)
        case let .dylinker(d, text):
            return string(text, at: Int(d.name), start: start, size: size)
        case let .rpath(r, text):
            return string(text, at: Int(r.path), start: start, size: size, name: "Path")
        case let .subFramework(_, text), let .subClient(_, text), let .subUmbrella(_, text),
             let .subLibrary(_, text), let .targetTriple(_, text), let .fvmlib(_, text), let .fvmfile(_, text),
             let .filesetEntry(_, text):
            // These all keep their single lc_str right after the fixed struct.
            let fixed = c.layout.byteSize
            return string(text, at: fixed, start: start, size: size)
        default:
            return []
        }
    }

    private static func string(_ text: String, at offset: Int, start: Int, size: Int,
                               name: String = "Name") -> [FieldDescriptor] {
        guard offset > 0, offset < size else { return [] }
        return [FieldFormatter.string(text, offset: start + offset, size: size - offset, name: name)]
    }

    static func mapSegment(_ seg: Raw.SegmentVariant, commandIndex: Int, image: MachOImage) -> Segment {
        let sections = seg.sections.map { spanned -> Section in
            let s = spanned.value
            let fields = (try? spanned.fields(in: image.reader)) ?? []
            let zeroFill = s.isZeroFill
            return Section(
                name: s.name, segmentName: s.segmentName, address: s.address,
                size: Int(clamping: s.size), offset: Int(s.offset),
                typeDescription: sectionDescription(s),
                kind: zeroFill ? .zeroFill : (s.segmentName == "__TEXT" ? .textSection : .dataSection),
                headerOffset: spanned.span.offset, headerSize: spanned.span.size,
                fields: FieldFormatter.descriptors(fields, struct: s.layout.structName))
        }
        let flags = FieldFormatter.flagNames(seg.flags, SegmentFlag.table).map { $0 == "READONLY" ? "SG_READ_ONLY" : "SG_" + $0 }
        return Segment(
            name: seg.name, vmAddr: seg.vmAddress, vmSize: seg.vmSize,
            fileOff: Int(clamping: seg.fileOffset), fileSize: Int(clamping: seg.fileSize),
            maxProt: VMProt(rawValue: UInt32(bitPattern: seg.maxProtection) & 0x7),
            initProt: VMProt(rawValue: UInt32(bitPattern: seg.initialProtection) & 0x7),
            flags: flags, sections: sections, loadCommandIndex: commandIndex)
    }

    /// `Regular · pure instructions`, `Symbol stubs · 12 B each`, …
    static func sectionDescription(_ s: Raw.SectionVariant) -> String {
        let type = s.type
        var text: String = switch type {
        case 0x0: "Regular"
        case 0x1, 0xC: "Zero fill"
        case 0x2: "C string literals"
        case 0x3: "4-byte literals"
        case 0x4: "8-byte literals"
        case 0xE: "16-byte literals"
        case 0x5: "Literal pointers"
        case 0x6: "Non-lazy symbol pointers"
        case 0x7: "Lazy symbol pointers"
        case 0x8: "Symbol stubs · \(s.reserved2) B each"
        case 0x9: "Initializer pointers"
        case 0xA: "Terminator pointers"
        case 0xB: "Coalesced"
        case 0x10: "Lazy dylib symbol pointers"
        case 0x11: "Thread-local regular"
        case 0x12: "Thread-local zero fill"
        case 0x13: "Thread-local variables"
        case 0x14: "Thread-local variable pointers"
        case 0x15: "Thread-local initializers"
        case 0x16: "Initializer offsets"
        default: SectionType.name(type).lowercased()
        }
        if s.flags & 0x8000_0000 != 0 { text += " · pure instructions" }
        return text
    }

    static func platform(_ image: MachOImage) -> String {
        if let bv = image.buildVersion {
            return "\(Platform.name(bv.command.platform)) \(PackedVersion(bv.command.minos).short)"
                + " · SDK \(PackedVersion(bv.command.sdk).short)"
        }
        if let vm = image.versionMin {
            return "\(Platform.name(vm.platform)) \(PackedVersion(vm.command.version).short)"
                + " · SDK \(PackedVersion(vm.command.sdk).short)"
        }
        return "unknown"
    }

    // MARK: - Regions

    /// Every labelled byte range of the slice, sorted and non-overlapping: header, load commands,
    /// section contents, `__LINKEDIT` tables, and the gaps between them.
    static func regions(_ image: MachOImage, segments: [Segment], header: MachHeader) -> [Region] {
        let size = image.size
        var claimed: [Region] = [
            Region(label: header.structName, range: 0..<header.size, kind: .header),
            Region(label: "Load commands", range: header.size..<(header.size + header.sizeofcmds), kind: .loadCommands)
        ]
        for section in segments.flatMap(\.sections) where section.kind != .zeroFill && section.size > 0 && section.offset > 0 {
            claimed.append(Region(label: section.name, range: section.fileRange, kind: section.kind))
        }
        for r in image.linkeditRegions() where r.kind == .data {
            claimed.append(Region(label: r.name, range: r.range, kind: r.name == "Code signature" ? .codeSignature : .linkedit))
        }

        // Clip to the slice and drop overlaps (a malformed file can claim the same bytes twice).
        var out: [Region] = []
        for r in claimed.sorted(by: { ($0.range.lowerBound, $0.range.count) < ($1.range.lowerBound, $1.range.count) }) {
            let lower = max(r.range.lowerBound, out.last?.range.upperBound ?? 0)
            let upper = min(r.range.upperBound, size)
            guard lower < upper else { continue }
            out.append(Region(label: r.label, range: lower..<upper, kind: r.kind))
        }

        // Label every gap by the segment it falls in.
        var filled: [Region] = []
        var cursor = 0
        func gap(_ range: Range<Int>) {
            var start = range.lowerBound
            while start < range.upperBound {
                let seg = segments.first { $0.fileSize > 0 && $0.fileRange.contains(start) }
                let end = min(range.upperBound, seg.map { $0.fileOff + $0.fileSize } ?? nextSegmentStart(after: start, segments) ?? range.upperBound)
                let piece = start..<max(end, start + 1)
                filled.append(Region(label: gapLabel(image, piece, segment: seg), range: piece, kind: gapKind(seg)))
                start = piece.upperBound
            }
        }
        for r in out {
            if r.range.lowerBound > cursor { gap(cursor..<r.range.lowerBound) }
            filled.append(r)
            cursor = r.range.upperBound
        }
        if cursor < size { gap(cursor..<size) }
        return filled
    }

    private static func nextSegmentStart(after offset: Int, _ segments: [Segment]) -> Int? {
        segments.filter { $0.fileSize > 0 && $0.fileOff > offset }.map(\.fileOff).min()
    }

    private static func gapKind(_ segment: Segment?) -> RegionKind {
        switch segment?.name {
        case "__TEXT": .textPadding
        case "__LINKEDIT": .linkedit
        default: .dataPadding
        }
    }

    private static func gapLabel(_ image: MachOImage, _ range: Range<Int>, segment: Segment?) -> String {
        guard segment != nil else { return "Outside segments" }
        let zero = (try? image.reader.data(range.lowerBound, range.count))?.allSatisfy { $0 == 0 } ?? false
        return zero ? "Zero fill" : "Unlabelled"
    }
}
