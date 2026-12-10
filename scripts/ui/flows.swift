// GUI flow runner for Mach. Launches the real app, drives every clickable control through the
// macOS Accessibility API (AXPress, mouse clicks, key events), and after each step checks
//   1. the action the app dispatched (MACH_TRACE_ACTIONS log), and
//   2. the visible result (accessibility tree: selected rows, texts, enabled state).
// Build + run: scripts/ui_flows.sh   (needs Accessibility permission for the terminal)
import AppKit
import ApplicationServices

// MARK: - Accessibility helpers

struct Node {
    let el: AXUIElement
    let role: String
    let desc: String
    let title: String
    let value: String
    let selected: Bool
    let enabled: Bool
    let frame: CGRect
    var label: String { !desc.isEmpty ? desc : !title.isEmpty ? title : value }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

func attr(_ e: AXUIElement, _ n: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, n as CFString, &v) == .success ? v : nil
}

func frameOf(_ e: AXUIElement) -> CGRect {
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return .zero }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt)
    AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}

// MARK: - App session

final class Session {
    let proc = Process()
    let logURL: URL
    var app: NSRunningApplication!
    var logMark = 0
    let shots: URL

    init(args: [String] = [], env extra: [String: String] = [:], shots: URL) throws {
        self.shots = shots
        logURL = FileManager.default.temporaryDirectory.appendingPathComponent("mach-ui-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        proc.executableURL = URL(fileURLWithPath: ".build/debug/Mach")
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["MACH_TRACE_ACTIONS"] = "1"
        env.merge(extra) { $1 }
        proc.environment = env
        proc.standardError = try FileHandle(forWritingTo: logURL)
        proc.standardOutput = FileHandle.nullDevice
        try proc.run()
        for _ in 0..<50 {
            if let a = NSRunningApplication(processIdentifier: proc.processIdentifier), window != nil {
                app = a
                break
            }
            usleep(100_000)
        }
        guard app != nil else { fatalError("Mach window did not appear") }
        // Pin the window frame so layout-dependent checks (rows on screen, truncation) do not depend
        // on whatever size macOS restored for the window last time.
        if let w = window {
            var origin = CGPoint(x: 0, y: 25)
            var size = CGSize(width: 1710, height: 1073)
            if let o = AXValueCreate(.cgPoint, &origin) { AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, o) }
            if let v = AXValueCreate(.cgSize, &size) { AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, v) }
        }
        focus()
        usleep(400_000)
        _ = newActions() // drop launch noise
    }

    var root: AXUIElement { AXUIElementCreateApplication(proc.processIdentifier) }
    var window: AXUIElement? { (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first }

    /// Search every window (sheets, alerts, a second window), not only the first.
    var allWindows = false

    /// The app's windows that are on screen (a dismissed window can linger with zero size).
    var windows: [AXUIElement] {
        ((attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []).filter { frameOf($0).width > 0 }
    }

    func windowTitles() -> [String] { windows.map { attr($0, kAXTitleAttribute) as? String ?? "" } }

    func focus() {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier { app.activate() }
        usleep(150_000)
    }

    func quit() {
        proc.terminate()
        proc.waitUntilExit()
        try? FileManager.default.removeItem(at: logURL)
    }

    /// Flattened tree of the window.
    func nodes() -> [Node] {
        var out: [Node] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            out.append(Node(el: e, role: role,
                            desc: attr(e, kAXDescriptionAttribute) as? String ?? "",
                            title: attr(e, kAXTitleAttribute) as? String ?? "",
                            value: (attr(e, kAXValueAttribute)).map { "\($0)" } ?? "",
                            selected: attr(e, kAXSelectedAttribute) as? Bool ?? false,
                            enabled: attr(e, kAXEnabledAttribute) as? Bool ?? true,
                            frame: frameOf(e)))
            guard depth < 40 else { return }
            for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(k, depth + 1) }
        }
        if allWindows {
            windows.forEach { walk($0, 0) }
        } else if let w = window {
            walk(w, 0)
        }
        return out
    }

    func find(_ label: String, role: String? = nil, prefix: Bool = false) -> Node? {
        nodes().first { n in
            (role == nil || n.role == role) && (prefix ? n.label.hasPrefix(label) : n.label == label)
        }
    }

    func texts() -> [String] { nodes().filter { $0.role == "AXStaticText" }.map(\.value) }

    func has(text: String) -> Bool { texts().contains(text) }

    // Actions -------------------------------------------------------------------------------

    @discardableResult
    func press(_ label: String, prefix: Bool = false) -> Bool {
        guard let n = find(label, role: "AXButton", prefix: prefix) else { return false }
        AXUIElementPerformAction(n.el, kAXPressAction as CFString)
        settle()
        return true
    }

    func click(_ p: CGPoint) {
        focus()
        let src = CGEventSource(stateID: .hidSystemState)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            usleep(40_000)
        }
        settle()
    }

    func doubleClick(_ p: CGPoint) {
        focus()
        let src = CGEventSource(stateID: .hidSystemState)
        for clickState in [1, 2] {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let e = CGEvent(mouseEventSource: src, mouseType: type, mouseCursorPosition: p, mouseButton: .left)
                e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickState))
                e?.post(tap: .cghidEventTap)
                usleep(30_000)
            }
        }
        settle()
    }

    /// AXPress on any element (check boxes, rows), not only buttons.
    func axPress(_ n: Node) {
        AXUIElementPerformAction(n.el, kAXPressAction as CFString)
        settle()
    }

    /// Polls until `condition` holds or about `seconds` pass.
    @discardableResult
    func wait(_ seconds: Double = 4, _ condition: () -> Bool) -> Bool {
        for _ in 0..<Int(seconds * 10) {
            if condition() { return true }
            usleep(100_000)
        }
        return condition()
    }

    func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
        focus()
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        settle()
    }

    /// ANSI key codes for the letters the flows type.
    static let keyCodes: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
        "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37,
        "j": 38, "k": 40, "n": 45, "m": 46, "_": 27
    ]

    /// Types real key presses (Unicode-string events with key code 0 were sometimes dropped).
    func type(_ text: String) {
        focus()
        usleep(300_000) // let the field become first responder after the click
        let src = CGEventSource(stateID: .hidSystemState)
        for ch in text {
            guard let code = Self.keyCodes[ch] else { fatalError("no key code for \(ch)") }
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
                // Always set flags: a .hidSystemState source otherwise carries modifiers over from
                // earlier shortcut events, turning "i" into ⌥⌘I (toggle inspector).
                e?.flags = ch == "_" ? .maskShift : []
                e?.post(tap: .cghidEventTap)
                usleep(30_000)
            }
            usleep(30_000)
        }
        settle()
    }

    /// True when the app's focused UI element has the given role.
    func isFocused(role: String) -> Bool {
        guard let f = attr(root, kAXFocusedUIElementAttribute) else { return false }
        return attr(f as! AXUIElement, kAXRoleAttribute) as? String == role
    }

    func setFocused(_ n: Node) {
        AXUIElementSetAttributeValue(n.el, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        usleep(150_000)
    }

    func settle() { usleep(250_000) }

    /// Actions logged since the last call.
    func newActions() -> [String] {
        let lines = ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init).filter { $0.hasPrefix("action: ") }
        defer { logMark = lines.count }
        return lines.dropFirst(logMark).map { String($0.dropFirst(8)) }
    }

    func screenshot(_ name: String) {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let wid = info.first(where: { ($0[kCGWindowOwnerPID as String] as? Int32) == proc.processIdentifier })?[
            kCGWindowNumber as String] as? Int else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(wid)", shots.appendingPathComponent("\(name).png").path]
        try? p.run()
        p.waitUntilExit()
    }
}

