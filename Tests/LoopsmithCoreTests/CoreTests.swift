import AVFoundation
import ImageIO
import XCTest
@testable import LoopsmithCore

final class CoreTests: XCTestCase {
    var store: FrameStore!
    override func setUpWithError() throws { store = try FrameStore() }
    override func tearDown() { store.removeAll() }

    func bitmap(_ w: Int, _ h: Int, _ color: (Int, Int) -> (Int, Int, Int)) -> Bitmap {
        var data = Data(capacity: w * h * 4)
        for y in 0..<h { for x in 0..<w { let c = color(x, y); data.append(contentsOf: [UInt8(c.2), UInt8(c.1), UInt8(c.0), 255]) } }
        return Bitmap(width: w, height: h, data: data)
    }
    func frames(_ delays: [Double]) throws -> [Frame] {
        try delays.enumerated().map { i, d in try store.add(bitmap(8, 8) { _, _ in (i * 8, 0, 0) }, delay: d) }
    }
    func decode(_ gif: Data) throws -> [Frame] {
        let source = CGImageSourceCreateWithData(gif as CFData, nil)!
        return try (0..<CGImageSourceGetCount(source)).map { i in
            let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as! [CFString: Any]
            let g = p[kCGImagePropertyGIFDictionary] as! [CFString: Any]
            return try store.add(Bitmap(CGImageSourceCreateImageAtIndex(source, i, nil)!), delay: g[kCGImagePropertyGIFUnclampedDelayTime] as! Double)
        }
    }
    func maxError(_ a: Bitmap, _ b: Bitmap) -> Int {
        zip(a.data, b.data).map { abs(Int($0) - Int($1)) }.max()!
    }

    func testGIFIsLosslessWithFewColours() throws {
        // Moving box: exercises partial updates and transparency.
        let source = try (0..<12).map { n in
            try store.add(bitmap(97, 61) { x, y in
                (n * 5..<n * 5 + 20).contains(x) && (10..<30).contains(y) ? (250, 40, 13) : (x / 10 % 2 == 0 ? (17, 34, 51) : (240, 241, 242))
            }, delay: 0.07)
        }
        for dither in Dither.allCases {
            var o = GIFOptions(); o.dither = dither
            let result = try decode(GIFEncoder.encode(source, options: o))
            XCTAssertEqual(result.count, source.count)
            for (a, b) in zip(source, result) { XCTAssertEqual(maxError(try a.bitmap(), try b.bitmap()), 0) }
        }
    }

    func testLZWAcrossSizesAndNoise() throws {
        // Every length near code-width changes, and enough noise to fill the dictionary repeatedly.
        var rng = SystemRandomNumberGenerator()
        let grey = (0..<200).map { _ in Int.random(in: 0..<64, using: &rng) * 4 }
        for (w, h) in (1...80).map({ ($0, 7) }) + [(300, 300)] {
            let picture = bitmap(w, h) { x, y in let v = w == 300 ? Int.random(in: 0..<64) * 4 : grey[(x + y * w) % 200]; return (v, v, v) }
            var o = GIFOptions(); o.dither = .none
            let result = try decode(GIFEncoder.encode([store.add(picture, delay: 0.1)], options: o))
            XCTAssertEqual(result.count, 1)
            XCTAssertEqual(maxError(picture, try result[0].bitmap()), 0, "\(w)x\(h)")
        }
    }

    func testPhotographicErrorIsSmall() throws {
        let picture = bitmap(256, 256) { x, y in (x, y, (x + y) / 2) }
        var o = GIFOptions(); o.dither = .none
        let result = try decode(GIFEncoder.encode([store.add(picture, delay: 0.1)], options: o))
        XCTAssertLessThan(maxError(picture, try result[0].bitmap()), 32)
    }

    func testIdenticalFramesMergeAndTimeIsKept() throws {
        let a = bitmap(20, 20) { _, _ in (1, 2, 3) }, b = bitmap(20, 20) { _, _ in (200, 2, 3) }
        let source = try [a, a, a, b, b, a].map { try store.add($0, delay: 1.0 / 15) }
        let result = try decode(GIFEncoder.encode(source, options: GIFOptions()))
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(FrameEdits.duration(result), 0.4, accuracy: 0.011)
        XCTAssertEqual(try FrameEdits.mergeDuplicates(source).count, 3)
    }

