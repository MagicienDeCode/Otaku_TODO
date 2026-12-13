import Foundation
import CoreGraphics
import ImageIO

/// A premultiplied RGBA8 bitmap. Row 0 is the top of the image.
struct RGBABitmap {
    let width: Int
    let height: Int
    var data: [UInt8]

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        self.data = [UInt8](repeating: 0, count: width * height * 4)
    }

    init?(image: CGImage) {
        self.init(width: image.width, height: image.height)
        let ok: Bool = data.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: Self.colorSpace, bitmapInfo: Self.bitmapInfo) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !ok { return nil }
    }

    func makeImage() -> CGImage? {
        var copy = data
        return copy.withUnsafeMutableBytes { buf -> CGImage? in
            guard let ctx = CGContext(data: buf.baseAddress, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: Self.colorSpace, bitmapInfo: Self.bitmapInfo) else { return nil }
            return ctx.makeImage()
        }
    }

    @inline(__always) func offset(_ x: Int, _ y: Int) -> Int { (y * width + x) * 4 }
    @inline(__always) func alpha(_ x: Int, _ y: Int) -> UInt8 { data[offset(x, y) + 3] }

    func rgba(_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
        let i = offset(x, y)
        return (data[i], data[i + 1], data[i + 2], data[i + 3])
    }

    /// Scales a pixel's alpha (premultiplied, so colour scales too).
    mutating func setAlpha(_ x: Int, _ y: Int, _ a: UInt8) {
        let i = offset(x, y)
        let old = Int(data[i + 3])
        if a == 0 {
            data[i] = 0; data[i + 1] = 0; data[i + 2] = 0; data[i + 3] = 0
            return
        }
        guard old > 0, Int(a) < old else { return }
        for c in 0..<3 { data[i + c] = UInt8(Int(data[i + c]) * Int(a) / old) }
        data[i + 3] = a
    }
}

enum CharacterShaperError: Error, Equatable, CustomStringConvertible {
    case tooLarge
    case unreadable
    case noVisibleContent

    var description: String {
        switch self {
        case .tooLarge: return "The image file is too large (over 30 MB)."
        case .unreadable: return "This file isn't an image OTAKU can read."
        case .noVisibleContent: return "No character could be found in this image."
        }
    }
}

/// Turns any picture into a square, transparent character image for the head.
///
/// 1. Decode with ImageIO (orientation applied, scaled down to `maxWorkingPixelSize`).
/// 2. Remove the background if the image has no transparency: peel uniform frame lines at the
///    edges, then flood-fill the background colour inward from the borders. Gaps of a few pixels
///    in the outline are bridged, so white inside the character survives.
/// 3. Trim transparent padding, keeping a small margin.
/// 4. Fit into a square without stretching.
enum CharacterShaper {
    static let version = 1
    static let outputPixelSize = 222          // 74 pt at 3x
    static let maxInputBytes = 30 * 1024 * 1024
    static let maxWorkingPixelSize = 1024

    struct Options {
        var outputPixelSize = CharacterShaper.outputPixelSize
        var maxInputBytes = CharacterShaper.maxInputBytes
        var maxWorkingPixelSize = CharacterShaper.maxWorkingPixelSize
        /// Largest per-channel difference from the background colour still counted as background.
        var tolerance = 40
        /// Outline gaps up to about twice this radius are bridged. The radius is this fraction of
        /// the image's longest side (at least 2 px), so it behaves the same at any resolution.
        var gapClosingFraction = 0.015
        /// Transparent margin kept around the character, as a fraction of its size.
        var marginFraction = 0.03
    }

    // MARK: Entry points

    static func shape(fileURL: URL, options: Options = Options()) throws -> CGImage {
        let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > options.maxInputBytes { throw CharacterShaperError.tooLarge }
        guard let data = try? Data(contentsOf: fileURL) else { throw CharacterShaperError.unreadable }
        return try shape(data: data, options: options)
    }

    static func shape(data: Data, options: Options = Options()) throws -> CGImage {
        if data.count > options.maxInputBytes { throw CharacterShaperError.tooLarge }
        let decoded = try decode(data, maxPixelSize: options.maxWorkingPixelSize)
        guard var bitmap = RGBABitmap(image: decoded) else { throw CharacterShaperError.unreadable }
        if !hasTransparency(bitmap) {
            let radius = max(2, Int((Double(max(bitmap.width, bitmap.height)) * options.gapClosingFraction).rounded()))
            removeBackground(&bitmap, tolerance: options.tolerance, closingRadius: radius)
        }
        guard let bounds = visibleBounds(bitmap) else { throw CharacterShaperError.noVisibleContent }
        guard let prepared = bitmap.makeImage() else { throw CharacterShaperError.unreadable }
        return try fitSquare(prepared, crop: bounds, size: options.outputPixelSize, margin: options.marginFraction)
    }

