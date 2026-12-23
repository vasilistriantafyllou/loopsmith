import LoopsmithCore
import SwiftUI

struct RecorderBar: View {
    @ObservedObject var controller: RecordingController

    var body: some View {
        HStack(spacing: 12) {
            switch controller.phase {
            case .selecting, .idle: setup
            case .countdown(let n):
                Text("Starting in \(n)").monospacedDigit()
                Button("Cancel") { controller.cancel() }
            case .starting, .finishing: ProgressView().controlSize(.small)
            case .recording, .paused: running
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.12)))
        .fixedSize()
    }

    @ViewBuilder private var setup: some View {
        Button { controller.cancel() } label: { Image(systemName: "xmark") }.help("Cancel (Esc)")
        Divider().frame(height: 20)
        side(\.width, limit: controller.bounds.width)
        Text("×").foregroundStyle(.secondary)
        side(\.height, limit: controller.bounds.height)
        Button { controller.useFullScreen() } label: { Image(systemName: "macwindow") }.help("Use the whole screen")
        Divider().frame(height: 20)
        Picker("", selection: $controller.fps) {
            ForEach([5, 10, 15, 20, 25, 30, 50], id: \.self) { Text("\($0) fps") }
        }.labelsHidden().frame(width: 84)
        Menu {
            Toggle("Show pointer", isOn: $controller.showsCursor)
            Toggle("Highlight clicks", isOn: $controller.showsClicks)
            Picker("Show keys", selection: Binding(get: { controller.keyDisplay }, set: { controller.setKeyDisplay($0) })) {
                Text("Off").tag(KeyDisplay.off)
                Text("Shortcuts only").tag(KeyDisplay.shortcuts)
                Text("Everything I type").tag(KeyDisplay.everything)
            }
            Divider()
            Toggle("Countdown", isOn: $controller.countsDown)
            Toggle("Full Retina resolution (larger files)", isOn: $controller.retina)
        } label: { Image(systemName: "slider.horizontal.3") }.frame(width: 48)
        if controller.keysBlocked {
            Button { controller.openKeySettings() } label: { Label("Allow Keys…", systemImage: "keyboard.badge.exclamationmark") }
                .help("Showing keys needs Input Monitoring permission in System Settings. Recording works without it.")
        }
        Button { controller.record() } label: { Label("Record", systemImage: "record.circle").fontWeight(.semibold) }
            .buttonStyle(.borderedProminent).tint(.ember)
            .disabled(controller.region == nil)
            .help("Record (Return or \(HotKey.label))")
    }

    @ViewBuilder private var running: some View {
        Circle().fill(controller.phase == .paused ? Color.gray : .red).frame(width: 10, height: 10)
        Text(clock(controller.elapsed)).monospacedDigit().frame(width: 64, alignment: .leading)
        Button { controller.togglePause() } label: {
            Image(systemName: controller.phase == .paused ? "play.fill" : "pause.fill").frame(width: 14)
        }.help(controller.phase == .paused ? "Resume" : "Pause")
        Button { controller.stop() } label: { Label("Stop", systemImage: "stop.fill") }
            .buttonStyle(.borderedProminent).tint(.ember).help("Stop (\(HotKey.label))")
        Button { controller.cancel() } label: { Image(systemName: "trash") }.help("Discard")
    }

    private func side(_ path: WritableKeyPath<CGSize, CGFloat>, limit: CGFloat) -> some View {
        TextField("", value: Binding(
            get: { Int(controller.region?.size[keyPath: path] ?? 0) },
            set: { value in
                let b = controller.bounds
                var r = controller.region ?? CGRect(x: b.midX - 200, y: b.midY - 150, width: 400, height: 300)
                r.size[keyPath: path] = min(max(CGFloat(value), 16), limit)
                r.origin.x = min(r.minX, b.width - r.width)
                r.origin.y = min(r.minY, b.height - r.height)
                controller.region = r
            }), format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.center).frame(width: 58)
    }
}

func clock(_ seconds: Double) -> String {
    let tenths = Int((seconds * 10).rounded())
    return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
}

extension Color { static let ember = Color(.sRGB, red: 0.93, green: 0.35, blue: 0.22) }