// MARK: - Results

struct Result { let flow: String; let step: String; let pass: Bool; let detail: String }
var results: [Result] = []
var currentFlow = ""

func check(_ step: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    results.append(Result(flow: currentFlow, step: step, pass: ok, detail: ok ? "" : detail()))
    print("  \(ok ? "PASS" : "FAIL")  \(step)\(ok ? "" : "  ← \(detail())")")
}

/// Checks that the actions dispatched since the last check are exactly `expected`
/// (ignoring the no-op `setQuery("")` SwiftUI sends when the search field binds).
func expectActions(_ s: Session, _ step: String, _ expected: [String]) {
    // Page-hash results arrive asynchronously from the verification effect; they are checked
    // through the UI (verdict badge, Check column) rather than in exact action lists.
    let got = s.newActions().filter {
        $0 != "setQuery(\"\")" && !$0.hasPrefix("pageChecked(")
            && ($0 != "verifySignature" || expected.contains("verifySignature"))
    }
    check("\(step) → dispatches \(expected.isEmpty ? "nothing" : expected.joined(separator: ", "))",
          got == expected, "got \(got)")
}

func flow(_ name: String, args: [String] = [], env: [String: String] = [:], sample: Bool = true,
          shots: URL, _ body: (Session) -> Void) {
    // FLOWS_ONLY=F12,F13 runs only the flows whose names start with one of the prefixes.
    if let only = ProcessInfo.processInfo.environment["FLOWS_ONLY"],
       !only.split(separator: ",").contains(where: { name.hasPrefix($0 + " ") }) { return }
    currentFlow = name
    print("\n▶ \(name)")
    // `--sample` skips the welcome window and starts on the sample binary (`--view` implies it).
    // Never put it before other options: AppKit reads `-key value` pairs, so `--sample --view layout`
    // leaves `layout` looking like a document to open, and SwiftUI then opens no window at launch.
    let s = try! Session(args: args.isEmpty && sample ? ["--sample"] : args, env: env, shots: shots)
    body(s)
    s.quit()
}

func selectedLabel(_ s: Session, in prefixes: [String]) -> String? {
    s.nodes().first { n in n.selected && n.role == "AXButton" && prefixes.contains(where: { n.label.hasPrefix($0) }) }?.label
}

// MARK: - Flows

let shots = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "ui-shots")
try? FileManager.default.createDirectory(at: shots, withIntermediateDirectories: true)

let viewNames = ["Structure", "Layout", "Symbols", "Signature"]


flow("F1 Launch defaults", shots: shots) { s in
    check("window titled Mach-O Explorer", (attr(s.window!, kAXTitleAttribute) as? String) == "Mach-O Explorer")
    check("Structure view selected", s.find("Structure", role: "AXButton")?.selected == true)
    check("arm64 slice selected", s.find("arm64, 0xC000")?.selected == true)
    check("LC_SEGMENT_64 __TEXT selected", s.find("LC_SEGMENT_64, __TEXT")?.selected == true)
    check("Segment Name field selected", s.find("0x70", role: "AXButton", prefix: true)?.selected == true)
    check("only Load Commands expanded", s.find("__text, __TEXT") == nil && s.find("LC_MAIN") != nil)
    check("subtitle", s.has(text: "Universal · arm64 · 33,432 bytes"))
    check("strip caption", s.has(text: "__TEXT 0x0 – 0x4000 contains this command at 0x68"))
    check("inspector field", s.has(text: "Segment Name") && s.has(text: "0x70 – 0x7F (16 B)"))
    check("status bar", s.has(text: "Offset 0x70") && s.has(text: "VA 0x100000070") && s.has(text: "16 B selected"))
    check("Back disabled, Forward disabled", s.find("Back")?.enabled == false && s.find("Forward")?.enabled == false)
    s.screenshot("F1-launch")
}

