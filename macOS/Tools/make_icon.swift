// Makes the app icon's sizes from Tools/icon.png (1024 x 1024, edge to edge):
// swift Tools/make_icon.swift Tools/icon.png Sources/Assets.xcassets/AppIcon.appiconset
import AppKit
import SwiftUI
let source = NSBitmapImageRep(data: try! Data(contentsOf: URL(filePath: CommandLine.arguments[1])))!.cgImage!
let folder = CommandLine.arguments[2]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func context(_ size: Int) -> CGContext {
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    return context
}

// The picture's own colors behind it, so that its corners are square (macOS's shape is cut below) and the gap
// between two waves, on its left edge, is filled.
let square = context(1024)
for (color, y, height) in [(0x141415, 624, 400), (0x2C58FB, 400, 224), (0xF9AF00, 0, 400)] as [(Int, CGFloat, CGFloat)] {
    let parts = [16, 8, 0].map { CGFloat(color >> $0 & 0xFF) / 255 }
    square.setFillColor(CGColor(colorSpace: space, components: parts + [1])!)
    square.fill(CGRect(x: 0, y: y, width: 1024, height: height))
}
square.draw(source, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
let artwork = square.makeImage()!

// macOS's grid: a tile of 824 in 1024.
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let s = CGFloat(size) / 1024
    let tile = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let icon = context(size)
    icon.addPath(RoundedRectangle(cornerRadius: 185.4 * s, style: .continuous).path(in: tile).cgPath)
    icon.clip()
    icon.draw(artwork, in: tile)
    try! NSBitmapImageRep(cgImage: icon.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(filePath: "\(folder)/\(size).png"))
}
