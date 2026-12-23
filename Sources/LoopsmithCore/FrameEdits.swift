import Foundation

public enum FrameEdits {
    public static func duration(_ frames: [Frame]) -> Double { frames.reduce(0) { $0 + $1.delay } }

    /// Plays forward and then back, without repeating either end.
    public static func yoyo(_ frames: [Frame]) -> [Frame] {
        guard frames.count > 2 else { return frames }
        return frames + frames[1..<(frames.count - 1)].reversed().map { $0.copy() }
    }

    /// Reverses the chosen frames among the positions they occupy.
    public static func reverse(_ frames: [Frame], ids: Set<UUID>) -> [Frame] {
        let slots = frames.indices.filter { ids.contains(frames[$0].id) }
        var result = frames
        for (slot, source) in zip(slots, slots.reversed()) { result[slot] = frames[source] }
        return result
    }

    public static func duplicate(_ frames: [Frame], ids: Set<UUID>) -> [Frame] {
        frames.flatMap { ids.contains($0.id) ? [$0, $0.copy()] : [$0] }
    }

    /// Keeps the frames that would be visible at each tick of `fps`. Total
    /// length is unchanged and frames held for a long time always survive.
    public static func limitRate(_ frames: [Frame], fps: Double) -> [Frame] {
        guard fps > 0, !frames.isEmpty else { return frames }
        let epsilon = 1e-6
        var kept: [(frame: Frame, start: Double)] = []
        var start = 0.0
        for frame in frames {
            let end = start + frame.delay
            let tick = ((start * fps) - epsilon).rounded(.up) / fps
            if tick < end - epsilon { kept.append((frame, tick)) }
            start = end
        }
        return kept.indices.map { i in
            var frame = kept[i].frame
            frame.delay = (i + 1 < kept.count ? kept[i + 1].start : start) - kept[i].start
            return frame
        }
    }

    /// Joins neighbouring frames that look identical.
    public static func mergeDuplicates(_ frames: [Frame], progress: (Double) -> Void = { _ in }) throws -> [Frame] {
        var result: [Frame] = []
        var previous: Bitmap?
        for (i, frame) in frames.enumerated() {
            try Task.checkCancellation()
            let bitmap = try frame.bitmap()
            if let previous, previous.width == bitmap.width, previous.height == bitmap.height, previous.data == bitmap.data {
                result[result.count - 1].delay += frame.delay
            } else {
                result.append(frame)
                previous = bitmap
            }
            progress(Double(i + 1) / Double(frames.count))
        }
        return result
    }

    /// Rewrites the pixels of the chosen frames, sharing work between frames
    /// that point at the same picture.
    public static func transform(_ frames: [Frame], ids: Set<UUID>? = nil, store: FrameStore,
                                 progress: (Double) -> Void = { _ in },
                                 _ change: (Bitmap) throws -> Bitmap) throws -> [Frame] {
        var done: [URL: Frame] = [:]
        var result = frames
        for i in frames.indices where ids?.contains(frames[i].id) ?? true {
            try Task.checkCancellation()
            let old = frames[i]
            let new = try done[old.file] ?? autoreleasepool { try store.add(change(old.bitmap()), delay: 0) }
            done[old.file] = new
            result[i] = Frame(id: old.id, file: new.file, width: new.width, height: new.height, delay: old.delay)
            progress(Double(i + 1) / Double(frames.count))
        }
        return result
    }
}
