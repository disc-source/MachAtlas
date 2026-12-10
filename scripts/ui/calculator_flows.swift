// GUI flows on a large real binary: Calculator from macOS (universal, ~2,000 symbols, thousands of
// fixups, hundreds of code pages). They catch what the small sample cannot: views that build every
// row at once, and controls that squeeze when there are hundreds of items. Helpers live in runner.swift.
//
// Expected values are read from the binary with lipo, otool and codesign rather than written in, so the
// flows keep working when a macOS update changes Calculator.
//
// Build + run: scripts/ui_flows.sh --calculator   (needs Accessibility permission for the terminal)

import AppKit
import ApplicationServices

// MARK: - Facts about the binary, from the command-line tools

let binary = ProcessInfo.processInfo.environment["CALCULATOR_BINARY"]
    ?? "/System/Applications/Calculator.app/Contents/MacOS/Calculator"

func run(_ tool: String, _ args: [String]) -> String {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    p.standardOutput = out
    p.standardError = out // codesign prints its details on stderr
    try! p.run()
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
}

struct SliceFacts {
    let arch: String
    let offset: Int
    let size: Int
    let loadCommands: Int
    /// `LC_SEGMENT_64` names in load-command order.
    let segments: [String]
    let textSections: Int
    /// Code pages hashed by the CodeDirectory.
    let pages: Int

    var label: String { "\(arch), 0x\(String(offset, radix: 16, uppercase: true))" }
}

func grouped(_ n: Int) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "en_US")
    return f.string(from: NSNumber(value: n))!
}

func sliceFacts() -> [SliceFacts] {
    guard FileManager.default.fileExists(atPath: binary) else { fatalError("no binary at \(binary)") }
    var archs: [(arch: String, offset: Int, size: Int)] = []
    for line in run("/usr/bin/lipo", ["-detailed_info", binary]).split(separator: "\n") {
        let words = line.split(separator: " ")
        guard words.count == 2 else { continue }
        switch words[0] {
        case "architecture": archs.append((String(words[1]), 0, 0))
        case "offset" where !archs.isEmpty: archs[archs.count - 1].offset = Int(words[1])!
        case "size" where !archs.isEmpty: archs[archs.count - 1].size = Int(words[1])!
        default: break
        }
    }
    guard archs.count >= 2 else { fatalError("\(binary) is not a universal binary; these flows need two slices") }
    return archs.map { a in
        // ncmds, from the column of that name in `otool -h`.
        let header = run("/usr/bin/otool", ["-h", "-arch", a.arch, binary]).split(separator: "\n").map {
            $0.split(separator: " ").map(String.init)
        }
        let titles = header.first { $0.contains("ncmds") }!
        let ncmds = Int(header.last![titles.firstIndex(of: "ncmds")!])!
        // Segment names and the __TEXT section count, from `otool -l`.
        var segments: [String] = [], textSections = 0
        var inSegment = false, named = false
        for line in run("/usr/bin/otool", ["-l", "-arch", a.arch, binary]).split(separator: "\n") {
            let words = line.split(separator: " ").map(String.init)
            guard words.count >= 2 else { continue }
            if words[0] == "cmd" { inSegment = words[1] == "LC_SEGMENT_64"; named = false }
            if inSegment, !named, words[0] == "segname" { segments.append(words[1]); named = true }
            if inSegment, words[0] == "nsects", segments.last == "__TEXT" { textSections = Int(words[1])! }
        }
        // Code pages: `hashes=107+7` in codesign's CodeDirectory line.
        let cs = run("/usr/bin/codesign", ["-d", "-a", a.arch, "-vvv", binary])
        let pages = cs.range(of: #"hashes=(\d+)\+"#, options: .regularExpression).map {
            Int(cs[$0].dropFirst(7).dropLast())!
        } ?? 0
        return SliceFacts(arch: a.arch, offset: a.offset, size: a.size, loadCommands: ncmds,
                          segments: segments, textSections: textSections, pages: pages)
    }
}

