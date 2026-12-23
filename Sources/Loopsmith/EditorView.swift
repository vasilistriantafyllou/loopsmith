import LoopsmithCore
import SwiftUI

struct EditorView: View {
    @ObservedObject var model: EditorModel
    @FocusState private var focused: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if model.frames.isEmpty { welcome } else { editor }
        }
        .background(WindowFinder { model.window = $0 })
        .onAppear { model.reopenWindow = { openWindow(id: "editor") } }
        .overlay { if let work = model.work { progress(work) } }
        .sheet(isPresented: $model.showsExport) { ExportView(model: model) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            model.open(url)
            return true
        }
        .navigationTitle(model.frames.isEmpty ? "Loopsmith" : model.name)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { RecordingController.shared.toggle() } label: { Label("New Recording", systemImage: "record.circle") }
                    .help("New recording (\(HotKey.label))")
                Button { model.openPanel() } label: { Label("Open", systemImage: "folder") }.help("Open a GIF or video")
            }
            ToolbarItemGroup {
                Button { model.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(!model.canUndo)
                Button { model.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }.disabled(!model.canRedo)
                Button { model.showsExport = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(!model.canEdit).help("Export (⌘E)")
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(systemName: "infinity").font(.system(size: 64, weight: .semibold)).foregroundStyle(Color.ember)
            Text("Record a loop").font(.largeTitle.weight(.semibold))
            Text("Mark part of your screen, do the thing, then trim it into a GIF.").foregroundStyle(.secondary)
            HStack {
                Button { RecordingController.shared.toggle() } label: { Label("New Recording", systemImage: "record.circle").padding(.horizontal, 6) }
                    .buttonStyle(.borderedProminent).tint(.ember)
                Button("Open GIF or Video…") { model.openPanel() }
            }.controlSize(.large)
            Text("\(HotKey.label) starts and stops recording from any app").font(.callout).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var editor: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                PreviewView(model: model)
                Divider()
                TransportView(model: model)
                TimelineView(model: model) { focused = true }
            }
            .focusable().focusEffectDisabled().focused($focused)
            .onAppear { focused = true }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end], phases: [.down, .repeat]) { press in
                let by = switch press.key { case .leftArrow: -1; case .rightArrow: 1; case .home: -model.frames.count; default: model.frames.count }
                model.step(by, extending: press.modifiers.contains(.shift))
                return .handled
            }
            .onKeyPress(.space) { model.togglePlay(); return .handled }
            .onKeyPress(keys: [.delete, .deleteForward]) { _ in model.deleteSelection(); return .handled }
            .onKeyPress(.escape) { model.tool = .none; return .handled }
            .onKeyPress(.return) {
                guard model.tool == .crop else { return .ignored }
                model.applyCrop()
                return .handled
            }
            Divider()
            InspectorView(model: model).frame(width: 270)
        }
        .disabled(model.work != nil)
    }

    private func progress(_ work: EditorModel.Work) -> some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.25))
            VStack(spacing: 12) {
                Text(work.title)
                ProgressView(value: work.progress).frame(width: 240)
                Button("Cancel") { model.cancelWork() }
            }
            .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct WindowFinder: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    final class Probe: NSView {
        var found: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() { if let window { found?(window) } }
    }
    func makeNSView(context: Context) -> Probe { let view = Probe(); view.found = found; return view }
    func updateNSView(_ view: Probe, context: Context) {}
}

// MARK: - Preview

struct PreviewView: View {
    @ObservedObject var model: EditorModel
    @Environment(\.displayScale) private var displayScale
    @State private var drag: RectDrag?

