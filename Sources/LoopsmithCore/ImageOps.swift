import AppKit
import CoreGraphics

public struct Caption: Equatable, Sendable {
    public var text = ""
    /// Font size in image pixels.
    public var size: Double = 36
    public var red = 1.0, green = 1.0, blue = 1.0
    public var outlined = true
    /// Centre of the text, as a fraction of the image measured from the top left.
    public var x = 0.5, y = 0.85
    public init() {}
}

extension Bitmap {
    /// `rect` is in pixels with a top-left origin.
    public func cropped(to rect: CGRect) throws -> Bitmap {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isEmpty, let part = try cgImage().cropping(to: area) else { throw LoopsmithError.cannotCreateImage }
        return try Bitmap(part)
    }

    public func resized(width newWidth: Int, height newHeight: Int) throws -> Bitmap {
        if newWidth == width && newHeight == height { return self }
        let image = try cgImage()
        return try Bitmap.draw(width: newWidth, height: newHeight) {
            $0.draw(image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
        }
    }

    public func scaled(by factor: Double) throws -> Bitmap {
        try resized(width: max(1, Int((Double(width) * factor).rounded())),
                    height: max(1, Int((Double(height) * factor).rounded())))
    }

    public func captioned(_ caption: Caption) throws -> Bitmap {
        guard !caption.text.isEmpty else { return self }
        let image = try cgImage()
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        return try Bitmap.draw(width: width, height: height) { context in
            context.draw(image, in: canvas)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            defer { NSGraphicsContext.restoreGraphicsState() }

            let style = NSMutableParagraphStyle()
            style.alignment = .center
            let fill = NSColor(srgbRed: caption.red, green: caption.green, blue: caption.blue, alpha: 1)
            let base: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: caption.size, weight: .bold), .paragraphStyle: style,
            ]
            let text = NSAttributedString(string: caption.text, attributes: base.merging([.foregroundColor: fill]) { $1 })
            let limit = CGSize(width: Double(width) * 0.95, height: .greatestFiniteMagnitude)
            let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            let size = text.boundingRect(with: limit, options: options).integral.size
            let box = CGRect(x: caption.x * Double(width) - size.width / 2,
                             y: (1 - caption.y) * Double(height) - size.height / 2,
                             width: size.width, height: size.height)
            if caption.outlined {
                // Dark text gets a light outline and the other way round.
                let luma = 0.299 * caption.red + 0.587 * caption.green + 0.114 * caption.blue
                let edge: NSColor = luma > 0.5 ? .black : .white
                context.setLineJoin(.round)
                NSAttributedString(string: caption.text, attributes: base.merging([
                    .strokeColor: edge, .strokeWidth: 14.0,
                ]) { $1 }).draw(with: box, options: options)
            }
            text.draw(with: box, options: options)
        }
    }
}
