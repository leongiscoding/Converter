import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ConverterCore

/// Test images made in code, and tools to look inside the results.
///
/// The test pattern has four coloured quarters, so a turned, mirrored or swapped image is easy
/// to spot:
///
///     red  | green
///     -----+------
///     blue | white (or see-through)
enum ImageFixtures {
    enum Quarter: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    static let red = RGBA(255, 0, 0)
    static let green = RGBA(0, 255, 0)
    static let blue = RGBA(0, 0, 255)
    static let white = RGBA(255, 255, 255)
    static let clear = RGBA(0, 0, 0, 0)

    /// The colours of the test pattern's quarters.
    static func expected(transparent: Bool = false) -> [Quarter: RGBA] {
        [.topLeft: red, .topRight: green, .bottomLeft: blue, .bottomRight: transparent ? clear : white]
    }

    /// Draws the test pattern.
    static func pattern(
        width: Int = 64,
        height: Int = 32,
        transparent: Bool = false,
        bitsPerComponent: Int = 8,
        colorSpace: CFString = CGColorSpace.sRGB
    ) throws -> CGImage {
        let space = try #require(CGColorSpace(name: colorSpace))
        let byteOrder: CGBitmapInfo = bitsPerComponent == 16 ? .byteOrder16Little : []
        let alpha: CGImageAlphaInfo = transparent ? .premultipliedLast : .noneSkipLast
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: bitsPerComponent, bytesPerRow: 0,
                space: space, bitmapInfo: alpha.rawValue | byteOrder.rawValue))

        // Core Graphics measures y upwards, so the top quarters have the larger y.
        let halfWidth = Double(width) / 2
        let halfHeight = Double(height) / 2
        // Colours are made in the image's own colour space. `CGColor(red:green:blue:alpha:)` would
        // use a different one, and pure red would come out slightly orange.
        let solid = { (red: Double, green: Double, blue: Double) in
            CGColor(colorSpace: space, components: [red, green, blue, 1])
        }
        let quarters: [(CGRect, CGColor?)] = [
            (CGRect(x: 0, y: halfHeight, width: halfWidth, height: halfHeight), solid(1, 0, 0)),
            (CGRect(x: halfWidth, y: halfHeight, width: halfWidth, height: halfHeight), solid(0, 1, 0)),
            (CGRect(x: 0, y: 0, width: halfWidth, height: halfHeight), solid(0, 0, 1)),
            (CGRect(x: halfWidth, y: 0, width: halfWidth, height: halfHeight), transparent ? nil : solid(1, 1, 1)),
        ]
        for (rect, color) in quarters {
            guard let color else { continue }  // Left untouched: see-through.
            context.setFillColor(color)
            context.fill(rect)
        }
        return try #require(context.makeImage())
    }

    /// Writes `images` to `url` as `type`, one frame each, with `properties` on every frame.
    static func write(
        _ images: [CGImage],
        as type: UTType,
        to url: URL,
        properties: [CFString: Any] = [:],
        fileProperties: [CFString: Any] = [:]
    ) throws {
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil))
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        for image in images {
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination), "Couldn't write the \(type.identifier) fixture")
    }

    /// Writes the test pattern into `folder` as `name`, in the format its extension names.
    @discardableResult
    static func writePattern(
        named name: String,
        in folder: URL,
        transparent: Bool = false,
        properties: [CFString: Any] = [:]
    ) throws -> URL {
        let url = folder.appending(path: name)
        let type = try #require(UTType(filenameExtension: url.pathExtension))
        try write([pattern(transparent: transparent)], as: type, to: url, properties: properties)
        return url
    }

    /// Opens an image file the way the app would see it.
    static func open(_ url: URL) throws -> (source: CGImageSource, image: CGImage, properties: [CFString: Any]) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return (source, image, properties)
    }

    /// The colour in the middle of `quarter` of `image`, as 8-bit sRGB.
    static func color(of image: CGImage, in quarter: Quarter) throws -> RGBA {
        let width = image.width
        let height = image.height
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let data = try #require(context.data)

        // In the bitmap's memory the first row is the top of the image.
        let column = [.topLeft, .bottomLeft].contains(quarter) ? width / 4 : width * 3 / 4
        let row = [.topLeft, .topRight].contains(quarter) ? height / 4 : height * 3 / 4
        let pixel = data.advanced(by: row * width * 4 + column * 4).assumingMemoryBound(to: UInt8.self)
        return RGBA(Int(pixel[0]), Int(pixel[1]), Int(pixel[2]), Int(pixel[3]))
    }

    /// The colours of all four quarters of `image`.
    static func colors(of image: CGImage) throws -> [Quarter: RGBA] {
        var colors: [Quarter: RGBA] = [:]
        for quarter in Quarter.allCases {
            colors[quarter] = try color(of: image, in: quarter)
        }
        return colors
    }

    /// The name of the pattern colour closest to `color`: "red", "green", "blue", "white" or
    /// "clear". Video codecs shift colours too much for exact checks, but never so far that one
    /// pattern colour looks like another.
    static func nearestName(_ color: RGBA) -> String {
        let named: [(String, RGBA)] = [
            ("red", red), ("green", green), ("blue", blue), ("white", white), ("clear", clear),
        ]
        let distance = { (other: RGBA) in
            [color.red - other.red, color.green - other.green, color.blue - other.blue, color.alpha - other.alpha]
                .map { $0 * $0 }.reduce(0, +)
        }
        return named.min { distance($0.1) < distance($1.1) }?.0 ?? "none"
    }

    /// The nearest pattern colour in each quarter of `image`.
    static func names(of image: CGImage) throws -> [Quarter: String] {
        try colors(of: image).mapValues(nearestName)
    }

    /// Whether two sets of quarter colours match, allowing for lossy formats.
    static func matches(_ actual: [Quarter: RGBA], _ expected: [Quarter: RGBA]) -> Bool {
        Quarter.allCases.allSatisfy { quarter in
            guard let actual = actual[quarter], let expected = expected[quarter] else { return false }
            return actual.isClose(to: expected)
        }
    }
}

/// An 8-bit colour with alpha.
struct RGBA: Equatable, CustomStringConvertible {
    let red: Int
    let green: Int
    let blue: Int
    let alpha: Int

    init(_ red: Int, _ green: Int, _ blue: Int, _ alpha: Int = 255) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Lossy formats such as JPEG and GIF shift colours a little.
    func isClose(to other: RGBA, tolerance: Int = 48) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance
            && abs(blue - other.blue) <= tolerance && abs(alpha - other.alpha) <= tolerance
    }

    var description: String { "rgba(\(red), \(green), \(blue), \(alpha))" }
}