    var body: some View {
        GeometryReader { space in
            let size = model.size
            let scale = min(1, max(0.01, (space.size.width - 40) / max(1, size.width)), max(0.01, (space.size.height - 40) / max(1, size.height)))
            let shown = CGSize(width: size.width * scale, height: size.height * scale)
            ZStack(alignment: .topLeading) {
                if let picture = model.picture {
                    Image(decorative: picture, scale: 1).resizable().interpolation(scale == 1 ? .none : .high)
                }
                if model.tool == .crop { cropOverlay(scale, shown) }
            }
            .frame(width: shown.width, height: shown.height)
            .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                switch model.tool {
                case .crop:
                    let start = CGPoint(x: value.startLocation.x / scale, y: value.startLocation.y / scale)
                    let now = CGPoint(x: value.location.x / scale, y: value.location.y / scale)
                    if drag == nil { drag = RectDrag(at: start, rect: model.crop, tolerance: 10 / scale) }
                    let r = drag!.rect(to: now, in: CGRect(origin: .zero, size: size)).integral
                    if r.width >= 2, r.height >= 2 { model.crop = r }
                case .caption:
                    model.caption.x = min(max(value.location.x / shown.width, 0), 1)
                    model.caption.y = min(max(value.location.y / shown.height, 0), 1)
                case .none: break
                }
            }.onEnded { _ in drag = nil })
            .position(x: space.size.width / 2, y: space.size.height / 2)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .clipped()
    }

    private func cropOverlay(_ scale: CGFloat, _ shown: CGSize) -> some View {
        let r = CGRect(x: model.crop.minX * scale, y: model.crop.minY * scale, width: model.crop.width * scale, height: model.crop.height * scale)
        return ZStack(alignment: .topLeading) {
            Path { p in p.addRect(CGRect(origin: .zero, size: shown)); p.addRect(r) }.fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
            Path(r).stroke(Color.ember, lineWidth: 2)
            ForEach(0..<4, id: \.self) { i in
                Circle().fill(.white).overlay(Circle().stroke(Color.ember, lineWidth: 2)).frame(width: 10, height: 10)
                    .position(x: i % 2 == 0 ? r.minX : r.maxX, y: i < 2 ? r.minY : r.maxY)
            }
        }
    }
}

// MARK: - Timeline

struct TransportView: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack(spacing: 14) {
            Button { model.step(-model.frames.count, extending: false) } label: { Image(systemName: "backward.end.fill") }.help("First frame").accessibilityLabel("First frame")
            Button { model.togglePlay() } label: { Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 20) }
                .help("Play or pause (Space)")
            Button { model.step(model.frames.count, extending: false) } label: { Image(systemName: "forward.end.fill") }.help("Last frame").accessibilityLabel("Last frame")
            Text("Frame \(model.current + 1) of \(model.frames.count)").monospacedDigit()
            if model.selection.count > 1 { Text("\(model.selection.count) selected").foregroundStyle(Color.ember) }
            Spacer()
            Text("\(Int(model.size.width)) × \(Int(model.size.height))").foregroundStyle(.secondary)
            Text(clock(FrameEdits.duration(model.frames))).monospacedDigit().foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 16).frame(height: 40)
    }
}

struct TimelineView: View {
    @ObservedObject var model: EditorModel
    let clicked: () -> Void

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(Array(model.frames.enumerated()), id: \.element.id) { i, frame in
                        ThumbnailView(frame: frame, number: i + 1, isSelected: model.selection.contains(frame.id) && !model.isPlaying,
                                      isCurrent: i == model.current)
                            .onTapGesture {
                                clicked()
                                model.click(i, modifiers: NSEvent.modifierFlags)
                            }
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            .frame(height: 112)
            .onChange(of: model.current) { _, i in
                if model.frames.indices.contains(i) { scroller.scrollTo(model.frames[i].id) }
            }
        }
    }
}

struct ThumbnailView: View {
    let frame: Frame
    let number: Int
    let isSelected: Bool
    let isCurrent: Bool
    @State private var image: CGImage?
    private static let cache = NSCache<NSURL, CGImage>()

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Color(nsColor: .underPageBackgroundColor)
                if let image { Image(decorative: image, scale: 2).resizable().scaledToFit() }
            }
            .frame(width: 96, height: 66)
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(isCurrent ? Color.ember : .primary.opacity(0.15), lineWidth: isCurrent ? 3 : 1))
            HStack {
                Text("\(number)")
                Spacer()
                Text("\(Int((frame.delay * 1000).rounded())) ms").foregroundStyle(.secondary)
            }.font(.caption2).monospacedDigit().frame(width: 90)
        }
        .padding(4)
        .background(isSelected ? Color.ember.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Frame \(number)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .task(id: frame.file) {
            if let known = Self.cache.object(forKey: frame.file as NSURL) { image = known; return }
            let frame = frame
            let made = await Task.detached(priority: .utility) { () -> CGImage? in
                let factor = min(1, 192 / Double(frame.width), 132 / Double(frame.height))
                return try? frame.bitmap().scaled(by: factor).cgImage()
            }.value
            if let made { Self.cache.setObject(made, forKey: frame.file as NSURL) }
            if !Task.isCancelled { image = made }
        }
    }
}
