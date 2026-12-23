import CoreGraphics

/// Drag behaviour shared by the capture region and the crop tool: grab an edge
/// or corner to resize, the middle to move, or anywhere else to start again.
/// Coordinates have a top-left origin.
public struct RectDrag {
    public enum Mode: Equatable { case create, move, resize(x: Int, y: Int) }
    public let mode: Mode
    let start: CGPoint
    let original: CGRect

    public static func mode(at p: CGPoint, rect: CGRect?, tolerance t: CGFloat) -> Mode {
        guard let r = rect, r.insetBy(dx: -t, dy: -t).contains(p) else { return .create }
        // Shrink the grab zone on small rects so that they can still be moved.
        let tx = min(t, r.width / 4), ty = min(t, r.height / 4)
        let x = p.x < r.minX + tx ? -1 : p.x > r.maxX - tx ? 1 : 0
        let y = p.y < r.minY + ty ? -1 : p.y > r.maxY - ty ? 1 : 0
        return x == 0 && y == 0 ? .move : .resize(x: x, y: y)
    }

    public init(at p: CGPoint, rect: CGRect?, tolerance: CGFloat) {
        mode = Self.mode(at: p, rect: rect, tolerance: tolerance)
        start = p
        original = rect ?? .zero
    }

    public func rect(to p: CGPoint, in bounds: CGRect) -> CGRect {
        let dx = p.x - start.x, dy = p.y - start.y
        switch mode {
        case .create:
            return span(start.x, start.y, p.x, p.y).intersection(bounds)
        case .move:
            var r = original.offsetBy(dx: dx, dy: dy)
            r.origin.x = min(max(r.minX, bounds.minX), bounds.maxX - r.width)
            r.origin.y = min(max(r.minY, bounds.minY), bounds.maxY - r.height)
            return r
        case .resize(let x, let y):
            return span(original.minX + (x < 0 ? dx : 0), original.minY + (y < 0 ? dy : 0),
                        original.maxX + (x > 0 ? dx : 0), original.maxY + (y > 0 ? dy : 0)).intersection(bounds)
        }
    }

    private func span(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
        CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
    }
}
