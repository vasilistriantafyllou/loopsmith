import LoopsmithCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class EditorModel: ObservableObject {
    static let shared = EditorModel()
    enum Tool { case none, crop, caption }
    struct Work { var title: String; var progress: Double }

    @Published private(set) var frames: [Frame] = []
    @Published private(set) var selection: Set<UUID> = []
    @Published private(set) var current = 0
    @Published private(set) var picture: CGImage?
    @Published private(set) var isPlaying = false
    @Published private(set) var work: Work?
    @Published var tool = Tool.none { didSet { if tool != .none { pause() }; refresh() } }
    @Published var crop: CGRect = .zero
    @Published var caption = Caption() { didSet { if tool == .caption { refresh() } } }
    @Published var showsExport = false
    @Published private(set) var name = "Untitled"

    weak var window: NSWindow?
    var reopenWindow: (() -> Void)?
    private var store: FrameStore?
    private var saved = true
    private var projectURL: URL?
    private var undoStack: [[Frame]] = []
    private var redoStack: [[Frame]] = []
    private var anchor = 0
    private var playback: Task<Void, Never>?
    private var job: Task<Void, Never>?
    private var drawing: Task<Void, Never>?

    var canEdit: Bool { !frames.isEmpty && work == nil }
    var canUndo: Bool { !undoStack.isEmpty && work == nil }
    var canRedo: Bool { !redoStack.isEmpty && work == nil }
    var frame: Frame? { frames.indices.contains(current) ? frames[current] : nil }
    var size: CGSize { CGSize(width: frame?.width ?? 0, height: frame?.height ?? 0) }

    // MARK: Documents

    func openPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.loopsmith, .gif, .image, .movie, .mpeg4Movie]
        if panel.runModal() == .OK, let url = panel.url { open(url) }
    }

    func open(_ url: URL) {
        guard work == nil, RecordingController.shared.phase == .idle, confirmDiscard(action: "Open") else { return }
        run("Opening \(url.lastPathComponent)…") { report in
            let store = try FrameStore()
            do {
                let isProject = url.pathExtension.lowercased() == Project.fileExtension
                let frames = isProject ? try Project.load(url, store: store)
                    : try await Importer.load(url, store: store, progress: report)
                await self.replace(frames, store: store, name: url.deletingPathExtension().lastPathComponent, saved: true,
                                   project: isProject ? url : nil)
            } catch { store.removeAll(); throw error }
        }
    }

    func replace(_ new: [Frame], store newStore: FrameStore, name: String, saved: Bool, project: URL? = nil) {
        pause()
        store?.removeAll()
        store = newStore
        self.name = name
        self.saved = saved
        projectURL = project
        undoStack = []; redoStack = []
        tool = .none
        frames = new
        select(only: 0)
        showWindow()
    }

    /// True if there's nothing to lose or the user agrees to lose it.
    func confirmDiscard(action: String) -> Bool {
        if saved || frames.isEmpty { return true }
        let alert = NSAlert()
        alert.messageText = "Discard “\(name)”?"
        alert.informativeText = "It has changes you haven’t saved or exported."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard and \(action)").hasDestructiveAction = true
        alert.addButton(withTitle: "Save…")
        switch alert.runModal() {
        case .alertSecondButtonReturn: return true
        case .alertThirdButtonReturn: return save()
        default: return false
        }
    }

    /// Returns false if the user backed out or it failed.
    @discardableResult func save(asNew: Bool = false) -> Bool {
        guard canEdit else { return false }
        var target = asNew ? nil : projectURL
        if target == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.loopsmith]
            panel.nameFieldStringValue = name
            guard panel.runModal() == .OK else { return false }
            target = panel.url
        }
        guard let target else { return false }
        do { try Project.save(frames, to: target) } catch {
            show(error, title: "The project couldn’t be saved")
            return false
        }
        projectURL = target
        name = target.deletingPathExtension().lastPathComponent
        saved = true
        return true
    }

    func markSaved() { saved = true }
    func cleanUp() { job?.cancel(); store?.removeAll() }

    func showWindow() {
        // The polite activate() is refused when another app is in front, which it
        // is after pressing Stop on the floating bar.
        NSApp.activate(ignoringOtherApps: true)
        // SwiftUI may have thrown the window away while it was hidden.
        if let window {
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        } else { reopenWindow?() }
    }

    // MARK: Undo

    private func commit(_ new: [Frame], select ids: Set<UUID>? = nil) {
        guard new != frames else { return }
        undoStack.append(frames)
        redoStack = []
        install(new, select: ids)
    }

    private func install(_ new: [Frame], select ids: Set<UUID>? = nil) {
        pause()
        saved = false
        frames = new
        current = min(max(current, 0), max(0, new.count - 1))
        let known = Set(new.map(\.id))
        selection = (ids ?? selection).intersection(known)
        if selection.isEmpty, let frame { selection = [frame.id] }
        anchor = current
        refresh()
    }

    func undo() { guard canUndo else { return }; redoStack.append(frames); install(undoStack.removeLast()) }
    func redo() { guard canRedo else { return }; undoStack.append(frames); install(redoStack.removeLast()) }

    // MARK: Selection and playback

    func select(only i: Int) {
        guard frames.indices.contains(i) else { picture = nil; return }
        pause()
        current = i; anchor = i
        selection = [frames[i].id]
        refresh()
    }

    func click(_ i: Int, modifiers: NSEvent.ModifierFlags) {
        guard frames.indices.contains(i) else { return }
        if modifiers.contains(.shift) {
            extend(to: i)
        } else if modifiers.contains(.command) {
            pause()
            if selection.contains(frames[i].id), selection.count > 1 { selection.remove(frames[i].id) } else { selection.insert(frames[i].id) }
            current = i; anchor = i
            refresh()
        } else { select(only: i) }
    }

    func step(_ by: Int, extending: Bool) {
        let i = min(max(current + by, 0), frames.count - 1)
        if extending { extend(to: i) } else { select(only: i) }
    }

    private func extend(to i: Int) {
        guard frames.indices.contains(i), frames.indices.contains(anchor) else { return }
        pause()
        selection = Set(frames[min(anchor, i)...max(anchor, i)].map(\.id))
        current = i
        refresh()
    }

    func selectAll() { selection = Set(frames.map(\.id)) }

    func togglePlay() {
        if isPlaying { return pause() }
        guard frames.count > 1, work == nil else { return }
        tool = .none
        isPlaying = true
        playback = Task {
            var due = ContinuousClock.now
            while !Task.isCancelled, let frame {
                if let image = await Self.render(frame, caption: nil), !Task.isCancelled { picture = image }
                due = max(due + .seconds(frame.delay), .now - .milliseconds(100))
                try? await Task.sleep(until: due)
                if Task.isCancelled { return }
                current = (current + 1) % frames.count
            }
        }
    }

    func pause() {
        guard isPlaying else { return }
        playback?.cancel()
        isPlaying = false
        if let frame { selection = [frame.id]; anchor = current }
        refresh()
    }

    private func refresh() {
        guard !isPlaying else { return }
        drawing?.cancel()
        guard let frame else { picture = nil; return }
        let caption = tool == .caption ? caption : nil
        drawing = Task {
            let image = await Self.render(frame, caption: caption)
            if !Task.isCancelled { picture = image }
        }
    }

    private nonisolated static func render(_ frame: Frame, caption: Caption?) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard var bitmap = try? frame.bitmap() else { return nil }
            if let caption { bitmap = (try? bitmap.captioned(caption)) ?? bitmap }
            return try? bitmap.cgImage()
        }.value
    }

    // MARK: Edits

    func deleteSelection() {
        guard canEdit else { return }
        let rest = frames.filter { !selection.contains($0.id) }
        guard !rest.isEmpty else { NSSound.beep(); return }
        let first = frames.firstIndex { selection.contains($0.id) } ?? 0
        current = min(first, rest.count - 1)
        commit(rest, select: [rest[current].id])
    }

    func deleteBefore() { trim(current..<frames.count) }
    func deleteAfter() { trim(0..<current + 1) }
    private func trim(_ range: Range<Int>) {
        guard canEdit, let frame else { return }
        let rest = Array(frames[range])
        current = rest.firstIndex(of: frame) ?? 0
        commit(rest, select: [frame.id])
    }

    func duplicateSelection() { guard canEdit else { return }; commit(FrameEdits.duplicate(frames, ids: selection)) }
    func reverse() {
        guard canEdit else { return }
        commit(FrameEdits.reverse(frames, ids: selection.count > 1 ? selection : Set(frames.map(\.id))))
    }
    func yoyo() { guard canEdit else { return }; commit(FrameEdits.yoyo(frames)) }
    func limitRate(_ fps: Double) { guard canEdit else { return }; commit(FrameEdits.limitRate(frames, fps: fps)) }

    func setDelay(_ seconds: Double) {
        guard canEdit else { return }
        commit(frames.map { var f = $0; if selection.contains(f.id) { f.delay = min(max(seconds, 0.02), 600) }; return f })
    }

    func changeSpeed(_ factor: Double) {
        guard canEdit else { return }
        commit(frames.map { var f = $0; f.delay = max(0.01, f.delay / factor); return f })
    }

    func mergeDuplicates() {
        let frames = frames
        run("Finding duplicates…") { report in
            let result = try FrameEdits.mergeDuplicates(frames, progress: report)
            await self.commit(result)
        }
    }

    func beginCrop() {
        crop = CGRect(origin: .zero, size: size).insetBy(dx: size.width * 0.1, dy: size.height * 0.1).integral
        tool = .crop
    }

    func applyCrop() {
        let rect = crop
        guard rect.width >= 2, rect.height >= 2 else { return }
        tool = .none
        transform("Cropping…") { try $0.cropped(to: rect) }
    }

    func resize(width: Int, height: Int) {
        guard (2...8192).contains(width), (2...8192).contains(height) else { return NSSound.beep() }
        transform("Resizing…") { try $0.resized(width: width, height: height) }
    }

    func applyCaption(toAll: Bool) {
        let caption = caption
        guard !caption.text.isEmpty else { return }
        tool = .none
        transform("Adding text…", ids: toAll ? nil : selection) { try $0.captioned(caption) }
    }

    private func transform(_ title: String, ids: Set<UUID>? = nil, _ change: @escaping @Sendable (Bitmap) throws -> Bitmap) {
        guard let store else { return }
        let frames = frames
        run(title) { report in
            let result = try FrameEdits.transform(frames, ids: ids, store: store, progress: report, change)
            await self.commit(result)
        }
    }

    // MARK: Long jobs

    func run(_ title: String, _ body: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void) {
        guard work == nil else { return }
        pause()
        work = Work(title: title, progress: 0)
        job = Task.detached(priority: .userInitiated) {
            let report: @Sendable (Double) -> Void = { value in
                Task { @MainActor in if self.work != nil { self.work?.progress = min(1, value) } }
            }
            var failure: Error?
            do { try await body(report) } catch is CancellationError {} catch { failure = error }
            let problem = failure
            await MainActor.run {
                self.work = nil
                if let problem { show(problem, title: "That didn’t work") }
            }
        }
    }

    func cancelWork() { job?.cancel() }
}

extension UTType {
    static let loopsmith = UTType(exportedAs: "app.loopsmith.project", conformingTo: .package)
}
