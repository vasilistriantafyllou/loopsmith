import AppKit
import LoopsmithCore

/// Dims a screen and lets the user mark the part to record.
final class RegionView: NSView {
    let screen: NSScreen
    private unowned let controller: RecordingController
    private var drag: RectDrag?
    private var hovered: CGRect?
    private let accent = NSColor(srgbRed: 1, green: 0.42, blue: 0.29, alpha: 1)

    init(controller: RecordingController, screen: NSScreen) {
        self.controller = controller
        self.screen = screen
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var region: CGRect? { controller.screen == screen ? controller.region : nil }

    override func draw(_ dirtyRect: NSRect) {
        let selecting = controller.phase == .selecting
        if selecting {
            NSColor.black.withAlphaComponent(0.4).setFill()
            bounds.fill()
            // Not fully clear, or clicks would fall through to what's underneath.
            NSColor.black.withAlphaComponent(0.01).setFill()
            region?.fill(using: .copy)
            if region == nil, let hovered {
                accent.withAlphaComponent(0.22).setFill()
                hovered.fill(using: .copy)
            }
        }
        guard let region else {
            if selecting, controller.screen == screen {
                label("Drag to mark an area, or click a window", at: CGPoint(x: bounds.midX, y: bounds.midY - 40), size: 20)
            }
            return
        }
        let border = NSBezierPath(rect: region.insetBy(dx: -1.5, dy: -1.5))
        border.lineWidth = 3
        (controller.phase == .paused ? NSColor.systemGray : accent).setStroke()
        border.stroke()

        if selecting {
            for x in [region.minX, region.midX, region.maxX] {
                for y in [region.minY, region.midY, region.maxY] where x != region.midX || y != region.midY {
                    let dot = NSBezierPath(ovalIn: CGRect(x: x - 5, y: y - 5, width: 10, height: 10))
                    NSColor.white.setFill(); dot.fill()
                    dot.lineWidth = 2; dot.stroke()
                }
            }
        }
        if case .countdown(let n) = controller.phase {
            label("\(n)", at: CGPoint(x: region.midX, y: region.midY), size: min(120, region.height * 0.5))
        }
    }

    private func label(_ text: String, at center: CGPoint, size: CGFloat) {
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.7); shadow.shadowBlurRadius = 8
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor.white, .shadow: shadow,
        ])
        let s = string.size()
        string.draw(at: CGPoint(x: center.x - s.width / 2, y: center.y - s.height / 2))
    }

    // MARK: Input

    override func mouseMoved(with event: NSEvent) {
        guard controller.phase == .selecting else { return }
        controller.choose(screen)
        let p = convert(event.locationInWindow, from: nil)
        if region == nil {
            hovered = window(at: p)
            needsDisplay = true
        }
        switch RectDrag.mode(at: p, rect: region, tolerance: 9) {
        case .create: NSCursor.crosshair.set()
        case .move: NSCursor.openHand.set()
        case .resize(let x, let y): (y == 0 ? NSCursor.resizeLeftRight : x == 0 ? .resizeUpDown : .crosshair).set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard controller.phase == .selecting else { return }
        if controller.screen != screen { controller.region = nil }
        controller.choose(screen)
        drag = RectDrag(at: convert(event.locationInWindow, from: nil), rect: region, tolerance: 9)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let r = drag.rect(to: convert(event.locationInWindow, from: nil), in: bounds).integral
        if drag.mode != .create || (r.width > 4 && r.height > 4) { controller.region = r }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = nil }
        guard let drag else { return }
        // A plain click picks the window under the pointer.
        if drag.mode == .create, event.clickCount > 0,
           controller.region == nil, let found = window(at: convert(event.locationInWindow, from: nil)) {
            controller.region = found
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: controller.cancel()
        case 36, 76: controller.record()
        case 123...126:
            guard var r = controller.region else { return }
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            r.origin.x += event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
            r.origin.y += event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0
            if bounds.contains(r) { controller.region = r }
        default: super.keyDown(with: event)
        }
    }

    /// Frontmost ordinary window of another app, clipped to this screen.
    private func window(at point: CGPoint) -> CGRect? {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        let origin = CGDisplayBounds(id).origin
        for info in list {
            guard info[kCGWindowLayer as String] as? Int == 0,
                  info[kCGWindowOwnerPID as String] as? Int32 != ProcessInfo.processInfo.processIdentifier,
                  info[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  let raw = info[kCGWindowBounds as String] as? NSDictionary, let rect = CGRect(dictionaryRepresentation: raw)
            else { continue }
            let local = rect.offsetBy(dx: -origin.x, dy: -origin.y)
            if local.contains(point), local.width >= 40, local.height >= 40 { return local.intersection(bounds).integral }
        }
        return nil
    }
}
