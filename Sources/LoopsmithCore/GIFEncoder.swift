import Foundation

public enum Dither: String, CaseIterable, Sendable { case none, ordered, diffusion }

public struct GIFOptions: Sendable {
    /// 4...256, a power of two. One slot is reserved for "unchanged".
    public var colors = 256
    public var dither = Dither.diffusion
    /// Largest per-channel difference that still counts as "unchanged".
    public var tolerance = 0
    public var scale = 1.0
    /// Total plays; 0 repeats forever.
    public var plays = 0
    public init() {}
}

/// Writes a GIF with one shared palette, storing only the pixels that change
/// from frame to frame. Screen recordings are mostly still, so this matters.
public enum GIFEncoder {
    public static func encode(_ frames: [Frame], options: GIFOptions, progress: (Double) -> Void = { _ in }) throws -> Data {
        guard let first = frames.first else { throw LoopsmithError.noFrames }
        let sized = try first.bitmap().scaled(by: options.scale)
        let width = sized.width, height = sized.height
        guard width <= 65535, height <= 65535 else { throw LoopsmithError.exportFailed("the image is too large for GIF") }
        func load(_ frame: Frame) throws -> Bitmap { try frame.bitmap().resized(width: width, height: height) }

        // Pass 1: palette
        var histogram = Histogram()
        let step = max(1, frames.count / 120)
        for i in stride(from: 0, to: frames.count, by: step) {
            try Task.checkCancellation()
            try autoreleasepool { histogram.add(try load(frames[i])) }
            progress(0.3 * Double(i + 1) / Double(frames.count))
        }
        let bits = max(2, min(8, Int(log2(Double(options.colors)).rounded(.up))))
        let slots = 1 << bits
        let transparent = slots - 1
        var matcher = ColorMatcher(histogram.palette(limit: slots - 1))

        // Header
        var out = Data("GIF89a".utf8)
        func word(_ v: Int) { out.append(UInt8(v & 255)); out.append(UInt8(v >> 8 & 255)) }
        word(width); word(height)
        out.append(UInt8(0x80 | 0x70 | (bits - 1))); out.append(0); out.append(0)
        for i in 0..<slots {
            let c = i < matcher.palette.count ? matcher.palette[i] : .zero
            out.append(contentsOf: [UInt8(c.x), UInt8(c.y), UInt8(c.z)])
        }
        if options.plays != 1 {
            out.append(contentsOf: [0x21, 0xFF, 11]); out.append(contentsOf: "NETSCAPE2.0".utf8)
            out.append(contentsOf: [3, 1]); word(options.plays == 0 ? 0 : min(options.plays - 1, 65535)); out.append(0)
        }

        // Pass 2: pictures. One is held back until its final delay is known,
        // because an unchanged frame just extends the one before it.
        var lzw = LZWEncoder()
        var painted = [UInt32](repeating: 0, count: width * height)
        var pending: (body: Data, delay: Int)?
        var clock = 0.0, written = 0

        func flush() {
            guard let p = pending else { return }
            out.append(contentsOf: [0x21, 0xF9, 4, 0x05]); word(min(p.delay, 65535)); out.append(UInt8(transparent)); out.append(0)
            out.append(p.body)
        }

        for (i, frame) in frames.enumerated() {
            try Task.checkCancellation()
            // Round against the running total so timing never drifts.
            clock += frame.delay
            let total = Int((clock * 100).rounded())
            try autoreleasepool {
                let bitmap = try load(frame)
                let picture = paint(bitmap, over: &painted, isFirst: i == 0, transparent: transparent,
                                    options: options, matcher: &matcher)
                guard let picture else {
                    let delay = max(0, total - written)
                    pending?.delay += delay
                    written += delay
                    return
                }
                flush()
                // Browsers slow down anything quicker than 2/100 s.
                let delay = max(2, total - written)
                written += delay
                var body = Data([0x2C])
                for v in [picture.x, picture.y, picture.width, picture.height] {
                    body.append(UInt8(v & 255)); body.append(UInt8(v >> 8))
                }
                body.append(0)
                body.append(lzw.encode(picture.pixels, bitsPerPixel: bits))
                pending = (body, delay)
            }
            progress(0.3 + 0.7 * Double(i + 1) / Double(frames.count))
        }
        flush()
        out.append(0x3B)
        return out
    }

