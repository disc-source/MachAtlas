import MachOCore

/// Selectors of the Signature window: `(file, state) → props`. Pure.
public enum SignatureSelectors {
    public static func screen(_ file: MachOFile, _ state: ExplorerState) -> SignatureScreenProps {
        let s = file.slices[state.sliceIdx]
        let checks = state.pageChecks[state.sliceIdx]
        let page = min(state.pageIdx, s.codeSignature.codeDirectory.nCodeSlots - 1)
        return SignatureScreenProps(
            header: header(s, checks: checks),
            blobs: superBlob(s, selected: state.slotIdx),
            codeDirectory: codeDirectory(s),
            strip: pageStrip(s, selected: page),
            hashes: pageHashes(s, selected: page, checks: checks),
            summary: summary(s, checks: checks),
            page: pageDetail(s, page: page),
            execSegment: execSegment(s),
            status: status(s, page: page))
    }

    // MARK: Header

    static func header(_ s: Slice, checks: [PageCheck]?) -> SignatureHeaderProps {
        let sig = s.codeSignature
        let flags = sig.codeDirectory.flagNames.filter { $0 != "ADHOC" }
            .map { Badge($0.lowercased().replacingOccurrences(of: "_", with: "-"), .neutral) }
        return SignatureHeaderProps(
            title: "Code Signature",
            badges: [Badge(sig.kind, .signature)] + flags,
            verdict: verdict(checks, total: sig.codeDirectory.nCodeSlots).badge,
            trailing: "LC_CODE_SIGNATURE · \(Fmt.hex(sig.offset)) · \(Fmt.grouped(sig.size)) B · big-endian")
    }

    /// Verdict wording for the header chip and the inspector row.
    public struct Verdict: Hashable, Sendable {
        public let badge: Badge
        public let text: String
        public let tone: Tone
    }

    public static func verdict(_ checks: [PageCheck]?, total: Int) -> Verdict {
        guard let checks else {
            return Verdict(badge: Badge("not verified", .neutral), text: "Not verified", tone: .secondary)
        }
        let matched = checks.filter { $0 == .match }.count
        let mismatched = checks.filter { $0 == .mismatch }.count
        let done = matched + mismatched
        if mismatched > 0 {
            return Verdict(badge: Badge("invalid · \(mismatched) of \(total) pages differ", .negative),
                           text: "Invalid · \(matched) of \(total) pages", tone: .negative)
        }
        if done < total {
            return Verdict(badge: Badge("verifying · \(done)/\(total) pages", .pending),
                           text: "Verifying · \(done) of \(total) pages", tone: .secondary)
        }
        return Verdict(badge: Badge("valid · \(matched)/\(total) pages", .positive),
                       text: "Valid · \(matched) of \(total) pages", tone: .positive)
    }

    // MARK: SuperBlob

    static func superBlob(_ s: Slice, selected: Int?) -> BlobIndexTableProps {
        let sig = s.codeSignature
        let rows = sig.slots.enumerated().map { i, e in
            TableRow(id: i, cells: [
                TableCell(e.slot < 0x100 ? "\(e.slot)" : Fmt.hex(e.slot)),
                TableCell(e.name, mono: false),
                TableCell(Fmt.hexPadded(e.magic, 8), tone: e.isPresent ? .normal : .muted),
                TableCell(e.offset.map { Fmt.hex($0) } ?? "—", tone: e.isPresent ? .normal : .muted),
                TableCell(e.length.map { "\(Fmt.grouped($0)) B" } ?? "—", tone: e.isPresent ? .normal : .muted),
                TableCell(e.isPresent ? "present" : (["absent"] + [e.note].compactMap { $0 }).joined(separator: " · "),
                          mono: false, tone: e.isPresent ? .positive : .secondary)
            ])
        }
        return BlobIndexTableProps(
            detail: "magic \(Fmt.hex(sig.magic)) · length \(sig.length) · count \(sig.count) · padding \(sig.padding) B",
            table: DataTableProps(columns: [TableColumnSpec("Slot", 0.12), TableColumnSpec("Blob", 0.30),
                                            TableColumnSpec("Magic", 0.16), TableColumnSpec("Offset", 0.12),
                                            TableColumnSpec("Length", 0.12), TableColumnSpec("Status", 0.18)],
                                  rows: rows, selectedID: selected))
    }

