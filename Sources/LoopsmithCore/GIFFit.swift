import Foundation

public struct GIFResult: Sendable {
    public let data: Data
    /// What was actually used, which a size limit may have lowered.
    public let options: GIFOptions
}

extension GIFEncoder {
    /// Encodes, lowering detail and then size until the file is at most
    /// `limit` bytes. Returns nil if even a tiny version is too big.
    public static func encode(_ frames: [Frame], options: GIFOptions, limit: Int?,
                              progress: (Double) -> Void = { _ in }) throws -> GIFResult? {
        var options = options
        var data = try encode(frames, options: options, progress: progress)
        guard let limit else { return GIFResult(data: data, options: options) }
        if data.count > limit {
            options.colors = min(options.colors, 128)
            options.tolerance = max(options.tolerance, 4)
            data = try encode(frames, options: options, progress: progress)
        }
        for _ in 0..<8 where data.count > limit {
            // Bytes follow area, roughly; aim slightly low.
            options.scale *= min(0.9, (Double(limit) / Double(data.count)).squareRoot() * 0.96)
            if options.scale < 0.05 { return nil }
            data = try encode(frames, options: options, progress: progress)
        }
        return data.count <= limit ? GIFResult(data: data, options: options) : nil
    }
}
