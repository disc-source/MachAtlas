// Dumps the accessibility tree of the running MachAtlas app (role, title/description/value, frame).
// Usage: swift scripts/ui/axdump.swift [maxDepth]
import AppKit
import ApplicationServices

func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
}
func str(_ e: AXUIElement, _ n: String) -> String? { attr(e, n) as? String }
func frame(_ e: AXUIElement) -> CGRect? {
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
    var pt = CGPoint.zero, sz = CGSize.zero
    AXValueGetValue(p as! AXValue, .cgPoint, &pt); AXValueGetValue(s as! AXValue, .cgSize, &sz)
    return CGRect(origin: pt, size: sz)
}
let maxDepth = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 40
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "").first(where: { _ in false })
    ?? NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == "MachAtlas" }) else {
    print("Mach not running"); exit(1)
}
let root = AXUIElementCreateApplication(app.processIdentifier)
func walk(_ e: AXUIElement, _ d: Int) {
    let role = str(e, kAXRoleAttribute) ?? "?"
    var bits = [role]
    for n in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXIdentifierAttribute] {
        if let s = attr(e, n) { let t = "\(s)"; if !t.isEmpty { bits.append("\(n.dropFirst(2))=\(t.prefix(80))") } }
    }
    if let sel = attr(e, kAXSelectedAttribute) as? Bool, sel { bits.append("SELECTED") }
    if let f = frame(e) { bits.append("@\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height))") }
    print(String(repeating: "  ", count: d) + bits.joined(separator: " "))
    guard d < maxDepth, let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] else { return }
    for k in kids { walk(k, d + 1) }
}
for w in (attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(w, 0) }
