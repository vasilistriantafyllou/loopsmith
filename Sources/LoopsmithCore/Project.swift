import Foundation

/// A saved recording: a folder holding `project.json` and one file per picture.
public enum Project {
    public static let fileExtension = "loopsmith"

    private struct Manifest: Codable {
        struct Item: Codable { var picture: Int; var width: Int; var height: Int; var delay: Double }
        var version = 1
        var frames: [Item]
    }

    public static func save(_ frames: [Frame], to url: URL) throws {
        guard !frames.isEmpty else { throw LoopsmithError.noFrames }
        let files = FileManager.default
        // Build it to one side, so a failed save leaves the old one intact.
        let staging = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: staging) }
        let draft = staging.appendingPathComponent(url.lastPathComponent)
        try files.createDirectory(at: draft, withIntermediateDirectories: true)
        var numbers: [URL: Int] = [:]
        let items = try frames.map { frame in
            let number: Int
            if let known = numbers[frame.file] { number = known } else {
                number = numbers.count
                numbers[frame.file] = number
                try files.copyItem(at: frame.file, to: draft.appendingPathComponent("\(number).frame"))
            }
            return Manifest.Item(picture: number, width: frame.width, height: frame.height, delay: frame.delay)
        }
        try JSONEncoder().encode(Manifest(frames: items)).write(to: draft.appendingPathComponent("project.json"))
        if files.fileExists(atPath: url.path) { _ = try files.replaceItemAt(url, withItemAt: draft) }
        else { try files.moveItem(at: draft, to: url) }
    }

    public static func load(_ url: URL, store: FrameStore) throws -> [Frame] {
        let bad = LoopsmithError.unsupportedFile(url.lastPathComponent)
        guard let data = try? Data(contentsOf: url.appendingPathComponent("project.json")),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.version == 1, !manifest.frames.isEmpty else { throw bad }
        var copied: [Int: URL] = [:]
        return try manifest.frames.map { item in
            guard (1...32768).contains(item.width), (1...32768).contains(item.height),
                  item.delay.isFinite, (0...3600).contains(item.delay) else { throw bad }
            let file: URL
            if let known = copied[item.picture] { file = known } else {
                file = store.directory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.copyItem(at: url.appendingPathComponent("\(item.picture).frame"), to: file)
                copied[item.picture] = file
            }
            return Frame(file: file, width: item.width, height: item.height, delay: item.delay)
        }
    }
}