    private struct Picture { var x, y, width, height: Int; var pixels: [UInt8] }

    private static let bayer: [Int] = [
        0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26,
        12, 44, 4, 36, 14, 46, 6, 38, 60, 28, 52, 20, 62, 30, 54, 22,
        3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25,
        15, 47, 7, 39, 13, 45, 5, 37, 63, 31, 55, 23, 61, 29, 53, 21,
    ]

    /// Returns the changed area, or nil if nothing changed. `painted` holds the
    /// source colour last drawn at each pixel; comparing with that rather than
    /// the previous frame stops small differences from building up unseen.
    private static func paint(_ bitmap: Bitmap, over painted: inout [UInt32], isFirst: Bool, transparent: Int,
                              options: GIFOptions, matcher: inout ColorMatcher) -> Picture? {
        let width = bitmap.width, height = bitmap.height, tolerance = options.tolerance
        return bitmap.data.withUnsafeBytes { raw -> Picture? in
            let source = raw.bindMemory(to: UInt32.self)
            var changed = [Bool](repeating: isFirst, count: width * height)
            var minX = 0, minY = 0, maxX = width - 1, maxY = height - 1
            if !isFirst {
                minX = width; minY = height; maxX = -1; maxY = -1
                for y in 0..<height {
                    for x in 0..<width {
                        let i = y * width + x
                        let a = source[i] & 0xFFFFFF, b = painted[i]
                        if a == b { continue }
                        if tolerance > 0,
                           abs(Int(a >> 16) - Int(b >> 16)) <= tolerance,
                           abs(Int(a >> 8 & 255) - Int(b >> 8 & 255)) <= tolerance,
                           abs(Int(a & 255) - Int(b & 255)) <= tolerance { continue }
                        changed[i] = true
                        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = y
                    }
                }
                if maxX < 0 { return nil }
            }

            let w = maxX - minX + 1, h = maxY - minY + 1
            var pixels = [UInt8](repeating: UInt8(transparent), count: w * h)
            // Error rows are padded by one on each side, so edges need no checks.
            var errors = [SIMD3<Int>](repeating: .zero, count: w + 2)
            var below = errors
            let spread = 256 / max(4, Int(cbrt(Double(options.colors)).rounded()))

            for y in 0..<h {
                for x in 0..<w {
                    let i = (y + minY) * width + x + minX
                    guard changed[i] else { continue }
                    let p = source[i] & 0xFFFFFF
                    painted[i] = p
                    var c = SIMD3(Int(p >> 16), Int(p >> 8 & 255), Int(p & 255))
                    var index: Int
                    switch options.dither {
                    case .none:
                        index = matcher.nearest(c.x, c.y, c.z)
                    case .ordered:
                        index = matcher.nearest(c.x, c.y, c.z)
                        let d = matcher.palette[index] &- c
                        // Leave colours the palette already has alone.
                        if max(abs(d.x), abs(d.y), abs(d.z)) > 2 {
                            let shift = (bayer[((y + minY) & 7) * 8 + ((x + minX) & 7)] * 2 - 63) * spread / 256
                            c = clamp(c &+ SIMD3(repeating: shift))
                            index = matcher.nearest(c.x, c.y, c.z)
                        }
                    case .diffusion:
                        c = clamp(c &+ SIMD3(errors[x + 1].x / 16, errors[x + 1].y / 16, errors[x + 1].z / 16))
                        index = matcher.nearest(c.x, c.y, c.z)
                        let e = c &- matcher.palette[index]
                        errors[x + 2] &+= e &* 6   // a little under the usual 7/16: less crawl
                        below[x] &+= e &* 3
                        below[x + 1] &+= e &* 4
                        below[x + 2] &+= e
                    }
                    pixels[y * w + x] = UInt8(index)
                }
                swap(&errors, &below)
                for k in below.indices { below[k] = .zero }
            }
            return Picture(x: minX, y: minY, width: w, height: h, pixels: pixels)
        }
    }

    @inline(__always) private static func clamp(_ c: SIMD3<Int>) -> SIMD3<Int> {
        c.clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255))
    }
}