let slices = sliceFacts()
/// With no saved preference the app opens the last slice; the flows use their own defaults domain.
let launch = slices.last!
let other = slices.first!
let fileName = URL(fileURLWithPath: binary).lastPathComponent
for f in slices {
    print("\(f.arch): \(grouped(f.size)) bytes, \(f.loadCommands) load commands, segments \(f.segments), " +
          "\(f.textSections) __TEXT sections, \(f.pages) code pages")
}

let shots = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "ui-shots")
try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)

// A separate defaults domain: the flows must not read the user's preferences or add Calculator to
// their recent files.
let suite = "dev.mach.ui-flows.calculator.\(UUID().uuidString)"
let env = ["MACH_DEFAULTS_SUITE": suite]
let viewNames = ["Structure", "Layout", "Symbols", "Signature"]

func calcFlow(_ name: String, view: String? = nil, _ body: (Session) -> Void) {
    flow(name, args: ["--open", binary] + (view.map { ["--view", $0] } ?? []), env: env, shots: shots, body)
}

// MARK: - Flows

calcFlow("C1 Launch") { s in
    check("window titled \(fileName)", (attr(s.window!, kAXTitleAttribute) as? String) == fileName)
    check("subtitle: \(launch.arch) size", s.has(text: "Universal · \(launch.arch) · \(grouped(launch.size)) bytes"))
    check("both slices listed", s.find(other.label) != nil && s.find(launch.label) != nil)
    check("last slice selected", s.find(launch.label)?.selected == true)
    check("\(launch.loadCommands) load commands", s.find("Load Commands, \(launch.loadCommands)") != nil)
    check("__TEXT selected", s.find("LC_SEGMENT_64, __TEXT")?.selected == true)
    check("\(launch.textSections) __TEXT sections", s.has(text: "\(launch.textSections) × section_64"))
    check("Symbols and Code Signature groups", s.find("Symbols, ", prefix: true) != nil
          && s.find("Code Signature, ", prefix: true) != nil)
    s.screenshot("C1-launch")
}

calcFlow("C2 Slices") { s in
    s.press(other.label)
    expectActions(s, "click \(other.arch)", ["selectSlice(0)"])
    check("\(other.arch) selected", s.find(other.label)?.selected == true)
    check("subtitle: \(other.arch) size", s.has(text: "Universal · \(other.arch) · \(grouped(other.size)) bytes"))
    check("\(other.loadCommands) load commands", s.find("Load Commands, \(other.loadCommands)") != nil)
    check("Back enabled", s.find("Back")?.enabled == true)
    s.press(launch.label)
    expectActions(s, "click \(launch.arch)", ["selectSlice(\(slices.count - 1))"])
    check("back on \(launch.arch)", s.has(text: "Universal · \(launch.arch) · \(grouped(launch.size)) bytes"))
}

calcFlow("C3 Outline nodes") { s in
    let dylib = s.find("LC_LOAD_DYLIB, ", role: "AXButton", prefix: true)?.label ?? "LC_LOAD_DYLIB"
    let signature = s.find("LC_CODE_SIGNATURE, ", role: "AXButton", prefix: true)?.label ?? "LC_CODE_SIGNATURE"
    for (label, command) in [("LC_MAIN", "LC_MAIN"), ("LC_UUID", "LC_UUID"), (dylib, "LC_LOAD_DYLIB"),
                             (signature, "LC_CODE_SIGNATURE")] {
        guard s.press(label) else { check("find \(label)", false, "missing"); continue }
        let acts = s.newActions()
        check("\(label) → selectNode", acts.count == 1 && acts[0].hasPrefix("selectNode("), "\(acts)")
        check("\(label) selected, path bar shows it", s.find(label)?.selected == true
              && s.texts().contains { $0.hasPrefix(command) })
    }
}

