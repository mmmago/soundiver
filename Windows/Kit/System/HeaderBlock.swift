import Foundation

/// Reads the headers of an HTTP/2 answer (HPACK, RFC 7541), without the table that a connection can build: this side asks for none.
enum HeaderBlock {
    struct Malformed: Error {}

    /// The names that always have a number, but those that a gRPC answer has no use for.
    private static let known: [Int: (String, String)] = [
        8: (":status", "200"), 9: (":status", "204"), 10: (":status", "206"), 11: (":status", "304"), 12: (":status", "400"), 13: (":status", "404"), 14: (":status", "500"), 31: ("content-type", ""),
    ]

    static func fields(_ bytes: [UInt8]) throws -> [(String, String)] {
        var fields: [(String, String)] = [], at = 0
        func number(_ bits: Int) throws -> Int {
            guard at < bytes.count else { throw Malformed() }
            let most = 1 << bits - 1
            var value = Int(bytes[at]) & most, shift = 0
            at += 1
            guard value == most else { return value }
            while at < bytes.count, shift < 56 {
                let byte = Int(bytes[at])
                at += 1
                value += (byte & 0x7F) << shift
                if byte < 0x80 { return value }
                shift += 7
            }
            throw Malformed()
        }
        func text() throws -> String {
            guard at < bytes.count else { throw Malformed() }
            let isPacked = bytes[at] & 0x80 != 0, count = try number(7)
            guard count <= bytes.count - at else { throw Malformed() }
            defer { at += count }
            let part = bytes[at..<at + count]
            return String(decoding: isPacked ? try unpacked(part) : Array(part), as: UTF8.self)
        }
        while at < bytes.count {
            let first = bytes[at]
            if first & 0x80 != 0 {
                let index = try number(7)
                fields.append(known[index] ?? ("#\(index)", ""))
            } else if first & 0xE0 == 0x20 {
                // The size of the table.
                _ = try number(5)
            } else {
                let index = try number(first & 0x40 != 0 ? 6 : 4)
                let name = index == 0 ? try text() : known[index]?.0 ?? "#\(index)"
                fields.append((name, try text()))
            }
        }
        return fields
    }

    /// How long a text is, in front of it.
    static func length(_ count: Int) -> [UInt8] {
        guard count >= 127 else { return [UInt8(count)] }
        var bytes: [UInt8] = [127], left = count - 127
        while left > 127 { bytes.append(UInt8(left & 127) | 128); left >>= 7 }
        return bytes + [UInt8(left)]
    }

    // MARK: Huffman

    /// How many bits each letter takes, then the end. The codes follow from it: in order, the shortest first.
    private static let bits: [Int] = [
        13, 23, 28, 28, 28, 28, 28, 28, 28, 24, 30, 28, 28, 30, 28, 28, 28, 28, 28, 28, 28, 28, 30, 28, 28, 28, 28, 28, 28, 28, 28, 28, 6, 10, 10, 12, 13, 6, 8, 11, 10, 10, 8, 11, 8, 6, 6, 6,
        5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 7, 8, 15, 6, 12, 10, 13, 6, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 8, 7, 8, 13, 19, 13, 14, 6,
        15, 5, 6, 5, 6, 5, 6, 6, 6, 5, 7, 7, 6, 6, 6, 5, 6, 7, 6, 5, 5, 6, 7, 7, 7, 7, 7, 15, 11, 14, 13, 28, 20, 22, 20, 20, 22, 22, 22, 23, 22, 23, 23, 23, 23, 23, 24, 23,
        24, 24, 22, 23, 24, 23, 23, 23, 23, 21, 22, 23, 22, 23, 23, 24, 22, 21, 20, 22, 22, 23, 23, 21, 23, 22, 22, 24, 21, 22, 23, 23, 21, 21, 22, 21, 23, 22, 23, 23, 20, 22, 22, 22, 23, 22, 22, 23,
        26, 26, 20, 19, 22, 23, 22, 25, 26, 26, 26, 27, 27, 26, 24, 25, 19, 21, 26, 27, 27, 26, 27, 24, 21, 21, 26, 26, 28, 27, 27, 27, 20, 24, 20, 21, 22, 21, 21, 23, 22, 22, 25, 25, 24, 24, 26, 23,
        26, 27, 26, 26, 27, 27, 27, 27, 27, 28, 27, 27, 27, 27, 27, 26, 30,
    ]
    private static let letters: [Int: UInt8] = {
        var letters: [Int: UInt8] = [:], code = 0, last = 0
        for (bits, letter) in bits.enumerated().map({ ($1, $0) }).sorted(by: { ($0.0, $0.1) < ($1.0, $1.1) }) {
            code <<= bits - last
            last = bits
            if letter < 256 { letters[bits << 32 | code] = UInt8(letter) }
            code += 1
        }
        return letters
    }()

    private static func unpacked(_ bytes: ArraySlice<UInt8>) throws -> [UInt8] {
        var result: [UInt8] = [], code = 0, count = 0
        for byte in bytes {
            for bit in stride(from: 7, through: 0, by: -1) {
                code = code << 1 | Int(byte >> UInt8(bit) & 1)
                count += 1
                if let letter = letters[count << 32 | code] { result.append(letter); code = 0; count = 0 } else if count > 30 { throw Malformed() }
            }
        }
        return result
    }
}
