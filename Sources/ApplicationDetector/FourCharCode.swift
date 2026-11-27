import Foundation

/// Helpers for converting between four-character Apple Event codes and strings.
public enum FourCC {
    public static func code(_ string: String) -> FourCharCode {
        precondition(string.utf8.count == 4, "FourCC must be exactly 4 ASCII bytes: \(string)")
        return string.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }

    public static func string(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            return String(decoding: bytes, as: UTF8.self)
        }
        return String(format: "0x%08X", code)
    }
}