flow("F2 Slices", shots: shots) { s in
    s.press("x86_64, 0x4000")
    expectActions(s, "click x86_64", ["selectSlice(0)"])
    check("x86_64 selected", s.find("x86_64, 0x4000")?.selected == true)
    check("subtitle shows x86_64 size", s.has(text: "Universal · x86_64 · 8,856 bytes"))
    check("outline header is x86_64", s.find("x86_64", role: "AXHeading") != nil)
    check("selected node kept (__TEXT)", s.find("LC_SEGMENT_64, __TEXT")?.selected == true)
    check("Back enabled", s.find("Back")?.enabled == true)
    s.screenshot("F2-x86_64")
    s.press("x86_64, 0x4000")
    expectActions(s, "click selected slice again", ["selectSlice(0)"])
    check("re-selecting is a no-op (Forward still disabled)", s.find("Forward")?.enabled == false)
    s.press("arm64, 0xC000")
    expectActions(s, "click arm64", ["selectSlice(1)"])
    check("back on arm64", s.has(text: "Universal · arm64 · 33,432 bytes"))
}

flow("F3 Outline: every node", shots: shots) { s in
    // Expand every group first so all nodes are reachable.
    for g in ["Sections, 5", "Dynamic Loader Info", "Symbols, 3", "Code Signature, ad-hoc"] {
        guard let n = s.find(g) else { check("find \(g)", false, "missing"); continue }
        s.click(CGPoint(x: n.frame.minX + 11, y: n.frame.midY)) // the disclosure triangle
        expectActions(s, "click ▶ of \(g)", ["toggle(MachOUI.NodeID.\(groupCase(g)))"])
    }
    check("all groups expanded", s.find("__got, __DATA_CONST") != nil && s.find("CodeDirectory, 382 B") != nil
          && s.find("_printf") != nil && s.find("Exports trie, 48 B") != nil)
    s.screenshot("F3-expanded")

    let structureNodes = s.nodes().filter { $0.role == "AXButton" && $0.frame.minX < 30 && $0.frame.minY > 180 }
        .map(\.label)
    for label in structureNodes {
        s.press(label)
        let acts = s.newActions().filter { $0 != "setQuery(\"\")" }
        let isSymbol = ["__mh_execute_header", "_main", "_printf", "Symbols, 3"].contains(label)
        if isSymbol {
            check("\(label): opens Symbols view", s.find("Symbols", role: "AXButton")?.selected == true
                  && acts.count == 1 && acts[0].hasPrefix("selectNode"), "actions \(acts)")
            if label != "Symbols, 3" {
                check("\(label): symbol inspector shows it", s.texts().contains(label))
            }
            s.press("Structure")
            _ = s.newActions()
        } else {
            check("\(label): selected + path bar", s.find(label)?.selected == true && acts.count == 1
                  && acts[0].hasPrefix("selectNode"), "selected=\(s.find(label)?.selected ?? false) actions \(acts)")
        }
    }
    s.screenshot("F3-last-node")
}

func groupCase(_ g: String) -> String {
    switch g {
    case "Sections, 5": "sectionsGroup"
    case "Dynamic Loader Info": "dyldInfoGroup"
    case "Symbols, 3": "symbolsGroup"
    case "Code Signature, ad-hoc": "signatureGroup"
    default: "loadCommandsGroup"
    }
}

flow("F4 Disclosure collapse", shots: shots) { s in
    var names: CFArray?
    let row = s.find("Load Commands, 17")!
    AXUIElementCopyActionNames(row.el, &names)
    let actions = (names as? [String]) ?? []
    check("group row exposes a Collapse accessibility action", actions.contains { $0.contains("Collapse") }, "\(actions)")
    if let collapse = actions.first(where: { $0.contains("Collapse") }) {
        AXUIElementPerformAction(row.el, collapse as CFString)
        s.settle()
        expectActions(s, "VoiceOver Collapse action", ["toggle(MachOUI.NodeID.loadCommandsGroup)"])
        check("children hidden via accessibility action", s.find("LC_MAIN") == nil)
        if let r = s.find("Load Commands, 17") {
            AXUIElementCopyActionNames(r.el, &names)
            if let expand = ((names as? [String]) ?? []).first(where: { $0.contains("Expand") }) {
                AXUIElementPerformAction(r.el, expand as CFString)
                s.settle()
            }
        }
        expectActions(s, "VoiceOver Expand action", ["toggle(MachOUI.NodeID.loadCommandsGroup)"])
    }
    let lc = s.find("Load Commands, 17")!
    s.click(CGPoint(x: lc.frame.minX + 11, y: lc.frame.midY))
    expectActions(s, "click ▼ Load Commands", ["toggle(MachOUI.NodeID.loadCommandsGroup)"])
    check("children hidden", s.find("LC_MAIN") == nil)
    check("selection kept on hidden node (path bar still __TEXT)", s.has(text: "LC_SEGMENT_64 (__TEXT)"))
    s.click(CGPoint(x: lc.frame.minX + 11, y: lc.frame.midY))
    expectActions(s, "click ▶ Load Commands", ["toggle(MachOUI.NodeID.loadCommandsGroup)"])
    check("children shown", s.find("LC_MAIN") != nil)
    s.press("Load Commands, 17")
    expectActions(s, "click group row (not triangle)", ["selectNode(MachOUI.NodeID.loadCommandsGroup)"])
    check("group selected, still expanded", s.find("Load Commands, 17")?.selected == true && s.find("LC_MAIN") != nil)
    check("group empty message", s.has(text: "17 load commands. Select one to decode its fields."))
}

