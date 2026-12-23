import LoopsmithCore
import SwiftUI

struct InspectorView: View {
    @ObservedObject var model: EditorModel
    @State private var delay = 100
    @State private var width = 0
    @State private var height = 0

    var body: some View {
        Form {
            switch model.tool {
            case .none: frames; timing; canvas
            case .crop: crop
            case .caption: caption
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: sync)
        .onChange(of: model.frame) { sync() }
    }

    private func sync() {
        guard let frame = model.frame, !model.isPlaying else { return }
        delay = Int((frame.delay * 1000).rounded())
        width = frame.width; height = frame.height
    }

    private var frames: some View {
        Section("Selected frames") {
            LabeledContent("Delay (ms)") {
                TextField("", value: $delay, format: .number.grouping(.never)).labelsHidden().frame(width: 70)
                    .onSubmit { model.setDelay(Double(delay) / 1000) }
            }
            pair(("Delete", "trash", model.deleteSelection), ("Duplicate", "plus.square.on.square", model.duplicateSelection))
            pair(("Trim Start", "", model.deleteBefore), ("Trim End", "", model.deleteAfter))
        }
    }

    private var timing: some View {
        Section("Whole loop") {
            LabeledContent("Speed") {
                HStack(spacing: 4) {
                    Button("½×") { model.changeSpeed(0.5) }
                    Button("1.5×") { model.changeSpeed(1.5) }
                    Button("2×") { model.changeSpeed(2) }
                }
            }
            LabeledContent("Fewer frames") {
                Menu("Limit to") {
                    ForEach([20, 15, 12, 10, 8, 5], id: \.self) { fps in Button("\(fps) fps") { model.limitRate(Double(fps)) } }
                }.fixedSize()
            }
            pair(("Reverse", "arrow.left.arrow.right", model.reverse), ("Yo-yo", "repeat", model.yoyo))
            Button { model.mergeDuplicates() } label: { Label("Merge Duplicate Frames", systemImage: "square.stack.3d.down.right").frame(maxWidth: .infinity) }
        }
    }

    private var canvas: some View {
        Section("Picture") {
            pair(("Crop", "crop", model.beginCrop), ("Add Text", "textformat", { model.tool = .caption }))
            LabeledContent("Size") {
                HStack(spacing: 4) {
                    TextField("", value: $width, format: .number.grouping(.never)).labelsHidden().frame(width: 58)
                        .onChange(of: width) { _, new in height = match(new, model.size.height / max(1, model.size.width)) }
                    Text("× \(height)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Button("Resize") { model.resize(width: width, height: height) }
                .frame(maxWidth: .infinity)
                .disabled(width == Int(model.size.width))
        }
    }

    private func match(_ value: Int, _ ratio: Double) -> Int { max(1, Int((Double(min(max(value, 0), 100_000)) * ratio).rounded())) }

    private var crop: some View {
        Section("Crop") {
            LabeledContent("Area", value: "\(Int(model.crop.width)) × \(Int(model.crop.height))")
            Text("Drag the corners or edges, or draw a new area on the picture.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { model.tool = .none }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Crop All Frames") { model.applyCrop() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.ember)
            }
        }
    }

    private var caption: some View {
        Section("Text") {
            TextField("Text", text: $model.caption.text, prompt: Text("Type something"), axis: .vertical).labelsHidden().lineLimit(2...5)
            LabeledContent("Size") { Slider(value: $model.caption.size, in: 10...max(60, model.size.height / 3)) }
            ColorPicker("Colour", selection: Binding(
                get: { Color(.sRGB, red: model.caption.red, green: model.caption.green, blue: model.caption.blue) },
                set: { color in
                    guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                    model.caption.red = c.redComponent; model.caption.green = c.greenComponent; model.caption.blue = c.blueComponent
                }), supportsOpacity: false)
            Toggle("Outline", isOn: $model.caption.outlined)
            Text("Drag on the picture to move the text.").font(.callout).foregroundStyle(.secondary)
            VStack {
                Button { model.applyCaption(toAll: false) } label: {
                    Text(model.selection.count == 1 ? "Add to This Frame" : "Add to \(model.selection.count) Selected Frames").frame(maxWidth: .infinity)
                }
                Button { model.applyCaption(toAll: true) } label: { Text("Add to All Frames").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).tint(.ember)
                Button { model.tool = .none } label: { Text("Cancel").frame(maxWidth: .infinity) }
            }
        }
    }

    private typealias Action = (title: String, icon: String, run: () -> Void)
    private func pair(_ a: Action, _ b: Action) -> some View {
        HStack {
            ForEach([a, b], id: \.title) { item in
                Button(action: item.run) {
                    Group {
                        if item.icon.isEmpty { Text(item.title) } else { Label(item.title, systemImage: item.icon) }
                    }.lineLimit(1).frame(maxWidth: .infinity)
                }
            }
        }
    }
}
