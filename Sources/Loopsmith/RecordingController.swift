import LoopsmithCore
import SwiftUI

@MainActor
final class RecordingController: ObservableObject {
    static let shared = RecordingController()
    enum Phase: Equatable { case idle, selecting, countdown(Int), starting, recording, paused, finishing }

    @Published private(set) var phase = Phase.idle
    /// Points, from the top left of `screen`.
    @Published var region: CGRect? { didSet { regionChanged() } }
    @Published private(set) var elapsed = 0.0

    @AppStorage("fps") var fps = 15
    @AppStorage("showsCursor") var showsCursor = true
    @AppStorage("retina") var retina = false
    @AppStorage("countdown") var countsDown = true
    @AppStorage("showsClicks") var showsClicks = true
    @AppStorage("keyDisplay") var keyDisplay = KeyDisplay.off
    @Published private(set) var keysBlocked = false

    private(set) var screen: NSScreen?
    private var overlays: [OverlayPanel] = []
    private var bar: OverlayPanel?
    private var recorder: ScreenRecorder?
    private var effects: InputEffects?
    private var store: FrameStore?
    private var countdown: Task<Void, Never>?
    private var ticker: Timer?
    private var lastTick = Date()

    var isCapturing: Bool { phase == .recording || phase == .paused }
    var bounds: CGRect { CGRect(origin: .zero, size: screen?.frame.size ?? .zero) }

    /// What the global shortcut does: pick, then record, then stop.
    func toggle() {
        switch phase {
        case .idle: beginSelection()
        case .selecting: record()
        case .recording, .paused: stop()
        case .countdown: cancel()
        case .starting, .finishing: break
        }
    }

    // MARK: Choosing a region

    private func beginSelection() {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { return explainPermission() }
        guard EditorModel.shared.confirmDiscard(action: "Record") else { return }
        EditorModel.shared.window?.orderOut(nil)
        phase = .selecting
        checkKeyAccess()
        region = nil
        for screen in NSScreen.screens {
            let panel = OverlayPanel(frame: screen.frame, level: .screenSaver)
            panel.contentView = RegionView(controller: self, screen: screen)
            panel.orderFrontRegardless()
            overlays.append(panel)
        }
        choose(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main!)
    }

    func choose(_ newScreen: NSScreen) {
        guard screen != newScreen || bar == nil else { return }
        screen = newScreen
        overlays.first { ($0.contentView as? RegionView)?.screen == newScreen }?.makeKey()
        regionChanged()
    }

    func setKeyDisplay(_ mode: KeyDisplay) {
        keyDisplay = mode
        if mode != .off, !InputEffects.mayReadKeys { CGRequestListenEventAccess() }
        checkKeyAccess()
    }

    private func checkKeyAccess() {
        keysBlocked = keyDisplay != .off && !InputEffects.mayReadKeys
        DispatchQueue.main.async { self.regionChanged() }
    }

    func openKeySettings() {
        cancel()
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    func useFullScreen() { region = bounds }

    private func regionChanged() {
        for overlay in overlays { overlay.contentView?.needsDisplay = true }
        guard phase != .idle, let screen else { return }
        if bar == nil {
            let panel = OverlayPanel(frame: .zero, level: NSWindow.Level(NSWindow.Level.screenSaver.rawValue + 1))
            panel.hasShadow = true
            panel.contentView = NSHostingView(rootView: RecorderBar(controller: self))
            bar = panel
        }
        guard let bar, let content = bar.contentView else { return }
        let size = content.fittingSize
        let r = region ?? CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0)
        let gap = 12.0
        var y = r.maxY + gap
        if y + size.height > bounds.height - 8 { y = r.minY - gap - size.height }
        if y < 32 { y = bounds.height - size.height - 90 }   // no room either side: go inside
        let x = min(max(r.midX - size.width / 2, 8), max(8, bounds.width - size.width - 8))
        bar.setFrame(CGRect(x: screen.frame.minX + x, y: screen.frame.maxY - y - size.height,
                            width: size.width, height: size.height), display: true)
        bar.orderFrontRegardless()
    }

