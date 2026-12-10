import Foundation

/// Writes little-endian structures into a byte buffer and records a `FieldDescriptor` for each field,
/// so fixture bytes and the decoded field list can never disagree.
struct ByteWriter {
    var bytes: [UInt8]
    private(set) var cursor = 0
    private var pending: [FieldDescriptor] = []

    init(size: Int) { bytes = Array(repeating: 0, count: size) }

    mutating func seek(_ offset: Int) { cursor = offset }

    /// Returns the fields recorded since the last call and clears the list.
    mutating func takeFields() -> [FieldDescriptor] {
        defer { pending.removeAll() }
        return pending
    }

    mutating func raw(_ data: [UInt8], at offset: Int) {
        for (i, b) in data.enumerated() { bytes[offset + i] = b }
    }

    mutating func rawString(_ s: String, at offset: Int) {
        raw(Array(s.utf8), at: offset)
    }

    private mutating func put<T: FixedWidthInteger>(_ value: T, bigEndian: Bool, ctype: String, name: String,
                                                    display: String) {
        let size = MemoryLayout<T>.size
        var v = bigEndian ? value.bigEndian : value.littleEndian
        withUnsafeBytes(of: &v) { buf in
            for i in 0..<size { bytes[cursor + i] = buf[i] }
        }
        pending.append(FieldDescriptor(offset: cursor, size: size, ctype: ctype, name: name,
                                       display: display, bigEndian: bigEndian))
        cursor += size
    }

    mutating func u8(_ v: UInt8, _ ctype: String, _ name: String, _ display: String? = nil) {
        put(v, bigEndian: false, ctype: ctype, name: name, display: display ?? String(v))
    }

    mutating func u16(_ v: UInt16, _ ctype: String, _ name: String, _ display: String? = nil) {
        put(v, bigEndian: false, ctype: ctype, name: name, display: display ?? String(v))
    }

    mutating func u32(_ v: UInt32, _ ctype: String, _ name: String, _ display: String? = nil) {
        put(v, bigEndian: false, ctype: ctype, name: name, display: display ?? String(v))
    }

    mutating func u64(_ v: UInt64, _ ctype: String, _ name: String, _ display: String? = nil) {
        put(v, bigEndian: false, ctype: ctype, name: name, display: display ?? Fmt.hex(v))
    }

    mutating func be32(_ v: UInt32, _ ctype: String, _ name: String, _ display: String? = nil) {
        put(v, bigEndian: true, ctype: ctype, name: name, display: display ?? Fmt.hex(v))
    }

    mutating func be64(_ v: UInt64, _ ctype: String, _ name: String, _ display: String? = nil) {
        put(v, bigEndian: true, ctype: ctype, name: name, display: display ?? Fmt.hex(v))
    }

    /// Raw bytes recorded as one field (hash slots, UUIDs).
    mutating func bytesField(_ data: [UInt8], _ ctype: String, _ name: String, _ display: String) {
        raw(data, at: cursor)
        pending.append(FieldDescriptor(offset: cursor, size: data.count, ctype: ctype, name: name,
                                       display: display, isCharArray: true))
        cursor += data.count
    }

    /// Fixed-size, NUL-padded char array such as `char segname[16]`.
    mutating func chars(_ s: String, count: Int, _ ctype: String, _ name: String) {
        let utf8 = Array(s.utf8.prefix(count))
        for i in 0..<count { bytes[cursor + i] = i < utf8.count ? utf8[i] : 0 }
        pending.append(FieldDescriptor(offset: cursor, size: count, ctype: ctype, name: name,
                                       display: s, isCharArray: true))
        cursor += count
    }

    /// Deterministic pseudo-random filler (code, hashes) so the hex and entropy views look real.
    mutating func noise(_ range: Range<Int>, seed: UInt64) {
        var x = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        for i in range {
            x ^= x << 13; x ^= x >> 7; x ^= x << 17
            bytes[i] = UInt8(truncatingIfNeeded: x)
        }
    }
}
