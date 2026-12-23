import CoreGraphics
import Foundation

/// One frame of a recording. Pixels live on disk and are never modified, so
/// undo only has to remember arrays of these.
public struct Frame: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let file: URL
    public let width: Int
    public let height: Int
    /// Seconds on screen.
    public var delay: Double

    public init(id: UUID = UUID(), file: URL, width: Int, height: Int, delay: Double) {
        self.id = id; self.file = file; self.width = width; self.height = height; self.delay = delay
    }

    public func copy() -> Frame { Frame(file: file, width: width, height: height, delay: delay) }
}

public enum LoopsmithError: LocalizedError {
    case unreadableFrame, cannotCreateImage, noFrames, unsupportedFile(String), exportFailed(String)
    public var errorDescription: String? {
        switch self {
        case .unreadableFrame: "A frame could not be read from disk."
        case .cannotCreateImage: "An image could not be created."
        case .noFrames: "There are no frames."
        case .unsupportedFile(let name): "“\(name)” isn’t an image or video Loopsmith can open."
        case .exportFailed(let why): "Export failed: \(why)"
        }
    }
}

/// Opaque 8-bit BGRA, tightly packed. This is what ScreenCaptureKit delivers.
public struct Bitmap: Sendable {
    public var width: Int
    public var height: Int
    public var data: Data

    public init(width: Int, height: Int, data: Data) {
        self.width = width; self.height = height; self.data = data
    }

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    /// Draws into a new bitmap. The context has a bottom-left origin.
    public static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) throws -> Bitmap {
        guard width > 0, height > 0 else { throw LoopsmithError.cannotCreateImage }
        var data = Data(count: width * height * 4)
        let ok = data.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: colorSpace, bitmapInfo: info) else { return false }
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            body(context)
            return true
        }
        guard ok else { throw LoopsmithError.cannotCreateImage }
        return Bitmap(width: width, height: height, data: data)
    }

    public init(_ image: CGImage) throws {
        self = try Bitmap.draw(width: image.width, height: image.height) {
            $0.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
    }

    public func cgImage() throws -> CGImage {
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: Bitmap.colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: Bitmap.info), provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw LoopsmithError.cannotCreateImage }
        return image
    }
}

/// Keeps frames as LZ4-compressed pixels in a private temporary folder. LZ4 is
/// quick enough to keep up with live capture, which PNG is not.
public final class FrameStore: Sendable {
    public let directory: URL

    public init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Loopsmith-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    public func add(_ bitmap: Bitmap, delay: Double) throws -> Frame {
        let id = UUID()
        let url = directory.appendingPathComponent(id.uuidString)
        try (bitmap.data as NSData).compressed(using: .lz4).write(to: url)
        return Frame(id: id, file: url, width: bitmap.width, height: bitmap.height, delay: delay)
    }

    public func removeAll() { try? FileManager.default.removeItem(at: directory) }
}

extension Frame {
    public func bitmap() throws -> Bitmap {
        let data = try NSData(contentsOf: file).decompressed(using: .lz4) as Data
        guard data.count == width * height * 4 else { throw LoopsmithError.unreadableFrame }
        return Bitmap(width: width, height: height, data: data)
    }
}