    // MARK: Recording

    func record() {
        guard phase == .selecting, let region, region.width >= 16, region.height >= 16 else { return }
        overlays.filter { ($0.contentView as? RegionView)?.screen != screen }.forEach { $0.orderOut(nil) }
        overlays.forEach { $0.ignoresMouseEvents = true }
        countdown = Task {
            if countsDown {
                for n in [3, 2, 1] {
                    set(.countdown(n))
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
            }
            set(.starting)
            await start(region)
        }
    }

    private func start(_ region: CGRect) async {
        guard let screen, let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return cancel() }
        do {
            let store = try FrameStore()
            self.store = store
            if showsClicks || (keyDisplay != .off && !keysBlocked) {
                let frame = CGRect(x: screen.frame.minX + region.minX, y: screen.frame.maxY - region.maxY, width: region.width, height: region.height)
                effects = InputEffects(frame: frame, showsClicks: showsClicks, keyMode: keyDisplay)
            }
            let recorder = ScreenRecorder(store: store) { error in
                Task { @MainActor in RecordingController.shared.captureFailed(error) }
            }
            self.recorder = recorder
            try await recorder.start(.init(displayID: id, rect: region, scale: retina ? screen.backingScaleFactor : 1,
                                           fps: fps, showsCursor: showsCursor,
                                           includedWindow: effects.map { CGWindowID($0.panel.windowNumber) }))
            elapsed = 0
            lastTick = Date()
            ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                MainActor.assumeIsolated { RecordingController.shared.tick() }
            }
            set(.recording)
        } catch {
            cancel()
            show(error, title: "Recording couldn’t start")
        }
    }

    private func tick() {
        let now = Date()
        if phase == .recording { elapsed += now.timeIntervalSince(lastTick) }
        lastTick = now
    }

    func togglePause() {
        if phase == .recording { recorder?.pause(); effects?.isPaused = true; set(.paused) }
        else if phase == .paused { recorder?.resume(); effects?.isPaused = false; set(.recording) }
    }

    func stop() {
        guard isCapturing, let recorder, let store else { return }
        set(.finishing)
        Task {
            do {
                let frames = try await recorder.stop()
                tearDown()
                if frames.isEmpty { store.removeAll(); throw LoopsmithError.noFrames }
                EditorModel.shared.replace(frames, store: store, name: "Recording", saved: false)
            } catch {
                tearDown()
                show(error, title: "Recording failed")
            }
        }
    }

    private func captureFailed(_ error: Error) {
        guard isCapturing else { return }
        stop()
        show(error, title: "Recording stopped early")
    }

    func cancel() {
        countdown?.cancel()
        if let recorder { Task { _ = try? await recorder.stop(); store?.removeAll() } }
        tearDown()
    }

    private func set(_ new: Phase) { phase = new; DispatchQueue.main.async { self.regionChanged() } }

    private func tearDown() {
        ticker?.invalidate(); ticker = nil
        overlays.forEach { $0.close() }; overlays = []
        bar?.close(); bar = nil
        effects?.close(); effects = nil
        recorder = nil; store = nil; screen = nil
        phase = .idle
        EditorModel.shared.showWindow()
    }

    private func explainPermission() {
        let alert = NSAlert()
        alert.messageText = "Loopsmith needs permission to record the screen"
        alert.informativeText = "Turn on Loopsmith in System Settings › Privacy & Security › Screen & System Audio Recording, then reopen the app."
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Not Now")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
}

@MainActor
func show(_ error: Error, title: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = error.localizedDescription
    alert.runModal()
}

/// Floats over everything without taking focus from the app being recorded.
final class OverlayPanel: NSPanel {
    init(frame: CGRect, level: NSWindow.Level) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        self.level = level
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    }
    override var canBecomeKey: Bool { true }
}
