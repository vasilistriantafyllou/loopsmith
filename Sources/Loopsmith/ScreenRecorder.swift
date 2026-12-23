import LoopsmithCore
import ScreenCaptureKit

/// Turns a ScreenCaptureKit stream into frames. The system only sends a picture
/// when something changed, so each frame lasts until the next one arrives.
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Settings {
        var displayID: CGDirectDisplayID
        /// Points, from the display's top left.
        var rect: CGRect
        var scale: Double
        var fps: Int
        var showsCursor: Bool
        /// One of our own windows that should appear in the recording.
        var includedWindow: CGWindowID?
        /// Record only this app's windows, leaving out whatever covers them.
        var onlyApp: pid_t?
    }

    private let store: FrameStore
    private let onFailure: @Sendable (Error) -> Void
    private let queue = DispatchQueue(label: "loopsmith.capture", qos: .userInitiated)
    private var stream: SCStream?
    private var configuration = SCStreamConfiguration()

    // Everything below is only touched on `queue`.
    private var frames: [Frame] = []
    private var lastStart = 0.0
    private var lastPicture: Data?
    private var pausedAt: Double?
    private var pausedTotal = 0.0
    private var missedWhilePaused: Bitmap?
    private var writeError: Error?
    private var finished = false

    init(store: FrameStore, onFailure: @escaping @Sendable (Error) -> Void) {
        self.store = store
        self.onFailure = onFailure
    }

    func start(_ settings: Settings) async throws {
        var content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        // A window that was only just opened can take a moment to be listed.
        for _ in 0..<20 where settings.includedWindow != nil && !content.windows.contains(where: { $0.windowID == settings.includedWindow }) {
            try await Task.sleep(for: .milliseconds(50))
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        }
        guard let display = content.displays.first(where: { $0.displayID == settings.displayID }) else {
            throw LoopsmithError.exportFailed("that display is no longer connected")
        }
        // Leave out our own border and controls.
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        var hidden = own
        if let pid = settings.onlyApp {
            guard content.applications.contains(where: { $0.processID == pid }) else {
                throw LoopsmithError.exportFailed("that window has closed")
            }
            // Leave out every other app instead of asking for just this one: macOS
            // puts a "sharing" badge over the window buttons of apps that are asked for.
            // The whole app stays, so that its menus and sheets show up.
            hidden = content.applications.filter { $0.processID != pid }
        }
        let filter = SCContentFilter(display: display, excludingApplications: hidden,
                                     exceptingWindows: content.windows.filter { $0.windowID == settings.includedWindow })
        configuration.sourceRect = settings.rect
        configuration.width = Int((settings.rect.width * settings.scale).rounded())
        configuration.height = Int((settings.rect.height * settings.scale).rounded())
        configuration.scalesToFit = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(settings.fps))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.colorSpaceName = CGColorSpace.sRGB
        configuration.showsCursor = settings.showsCursor
        configuration.queueDepth = 8

        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
    }

    /// Points the recording at another place of the same size.
    func move(to rect: CGRect) {
        configuration.sourceRect = rect
        stream?.updateConfiguration(configuration) { _ in }
    }

    func pause() { queue.async { if self.pausedAt == nil { self.pausedAt = Self.now } } }

    func resume() {
        queue.async {
            guard let since = self.pausedAt else { return }
            let now = Self.now
            self.pausedTotal += now - since
            self.pausedAt = nil
            // The screen may have changed during the pause and be still now.
            if let bitmap = self.missedWhilePaused { self.append(bitmap, at: now) }
            self.missedWhilePaused = nil
        }
    }

    func stop() async throws -> [Frame] {
        let end = Self.now
        try? await stream?.stopCapture()
        stream = nil
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                self.finished = true
                if let i = self.frames.indices.last {
                    self.frames[i].delay = max(0.02, (self.pausedAt ?? end) - self.pausedTotal - self.lastStart)
                }
                if self.frames.isEmpty, let error = self.writeError { continuation.resume(throwing: error) }
                else { continuation.resume(returning: self.frames) }
            }
        }
    }

    private static var now: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

    private func append(_ bitmap: Bitmap, at time: Double) {
        // Changes elsewhere on the screen also trigger a picture. Skipping it
        // simply lets the previous frame last longer.
        if bitmap.data == lastPicture { return }
        let start = time - pausedTotal
        do {
            let frame = try store.add(bitmap, delay: 0.1)
            if let i = frames.indices.last { frames[i].delay = max(0.001, start - lastStart) }
            frames.append(frame)
            lastStart = start
            lastPicture = bitmap.data
        } catch {
            // Most likely a full disk. Keep what we have and stop.
            if writeError == nil { writeError = error; onFailure(error) }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !finished, writeError == nil,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let status = info[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer else { return }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var data = Data(count: width * height * 4)
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            data.withUnsafeMutableBytes { raw in
                for y in 0..<height { memcpy(raw.baseAddress! + y * width * 4, base + y * stride, width * 4) }
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        let bitmap = Bitmap(width: width, height: height, data: data)
        if pausedAt != nil { missedWhilePaused = bitmap } else { append(bitmap, at: sample.presentationTimeStamp.seconds) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) { onFailure(error) }
}
