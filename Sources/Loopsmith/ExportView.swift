import LoopsmithCore
import SwiftUI
import UniformTypeIdentifiers

struct ExportView: View {
    enum Format: String, CaseIterable { case gif = "GIF", mp4 = "MP4", png = "PNG frames" }

    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportFormat") private var format = Format.gif
    @AppStorage("exportColors") private var colors = 256
    @AppStorage("exportDither") private var dither = Dither.diffusion
    @AppStorage("exportTolerance") private var tolerance = 0
    @AppStorage("exportScale") private var scale = 100
    @AppStorage("exportPlays") private var plays = 0
    /// Megabytes; 0 means no limit.
    @AppStorage("exportLimit") private var limit = 0
    @State private var preview = Preview.measuring

    private enum Preview { case measuring, ready(GIFResult), impossible, failed(String) }

    private var options: GIFOptions {
        var o = GIFOptions()
        o.colors = colors; o.dither = dither; o.tolerance = tolerance; o.scale = Double(scale) / 100; o.plays = plays
        return o
    }
    private var limitBytes: Int? { limit == 0 ? nil : limit * 1_000_000 }
    private var settingsKey: String { "\(format) \(colors) \(dither) \(tolerance) \(scale) \(plays) \(limit)" }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Picker("Format", selection: $format) { ForEach(Format.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                Picker("Size", selection: $scale) {
                    ForEach([100, 75, 50, 33, 25], id: \.self) { s in
                        Text("\(s)% (\(Int((model.size.width * Double(s) / 100).rounded())) × \(Int((model.size.height * Double(s) / 100).rounded())))")
                    }
                }
                if format == .gif {
                    Picker("Colours", selection: $colors) { ForEach([256, 128, 64, 32, 16], id: \.self) { Text("\($0)") } }
                    Picker("Gradients", selection: $dither) {
                        Text("Smooth").tag(Dither.diffusion)
                        Text("Patterned (smaller)").tag(Dither.ordered)
                        Text("Banded (smallest)").tag(Dither.none)
                    }
                    Picker("Ignore tiny changes", selection: $tolerance) {
                        Text("No, keep every detail").tag(0)
                        Text("A little (smaller)").tag(4)
                        Text("More (smallest)").tag(12)
                    }
                    Picker("Repeat", selection: $plays) {
                        Text("Forever").tag(0); Text("Play once").tag(1); Text("Play twice").tag(2); Text("Play 3 times").tag(3)
                    }
                    Picker("Size limit", selection: $limit) {
                        Text("None").tag(0)
                        ForEach([1, 2, 5, 10, 25], id: \.self) { Text("\($0) MB").tag($0) }
                    }
                    LabeledContent("File size") { sizeLabel }
                }
            }.formStyle(.grouped)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Export…") { choose() }.disabled(isImpossible).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.ember)
            }.padding(20)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: settingsKey) { await measure() }
    }

    private var isImpossible: Bool { if format == .gif, case .impossible = preview { true } else { false } }

    @ViewBuilder private var sizeLabel: some View {
        switch preview {
        case .measuring: ProgressView().controlSize(.small)
        case .impossible: Text("Can’t be made that small").foregroundStyle(.red)
        case .failed(let why): Text(why).foregroundStyle(.red)
        case .ready(let result):
            let size = ByteCountFormatter.string(fromByteCount: Int64(result.data.count), countStyle: .file)
            let lowered = result.options.scale < options.scale
            Text(lowered ? "\(size), reduced to \(Int((model.size.width * result.options.scale).rounded())) × \(Int((model.size.height * result.options.scale).rounded()))" : size)
                .monospacedDigit()
        }
    }

    /// Encodes for real, so the size shown is exact and Export can reuse it.
    private func measure() async {
        preview = .measuring
        guard format == .gif else { return }
        try? await Task.sleep(for: .milliseconds(250))
        if Task.isCancelled { return }
        let frames = model.frames, options = options, limit = limitBytes
        let job = Task.detached(priority: .userInitiated) { try GIFEncoder.encode(frames, options: options, limit: limit) }
        do {
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { preview = result.map(Preview.ready) ?? .impossible }
        } catch is CancellationError {} catch { if !Task.isCancelled { preview = .failed(error.localizedDescription) } }
    }

    private func choose() {
        var ready: GIFResult?
        if case .ready(let result) = preview { ready = result }
        let known = ready, gif = options, limit = limitBytes
        dismiss()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = model.name
        switch format {
        case .gif: panel.allowedContentTypes = [.gif]
        case .mp4: panel.allowedContentTypes = [.mpeg4Movie]
        case .png: panel.prompt = "Create Folder"
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let frames = model.frames, format = format, factor = Double(scale) / 100
        model.run("Exporting \(url.lastPathComponent)…") { report in
            switch format {
            case .gif:
                guard let result = try known ?? GIFEncoder.encode(frames, options: gif, limit: limit, progress: report) else {
                    throw LoopsmithError.exportFailed("it can’t be made that small")
                }
                try result.data.write(to: url, options: .atomic)
            case .mp4:
                // Finish elsewhere first, so that cancelling can't destroy an existing file.
                let draft = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
                defer { try? FileManager.default.removeItem(at: draft) }
                try await MovieExporter.export(frames, scale: factor, to: draft, progress: report)
                try Data(contentsOf: draft, options: .mappedIfSafe).write(to: url, options: .atomic)
            case .png:
                try PNGExporter.export(frames, scale: factor, to: url, progress: report)
            }
            await finished(url, isFolder: format == .png)
        }
    }

    @MainActor private func finished(_ url: URL, isFolder: Bool) {
        model.markSaved()
        // Let the progress panel close before the alert blocks.
        Task {
            while model.work != nil { try? await Task.sleep(for: .milliseconds(30)) }
            try? await Task.sleep(for: .milliseconds(100))
            let alert = NSAlert()
            alert.messageText = "Exported “\(url.lastPathComponent)”"
            if !isFolder, let bytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                alert.informativeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
            }
            alert.addButton(withTitle: "Done")
            alert.addButton(withTitle: "Show in Finder")
            if !isFolder { alert.addButton(withTitle: "Copy") }
            switch alert.runModal() {
            case .alertSecondButtonReturn: NSWorkspace.shared.activateFileViewerSelecting([url])
            case .alertThirdButtonReturn:
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            default: break
            }
        }
    }
}