calcFlow("C4 Toolbar: views, history, search, panels") { s in
    for v in viewNames.dropFirst() {
        s.press(v)
        expectActions(s, "click \(v)", ["setView(MachOUI.ExplorerView.\(v.lowercased()))"])
        check("\(v) selected", s.find(v, role: "AXButton")?.selected == true)
        s.screenshot("C4-view-\(v)")
    }
    s.press("Back")
    expectActions(s, "Back", ["back"])
    check("Back → Symbols", s.find("Symbols", role: "AXButton")?.selected == true)
    s.press("Forward")
    expectActions(s, "Forward", ["forward"])
    check("Forward → Signature", s.find("Signature", role: "AXButton")?.selected == true)
    s.press("Structure")
    _ = s.newActions()

    if let field = s.find("Search", role: "AXTextField") {
        for _ in 0..<3 where !s.isFocused(role: "AXTextField") {
            s.click(field.center)
            for _ in 0..<10 where !s.isFocused(role: "AXTextField") { usleep(100_000) }
        }
        check("search field takes focus", s.isFocused(role: "AXTextField"))
        s.type("dylib")
        let acts = s.newActions()
        check("typing dispatches setQuery", acts.last == "setQuery(\"dylib\")", "\(acts)")
        check("outline filtered to dylib commands", s.wait {
            s.find("LC_LOAD_DYLIB, ", prefix: true) != nil && s.find("LC_UUID") == nil
        })
        s.screenshot("C4-search")
        s.key(0, .maskCommand)   // ⌘A
        s.key(51)                // delete
        check("clearing search restores outline", s.wait { s.find("LC_UUID") != nil })
    } else {
        check("find search field", false, "missing")
    }

    s.press("Toggle inspector")
    expectActions(s, "Toggle inspector", ["toggleInspector"])
    check("inspector hidden", s.find("Inspector", role: "AXScrollArea") == nil)
    s.press("Toggle inspector")
    _ = s.newActions()
    check("inspector shown", s.find("Inspector", role: "AXScrollArea") != nil)
    s.press("Hide sidebar")
    expectActions(s, "Hide sidebar", ["toggleSidebar"])
    check("sidebar hidden", s.find("Sidebar") == nil && s.find("Show sidebar") != nil)
    s.press("Show sidebar")
    _ = s.newActions()
    check("sidebar back", s.find("Sidebar") != nil)
}

calcFlow("C5 Layout view", view: "layout") { s in
    check("Layout selected", s.find("Layout", role: "AXButton")?.selected == true)
    for (label, action) in [("256 B", "b256"), ("Entropy", "entropy"), ("64 B", "b64")] {
        s.press(label)
        expectActions(s, "cell size \(label)", ["setCellSize(MachOUI.CellSize.\(action))"])
        check("map subtitle for \(label)", s.texts().contains { $0.hasPrefix("\(launch.arch) · \(grouped(launch.size)) B") })
        s.screenshot("C5-cells-\(action)")
    }
    // Offset labels stay on one line however long the offsets get (0x100000 and up once wrapped).
    let mapRows = { s.nodes().filter { $0.role == "AXUnknown" && $0.label.hasPrefix("Byte map row ") } }
    if let first = mapRows().first {
        s.wait(10) {
            s.scroll(at: first.center, lines: -40, times: 5)
            return mapRows().contains { $0.label.count >= "Byte map row 0x100000".count }
        }
        let texts = s.nodes().filter { $0.role == "AXStaticText" }
        let labels = mapRows().compactMap { row -> (String, Node, Node)? in
            let offset = String(row.label.dropFirst("Byte map row ".count))
            return texts.first { $0.value == offset && abs($0.center.y - row.center.y) < 10 }.map { (offset, $0, row) }
        }
        let long = labels.filter { $0.0.count >= 8 }
        check("map scrolled to offsets of 8+ characters (\(long.first?.0 ?? "none"))", !long.isEmpty)
        let bad = labels.filter { $0.1.frame.height > 20 || $0.1.frame.maxX > $0.2.frame.minX }
        check("offset labels on one line, clear of the cells", !labels.isEmpty && bad.isEmpty,
              bad.prefix(3).map { "\($0.0) \(Int($0.1.frame.width))x\(Int($0.1.frame.height))" }.joined(separator: ", "))
        s.screenshot("C5-long-offsets")
    } else {
        check("find byte map rows", false, "missing")
    }

    // The segment table sits under the map, on screen however long the map is.
    for (i, seg) in launch.segments.enumerated() {
        guard let row = s.find(seg + ", ", role: "AXButton", prefix: true) else {
            check("segment row \(seg)", false, "missing")
            continue
        }
        s.press(row.label)
        expectActions(s, "segment row \(seg)", ["selectSegment(\(i))"])
        check("\(seg) row selected", s.find(row.label)?.selected == true)
    }
    if launch.segments.first == "__PAGEZERO" {
        s.press("__PAGEZERO, ", prefix: true)
        _ = s.newActions()
        check("__PAGEZERO empty message", s.texts().contains { $0.hasPrefix("No bytes on disk.") })
    }
    s.press("LC_MAIN")
    let acts = s.newActions()
    check("non-segment command switches to Structure", acts.count == 1 && acts[0].hasPrefix("selectNode(")
          && s.find("Structure", role: "AXButton")?.selected == true, "\(acts)")
}

