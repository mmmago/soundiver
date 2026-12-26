import Foundation

extension JSONSerialization {
    public enum JSON5Option: Sendable { case json5Allowed }
    /// What Foundation doesn't read here: comments, and a comma after the last item, as Steinberg's tools write them.
    public static func jsonObject(with data: Data, options: [JSON5Option]) throws -> Any {
        var out: [UInt8] = []
        let bytes = [UInt8](data)
        out.reserveCapacity(bytes.count)
        let quote = UInt8(ascii: "\""), slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), back = UInt8(ascii: "\\"), comma = UInt8(ascii: ",")
        var i = 0, isInText = false, lastComma: Int?
        while i < bytes.count {
            let byte = bytes[i]
            if isInText {
                out.append(byte)
                if byte == back, i + 1 < bytes.count { i += 1; out.append(bytes[i]) } else if byte == quote { isInText = false }
            } else if byte == slash, i + 1 < bytes.count, bytes[i + 1] == slash {
                while i < bytes.count, bytes[i] != 10 { i += 1 }
                continue
            } else if byte == slash, i + 1 < bytes.count, bytes[i + 1] == star {
                i += 2
                while i + 1 < bytes.count, !(bytes[i] == star && bytes[i + 1] == slash) { i += 1 }
                i += 2
                continue
            } else {
                switch byte {
                case comma: lastComma = out.count
                case UInt8(ascii: "}"), UInt8(ascii: "]"): if let place = lastComma { out[place] = 32 }; lastComma = nil
                case 9, 10, 13, 32: break
                default: lastComma = nil
                }
                if byte == quote { isInText = true }
                out.append(byte)
            }
            i += 1
        }
        return try jsonObject(with: Data(out), options: ReadingOptions())
    }
}