    func testToleranceNeverDrifts() throws {
        // A slow fade in steps below the tolerance must still arrive.
        let source = try (0..<50).map { n in try store.add(bitmap(8, 8) { _, _ in (n * 2, n * 2, n * 2) }, delay: 0.05) }
        var o = GIFOptions(); o.tolerance = 6; o.dither = .none
        let result = try decode(GIFEncoder.encode(source, options: o))
        XCTAssertLessThan(result.count, 20)
        XCTAssertLessThanOrEqual(maxError(try source.last!.bitmap(), try result.last!.bitmap()), 7)
    }

    func testLimitRateKeepsDurationAndLongFrames() throws {
        let source = try frames([0.03, 0.03, 0.03, 2, 0.03, 0.03])
        let result = FrameEdits.limitRate(source, fps: 10)
        XCTAssertEqual(FrameEdits.duration(result), FrameEdits.duration(source), accuracy: 1e-6)
        XCTAssertTrue(result.contains { $0.id == source[3].id })
        XCTAssertLessThan(result.count, source.count)
        XCTAssertEqual(FrameEdits.limitRate(try frames(Array(repeating: 1.0 / 30, count: 30)), fps: 15).count, 15)
    }

    func testReorder() throws {
        let f = try frames([1, 2, 3, 4])
        XCTAssertEqual(FrameEdits.yoyo(f).map(\.delay), [1, 2, 3, 4, 3, 2])
        XCTAssertEqual(Set(FrameEdits.yoyo(f).map(\.id)).count, 6)
        XCTAssertEqual(FrameEdits.reverse(f, ids: [f[1].id, f[3].id]).map(\.delay), [1, 4, 3, 2])
        XCTAssertEqual(FrameEdits.duplicate(f, ids: [f[0].id]).map(\.delay), [1, 1, 2, 3, 4])
    }

    func testCropUsesTopLeftOrigin() throws {
        let f = try store.add(bitmap(20, 20) { _, y in y < 10 ? (255, 0, 0) : (0, 0, 255) }, delay: 1)
        let out = try FrameEdits.transform([f, f.copy()], store: store) { try $0.cropped(to: CGRect(x: 2, y: 0, width: 6, height: 9)) }
        XCTAssertEqual([out[0].width, out[0].height], [6, 9])
        XCTAssertEqual(maxError(try out[0].bitmap(), bitmap(6, 9) { _, _ in (255, 0, 0) }), 0)
        XCTAssertEqual(out[0].file, out[1].file)
    }

    func testCaptionDrawsWhereAsked() throws {
        var c = Caption(); c.text = "HELLO"; c.y = 0.2; c.outlined = true
        let out = try bitmap(200, 200) { _, _ in (90, 90, 90) }.captioned(c)
        let rows = (0..<200).filter { y in (0..<200).contains { out.data[(y * 200 + $0) * 4] > 240 } }
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(Double(rows.first! + rows.last!) / 2, 40, accuracy: 8)
    }

    func testMovieRoundTrip() async throws {
        let source = try (0..<10).map { n in try store.add(bitmap(101, 75) { _, _ in (n * 20, 0, 0) }, delay: n == 9 ? 1 : 0.1) }
        let url = store.directory.appendingPathComponent("out.mp4")
        try await MovieExporter.export(source, scale: 1, to: url)
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(length, 1.9, accuracy: 0.05)
        let back = try await Importer.load(url, store: store)
        XCTAssertEqual(FrameEdits.duration(back), 1.9, accuracy: 0.1)
    }

    func testVideoImportKeepsEveryFrame() async throws {
        let source = try (0..<45).map { n in try store.add(bitmap(64, 64) { _, _ in (n * 5, 0, 0) }, delay: 1.0 / 15) }
        let url = store.directory.appendingPathComponent("even.mp4")
        try await MovieExporter.export(source, scale: 1, to: url)
        let back = try await Importer.load(url, store: store)
        XCTAssertEqual(back.count, 45)
    }

