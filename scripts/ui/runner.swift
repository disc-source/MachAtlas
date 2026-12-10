// GUI flow runner for MachAtlas, shared by the flow suites (flows.swift: the sample binary;
// calculator_flows.swift: a large real binary). Launches the real app, drives its controls through
// the macOS Accessibility API (AXPress, mouse clicks, key events), and after each step checks
//   1. the action the app dispatched (MACH_TRACE_ACTIONS log), and
//   2. the visible result (accessibility tree: selected rows, texts, enabled state).
// Build + run: scripts/ui_flows.sh [--calculator]   (needs Accessibility permission for the terminal)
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
        proc.executableURL = URL(fileURLWithPath: ".build/debug/MachAtlas")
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

    /// A real mouse drag: press at `from`, move to `to` in small steps, release.
    func drag(from: CGPoint, to: CGPoint, steps: Int = 12) {
        focus()
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: from, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        usleep(60_000)
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let p = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            CGEvent(mouseEventSource: src, mouseType: .leftMouseDragged, mouseCursorPosition: p, mouseButton: .left)?
                .post(tap: .cghidEventTap)
            usleep(25_000)
        }
        CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: to, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        settle()
    }

    /// AXIncrement / AXDecrement on an adjustable element (sliders, split dividers).
    func adjust(_ n: Node, up: Bool) {
        AXUIElementPerformAction(n.el, (up ? kAXIncrementAction : kAXDecrementAction) as CFString)
        settle()
    }

    /// Scroll-wheel events at a point; negative `lines` scrolls down.
    func scroll(at p: CGPoint, lines: Int32, times: Int = 1) {
        focus()
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
        for _ in 0..<times {
            CGEvent(scrollWheelEvent2Source: src, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)?
                .post(tap: .cghidEventTap)
            usleep(20_000)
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
        $0 != "setQuery(\"\")" && !$0.hasPrefix("pageChecked(") && !$0.hasPrefix("pagesChecked(")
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

/// Deletes a defaults domain the flows created. Through `defaults delete`, so cfprefsd drops its cached
/// copy too: removing only the plist left cfprefsd to write it back after the app quit.
func removeDefaults(_ suite: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
    p.arguments = ["delete", suite]
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
    try? FileManager.default.removeItem(atPath: NSHomeDirectory() + "/Library/Preferences/\(suite).plist")
}

/// Prints the summary and exits: 0 when every check passed.
func report() -> Never {
    let failed = results.filter { !$0.pass }
    print("\n\(results.count - failed.count)/\(results.count) checks passed")
    for f in failed { print("FAIL [\(f.flow)] \(f.step): \(f.detail)") }
    exit(failed.isEmpty ? 0 : 1)
}
