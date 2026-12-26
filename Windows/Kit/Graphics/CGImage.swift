import Foundation
import SDPlatform

public enum CGImageAlphaInfo: UInt32, Sendable { case none, premultipliedLast, premultipliedFirst, last, first, noneSkipLast, noneSkipFirst, alphaOnly }

public struct CGBitmapInfo: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let alphaInfoMask = Self(rawValue: 0x1F), byteOrder32Little = Self(rawValue: 2 << 12), byteOrder32Big = Self(rawValue: 4 << 12)
    public static let byteOrderDefault: Self = [], floatComponents = Self(rawValue: 1 << 8)
    static let hostOrder = byteOrder32Little
}
public enum CGImageByteOrderInfo: UInt32, Sendable { case orderDefault = 0, order16Little = 0x1000, order32Little = 0x2000, order16Big = 0x3000, order32Big = 0x4000 }

public enum CGColorRenderingIntent: Int32, Sendable { case defaultIntent }
public enum CGInterpolationQuality: Int32, Sendable { case `default`, none, low, medium, high }

public typealias CFData = NSData
public func CFDataCreate(_ allocator: Any?, _ bytes: UnsafePointer<UInt8>?, _ length: Int) -> CFData? { bytes.map { NSData(bytes: $0, length: length) } }

public final class CGDataProvider: @unchecked Sendable {
    let bytes: Data
    public init?(data: CFData) { bytes = data as Data }
}

public final class CGImage: @unchecked Sendable {
    let sd: OpaquePointer
    public let width, height: Int

    /// Takes it.
    init(sd: OpaquePointer) {
        self.sd = sd
        var w: Int32 = 0, h: Int32 = 0
        sd_image_size(sd, &w, &h)
        (width, height) = (Int(w), Int(h))
    }
    deinit { sd_image_release(sd) }

    /// 8 bits gray, or 32 bits with their alpha first or last.
    public convenience init?(width: Int, height: Int, bitsPerComponent: Int, bitsPerPixel: Int, bytesPerRow: Int, space: CGColorSpace, bitmapInfo: CGBitmapInfo,
                             provider: CGDataProvider, decode: UnsafePointer<CGFloat>?, shouldInterpolate: Bool, intent: CGColorRenderingIntent) {
        guard width > 0, height > 0, bitsPerComponent == 8, provider.bytes.count >= bytesPerRow * height else { return nil }
        let made: OpaquePointer? = provider.bytes.withUnsafeBytes { source in
            let bytes = source.bindMemory(to: UInt8.self)
            if bitsPerPixel == 32, bitmapInfo.isBGRA { return sd_image_create(bytes.baseAddress, Int32(width), Int32(height), Int32(bytesPerRow)) }
            var pixels = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let to = (y * width + x) * 4
                    if bitsPerPixel == 8 {
                        let gray = bytes[y * bytesPerRow + x]
                        pixels[to] = gray; pixels[to + 1] = gray; pixels[to + 2] = gray
                    } else {
                        let from = y * bytesPerRow + x * 4
                        pixels[to] = bytes[from + 2]; pixels[to + 1] = bytes[from + 1]; pixels[to + 2] = bytes[from]; pixels[to + 3] = bytes[from + 3]
                    }
                }
            }
            return sd_image_create(pixels, Int32(width), Int32(height), Int32(width * 4))
        }
        guard let made else { return nil }
        self.init(sd: made)
    }

    /// A part of it, in its pixels from the top left.
    public func cropping(to rect: CGRect) -> CGImage? {
        let part = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !part.isEmpty else { return nil }
        var stride: Int32 = 0
        guard let pixels = sd_image_pixels(sd, &stride),
              let made = sd_image_create(pixels + Int(part.minY) * Int(stride) + Int(part.minX) * 4, Int32(part.width), Int32(part.height), stride) else { return nil }
        return CGImage(sd: made)
    }
}

extension CGBitmapInfo {
    /// Blue first in memory: alpha first, little endian.
    var isBGRA: Bool { contains(.byteOrder32Little) || (rawValue & 0x7000 == 0 && false) }
}
