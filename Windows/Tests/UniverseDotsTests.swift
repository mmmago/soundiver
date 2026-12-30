import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Soundiver

/// The dots are pixels that the app writes itself, in a bitmap of Direct2D's: it must not draw over them.
@MainActor @Suite struct UniverseDotsTests {
    private func pixels(of image: CGImage) -> [NSColor?] {
        let picture = NSBitmapImageRep(cgImage: image)
        return (0..<image.height).flatMap { y in (0..<image.width).map { picture.colorAt(x: $0, y: y) } }
    }

    /// Each time, not only the first one.
    @Test func keepsThePixelsWritten() throws {
        let context = try #require(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (index, color) in [(0, SIMD4<UInt8>(255, 0, 0, 255)), (5, SIMD4(0, 0, 255, 255)), (7, SIMD4(0, 255, 0, 255))] {
            let data = try #require(context.data)
            memset(data, 0, 32)
            data.bindMemory(to: SIMD4<UInt8>.self, capacity: 8)[index] = color
            let found = pixels(of: try #require(context.makeImage()))
            for place in 0..<8 where place != index { #expect((found[place]?.alphaComponent ?? 0) == 0) }
            let shown = try #require(found[index])
            #expect([shown.redComponent, shown.greenComponent, shown.blueComponent, shown.alphaComponent].map { UInt8(($0 * 255).rounded()) } == [color.x, color.y, color.z, color.w])
        }
    }

    @Test func drawsEachSound() async throws {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = UniverseNSView()
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        var random = SeededRandom(seed: 1), set = FeatureSet()
        for id in 1...60 { set.append(id: Int64(id), category: id % 2 == 0 ? 1 : 2, values: (0..<SoundFeatures.count).map { _ in Float.random(in: 0...1, using: &random) }) }
        view.show(UniverseMap.build(set), emphasized: nil, highlightedCategory: nil, selectedID: nil, similarIDs: [])
        // While they come, then once they're in.
        for wait in [0.4, 1.0] {
            try await Task.sleep(for: .seconds(wait))
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            let back = try #require(picture.colorAt(x: 1, y: 1))
            let lit = pixels(of: try #require(picture.cgImage)).count { color in color.map { abs($0.redComponent - back.redComponent) + abs($0.greenComponent - back.greenComponent) + abs($0.blueComponent - back.blueComponent) > 0.3 } ?? false }
            #expect(lit > 60 * 4 && lit < 60 * 200)
        }
    }
}