flow("F5 Field table", shots: shots) { s in
    let rows = s.nodes().filter { $0.role == "AXButton" && $0.label.hasPrefix("0x") && $0.label.contains(", ") }
    check("11 field rows for __TEXT", rows.count == 11, "\(rows.count)")
    for (i, r) in rows.enumerated() {
        let parts = r.label.components(separatedBy: ", ")
        s.press(r.label)
        // Re-clicking the selected row still dispatches; the reducer leaves state unchanged.
        expectActions(s, "row \(parts[2])", ["selectField(\(i))"])
        check("row \(parts[2]): selected, inspector + status follow",
              s.find(r.label)?.selected == true && s.has(text: parts[2]) && s.has(text: "Offset \(parts[0])"))
    }
    s.screenshot("F5-last-field")
    s.press("Mach Header, 32 B")
    _ = s.newActions()
    check("header node: 8 fields, field 0 selected", s.find("0x0, FEEDFACF", role: "AXButton", prefix: true)?.selected == true)
    check("header caption", s.has(text: "__TEXT 0x0 – 0x4000 contains this header at 0x0"))
}

flow("F6 File layout strip", shots: shots) { s in
    let expectations: [(String, String, String)] = [
        ("mach_header_64, 32 bytes", "selectOffset(0)", "Mach Header"),
        ("Load commands, 1,056 bytes", "selectOffset(32)", "LC_SEGMENT_64 (__PAGEZERO)"),
        ("Zero fill, 15,128 bytes", "selectOffset(1088)", "LC_SEGMENT_64 (__TEXT)"),
        ("__TEXT sections, 168 bytes", "selectOffset(16216)", "__TEXT,__text"),
        ("__DATA_CONST, 16,384 bytes", "selectOffset(16384)", "__DATA_CONST,__got"),
        ("__LINKEDIT, 256 bytes", "selectOffset(32768)", "Chained fixups"),
        ("Code signature, 408 bytes", "selectOffset(33024)", "Code Signature")
    ]
    for (region, action, crumb) in expectations {
        guard let n = s.find(region) else { check("find \(region)", false, "missing"); continue }
        s.click(n.center)
        expectActions(s, "click strip region \(region)", [action])
        check("→ path bar shows \(crumb)", s.has(text: crumb))
    }
    check("caption follows (signature in __LINKEDIT)",
          s.has(text: "__LINKEDIT 0x8000 – 0x8298 contains this signature at 0x8100"))
    s.screenshot("F6-strip-signature")
    s.press("Back")
    expectActions(s, "Back after strip jumps", ["back"])
    check("Back returns to __LINKEDIT blob", s.has(text: "Chained fixups"))
}

flow("F7 Toolbar: views, history, search, panels", shots: shots) { s in
    for (i, v) in viewNames.enumerated() {
        s.press(v)
        expectActions(s, "click \(v)", ["setView(MachOUI.ExplorerView.\(v.lowercased()))"])
        if i == 0 { check("re-selecting Structure adds no history", s.find("Back")?.enabled == false) }
        check("\(v) selected", s.find(v, role: "AXButton")?.selected == true)
        s.screenshot("F7-view-\(v)")
    }
    s.press("Back")
    expectActions(s, "Back", ["back"])
    check("Back → Symbols", s.find("Symbols", role: "AXButton")?.selected == true)
    check("Forward enabled", s.find("Forward")?.enabled == true)
    s.press("Forward")
    expectActions(s, "Forward", ["forward"])
    check("Forward → Signature", s.find("Signature", role: "AXButton")?.selected == true)
    check("Forward disabled again", s.find("Forward")?.enabled == false)
    s.press("Structure")
    _ = s.newActions()

    // Search
    if let field = s.find("Search", role: "AXTextField") {
        // Wait until the field is really the app's focused element before typing (a click right
        // after the previous step is sometimes taken as window activation only).
        for _ in 0..<3 where !s.isFocused(role: "AXTextField") {
            s.click(field.center)
            for _ in 0..<10 where !s.isFocused(role: "AXTextField") { usleep(100_000) }
        }
        check("search field takes keyboard focus", s.isFocused(role: "AXTextField"))
        s.type("dylib")
        let acts = s.newActions()
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
        let value = s.find("Search", role: "AXTextField")?.value ?? "?"
        check("typing dispatches setQuery per keystroke", acts.last == "setQuery(\"dylib\")",
              "\(acts) front=\(front) value='\(value)'")
        check("outline filtered to LC_LOAD_DYLIB", s.find("LC_LOAD_DYLIB, libSystem") != nil && s.find("LC_UUID") == nil)
        s.screenshot("F7-search")
        s.key(0, .maskCommand)   // ⌘A
        s.key(51)                // delete
        check("clearing search restores outline", s.find("LC_UUID") != nil, "\(s.newActions())")
    } else {
        check("find search field", false, "missing")
    }

    s.press("Toggle inspector")
    expectActions(s, "Toggle inspector", ["toggleInspector"])
    check("inspector hidden", s.find("Inspector", role: "AXScrollArea") == nil)
    s.press("Toggle inspector")
    expectActions(s, "Toggle inspector again", ["toggleInspector"])
    check("inspector shown", s.find("Inspector", role: "AXScrollArea") != nil)

    s.press("Hide sidebar")
    expectActions(s, "Hide sidebar", ["toggleSidebar"])
    check("sidebar hidden, Show sidebar button appears", s.find("Sidebar") == nil && s.find("Show sidebar") != nil)
    s.screenshot("F7-sidebar-hidden")
    s.press("Show sidebar")
    expectActions(s, "Show sidebar", ["toggleSidebar"])
    check("sidebar back", s.find("Sidebar") != nil)
}

