import Foundation

/// GIF-flavoured LZW.
struct LZWEncoder {
    // Entries carry the number of the dictionary they belong to, so starting a
    // new dictionary doesn't mean clearing a megabyte of table.
    private var table = [UInt32](repeating: 0, count: 4096 * 256)
    private var generation: UInt32 = 0

    mutating func encode(_ pixels: [UInt8], bitsPerPixel: Int) -> Data {
        let minimum = max(2, bitsPerPixel)
        let clear = 1 << minimum
        var out = [UInt8]()
        out.reserveCapacity(pixels.count / 4 + 16)
        var accumulator = 0, bits = 0
        var width = minimum + 1, next = clear + 2

        func emit(_ code: Int) {
            accumulator |= code << bits
            bits += width
            while bits >= 8 { out.append(UInt8(accumulator & 255)); accumulator >>= 8; bits -= 8 }
        }
        func newDictionary() {
            generation += 1
            if generation == 1 << 20 {
                table = [UInt32](repeating: 0, count: table.count)
                generation = 1
            }
            width = minimum + 1
            next = clear + 2
        }

        newDictionary()
        emit(clear)
        var prefix = Int(pixels[0])
        for pixel in pixels.dropFirst() {
            let key = prefix << 8 | Int(pixel)
            if table[key] >> 12 == generation {
                prefix = Int(table[key] & 4095)
                continue
            }
            emit(prefix)
            if next < 4096 {
                table[key] = generation << 12 | UInt32(next)
                if next == 1 << width, width < 12 { width += 1 }
                next += 1
            } else {
                emit(clear)
                newDictionary()
            }
            prefix = Int(pixel)
        }
        emit(prefix)
        // The decoder adds one more entry after the last code, which can widen the end marker.
        if next == 1 << width, width < 12 { width += 1 }
        emit(clear + 1)
        if bits > 0 { out.append(UInt8(accumulator & 255)) }

        var blocks = Data([UInt8(minimum)])
        for start in stride(from: 0, to: out.count, by: 255) {
            let end = min(start + 255, out.count)
            blocks.append(UInt8(end - start))
            blocks.append(contentsOf: out[start..<end])
        }
        blocks.append(0)
        return blocks
    }
}
