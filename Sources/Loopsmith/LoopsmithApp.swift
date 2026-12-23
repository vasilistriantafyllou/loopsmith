import SwiftUI

@main
struct LoopsmithApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var recording = RecordingController.shared
    @ObservedObject private var editor = EditorModel.shared

    var body: some Scene {
        Window("Loopsmith", id: "editor") {
            EditorView(model: editor)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1120, height: 740)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Recording") { recording.toggle() }.keyboardShortcut("n")
                Button("Open…") { editor.openPanel() }.keyboardShortcut("o")
                Divider()
                Button("Save") { editor.save() }.keyboardShortcut("s").disabled(!editor.canEdit)
                Button("Save As…") { editor.save(asNew: true) }.keyboardShortcut("s", modifiers: [.command, .shift]).disabled(!editor.canEdit)
                Button("Export…") { editor.showsExport = true }.keyboardShortcut("e").disabled(!editor.canEdit)
            }
            CommandGroup(replacing: .saveItem) {}
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { if !sendToText("undo:") { editor.undo() } }.keyboardShortcut("z")
                Button("Redo") { if !sendToText("redo:") { editor.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(after: .pasteboard) {
                Button("Select All Frames") { if !sendToText("selectAll:") { editor.selectAll() } }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
            }
        }

        MenuBarExtra {
            Button(recording.isCapturing ? "Stop Recording" : "New Recording") { recording.toggle() }
            if recording.isCapturing {
                Button(recording.phase == .paused ? "Resume" : "Pause") { recording.togglePause() }
            }
            Divider()
            Button("Quit Loopsmith") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: recording.isCapturing ? "stop.circle.fill" : "infinity.circle")
        }
    }

    /// Lets text fields keep their own undo.
    private func sendToText(_ action: String) -> Bool {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView else { return false }
        return NSApp.sendAction(Selector((action)), to: text, from: nil)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var hotKey: HotKey?

    func applicationDidFinishLaunching(_ notification: Notification) {
        hotKey = HotKey { RecordingController.shared.toggle() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if RecordingController.shared.phase == .idle { EditorModel.shared.showWindow() }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first { EditorModel.shared.open(url) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard EditorModel.shared.confirmDiscard(action: "Quit") else { return .terminateCancel }
        EditorModel.shared.cleanUp()
        return .terminateNow
    }
}