    // MARK: CodeDirectory

    static func codeDirectory(_ s: Slice) -> CodeDirectoryFieldsProps {
        let cd = s.codeSignature.codeDirectory
        return CodeDirectoryFieldsProps(
            detail: "version \(Fmt.hex(cd.version)) · @\(Fmt.hex(cd.superBlobOffset))",
            fields: [
                KeyValue("flags", Fmt.hex(cd.flags)),
                KeyValue("identifier", cd.identifier),
                KeyValue("hashType", "\(cd.hashTypeName) (\(cd.hashType))"),
                KeyValue("hashSize", "\(cd.hashSize)"),
                KeyValue("pageSize", "2^\(cd.pageSizeLog2) · \(Fmt.size(cd.pageSize))"),
                KeyValue("codeLimit", Fmt.hex(cd.codeLimit)),
                KeyValue("nCodeSlots", "\(cd.nCodeSlots)"),
                KeyValue("nSpecialSlots", "\(cd.nSpecialSlots)"),
                KeyValue("hashOffset", Fmt.hex(cd.hashOffset))
            ],
            columns: 3)
    }

    // MARK: Pages

    /// Segment a code page belongs to (by its first byte).
    static func segment(ofPage i: Int, in s: Slice) -> (name: String, kind: RegionKind) {
        let start = s.codeSignature.codeDirectory.pageRange(i).lowerBound
        let name = s.segment(containingFileOffset: start)?.name ?? "—"
        let kind: RegionKind = switch name {
        case "__TEXT": .textSection
        case "__LINKEDIT": .linkedit
        case let n where n.hasPrefix("__DATA"): .dataSection
        default: .zeroFill
        }
        return (name, kind)
    }

    static func pageStrip(_ s: Slice, selected: Int) -> PageStripProps {
        let cd = s.codeSignature.codeDirectory
        let pages = (0..<cd.nCodeSlots).map { i in
            PageStripItem(index: i, size: cd.pageRange(i).count, kind: segment(ofPage: i, in: s).kind,
                          selected: i == selected)
        }
        // Consecutive pages of the same segment form one band.
        var bands: [(name: String, kind: RegionKind, from: Int, to: Int, size: Int)] = []
        for p in pages {
            let seg = segment(ofPage: p.index, in: s)
            if let last = bands.last, last.name == seg.name {
                bands[bands.count - 1].to = p.index
                bands[bands.count - 1].size += p.size
            } else {
                bands.append((seg.name, seg.kind, p.index, p.index, p.size))
            }
        }
        let bandProps = bands.enumerated().map { i, b in
            let span = b.from == b.to ? "\(b.from)" : "\(b.from)–\(b.to)"
            return PageBand(label: "\(b.name) · \(i == 0 && b.from != b.to ? "pages " : "")\(span)",
                            size: b.size, pageCount: b.to - b.from + 1, kind: b.kind)
        }
        return PageStripProps(detail: "click a page · hashes cover \(Fmt.range(0, cd.codeLimit - 1))",
                              pages: pages, bands: bandProps)
    }

