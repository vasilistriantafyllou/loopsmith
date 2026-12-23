import Foundation

/// Counts colours in 6-bit-per-channel buckets while remembering the true
/// average of each bucket, so flat interface colours come through exactly.
struct Histogram {
    static let size = 1 << 18
    private var count = [UInt32](repeating: 0, count: size)
    private var sums = [SIMD3<UInt64>](repeating: .zero, count: size)

    @inline(__always) static func bucket(_ r: Int, _ g: Int, _ b: Int) -> Int { (r >> 2) << 12 | (g >> 2) << 6 | b >> 2 }

    mutating func add(_ bitmap: Bitmap) {
        bitmap.data.withUnsafeBytes { raw in
            let pixels = raw.bindMemory(to: UInt32.self)
            for p in pixels {
                let r = Int(p >> 16 & 255), g = Int(p >> 8 & 255), b = Int(p & 255)
                let i = Histogram.bucket(r, g, b)
                count[i] &+= 1
                sums[i] &+= SIMD3(UInt64(r), UInt64(g), UInt64(b))
            }
        }
    }

    /// Splits the colours into at most `limit` groups, always dividing the
    /// group with the most error left in it.
    func palette(limit: Int) -> [SIMD3<Int>] {
        struct Entry { var color: SIMD3<Double>; var weight: Double }
        struct Box { var range: Range<Int>; var axis: Int; var error: Double; var mean: SIMD3<Double> }

        var entries: [Entry] = []
        for i in 0..<Histogram.size where count[i] > 0 {
            let n = Double(count[i])
            let c = SIMD3(Double(sums[i].x), Double(sums[i].y), Double(sums[i].z)) / n
            // Damp the count, or a big background starves small accents.
            entries.append(Entry(color: c, weight: pow(n, 0.6)))
        }

        func box(_ range: Range<Int>) -> Box {
            var w = 0.0, s = SIMD3<Double>.zero, q = SIMD3<Double>.zero
            for e in entries[range] { w += e.weight; s += e.color * e.weight; q += e.color * e.color * e.weight }
            let error = q - s * s / w
            let axis = error.x >= error.y && error.x >= error.z ? 0 : error.y >= error.z ? 1 : 2
            return Box(range: range, axis: axis, error: range.count > 1 ? error.sum() : 0, mean: s / w)
        }

        guard !entries.isEmpty else { return [.zero] }
        var boxes = [box(entries.indices)]
        while boxes.count < limit {
            guard let worst = boxes.indices.max(by: { boxes[$0].error < boxes[$1].error }), boxes[worst].error > 1e-6 else { break }
            let range = boxes[worst].range, axis = boxes[worst].axis
            entries[range].sort { $0.color[axis] < $1.color[axis] }

            var totalW = 0.0, totalS = 0.0
            for e in entries[range] { totalW += e.weight; totalS += e.color[axis] * e.weight }
            var w = 0.0, s = 0.0, best = -1.0, cut = range.lowerBound + 1
            for i in range.dropLast() {
                w += entries[i].weight; s += entries[i].color[axis] * entries[i].weight
                let score = s * s / w + (totalS - s) * (totalS - s) / (totalW - w)
                if score > best { best = score; cut = i + 1 }
            }
            boxes[worst] = box(range.lowerBound..<cut)
            boxes.append(box(cut..<range.upperBound))
        }
        return boxes.map { b in
            SIMD3(Int(b.mean.x.rounded()), Int(b.mean.y.rounded()), Int(b.mean.z.rounded()))
        }
    }
}

/// Nearest-colour lookup, remembered per bucket.
struct ColorMatcher {
    let palette: [SIMD3<Int>]
    private var cache = [Int16](repeating: -1, count: Histogram.size)

    init(_ palette: [SIMD3<Int>]) { self.palette = palette }

    @inline(__always) mutating func nearest(_ r: Int, _ g: Int, _ b: Int) -> Int {
        let bucket = Histogram.bucket(r, g, b)
        let known = cache[bucket]
        if known >= 0 { return Int(known) }
        var best = 0, bestDistance = Int.max
        for (i, c) in palette.enumerated() {
            let dr = c.x - r, dg = c.y - g, db = c.z - b
            let d = 3 * dr * dr + 6 * dg * dg + db * db
            if d < bestDistance { bestDistance = d; best = i }
        }
        cache[bucket] = Int16(best)
        return best
    }
}