    static func decode(_ data: Data, maxPixelSize: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) != nil,
              CGImageSourceGetCount(source) > 0 else { throw CharacterShaperError.unreadable }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary),
              image.width > 0, image.height > 0 else { throw CharacterShaperError.unreadable }
        return image
    }

    static func pngData(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    // MARK: Steps

    /// True if the picture already carries a transparent background.
    static func hasTransparency(_ b: RGBABitmap) -> Bool {
        var borderClear = 0, border = 0
        for x in 0..<b.width {
            border += 2
            if b.alpha(x, 0) < 128 { borderClear += 1 }
            if b.alpha(x, b.height - 1) < 128 { borderClear += 1 }
        }
        for y in 0..<b.height {
            border += 2
            if b.alpha(0, y) < 128 { borderClear += 1 }
            if b.alpha(b.width - 1, y) < 128 { borderClear += 1 }
        }
        if Double(borderClear) >= Double(border) * 0.25 { return true }
        var clear = 0
        for i in stride(from: 3, to: b.data.count, by: 4) where b.data[i] < 16 { clear += 1 }
        return Double(clear) >= Double(b.width * b.height) * 0.05
    }

    @inline(__always)
    private static func distance(_ b: RGBABitmap, _ i: Int, _ bg: (Int, Int, Int)) -> Int {
        max(abs(Int(b.data[i]) - bg.0), abs(Int(b.data[i + 1]) - bg.1), abs(Int(b.data[i + 2]) - bg.2))
    }

    private static func median(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        return values.sorted()[values.count / 2]
    }

    private static func medianColor(_ b: RGBABitmap, _ points: [(Int, Int)]) -> (Int, Int, Int) {
        var r = [Int](), g = [Int](), bl = [Int]()
        r.reserveCapacity(points.count); g.reserveCapacity(points.count); bl.reserveCapacity(points.count)
        for (x, y) in points {
            let i = b.offset(x, y)
            r.append(Int(b.data[i])); g.append(Int(b.data[i + 1])); bl.append(Int(b.data[i + 2]))
        }
        return (median(r), median(g), median(bl))
    }

    /// Makes the background (and any thin uniform frame) transparent.
    static func removeBackground(_ b: inout RGBABitmap, tolerance: Int, closingRadius: Int) {
        let w = b.width, h = b.height
        guard w > 4, h > 4 else { return }

        // 1. Peel uniform lines from each edge (frame lines and plain background).
        let maxPeel = max(2, min(w, h) * 3 / 100)
        var top = 0, bottom = 0, left = 0, right = 0
        func uniform(_ points: [(Int, Int)]) -> Bool {
            let c = medianColor(b, points)
            var close = 0
            for (x, y) in points where distance(b, b.offset(x, y), c) <= tolerance { close += 1 }
            return Double(close) >= Double(points.count) * 0.98
        }
        while top < maxPeel, uniform((0..<w).map { ($0, top) }) { top += 1 }
        while bottom < maxPeel, uniform((0..<w).map { ($0, h - 1 - bottom) }) { bottom += 1 }
        while left < maxPeel, uniform((0..<h).map { (left, $0) }) { left += 1 }
        while right < maxPeel, uniform((0..<h).map { (w - 1 - right, $0) }) { right += 1 }

        let x0 = left, x1 = w - right, y0 = top, y1 = h - bottom   // inner region [x0,x1) × [y0,y1)
        guard x1 - x0 > 2, y1 - y0 > 2 else { return }

        // 2. Background colour: median of the inner region's outer ring.
        var ring: [(Int, Int)] = []
        for x in x0..<x1 { ring.append((x, y0)); ring.append((x, y1 - 1)) }
        for y in y0..<y1 { ring.append((x0, y)); ring.append((x1 - 1, y)) }
        let bg = medianColor(b, ring)

        let n = w * h
        var isBg = [Bool](repeating: false, count: n)
        for y in y0..<y1 {
            for x in x0..<x1 where distance(b, b.offset(x, y), bg) <= tolerance && b.alpha(x, y) > 0 {
                isBg[y * w + x] = true
            }
        }

        // 3. Barrier = ink dilated by the closing radius, so small outline gaps don't leak.
        var barrier = [Bool](repeating: false, count: n)
        let r = max(0, closingRadius)
        for y in y0..<y1 {
            for x in x0..<x1 where !isBg[y * w + x] {
                for yy in max(y0, y - r)...min(y1 - 1, y + r) {
                    for xx in max(x0, x - r)...min(x1 - 1, x + r) { barrier[yy * w + xx] = true }
                }
            }
        }

        // 4. Flood fill from the ring through non-barrier background.
        var outside = [Bool](repeating: false, count: n)
        var stack: [Int] = []
        for (x, y) in ring {
            let i = y * w + x
            if isBg[i] && !barrier[i] && !outside[i] { outside[i] = true; stack.append(i) }
        }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > x0 { let j = i - 1; if !outside[j] && isBg[j] && !barrier[j] { outside[j] = true; stack.append(j) } }
            if x < x1 - 1 { let j = i + 1; if !outside[j] && isBg[j] && !barrier[j] { outside[j] = true; stack.append(j) } }
            if y > y0 { let j = i - w; if !outside[j] && isBg[j] && !barrier[j] { outside[j] = true; stack.append(j) } }
            if y < y1 - 1 { let j = i + w; if !outside[j] && isBg[j] && !barrier[j] { outside[j] = true; stack.append(j) } }
        }

        // 5. Grow back into the band the barrier held off (background-coloured pixels only).
        //    Ring pixels that touch the character are reached this way too.
        for _ in 0..<(r + 1) {
            var grown = outside
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = y * w + x
                    guard !outside[i], isBg[i] else { continue }
                    if (x > x0 && outside[i - 1]) || (x < x1 - 1 && outside[i + 1])
                        || (y > y0 && outside[i - w]) || (y < y1 - 1 && outside[i + w])
                        || x == x0 || x == x1 - 1 || y == y0 || y == y1 - 1 {
                        grown[i] = true
                    }
                }
            }
            outside = grown
        }

        // 6. Soften the edge: pixels next to the background that are close to its colour
        //    become partly transparent (anti-aliasing against the old background).
        var soft: [(Int, UInt8)] = []
        for y in y0..<y1 {
            for x in x0..<x1 {
                let i = y * w + x
                guard !outside[i] else { continue }
                let touches = (x > x0 && outside[i - 1]) || (x < x1 - 1 && outside[i + 1])
                    || (y > y0 && outside[i - w]) || (y < y1 - 1 && outside[i + w])
                guard touches else { continue }
                let d = distance(b, b.offset(x, y), bg)
                if d < tolerance * 2 {
                    let a = max(0, min(255, (d - tolerance) * 255 / max(1, tolerance)))
                    soft.append((i, UInt8(a)))
                }
            }
        }

        // 7. Apply: peeled edges and outside background become transparent.
        for y in 0..<h {
            for x in 0..<w {
                let inner = x >= x0 && x < x1 && y >= y0 && y < y1
                if !inner || outside[y * w + x] { b.setAlpha(x, y, 0) }
            }
        }
        for (i, a) in soft { b.setAlpha(i % w, i / w, a) }
    }

    /// Bounding box of pixels with alpha above `threshold`, as (minX, minY, maxX, maxY) inclusive.
    static func visibleBounds(_ b: RGBABitmap, threshold: UInt8 = 24) -> (minX: Int, minY: Int, maxX: Int, maxY: Int)? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<b.height {
            for x in 0..<b.width where b.alpha(x, y) > threshold {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= 0 else { return nil }
        return (minX, minY, maxX, maxY)
    }

    /// Crops to `crop`, adds the margin and centres the result in a `size`×`size` square.
    static func fitSquare(_ image: CGImage,
                          crop: (minX: Int, minY: Int, maxX: Int, maxY: Int),
                          size: Int,
                          margin: Double) throws -> CGImage {
        let cw = crop.maxX - crop.minX + 1, ch = crop.maxY - crop.minY + 1
        guard let cropped = image.cropping(to: CGRect(x: crop.minX, y: crop.minY, width: cw, height: ch)) else {
            throw CharacterShaperError.unreadable
        }
        guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                  space: RGBABitmap.colorSpace, bitmapInfo: RGBABitmap.bitmapInfo) else {
            throw CharacterShaperError.unreadable
        }
        let longest = Double(max(cw, ch))
        let scale = Double(size) / (longest * (1 + 2 * margin))
        let dw = Double(cw) * scale, dh = Double(ch) * scale
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: (Double(size) - dw) / 2, y: (Double(size) - dh) / 2, width: dw, height: dh))
        guard let out = ctx.makeImage() else { throw CharacterShaperError.unreadable }
        return out
    }
}

/// Stable 64-bit FNV-1a hash, used to name shaped character files by content.
enum ContentHash {
    static func hex(_ data: Data, salt: String = "") -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for byte in salt.utf8 { h ^= UInt64(byte); h &*= 0x100000001b3 }
        data.withUnsafeBytes { raw in
            for byte in raw { h ^= UInt64(byte); h &*= 0x100000001b3 }
        }
        return String(format: "%016llx", h)
    }
}