    static func pageHashes(_ s: Slice, selected: Int, checks: [PageCheck]?) -> DataTableProps {
        let cd = s.codeSignature.codeDirectory
        let rows = (0..<cd.nCodeSlots).map { i in
            let hex = hexString(cd.pageHashes[i])
            let check = checks.flatMap { $0.indices.contains(i) ? $0[i] : nil }
            let (text, tone): (String, Tone) = switch check {
            case .match: ("✓ match", .positive)
            case .mismatch: ("✗ mismatch", .negative)
            case .pending: ("… checking", .secondary)
            case nil: ("not checked", .secondary)
            }
            return TableRow(id: i, cells: [
                TableCell("\(i)"),
                TableCell(pageRange(cd, i)),
                TableCell(segment(ofPage: i, in: s).name),
                TableCell(String(hex.prefix(16)) + "…" + String(hex.suffix(8))),
                TableCell(text, mono: false, tone: tone)
            ])
        }
        return DataTableProps(columns: [TableColumnSpec("Slot", 0.07), TableColumnSpec("Range", 0.22),
                                        TableColumnSpec("Segment", 0.16), TableColumnSpec("SHA-256", 0.45),
                                        TableColumnSpec("Check", 0.10)],
                              rows: rows, selectedID: selected)
    }

    // MARK: Inspector

    static func summary(_ s: Slice, checks: [PageCheck]?) -> KeyValueGroupProps {
        let sig = s.codeSignature
        let cd = sig.codeDirectory
        let v = verdict(checks, total: cd.nCodeSlots)
        return KeyValueGroupProps(title: "Signature", rows: [
            KeyValue("Type", sig.kindDescription, mono: false),
            KeyValue("Signed by", sig.signer, mono: false),
            KeyValue("Identifier", cd.identifier),
            KeyValue("Team ID", cd.teamID ?? "none", mono: cd.teamID != nil, tone: cd.teamID == nil ? .secondary : .normal),
            KeyValue("Flags", cd.flagNames.joined(separator: " · "), small: true),
            KeyValue("CDHash", grouped(hexString(cd.cdHash), by: 4), small: true),
            KeyValue("Verification", v.text, mono: false, tone: v.tone)
        ])
    }

    static func pageDetail(_ s: Slice, page i: Int) -> PageInspectorProps {
        let cd = s.codeSignature.codeDirectory
        return PageInspectorProps(heading: "Page \(i)", rows: [
            KeyValue("File range", pageRange(cd, i)),
            KeyValue("Bytes hashed", "\(Fmt.grouped(cd.pageRange(i).count)) B"),
            KeyValue("Segment", segment(ofPage: i, in: s).name),
            KeyValue("Hash slot", "CD + \(Fmt.hex(cd.hashSlotOffset(i)))"),
            KeyValue(cd.hashTypeName, grouped(hexString(cd.pageHashes[i]), by: 8), small: true)
        ])
    }

    static func execSegment(_ s: Slice) -> KeyValueGroupProps {
        let cd = s.codeSignature.codeDirectory
        return KeyValueGroupProps(title: "Executable Segment", rows: [
            KeyValue("execSegBase", Fmt.hex(cd.execSegBase)),
            KeyValue("execSegLimit", Fmt.hex(cd.execSegLimit)),
            KeyValue("execSegFlags", cd.execSegFlagNames.joined(separator: " · "))
        ], isLast: true)
    }

    static func status(_ s: Slice, page i: Int) -> StatusBarProps {
        let cd = s.codeSignature.codeDirectory
        return StatusBarProps(items: [StatusItem("Page \(i)"), StatusItem(pageRange(cd, i)),
                                      StatusItem(segment(ofPage: i, in: s).name)],
                              trailing: "Code signature · \(cd.hashTypeName)")
    }

    // MARK: Formatting

    static func pageRange(_ cd: CodeDirectory, _ i: Int) -> String {
        let r = cd.pageRange(i)
        return "0x\(Fmt.hexPadded(r.lowerBound, 4)) – 0x\(Fmt.hexPadded(r.upperBound - 1, 4))"
    }

    static func hexString(_ bytes: [UInt8]) -> String { bytes.map { Fmt.hexPadded($0, 2) }.joined() }

    static func grouped(_ hex: String, by n: Int) -> String {
        stride(from: 0, to: hex.count, by: n).map { i in
            let a = hex.index(hex.startIndex, offsetBy: i)
            return String(hex[a..<(hex.index(a, offsetBy: n, limitedBy: hex.endIndex) ?? hex.endIndex)])
        }.joined(separator: " ")
    }
}