flow("F8 Layout view", args: ["--view", "layout"], shots: shots) { s in
    check("Layout selected, __TEXT focused", s.find("Layout", role: "AXButton")?.selected == true
          && s.has(text: "256 cells"))
    check("sidebar highlights __TEXT segment command", s.find("LC_SEGMENT_64, __TEXT")?.selected == true)
    for (label, size) in [("256 B", "256"), ("Entropy", "entropy"), ("64 B", "64")] {
        s.press(label)
        let action = label == "64 B" ? "b64" : (label == "256 B" ? "b256" : "entropy")
        expectActions(s, "cell size \(label)", ["setCellSize(MachOUI.CellSize.\(action))"])
        let sub = size == "entropy" ? "arm64 · 33,432 B · shade = entropy" : "arm64 · 33,432 B · 1 cell = \(size) B"
        check("map subtitle \(sub)", s.has(text: sub))
        s.screenshot("F8-cells-\(action)")
    }
    let segs = ["__PAGEZERO", "__TEXT", "__DATA_CONST", "__LINKEDIT"]
    let cells = ["0 cells", "256 cells", "256 cells", "11 cells"]
    for (i, seg) in segs.enumerated() {
        guard let row = s.find(seg + ", ", role: "AXButton", prefix: true) else { check("row \(seg)", false, "missing"); continue }
        s.press(row.label)
        expectActions(s, "segment row \(seg)", ["selectSegment(\(i))"])
        check("\(seg): row selected, status \(cells[i])", s.find(row.label)?.selected == true && s.has(text: cells[i]))
    }
    s.press("__PAGEZERO, ", prefix: true)
    _ = s.newActions()
    check("__PAGEZERO empty message", s.texts().contains { $0.hasPrefix("No bytes on disk.") })
    s.screenshot("F8-pagezero")

    // Click a cell in the byte map (row 0x4000 → __DATA_CONST).
    if let row = s.find("Byte map row 0x4000") {
        s.click(CGPoint(x: row.frame.minX + 5 * 16 + 7, y: row.frame.midY))
        expectActions(s, "click map cell at 0x4140", ["selectCell(offset: 16704)"])
        check("map click focuses __DATA_CONST", s.find("__DATA_CONST, ", role: "AXButton", prefix: true)?.selected == true)
    } else {
        check("find byte map row 0x4000", false, "missing")
    }
    if let row = s.find("Byte map row 0x8000") {
        s.click(CGPoint(x: row.frame.minX + 31 * 16 + 7, y: row.frame.midY))
        expectActions(s, "click past the last cell", [])
    }
    s.press("LC_SEGMENT_64, __LINKEDIT")
    expectActions(s, "sidebar segment command in Layout", ["selectNode(MachOUI.NodeID.loadCommand(3))"])
    check("stays in Layout, focuses __LINKEDIT", s.find("Layout", role: "AXButton")?.selected == true
          && s.has(text: "11 cells"))
    s.press("LC_MAIN")
    expectActions(s, "non-segment command in Layout", ["selectNode(MachOUI.NodeID.loadCommand(12))"])
    check("switches to Structure on LC_MAIN", s.find("Structure", role: "AXButton")?.selected == true
          && s.has(text: "LC_MAIN"))
}

flow("F9 Symbols view", args: ["--view", "symbols"], shots: shots) { s in
    check("_printf selected by default", s.find("2, _printf", role: "AXButton", prefix: true)?.selected == true)
    check("status 3 of 3", s.has(text: "3 of 3 symbols"))
    let filters: [(String, String, String)] = [("Exported 2", "exported", "2 of 3 symbols"),
                                               ("Imported 1", "imported", "1 of 3 symbols"),
                                               ("Local 0", "local", "0 of 3 symbols"),
                                               ("All 3", "all", "3 of 3 symbols")]
    for (chip, f, status) in filters {
        s.press(chip)
        expectActions(s, "filter \(chip)", ["setSymbolFilter(MachOUI.SymbolVisibilityFilter.\(f))"])
        check("\(chip): \(status)", s.has(text: status) && s.find(chip)?.selected == true)
        s.screenshot("F9-filter-\(f)")
    }
    for (i, name) in ["__mh_execute_header", "_main", "_printf"].enumerated() {
        s.press("\(i), \(name)", prefix: true)
        expectActions(s, "symbol row \(name)", ["selectSymbol(\(i))"])
        check("\(name): selected, inspector + status", s.find("\(i), \(name)", prefix: true)?.selected == true
              && s.texts().filter { $0 == name }.count >= 2)
    }
    s.press("1, _main", prefix: true)
    _ = s.newActions()
    check("_main references LC_MAIN", s.has(text: "LC_MAIN entryoff 0x3F58"))
    s.screenshot("F9-main")
    s.press("Collapse /usr/lib/libSystem.B.dylib")
    expectActions(s, "collapse import library", ["toggleLibrary(\"/usr/lib/libSystem.B.dylib\")"])
    check("import symbol hidden", !s.has(text: "bound in"))
    s.press("Expand /usr/lib/libSystem.B.dylib")
    expectActions(s, "expand import library", ["toggleLibrary(\"/usr/lib/libSystem.B.dylib\")"])
    check("import symbol shown", s.has(text: "bound in"))
    s.press("Exported 2")
    _ = s.newActions()
    s.press("2, _printf", prefix: true)
    check("filtered-out symbol not clickable", s.find("2, _printf", prefix: true) == nil)
    check("status still names selected _main", s.has(text: "_main"))
}

