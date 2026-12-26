import Foundation
import SDPlatform

/// CryptoKit's, to name files after what is in them. Windows works it out.
public struct SHA256: ~Copyable {
    public typealias Digest = [UInt8]
    private let hash = sd_sha256_start()

    public init() {}
    deinit { if let hash { sd_sha256_end(hash, nil) } }

    public mutating func update(bufferPointer bytes: UnsafeRawBufferPointer) { if let hash, let start = bytes.baseAddress { sd_sha256_add(hash, start, Int64(bytes.count)) } }

    public consuming func finalize() -> Digest {
        var digest = Digest(repeating: 0, count: 32)
        if let hash { sd_sha256_end(hash, &digest) }
        discard self
        return digest
    }

    public static func hash(data: some DataProtocol) -> Digest {
        var hash = SHA256()
        for region in data.regions { region.withUnsafeBytes { hash.update(bufferPointer: $0) } }
        return hash.finalize()
    }
}