calcFlow("C6 Symbols view", view: "symbols") { s in
    let status = { s.texts().first { $0.hasSuffix(" symbols") && $0.contains(" of ") } }
    check("Symbols selected", s.find("Symbols", role: "AXButton")?.selected == true)
    check("status shows N of N symbols", status() != nil)
    s.screenshot("C6-symbols")
    for f in ["Exported", "Imported", "Local", "All"] {
        guard let chip = s.find(f + " ", role: "AXButton", prefix: true) else { check("chip \(f)", false, "missing"); continue }
        s.press(chip.label)
        expectActions(s, "filter \(chip.label)", ["setSymbolFilter(MachOUI.SymbolVisibilityFilter.\(f.lowercased()))"])
        let n = chip.label.split(separator: " ").last.map(String.init) ?? "?"
        check("\(chip.label): status \(n) of …", status()?.hasPrefix("\(n) of ") == true, status() ?? "nil")
    }
    if let row = s.nodes().first(where: { $0.role == "AXButton" && $0.label.hasPrefix("5, ") }) {
        s.press(row.label)
        expectActions(s, "symbol row 5", ["selectSymbol(5)"])
        check("row 5 selected", s.find(row.label)?.selected == true)
    } else {
        check("find symbol row 5", false, "missing")
    }
}

calcFlow("C11 Symbols: detail pane follows the selection", view: "symbols") { s in
    guard let divider = s.find("Split divider") else { return check("find split divider", false, "missing") }
    let tableArea = s.nodes().first { $0.role == "AXScrollArea" && $0.frame.maxY <= divider.frame.minY + 1
                                      && $0.frame.height > 100 }?.frame
    let detailArea = { s.nodes().first { $0.role == "AXScrollArea" && $0.frame.minY >= divider.frame.maxY - 1 }?.frame }
    guard let tableArea else { return check("find table and detail panes", false, "missing") }

    // Scroll the table to its end and select a symbol near the bottom: its string, import row and
    // binds are far from the top of each detail pane.
    s.scroll(at: CGPoint(x: tableArea.midX, y: tableArea.midY), lines: -400, times: 12)
    let rows = s.nodes().filter {
        $0.role == "AXButton" && tableArea.contains($0.frame)
            && $0.label.split(separator: ",").first.flatMap { Int($0) } != nil
    }
    guard let row = rows.last, let index = row.label.split(separator: ",").first.flatMap({ Int($0) }) else {
        return check("find a table row near the end", false, "none visible")
    }
    check("table scrolled to its end (row \(index))", index > 1_000)
    s.press(row.label)
    expectActions(s, "select symbol \(index)", ["selectSymbol(\(index))"])
    let name = row.label.split(separator: ",").dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""

    let marked = { () -> [Node] in
        guard let area = detailArea() else { return [] }
        return s.nodes().filter { $0.value == "selected" && area.intersects($0.frame) }
    }
    let inView = { (n: Node) in detailArea().map { $0.insetBy(dx: -1, dy: -1).contains(n.frame) } == true }

    // Strings: the symbol's chip is marked and in view.
    s.press("Strings ", prefix: true)
    _ = s.newActions()
    check("Strings: \(name)'s chip marked and in view", s.wait(3) { marked().contains { inView($0) && $0.label.contains(", _") } },
          marked().map(\.label).joined(separator: " | "))
    s.screenshot("C11-strings")

    // Imports: the symbol's row is marked and in view (a library far down the outline).
    s.press("Imports ", prefix: true)
    expectActions(s, "Imports tab", ["setSymbolDetail(MachOUI.SymbolDetailPane.imports)"])
    check("Imports: row marked and in view", s.wait(3) { marked().contains { inView($0) && $0.label.contains("bound in") } },
          marked().map(\.label).joined(separator: " | "))
    s.screenshot("C11-imports")

    // Fixups: when the subtitle says the symbol is bound, a marked fixup is in view.
    s.press("Fixups ", prefix: true)
    expectActions(s, "Fixups tab", ["setSymbolDetail(MachOUI.SymbolDetailPane.fixups)"])
    let bound = s.texts().contains { $0.hasSuffix("the selected symbol") }
    let shown = s.wait(3) { marked().contains { inView($0) } }
    check("Fixups: marked fixup in view exactly when the subtitle says it is bound (bound: \(bound))", bound == shown)
    s.screenshot("C11-fixups")

    // A symbol picked near the top brings each pane back up.
    s.scroll(at: CGPoint(x: tableArea.midX, y: tableArea.midY), lines: 400, times: 12)
    if let top = s.find("3, ", role: "AXButton", prefix: true) {
        s.press(top.label)
        _ = s.newActions()
        s.press("Imports ", prefix: true)
        _ = s.newActions()
        check("Imports: back up to symbol 3's row", s.wait(3) { marked().contains { inView($0) && $0.label.contains("bound in") } })
    }
}