flow("F10 Signature view", args: ["--view", "signature"], shots: shots) { s in
    func waitFor(_ cond: () -> Bool) -> Bool {
        for _ in 0..<30 { if cond() { return true }; usleep(100_000) }
        return false
    }
    let verdictOK = "Verification: valid · 9/9 pages"
    check("Signature selected", s.find("Signature", role: "AXButton")?.selected == true)
    check("sidebar highlights Code Signature", s.find("Code Signature, ad-hoc")?.selected == true)
    check("pages verified on open (valid · 9/9)", waitFor { s.find(verdictOK) != nil })
    check("header location", s.has(text: "LC_CODE_SIGNATURE · 0x8100 · 408 B · big-endian"))
    check("SuperBlob summary", s.has(text: "magic 0xFADE0CC0 · length 402 · count 1 · padding 6 B"))
    check("5 slot rows, CodeDirectory present",
          s.find("0, CodeDirectory, FADE0C02, 0x14, 382 B, present", prefix: true) != nil
          && s.find("0x10000, CMS Signature", role: "AXButton", prefix: true) != nil)
    check("CodeDirectory fields", s.has(text: "version 0x20400 · @0x14") && s.has(text: "0x5E"))
    check("9 page buttons", (0..<9).allSatisfy { s.find("Page \($0)") != nil } && s.find("Page 9") == nil)
    check("all 9 hash rows match", s.nodes().filter { $0.role == "AXButton" && $0.label.hasSuffix("✓ match") }.count == 9)
    check("inspector shown with Signature groups", s.has(text: "Ad-hoc, no certificate")
          && s.has(text: "Valid · 9 of 9 pages") && s.has(text: "MAIN_BINARY"))
    check("Page 0 selected, status", s.find("Page 0")?.selected == true && s.has(text: "Page 0")
          && s.has(text: "0x0000 – 0x0FFF"))
    s.screenshot("F10-signature")

    let backBefore = s.find("Back")?.enabled
    s.press("2, Requirements", prefix: true)
    expectActions(s, "click slot row Requirements", ["selectSlot(1)"])
    check("slot row selected", s.find("2, Requirements", prefix: true)?.selected == true)

    s.press("Page 8")
    expectActions(s, "click strip page 8", ["selectPage(8)"])
    check("page 8: strip + table row selected", s.find("Page 8")?.selected == true
          && s.find("8, 0x8000 – 0x80FF", prefix: true)?.selected == true)
    check("page 8: inspector + status follow", s.has(text: "256 B") && s.has(text: "CD + 0x15E")
          && s.has(text: "0x8000 – 0x80FF") && s.has(text: "__LINKEDIT"))
    s.screenshot("F10-page8")

    s.press("4, 0x4000 – 0x4FFF", prefix: true)
    expectActions(s, "click hash row 4", ["selectPage(4)"])
    check("row 4 → strip page 4 selected, status __DATA_CONST", s.find("Page 4")?.selected == true
          && s.has(text: "__DATA_CONST"))
    // `--view signature` opens via setView, so Back may already be enabled; it must not change.
    s.press("Back")
    let backActs = s.newActions()
    check("selecting slots/pages adds no history (Back returns to the launch view)",
          backBefore == true && backActs == ["back"] && s.find("Structure", role: "AXButton")?.selected == true,
          "\(backActs)")
    s.press("Forward")
    _ = s.newActions()

    s.press(verdictOK)
    expectActions(s, "click verdict badge", ["verifySignature"])
    check("re-verified: valid · 9/9 again", waitFor { s.find(verdictOK) != nil })

    if let g = s.find("Code Signature, ad-hoc") {
        s.click(CGPoint(x: g.frame.minX + 11, y: g.frame.midY))
        expectActions(s, "expand Code Signature group", ["toggle(MachOUI.NodeID.signatureGroup)"])
    }
    s.press("CodeDirectory, 382 B")
    expectActions(s, "sidebar CodeDirectory", ["selectNode(MachOUI.NodeID.signatureBlob(1))"])
    check("stays in Signature, CodeDirectory slot row selected", s.find("Signature", role: "AXButton")?.selected == true
          && s.find("0, CodeDirectory", prefix: true)?.selected == true)

    s.press("x86_64, 0x4000")
    expectActions(s, "switch to x86_64", ["selectSlice(0)", "verifySignature"])
    check("x86_64 verified (3 pages), page clamped to 2",
          waitFor { s.find("Verification: valid · 3/3 pages") != nil } && s.find("Page 2")?.selected == true)
    s.screenshot("F10-x86_64")

    s.press("LC_MAIN")
    expectActions(s, "sidebar LC_MAIN from Signature", ["selectNode(MachOUI.NodeID.loadCommand(12))"])
    check("switches to Structure", s.find("Structure", role: "AXButton")?.selected == true)
}

