// The icon of the app and of its files for Windows, from the Mac's, without the room that macOS leaves around its icons. On a Mac:
// swift make_icon.swift <1024 points PNG> <output .ico>
import AppKit
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
guard arguments.count == 3, let source = CGImageSourceCreateWithURL(URL(filePath: arguments[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width == 1024 else { fatalError("make_icon.swift <1024 points PNG> <output .ico>") }
// macOS's shape is 824 points wide, in the middle.
let shape = image.cropping(to: CGRect(x: 100, y: 100, width: 824, height: 824))!

func picture(_ size: Int) -> Data {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(shape, in: CGRect(x: 0, y: 0, width: size, height: size))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
}

func bytes<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
let sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256], pictures = sizes.map(picture)
var icon = bytes(UInt16(0)) + bytes(UInt16(1)) + bytes(UInt16(sizes.count))
var offset = 6 + 16 * sizes.count
for (size, data) in zip(sizes, pictures) {
    let side = UInt8(size == 256 ? 0 : size)
    icon += Data([side, side, 0, 0]) + bytes(UInt16(1)) + bytes(UInt16(32)) + bytes(UInt32(data.count)) + bytes(UInt32(offset))
    offset += data.count
}
for data in pictures { icon += data }
try icon.write(to: URL(filePath: arguments[2]))