calcFlow("C7 Signature view", view: "signature") { s in
    let verdict = { s.nodes().first { $0.label.hasPrefix("Verification: ") }?.label }
    let valid = { (f: SliceFacts) in "Verification: valid · \(f.pages)/\(f.pages) pages" }
    check("Signature selected", s.find("Signature", role: "AXButton")?.selected == true)
    check("\(launch.arch): all \(launch.pages) pages verify", s.wait(20) { verdict() == valid(launch) }, verdict() ?? "nil")
    check("CodeDirectory slot present", s.find("0, CodeDirectory", prefix: true) != nil)
    check("no hash mismatches", !s.nodes().contains { $0.label.hasSuffix("✗ mismatch") })
    s.screenshot("C7-signature")
    s.press("Page 3")
    expectActions(s, "click strip page 3", ["selectPage(3)"])
    check("page 3 selected", s.find("Page 3")?.selected == true)
    if let v = verdict() {
        s.press(v)
        expectActions(s, "click verdict badge", ["verifySignature"])
        check("re-verified", s.wait(20) { verdict() == valid(launch) })
    }
    s.press(other.label)
    expectActions(s, "switch to \(other.arch)", ["selectSlice(0)", "verifySignature"])
    check("\(other.arch): all \(other.pages) pages verify", s.wait(20) { verdict() == valid(other) }, verdict() ?? "nil")
}

calcFlow("C8 Keyboard shortcuts") { s in
    let digits: [CGKeyCode] = [18, 19, 20, 21]
    for (i, v) in viewNames.enumerated().reversed() {
        s.key(digits[i], .maskCommand)
        _ = s.newActions()
        check("⌘\(i + 1) → \(v)", s.find(v, role: "AXButton")?.selected == true)
    }
}

// MARK: - Page-hash strip
// Hundreds of pages: each button must stay readable, the strip scrolls instead of squeezing, and it
// follows a page picked elsewhere.

func pageButtons(_ s: Session) -> [Node] {
    s.nodes().filter { $0.role == "AXButton" && $0.label.hasPrefix("Page ") && Int($0.label.dropFirst(5)) != nil }
        .sorted { Int($0.label.dropFirst(5))! < Int($1.label.dropFirst(5))! }
}