flow("F11 Keyboard shortcuts", shots: shots) { s in
    let digits: [CGKeyCode] = [18, 19, 20, 21]
    for (i, v) in viewNames.enumerated().reversed() {
        s.key(digits[i], .maskCommand)
        let a = s.newActions()
        check("⌘\(i + 1) → \(v)", s.find(v, role: "AXButton")?.selected == true, "\(a)")
    }
    s.key(30, .maskCommand) // ⌘]
    check("⌘] with nothing ahead stays", s.find("Structure", role: "AXButton")?.selected == true, "\(s.newActions())")
    s.key(33, .maskCommand) // ⌘[
    check("⌘[ goes back to Layout", s.find("Layout", role: "AXButton")?.selected == true, "\(s.newActions())")
    s.key(30, .maskCommand)
    check("⌘] forward to Structure", s.find("Structure", role: "AXButton")?.selected == true, "\(s.newActions())")
    _ = s.newActions()
    for round in 1...2 { // repeated on purpose: ⌥⌘S used to lose its key equivalent after one use
        s.key(1, [.maskCommand, .maskControl]) // ⌃⌘S
        check("⌃⌘S hides sidebar (round \(round))", s.find("Sidebar") == nil && s.newActions() == ["toggleSidebar"])
        s.key(1, [.maskCommand, .maskControl])
        check("⌃⌘S shows sidebar (round \(round))", s.find("Sidebar") != nil && s.newActions() == ["toggleSidebar"])
    }
    s.key(34, [.maskCommand, .maskAlternate]) // ⌥⌘I
    check("⌥⌘I hides inspector", s.find("Inspector", role: "AXScrollArea") == nil, "\(s.newActions())")
    s.key(34, [.maskCommand, .maskAlternate])
    check("⌥⌘I shows inspector", s.find("Inspector", role: "AXScrollArea") != nil)
}

// MARK: - Welcome window

/// The welcome window runs against its own defaults domain, seeded with three recent files: a
/// universal binary, a thin one (the app itself) and one that no longer exists.
let welcomeSuite = "dev.mach.ui-flows.\(UUID().uuidString)"
let thinPath = FileManager.default.currentDirectoryPath + "/.build/debug/Mach"
do {
    let now = Date().timeIntervalSinceReferenceDate
    let seed: [[String: Any]] = [
        ["path": "/usr/bin/true", "fileType": "MH_EXECUTE", "archs": ["x86_64", "arm64e"], "openedAt": now - 60],
        ["path": thinPath, "fileType": "MH_EXECUTE", "archs": ["arm64"], "openedAt": now - 86_400],
        ["path": "/nonexistent/gone.dylib", "fileType": "MH_DYLIB", "archs": ["arm64"], "openedAt": now - 3 * 86_400]
    ]
    let d = UserDefaults(suiteName: welcomeSuite)!
    d.set(try! JSONSerialization.data(withJSONObject: seed), forKey: "recentFiles")
    d.synchronize()
}
let welcomeEnv = ["MACH_DEFAULTS_SUITE": welcomeSuite]
let welcomeTitle = "Welcome to Mach-O Explorer"
let showAtLaunchLabel = "Show this window when Mach-O Explorer opens"

