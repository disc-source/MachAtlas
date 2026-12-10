import Foundation

/// Number formatting shared by selectors and fixtures.
public enum Fmt {
    /// `0x3F58` (uppercase, no padding).
    public static func hex<T: BinaryInteger>(_ value: T) -> String {
        "0x" + String(value, radix: 16, uppercase: true)
    }

    /// Zero-padded hex without prefix: `hexPadded(0x60, 8)` → `00000060`.
    public static func hexPadded<T: BinaryInteger>(_ value: T, _ digits: Int) -> String {
        let s = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }

    /// `33,432`.
    public static func grouped(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// `16 KiB`, `664 B`, `4 GiB`: binary units, whole numbers only when exact.
    public static func size<T: BinaryInteger>(_ value: T) -> String {
        let v = UInt64(value)
        let units: [(UInt64, String)] = [(1 << 30, "GiB"), (1 << 20, "MiB"), (1 << 10, "KiB")]
        for (scale, unit) in units where v >= scale && v % scale == 0 {
            return "\(v / scale) \(unit)"
        }
        return "\(grouped(Int(v))) B"
    }

    /// `0x3F58 – 0x3F8C`.
    public static func range<T: BinaryInteger>(_ lower: T, _ upper: T) -> String {
        "\(hex(lower)) – \(hex(upper))"
    }
}