/// The strip's visible area: the short scroll area on the page buttons' row (found by the row, not by
/// a page, which may itself be scrolled away).
func stripViewport(_ s: Session) -> CGRect? {
    guard let y = s.find("Page 0")?.center.y else { return nil }
    return s.nodes().first { $0.role == "AXScrollArea" && $0.frame.minY <= y && $0.frame.maxY >= y && $0.frame.height < 80 }?.frame
}

func onScreen(_ s: Session, _ page: Int) -> Bool {
    guard let viewport = stripViewport(s), let button = s.find("Page \(page)") else { return false }
    return viewport.insetBy(dx: -1, dy: -1).contains(button.frame)
}

func stripChecks(_ s: Session, _ f: SliceFacts) {
    let a = f.arch
    let verdict = { s.nodes().first { $0.label.hasPrefix("Verification: ") }?.label }
    check("\(a): verified", s.wait(20) { verdict() == "Verification: valid · \(f.pages)/\(f.pages) pages" }, verdict() ?? "nil")
    let buttons = pageButtons(s)
    check("\(a): \(f.pages) page buttons", buttons.count == f.pages, "\(buttons.count)")
    let digits = String(f.pages - 1).count
    let needed = CGFloat(digits) * 6.6 + 8 - 0.5
    let narrowest = buttons.map(\.frame.width).min() ?? 0
    check("\(a): every button fits \(digits) digits (narrowest \(Int(narrowest)) pt)", narrowest >= needed,
          "narrowest \(narrowest), needs \(needed)")
    check("\(a): page buttons do not overlap",
          zip(buttons, buttons.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX + 0.5 })
    guard let viewport = stripViewport(s) else { return check("\(a): strip scroll area", false, "missing") }
    if let first = buttons.first {
        let captions = s.nodes().filter {
            $0.role == "AXStaticText" && $0.value.contains("·")
                && $0.frame.minY > first.frame.maxY && $0.frame.minY < first.frame.maxY + 30
        }.sorted { $0.frame.minX < $1.frame.minX }
        check("\(a): segment captions do not overlap", !captions.isEmpty
              && zip(captions, captions.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX + 0.5 },
              captions.map { "\($0.value)@\(Int($0.frame.minX))–\(Int($0.frame.maxX))" }.joined(separator: ", "))
    }
    s.screenshot("strip-\(a)-start")

    s.press("Page 5")
    expectActions(s, "\(a): click strip page 5", ["selectPage(5)"])
    check("\(a): page 5 selected in strip and table", s.find("Page 5")?.selected == true
          && s.find("5, 0x", role: "AXButton", prefix: true)?.selected == true)

    // Only a strip wider than its pane scrolls; a binary whose pages fit has nothing more to check.
    guard (buttons.last?.frame.maxX ?? 0) > viewport.maxX else {
        return check("\(a): pages fit without scrolling", buttons.allSatisfy { viewport.contains($0.frame) })
    }
    let far = f.pages - 3
    check("\(a): page \(far) starts off screen", !onScreen(s, far))
    s.press("Page \(far)")
    expectActions(s, "\(a): press off-screen page \(far)", ["selectPage(\(far))"])
    check("\(a): strip scrolled page \(far) into view", s.wait(3) { onScreen(s, far) && s.find("Page \(far)")?.selected == true })
    s.screenshot("strip-\(a)-page\(far)")
    check("\(a): page 10 now off screen", !onScreen(s, 10))
    if let row = s.find("10, 0x", role: "AXButton", prefix: true) {
        s.press(row.label)
        expectActions(s, "\(a): hash-table row 10", ["selectPage(10)"])
        check("\(a): strip followed the table to page 10", s.wait(3) { onScreen(s, 10) && s.find("Page 10")?.selected == true })
    } else {
        check("\(a): hash-table row 10", false, "missing")
    }
}

calcFlow("C9 Page strip, \(launch.arch) (\(launch.pages) pages)", view: "signature") { s in
    stripChecks(s, launch)
}

calcFlow("C10 Page strip, \(other.arch) (\(other.pages) pages)", view: "signature") { s in
    s.press(other.label)
    _ = s.newActions()
    stripChecks(s, other)
}

removeDefaults(suite)

report()
