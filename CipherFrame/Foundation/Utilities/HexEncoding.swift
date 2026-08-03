import Foundation

extension Data {
    /// Initialize Data from a hexadecimal string (e.g., "a1b2c3d4")
    init?(hexString: String) {
        let hex = hexString.lowercased()
        guard hex.count.isMultiple(of: 2) else { return nil }

        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let nextIndex = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<nextIndex], radix: 16) else { return nil }
            data.append(byte)
            index = nextIndex
        }
        self = data
    }

    /// Convert Data to a lowercase hexadecimal string
    func hexEncodedString() -> String {
        map { String(format: "%02x", $0) }.joined()
    }

    /// Generate random bytes and return as hex string
    static func randomHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).hexEncodedString()
    }
}

extension Array where Element == UInt8 {
    /// Convert byte array to lowercase hex string
    func hexEncodedString() -> String {
        map { String(format: "%02x", $0) }.joined()
    }
}
