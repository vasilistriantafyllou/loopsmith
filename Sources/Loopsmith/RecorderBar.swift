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
        Picker("", selection: Binding(get: { controller.mode }, set: { controller.setMode($0) })) {
            Label("Area", systemImage: "rectangle.dashed").tag(CaptureMode.area)
            Label("Window", systemImage: "macwindow").tag(CaptureMode.window)
            Label("Screen", systemImage: "display").tag(CaptureMode.screen)
        }.pickerStyle(.segmented).labelsHidden().labelStyle(.titleAndIcon).fixedSize()
        side(\.width).help("Width to capture")
        Text("×").foregroundStyle(.secondary)
        side(\.height).help("Height to capture")
        Image(systemName: "arrow.right").foregroundStyle(.secondary)
        number(Binding(get: { Int(controller.outputSize.width) },
                       set: { if $0 != Int(controller.outputSize.width) { controller.outputWidth = max(0, $0) } }))
            .disabled(controller.region == nil).help("Width to save, in pixels")
        Text("× \(String(Int(controller.outputSize.height)))").monospacedDigit().foregroundStyle(.secondary)
        sizes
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

    private func side(_ path: WritableKeyPath<CGSize, CGFloat>) -> some View {
        number(Binding(
            get: { Int(controller.region?.size[keyPath: path] ?? 0) },
            set: { value in
                var size = controller.region?.size ?? CGSize(width: 640, height: 360)
                guard Int(size[keyPath: path]) != value, value > 0 else { return }
                size[keyPath: path] = CGFloat(value)
                controller.setAreaSize(size)
            }))
            .disabled(controller.mode != .area)
    }

    private func number(_ value: Binding<Int>) -> some View {
        TextField("", value: value, format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.center).frame(width: 54)
    }

    private var sizes: some View {
        Menu {
            Section("Area to capture") {
                ForEach([[1920, 1080], [1280, 720], [854, 480], [640, 360], [800, 600], [1080, 1080], [600, 600], [450, 800]], id: \.self) { s in
                    Button("\(String(s[0])) × \(String(s[1]))") { controller.setAreaSize(CGSize(width: s[0], height: s[1])) }
                }
            }
            Section("Save as") {
                Button("Same size") { controller.outputWidth = 0; controller.retina = false }
                Button("Full Retina resolution (larger files)") { controller.outputWidth = 0; controller.retina = true }
                ForEach([1920, 1280, 960, 640, 480], id: \.self) { w in Button("\(String(w)) wide") { controller.outputWidth = w } }
            }
        } label: { Image(systemName: "aspectratio") }.frame(width: 48).help("Common sizes")
    }
}

func clock(_ seconds: Double) -> String {
    let tenths = Int((seconds * 10).rounded())
    return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
}

extension Color { static let ember = Color(.sRGB, red: 0.93, green: 0.35, blue: 0.22) }