flow("F12 Welcome window", env: welcomeEnv, sample: false, shots: shots) { s in
    s.allWindows = true
    s.wait { s.find("true, MH_EXECUTE", prefix: true) != nil }
    check("launch shows only the welcome window", s.windowTitles() == [welcomeTitle], "\(s.windowTitles())")
    check("app name and drop zone", s.has(text: "Mach-O Explorer") && s.has(text: "Drop a Mach-O file here"))
    for b in ["Choose File…", "Open an App…", "Go to Path…", "Show in Finder", "Open"] {
        check("button \(b)", s.find(b, role: "AXButton") != nil)
    }
    // A link-style button is not reported as AXButton; find it by its label.
    check("Clear Recents link", s.find("Clear Recents") != nil)
    check("recent count", s.has(text: "3 files"))
    let universal = s.find("true, MH_EXECUTE", prefix: true)
    check("universal row lists both slices", universal?.label.contains("x86_64 and arm64e") == true, universal?.label ?? "missing")
    check("thin row", s.find("Mach, MH_EXECUTE, arm64", prefix: true) != nil)
    check("missing row", s.find("gone.dylib, MH_DYLIB", prefix: true) != nil)
    check("first row selected: Open enabled", s.find("Open", role: "AXButton")?.enabled == true)
    s.screenshot("F12-welcome")

    if let gone = s.find("gone.dylib, MH_DYLIB", prefix: true) {
        s.click(gone.center)
        expectActions(s, "click missing row", ["welcome.select(\"/nonexistent/gone.dylib\")"])
        check("missing file: Open and Show in Finder disabled",
              s.find("Open", role: "AXButton")?.enabled == false && s.find("Show in Finder", role: "AXButton")?.enabled == false)
        s.key(126) // ↑
        expectActions(s, "↑ moves to the thin row", ["welcome.select(\"\(thinPath)\")"])
        check("existing file: Open enabled again", s.find("Open", role: "AXButton")?.enabled == true)
    } else {
        check("find missing row", false, "missing")
    }

    if let field = s.find("Filter recent files", role: "AXTextField") {
        s.click(field.center)
        s.type("true")
        check("filter keeps matching rows only",
              s.find("true, MH_EXECUTE", prefix: true) != nil && s.find("Mach, MH_EXECUTE", prefix: true) == nil)
        check("count still shows every recent file", s.has(text: "3 files"))
        s.press("Clear filter")
        check("clearing the filter brings rows back", s.find("Mach, MH_EXECUTE", prefix: true) != nil)
        _ = s.newActions()
    } else {
        check("find filter field", false, "missing")
    }

    // Go to Path runs a modal alert; click (AXPress would block until it closes).
    if let go = s.find("Go to Path…", role: "AXButton") {
        s.click(go.center)
        let opened = s.wait { s.windowTitles().count > 1 || s.find("Go to Path", role: "AXStaticText") != nil }
        let filter = s.find("Filter recent files", role: "AXTextField")?.frame
        if opened, let pathField = s.nodes().first(where: { $0.role == "AXTextField" && $0.frame != filter }) {
            AXUIElementSetAttributeValue(pathField.el, kAXValueAttribute as CFString, "/usr/lib/dyld" as CFString)
            s.key(36) // Return: Open
            check("Go to Path on a universal binary asks for the slice",
                  s.wait { s.has(text: "“dyld” is a universal binary") })
            check("slices listed with notes", s.find("x86_64, runs under Rosetta 2", role: "AXButton") != nil
                  && s.find("arm64e, native on this Mac", role: "AXButton") != nil)
            check("native slice preselected", s.find("Open arm64e", role: "AXButton") != nil)
            s.screenshot("F12-slice-sheet")
            s.press("Cancel")
            check("Cancel closes the sheet, nothing opens",
                  s.wait { !s.has(text: "“dyld” is a universal binary") } && s.windowTitles() == [welcomeTitle],
                  "\(s.windowTitles())")
        } else {
            check("Go to Path alert with a text field", false, "\(s.windowTitles())")
        }
        _ = s.newActions()
    }

    if let box = s.find(showAtLaunchLabel, role: "AXCheckBox") {
        s.axPress(box)
        expectActions(s, "uncheck show at launch", ["welcome.showAtLaunch(false)"])
        check("checkbox off", s.find(showAtLaunchLabel, role: "AXCheckBox")?.value == "0")
    } else {
        check("find show-at-launch checkbox", false, "missing")
    }

    if let row = s.find("true, MH_EXECUTE", prefix: true) {
        s.doubleClick(row.center)
        check("double-click on a universal row asks for the slice", s.wait { s.has(text: "“true” is a universal binary") },
              "\(s.newActions())")
        if let x86 = s.find("x86_64, runs under Rosetta 2", role: "AXButton") {
            s.axPress(x86)
            check("choosing x86_64 updates the Open button", s.find("Open x86_64", role: "AXButton") != nil)
            s.press("Open x86_64")
            check("opens an explorer window and closes the welcome window",
                  s.wait { s.windowTitles() == ["true"] }, "\(s.windowTitles())")
            check("opened on the chosen slice", s.newActions().contains("welcome.opened(/usr/bin/true, x86_64)"))
            check("x86_64 slice selected in the sidebar", s.wait { s.find("x86_64, ", prefix: true)?.selected == true })
            s.screenshot("F12-opened-x86_64")
        }
    } else {
        check("find universal row", false, "missing")
    }
}

flow("F13 Welcome window turned off", env: welcomeEnv, sample: false, shots: shots) { s in
    s.allWindows = true
    check("launch reopens the most recent file instead", s.wait { s.windowTitles() == ["true"] }, "\(s.windowTitles())")
    s.key(18, [.maskCommand, .maskShift]) // ⇧⌘1
    check("⇧⌘1 shows the welcome window", s.wait { s.windowTitles().contains(welcomeTitle) }, "\(s.windowTitles())")
    check("most recent file first", s.find("true, MH_EXECUTE", prefix: true) != nil)
    if let box = s.find(showAtLaunchLabel, role: "AXCheckBox") {
        check("checkbox remembered off", box.value == "0")
        s.axPress(box)
        check("checkbox on again", s.find(showAtLaunchLabel, role: "AXCheckBox")?.value == "1")
    } else {
        check("find show-at-launch checkbox", false, "missing")
    }
    _ = s.newActions()
    if let clear = s.find("Clear Recents") { s.axPress(clear) }
    expectActions(s, "Clear Recents", ["welcome.clearRecents"])
    check("empty list message", s.has(text: "Files you open appear here."))
    check("Open disabled with nothing to open", s.find("Open", role: "AXButton")?.enabled == false)
    check("Clear Recents disabled", s.find("Clear Recents")?.enabled == false)
}

flow("F14 Welcome window back on", env: welcomeEnv, sample: false, shots: shots) { s in
    s.allWindows = true
    check("launch shows the welcome window again", s.wait { s.windowTitles() == [welcomeTitle] }, "\(s.windowTitles())")
    check("recent list stays cleared", s.has(text: "0 files") && s.has(text: "Files you open appear here."))
}

UserDefaults.standard.removePersistentDomain(forName: welcomeSuite)
try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(welcomeSuite).plist")

// MARK: - Report

let failed = results.filter { !$0.pass }
print("\n\(results.count - failed.count)/\(results.count) checks passed")
for f in failed { print("FAIL [\(f.flow)] \(f.step): \(f.detail)") }
exit(failed.isEmpty ? 0 : 1)