    func testProjectRoundTripAndOverwrite() throws {
        let f = try frames([0.1, 0.2, 0.3])
        let url = store.directory.appendingPathComponent("a.loopsmith")
        try Project.save(FrameEdits.yoyo(f), to: url)
        try Project.save(f + [f[0].copy()], to: url)
        let other = try FrameStore(); defer { other.removeAll() }
        let back = try Project.load(url, store: other)
        XCTAssertEqual(back.map(\.delay), [0.1, 0.2, 0.3, 0.1])
        for (a, b) in zip(f, back) { XCTAssertEqual(try a.bitmap().data, try b.bitmap().data) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path).count, 4)
        XCTAssertThrowsError(try Project.load(store.directory, store: other))
    }

    func testSizeLimit() throws {
        let noisy = try (0..<4).map { _ in try store.add(bitmap(200, 150) { _, _ in (Int.random(in: 0..<256), Int.random(in: 0..<256), 90) }, delay: 0.1) }
        let free = try XCTUnwrap(GIFEncoder.encode(noisy, options: GIFOptions(), limit: nil))
        let limit = free.data.count / 5
        let small = try XCTUnwrap(GIFEncoder.encode(noisy, options: GIFOptions(), limit: limit))
        XCTAssertLessThanOrEqual(small.data.count, limit)
        XCTAssertGreaterThan(small.data.count, limit / 3)
        XCTAssertEqual(try decode(small.data).count, 4)
        XCTAssertNil(try GIFEncoder.encode(noisy, options: GIFOptions(), limit: 50))
    }

    func testMovieQualityAndLastFrame() async throws {
        let picture = bitmap(364, 202) { x, y in (180 + y / 8, 200 + x / 40, 190 - y / 8) }
        let source = try [1.833, 0.067, 0.067, 0.075, 0.179].enumerated().map { i, d in
            var b = picture
            for k in 0..<400 { b.data[(i * 9000 + k) * 4] = 0 }
            return try store.add(b, delay: d)
        }
        let url = store.directory.appendingPathComponent("q.mp4")
        try await MovieExporter.export(source, scale: 1, to: url)
        let asset = AVURLAsset(url: url)
        let length = try await asset.load(.duration).seconds
        XCTAssertEqual(length, 2.221, accuracy: 0.01)
        let generator = AVAssetImageGenerator(asset: asset)
        let back = try Bitmap(try await generator.image(at: .zero).image)
        // Mean error over the plain lower half.
        let from = 364 * 101 * 4
        let total = zip(picture.data[from...], back.data[from...]).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        XCTAssertLessThan(Double(total) / Double(picture.data.count - from), 3)
    }

    func testKeyLabels() {
        var k = KeyLabels()
        func key(_ code: Int, _ s: String, command: Bool = false, shift: Bool = false) -> KeyLabels.Press {
            var p = KeyLabels.Press(code: code, plain: s, typed: s); p.command = command; p.shift = shift; return p
        }
        XCTAssertNil(k.press(key(0, "a"), mode: .off, at: 0))
        XCTAssertNil(k.press(key(0, "a"), mode: .shortcuts, at: 0), "typing must stay hidden")
        XCTAssertEqual(k.press(key(1, "s", command: true, shift: true), mode: .shortcuts, at: 0), "⇧⌘S")
        XCTAssertEqual(k.press(key(4, "h"), mode: .everything, at: 1), "h")
        XCTAssertEqual(k.press(key(34, "i"), mode: .everything, at: 1.2), "hi")
        XCTAssertEqual(k.press(key(49, " "), mode: .everything, at: 1.3), "hi ")
        XCTAssertEqual(k.press(key(51, "\u{7f}"), mode: .everything, at: 1.4), "hi")
        XCTAssertEqual(k.press(key(36, "\r"), mode: .everything, at: 1.5), "↩")
        XCTAssertEqual(k.press(key(0, "a"), mode: .everything, at: 1.6), "a")
        XCTAssertEqual(k.press(key(11, "b"), mode: .everything, at: 9), "b", "old text is dropped after a pause")
    }

    func testRectDrag() {
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100), r = CGRect(x: 20, y: 20, width: 40, height: 40)
        XCTAssertEqual(RectDrag(at: CGPoint(x: 40, y: 40), rect: r, tolerance: 6).rect(to: CGPoint(x: 140, y: 40), in: bounds), CGRect(x: 60, y: 20, width: 40, height: 40))
        XCTAssertEqual(RectDrag(at: CGPoint(x: 60, y: 60), rect: r, tolerance: 6).rect(to: CGPoint(x: 70, y: 50), in: bounds), CGRect(x: 20, y: 20, width: 50, height: 30))
        XCTAssertEqual(RectDrag(at: CGPoint(x: 90, y: 90), rect: r, tolerance: 6).rect(to: CGPoint(x: 80, y: 70), in: bounds), CGRect(x: 80, y: 70, width: 10, height: 20))
    }
}
