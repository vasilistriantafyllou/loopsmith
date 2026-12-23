import AppKit
import LoopsmithCore

/// Draws click rings and key labels over the recorded area. It's a real window
/// that the recorder is told to include, so timing always matches the picture.
@MainActor
final class InputEffects {
    let panel: OverlayPanel
    var isPaused = false { didSet { if isPaused { clear() } } }

    private let view: NSView
    private let keyMode: KeyDisplay
    private let pill = CALayer()
    private let pillText = CATextLayer()
    private var labels = KeyLabels()
    private var rings: [CALayer] = []
    private var mouseMonitor: Any?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var hide: Task<Void, Never>?

    static var mayReadKeys: Bool { CGPreflightListenEventAccess() }

    /// `frame` is the recorded area in global AppKit coordinates.
    init(frame: CGRect, showsClicks: Bool, keyMode: KeyDisplay) {
        self.keyMode = keyMode
        panel = OverlayPanel(frame: frame, level: .screenSaver)
        panel.ignoresMouseEvents = true
        view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        panel.contentView = view
        view.layer?.masksToBounds = true

        if showsClicks {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseUp, .rightMouseUp]) { [weak self] event in
                let down = event.type == .leftMouseDown || event.type == .rightMouseDown
                let right = event.type == .rightMouseDown
                MainActor.assumeIsolated { down ? self?.press(at: NSEvent.mouseLocation, right: right) : self?.release() }
            }
        }
        if keyMode != .off, Self.mayReadKeys { listenForKeys() }
        preparePill()
        panel.orderFrontRegardless()
    }

    func close() {
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        tap = nil; tapSource = nil
        hide?.cancel()
        panel.close()
    }

    private func clear() {
        rings.forEach { $0.removeFromSuperlayer() }
        rings = []
        hide?.cancel()
        pill.opacity = 0
        labels = KeyLabels()
    }

    // MARK: Clicks

    private func press(at point: CGPoint, right: Bool) {
        guard !isPaused, panel.frame.contains(point) else { return }
        release()
        let ring = CAShapeLayer()
        let color = right ? NSColor(srgbRed: 0.25, green: 0.6, blue: 1, alpha: 1) : NSColor(srgbRed: 1, green: 0.76, blue: 0.1, alpha: 1)
        ring.frame = CGRect(x: point.x - panel.frame.minX - 18, y: point.y - panel.frame.minY - 18, width: 36, height: 36)
        ring.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: 32, height: 32), transform: nil)
        ring.fillColor = color.withAlphaComponent(0.35).cgColor
        ring.strokeColor = color.cgColor
        ring.lineWidth = 3
        view.layer?.addSublayer(ring)
        rings.append(ring)
    }

    /// Rings stay while the button is held, then spread and fade.
    private func release() {
        let fading = rings
        rings = []
        guard !fading.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setCompletionBlock { fading.forEach { $0.removeFromSuperlayer() } }
        for ring in fading {
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.toValue = 1.7
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.toValue = 0
            let both = CAAnimationGroup()
            both.animations = [grow, fade]
            both.duration = 0.45
            both.timingFunction = CAMediaTimingFunction(name: .easeOut)
            both.isRemovedOnCompletion = false
            both.fillMode = .forwards
            ring.add(both, forKey: "release")
        }
        CATransaction.commit()
    }

    // MARK: Keys

    private func listenForKeys() {
        // Listen-only: it can't change or block typing. macOS hides password fields from it.
        let callback: CGEventTapCallBack = { _, type, event, context in
            if let context {
                let effects = Unmanaged<InputEffects>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated {
                    if type == .keyDown { effects.key(event) }
                    else if let tap = effects.tap { CGEvent.tapEnable(tap: tap, enable: true) }   // switched off after a delay
                }
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                          eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: callback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        self.tap = tap
        tapSource = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
    }

    private func key(_ raw: CGEvent) {
        guard !isPaused, let event = NSEvent(cgEvent: raw) else { return }
        let flags = event.modifierFlags
        if event.keyCode == 26, flags.intersection([.command, .shift, .option, .control]) == [.command, .shift] { return }   // our own stop shortcut
        var press = KeyLabels.Press(code: Int(event.keyCode), plain: event.characters(byApplyingModifiers: []) ?? "", typed: event.characters ?? "")
        press.control = flags.contains(.control); press.option = flags.contains(.option)
        press.shift = flags.contains(.shift); press.command = flags.contains(.command)
        if event.isARepeat, press.command || press.control { return }
        if let text = labels.press(press, mode: keyMode, at: event.timestamp) { show(text) }
    }

    private func preparePill() {
        pill.backgroundColor = NSColor(white: 0.08, alpha: 0.88).cgColor
        pill.opacity = 0
        pillText.foregroundColor = .white
        pillText.alignmentMode = .center
        pillText.contentsScale = panel.backingScaleFactor
        pill.addSublayer(pillText)
        view.layer?.addSublayer(pill)
    }

    private func show(_ text: String) {
        let area = view.bounds
        var size = min(28, max(13, area.height * 0.075))
        func measure() -> CGSize { (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]) }
        var box = measure()
        let room = area.width - size * 2
        if box.width > room, room > 0 { size *= room / box.width; box = measure() }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        pillText.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.white])
        let width = max(ceil(box.width) + size * 1.2, box.height + size * 0.6), height = ceil(box.height) + size * 0.6
        pill.frame = CGRect(x: (area.width - width) / 2, y: max(6, area.height * 0.05), width: width, height: height)
        pill.cornerRadius = height * 0.28
        pillText.frame = CGRect(x: 0, y: size * 0.3, width: width, height: ceil(box.height))
        pill.opacity = 1
        CATransaction.commit()

        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.pill.opacity = 0 }
        }
    }
}
