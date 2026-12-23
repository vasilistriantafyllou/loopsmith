import AVFoundation
import ImageIO
import UniformTypeIdentifiers

public enum Importer {
    /// Opens a GIF, still image or video as frames.
    public static func load(_ url: URL, store: FrameStore, videoFPS: Double = 15,
                            progress: (Double) -> Void = { _ in }) async throws -> [Frame] {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .image) == true { return try images(url, store: store, progress: progress) }
        if type?.conforms(to: .audiovisualContent) == true {
            return try await video(url, store: store, fps: videoFPS, progress: progress)
        }
        throw LoopsmithError.unsupportedFile(url.lastPathComponent)
    }

    private static func images(_ url: URL, store: FrameStore, progress: (Double) -> Void) throws -> [Frame] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw LoopsmithError.unsupportedFile(url.lastPathComponent)
        }
        let animated = CGImageSourceGetType(source).map { $0 as String } == UTType.gif.identifier
        let count = animated ? CGImageSourceGetCount(source) : 1
        return try (0..<count).map { i in
            try Task.checkCancellation()
            return try autoreleasepool {
                guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { throw LoopsmithError.cannotCreateImage }
                let properties = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double ?? 0
                let frame = try store.add(Bitmap(image), delay: delay > 0.011 ? delay : (animated ? 0.1 : 1))
                progress(Double(i + 1) / Double(count))
                return frame
            }
        }
    }

    private static func video(_ url: URL, store: FrameStore, fps: Double, progress: (Double) -> Void) async throws -> [Frame] {
        let asset = AVURLAsset(url: url)
        guard try await !asset.loadTracks(withMediaType: .video).isEmpty else {
            throw LoopsmithError.unsupportedFile(url.lastPathComponent)
        }
        let duration = try await asset.load(.duration).seconds
        let count = max(1, Int((duration * fps).rounded(.down)))
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5 / fps, preferredTimescale: 60000)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5 / fps, preferredTimescale: 60000)
        let times = (0..<count).map { CMTime(seconds: Double($0) / fps, preferredTimescale: 60000) }
        var frames: [Frame] = []
        for await result in generator.images(for: times) {
            try Task.checkCancellation()
            if let image = try? result.image {
                frames.append(try store.add(Bitmap(image), delay: 1 / fps))
            } else if !frames.isEmpty {
                frames[frames.count - 1].delay += 1 / fps
            }
            progress(Double(frames.count) / Double(count))
        }
        guard !frames.isEmpty else { throw LoopsmithError.unsupportedFile(url.lastPathComponent) }
        return frames
    }
}

public enum MovieExporter {
    public static func export(_ frames: [Frame], scale: Double, to url: URL,
                              progress: (Double) -> Void = { _ in }) async throws {
        guard let first = frames.first else { throw LoopsmithError.noFrames }
        // H.264 needs even dimensions.
        let width = max(2, Int((Double(first.width) * scale / 2).rounded()) * 2)
        let height = max(2, Int((Double(first.height) * scale / 2).rounded()) * 2)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let transfer: String
        if #available(macOS 15, *) { transfer = AVVideoTransferFunction_IEC_sRGB } else { transfer = AVVideoTransferFunction_ITU_R_709_2 }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            // Say the values are sRGB, or players shift the colours.
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: transfer,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                // The default bit rate assumes steady video and smears sparse screen frames.
                AVVideoQualityKey: 0.9,
                // Reordering makes the writer lose the last frame's duration.
                AVVideoAllowFrameReorderingKey: false,
            ] as [String: Any],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? LoopsmithError.exportFailed("the video writer didn’t start") }
        writer.startSession(atSourceTime: .zero)

        var clock = 0.0
        do {
            for (i, frame) in frames.enumerated() {
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? LoopsmithError.exportFailed("the video writer stopped") }
                    try await Task.sleep(for: .milliseconds(5))
                }
                try Task.checkCancellation()
                let bitmap = try frame.bitmap().resized(width: width, height: height)
                var made: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made
                else { throw LoopsmithError.exportFailed("out of video memory") }
                for (key, value) in [
                    (kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2),
                    (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB),
                    (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2),
                ] { CVBufferSetAttachment(buffer, key, value, .shouldPropagate) }
                CVPixelBufferLockBaseAddress(buffer, [])
                let target = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
                bitmap.data.withUnsafeBytes { raw in
                    for y in 0..<height { memcpy(target + y * stride, raw.baseAddress! + y * width * 4, width * 4) }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard adaptor.append(buffer, withPresentationTime: CMTime(seconds: clock, preferredTimescale: 6000)) else {
                    throw writer.error ?? LoopsmithError.exportFailed("a frame was refused")
                }
                clock += frame.delay
                progress(Double(i + 1) / Double(frames.count))
            }
        } catch {
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: clock, preferredTimescale: 6000))
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? LoopsmithError.exportFailed("the video wasn’t finished") }
    }
}

public enum PNGExporter {
    /// Writes numbered PNGs into a new folder at `folder`.
    public static func export(_ frames: [Frame], scale: Double, to folder: URL, progress: (Double) -> Void = { _ in }) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let digits = max(3, String(frames.count).count)
        for (i, frame) in frames.enumerated() {
            try Task.checkCancellation()
            try autoreleasepool {
                let number = String(i + 1)
                let name = String(repeating: "0", count: digits - number.count) + number + ".png"
                let image = try frame.bitmap().scaled(by: scale).cgImage()
                guard let output = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL,
                                                                   UTType.png.identifier as CFString, 1, nil)
                else { throw LoopsmithError.exportFailed("couldn’t write \(name)") }
                CGImageDestinationAddImage(output, image, nil)
                guard CGImageDestinationFinalize(output) else { throw LoopsmithError.exportFailed("couldn’t write \(name)") }
            }
            progress(Double(i + 1) / Double(frames.count))
        }
    }
}
