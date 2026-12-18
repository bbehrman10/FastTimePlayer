import AVFoundation
import AppKit
import SwiftUI

private struct Style {
    let accent: Color
    let surface: Color
    let backdrop: Color
    let buttonText: Color
    init(_ skin: String) {
        switch skin {
        case "lagoon":
            accent = Color(red: 0.31, green: 0.8, blue: 1)
            surface = Color(red: 0.09, green: 0.17, blue: 0.26)
            backdrop = Color(red: 0.045, green: 0.10, blue: 0.18)
            buttonText = .black
        case "signal":
            accent = Color(red: 0.8, green: 1, blue: 0.31)
            surface = Color(white: 0.14)
            backdrop = Color(white: 0.085)
            buttonText = .black
        case "pocket":
            accent = Color(red: 0.81, green: 0.68, blue: 1)
            surface = Color(red: 0.17, green: 0.13, blue: 0.26)
            backdrop = Color(red: 0.1, green: 0.08, blue: 0.17)
            buttonText = Color(red: 0.12, green: 0.08, blue: 0.23)
        default:
            accent = Color(red: 1, green: 0.48, blue: 0.27)
            surface = Color(red: 0.16, green: 0.15, blue: 0.14)
            backdrop = Color(red: 0.1, green: 0.095, blue: 0.09)
            buttonText = Color(red: 0.14, green: 0.045, blue: 0.01)
        }
    }
}

private struct MovieLayer: NSViewRepresentable {
    let player: AVPlayer

    final class Surface: NSView {
        let video = AVPlayerLayer()
        override func makeBackingLayer() -> CALayer { video }
    }
    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.video.videoGravity = .resizeAspect
        view.video.player = player
        return view
    }
    func updateNSView(_ view: Surface, context: Context) { view.video.player = player }
}

private struct Tool: View {
    let symbol: String
    let hint: String
    var size: CGFloat = 15
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .medium))
                .frame(width: max(size + 9, 26), height: 28).contentShape(Rectangle())
        }.buttonStyle(.plain).help(hint).accessibilityLabel(hint)
    }
}

struct PlayerView: View {
    @ObservedObject var model: PlayerModel
    private var theme: Style { Style(model.skin) }
    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    picture
                    controls
                    TimelineView(model: model)
                }
                if model.inspector {
                    Divider()
                    Effects(model: model).frame(width: 264).background(theme.surface)
                }
            }
            if let progress = model.exportProgress {
                HStack {
                    Text("Exporting \(Int(progress*100))%")
                    ProgressView(value: progress)
                    Button("Cancel") { model.cancelExport() }
                }.padding(12).background(theme.surface)
            } else if let file = model.exported {
                HStack {
                    Label("Exported " + file.lastPathComponent, systemImage: "checkmark.circle.fill")
                        .lineLimit(1)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    Tool(symbol: "xmark", hint: "Dismiss") { model.exported = nil }
                }.padding(.horizontal, 16).frame(height: 42).background(theme.surface)
            }
        }
        .background(theme.backdrop).tint(theme.accent)
        .preferredColorScheme(.dark)
        .alert(
            "FastTime",
            isPresented: Binding(get: { model.errorText != nil }, set: { if !$0 { model.errorText = nil } })
        ) {
            Button("OK") { model.errorText = nil }
        } message: {
            Text(model.errorText ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Rectangle().fill(theme.accent.opacity(1 - Double(index) * 0.18))
                        .frame(width: 5, height: 15).skewed()
                }
            }.padding(.leading, 4)
            VStack(alignment: .leading, spacing: 3) {
                Text(model.project.files.movie.deletingPathExtension().lastPathComponent)
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                let size = model.project.size
                Text(
                    (model.hasVideo ? "\(Int(size.width)) × \(Int(size.height))  ·  " : "")
                        + model.project.files.movie.pathExtension.uppercased() + "  ·  " + stamp(model.duration)
                )
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            Spacer()
            Tool(symbol: "folder", hint: "Show original in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([model.project.files.movie])
            }
            Tool(symbol: "arrow.uturn.backward", hint: "Undo last edit") { model.undo() }
                .disabled(model.history.isEmpty)
            Button {
                model.beginExport()
            } label: {
                Label("Export copy", systemImage: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.buttonText)
                    .padding(.horizontal, 14).frame(height: 32)
                    .background(theme.accent, in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain).disabled(!model.canExport).keyboardShortcut("e", modifiers: .command)
            Tool(symbol: "sidebar.right", hint: "Toggle editing controls", size: 17) {
                model.inspector.toggle()
                model.adding = false
            }.foregroundStyle(model.inspector ? theme.accent : Color.white)
        }.padding(.horizontal, 18).frame(height: 60).background(theme.surface)
    }

    private var picture: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                Rectangle().fill(.black)
                if model.hasVideo {
                    MovieLayer(player: model.player)
                } else {
                    Image(systemName: "waveform").font(.system(size: 95, weight: .light)).foregroundStyle(
                        theme.accent)
                }
                if model.hasCamera && model.recipe.cameraEnabled && !model.adding {
                    CameraHandle(model: model)
                }
                if model.adding {
                    RoundedRectangle(cornerRadius: 1).strokeBorder(theme.accent, lineWidth: 3)
                    VStack {
                        Label("Click the detail to zoom into", systemImage: "scope")
                            .font(.system(size: 14, weight: .medium)).padding(12)
                            .background(.black.opacity(0.86), in: Capsule()).padding(.top, 14)
                        Spacer()
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(
                SpatialTapGesture().onEnded { event in
                    if model.adding {
                        let frame = AVMakeRect(
                            aspectRatio: model.project.size, insideRect: CGRect(origin: .zero, size: size))
                        if frame.contains(event.location) {
                            model.addPoint(
                                CGPoint(
                                    x: (event.location.x - frame.minX) / frame.width,
                                    y: (event.location.y - frame.minY) / frame.height))
                        }
                    } else {
                        model.playPause()
                    }
                })
        }.frame(minWidth: 345, minHeight: 195)
    }

    private var controls: some View {
        HStack(spacing: 11) {
            Tool(symbol: "gobackward.5", hint: "Back 5 seconds") { model.seek(model.time - 5) }
            Tool(symbol: model.isPlaying ? "pause.fill" : "play.fill", hint: "Play or pause", size: 19) {
                model.playPause()
            }.keyboardShortcut(.space, modifiers: [])
            Tool(symbol: "goforward.5", hint: "Forward 5 seconds") { model.seek(model.time + 5) }
            Text(stamp(model.time) + "  /  " + stamp(model.duration))
                .monospacedDigit().font(.system(size: 12, weight: .medium))
            Spacer(minLength: 4)
            Tool(
                symbol: model.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", hint: "Mute or unmute",
                size: 13
            ) {
                model.setVolume(model.volume == 0 ? 1 : 0)
            }
            Slider(value: Binding(get: { model.volume }, set: { model.setVolume($0) }), in: 0...1)
                .frame(width: 65).accessibilityLabel("Volume")
            Menu {
                ForEach([0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3] as [Float], id: \.self) { rate in
                    Button(String(format: "%g×", rate)) { model.setSpeed(rate) }
                }
            } label: {
                Text(String(format: "%g×", model.speed))
            }
            .frame(width: 63).help("Playback speed")
            Tool(symbol: "arrow.up.left.and.arrow.down.right", hint: "Toggle full screen") {
                model.window?.toggleFullScreen(nil)
            }
        }.padding(.horizontal, 17).frame(height: 54)
    }
}

private struct CameraHandle: View {
    @ObservedObject var model: PlayerModel
    @State private var preview: EditRecipe?
    @State private var hovered = false

    var body: some View {
        GeometryReader { proxy in
            let bounds = AVMakeRect(
                aspectRatio: model.project.size, insideRect: CGRect(origin: .zero, size: proxy.size))
            let start = model.recipe.bubble(in: bounds)
            let live = (preview ?? model.recipe).bubble(in: bounds)
            ZStack {
                Circle().fill(Color.black.opacity(0.001))
                    .frame(width: start.width, height: start.height)
                    .overlay {
                        if hovered && preview == nil {
                            Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                                .font(.headline).padding(11).background(.black.opacity(0.58), in: Circle())
                        }
                    }
                    .contentShape(Circle())
                    .position(x: start.midX, y: start.midY)
                    .onHover { hovered = $0 }
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 3).onChanged { drag in
                            if preview == nil { model.pause() }
                            var next = model.recipe
                            next.cameraPosition = .custom
                            next.customCenter = CGPoint(
                                x: (start.midX - bounds.minX + drag.translation.width) / bounds.width,
                                y: (start.midY - bounds.minY + drag.translation.height) / bounds.height)
                            let clamped = next.bubble(in: bounds)
                            next.customCenter = CGPoint(
                                x: (clamped.midX - bounds.minX) / bounds.width,
                                y: (clamped.midY - bounds.minY) / bounds.height)
                            preview = next
                        }.onEnded { _ in
                            if let preview { model.update(preview) }
                            preview = nil
                        }
                    )
                    .help("Drag the webcam bubble to move it")
                if preview != nil {
                    Circle().fill(.black.opacity(0.36)).overlay(Circle().stroke(.white, lineWidth: 2))
                        .frame(width: live.width, height: live.height)
                        .position(x: live.midX, y: live.midY).allowsHitTesting(false)
                }
            }
        }
    }
}

extension View {
    fileprivate func skewed() -> some View {
        transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.35, d: 1, tx: 2.625, ty: 0))
    }
}

private struct TimelineView: View {
    @ObservedObject var model: PlayerModel
    private var tint: Color { Style(model.skin).accent }
    @State private var dragging: Edge?
    private enum Edge { case start, end, playhead }
    private var handle: some View {
        RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: 8, height: 49)
            .overlay(Capsule().fill(.black.opacity(0.5)).frame(width: 2, height: 15))
    }
    private func drawWave(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let data = model.waveform
        var path = Path()
        let width = max(1, Int(size.width))
        for i in stride(from: 0, to: width, by: 3) {
            let idx = i * data.count / width
            let v: CGFloat = idx < data.count ? data[idx] : 0
            let height: CGFloat = max(2, v * (size.height - 14))
            let rect = CGRect(x: CGFloat(i), y: (size.height - height) / 2, width: 2, height: height)
            path.addRect(rect)
        }
        ctx.fill(path, with: .color(tint.opacity(0.65)))
        guard model.recipe.zoomEnabled else { return }
        for item in model.recipe.points {
            let x = size.width * (item.time / model.duration)
            let chosen = item.id == model.selected
            let mark = Path(ellipseIn: CGRect(x: x - 4, y: 3, width: 8, height: 8))
            ctx.fill(mark, with: .color(chosen ? .white : tint))
        }
    }
    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                let left = width * model.recipe.trimStart / model.duration
                let right = width * model.out / model.duration
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 7).fill(tint.opacity(0.11))
                    Canvas(renderer: drawWave).allowsHitTesting(false)
                    Rectangle().fill(Color.black.opacity(0.5)).frame(width: max(0, left))
                    Rectangle().fill(Color.black.opacity(0.5)).frame(width: max(0, width - right)).offset(x: right)
                    RoundedRectangle(cornerRadius: 5).strokeBorder(tint.opacity(0.9), lineWidth: 1.5)
                        .frame(width: max(1, right - left)).offset(x: left)
                    handle.offset(x: left - 4)
                    handle.offset(x: right - 4)
                    Rectangle().fill(.white).frame(width: 2).shadow(radius: 2)
                        .offset(x: width * model.time / model.duration - 1)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { event in
                        if dragging == nil {
                            let start = event.startLocation.x
                            if abs(start - left) < 8 {
                                dragging = .start
                            } else if abs(start - right) < 8 {
                                dragging = .end
                            } else {
                                dragging = .playhead
                            }
                            model.pause()
                            model.adding = false
                        }
                        let target = min(1, max(0, event.location.x / width)) * model.duration
                        switch dragging {
                        case .start:
                            model.trim(start: target, end: nil, combine: true)
                            model.seek(model.recipe.trimStart)
                        case .end:
                            model.trim(start: nil, end: target, combine: true)
                            model.seek(max(0, model.out - 0.034))
                        default: model.seek(target)
                        }
                    }.onEnded { event in
                        if dragging == .playhead, abs(event.translation.width) < 3, event.location.y < 17 {
                            let t = event.location.x / width * model.duration
                            if let p = model.recipe.points.min(by: { abs($0.time - t) < abs($1.time - t) }),
                                abs(p.time - t) < 8 / width * model.duration
                            {
                                model.select(p)
                            }
                        }
                        dragging = nil
                    }
                )
                .help("Drag either end to trim. Drag inside to scrub. Click a dot to select its zoom.")
            }.frame(height: 49)
            HStack(spacing: 9) {
                Text(stamp(model.recipe.trimStart, precise: true))
                Button("Set in") { model.trim(start: model.time, end: nil) }
                Button("Set out") { model.trim(start: nil, end: model.time) }
                Text(stamp(model.out, precise: true))
                Spacer()
                if model.hasTrim {
                    Text("Keep " + stamp(model.out - model.recipe.trimStart, precise: true))
                    Button("Reset trim") { model.trim(start: 0, end: model.duration) }
                } else {
                    Text("Drag the ends to trim").foregroundStyle(.secondary)
                }
            }.controlSize(.small).font(.system(size: 11, weight: .medium)).monospacedDigit()
        }.padding(.horizontal, 20).padding(.bottom, 14)
    }
}

private struct Effects: View {
    @ObservedObject var model: PlayerModel
    @FocusState private var focusedSlider: String?
    private var tint: Color { Style(model.skin).accent }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let levels = model.recipe.audio, !model.project.audioTracks.isEmpty {
                    audio(levels)
                    Divider()
                }
                if model.hasCamera {
                    camera
                    Divider()
                }
                if model.hasVideo {
                    zoom
                } else {
                    Label("Audio file", systemImage: "music.note").font(.headline)
                    Text("Use the trim handles to choose the part to export as M4A.").foregroundStyle(.secondary)
                }
            }.padding(.horizontal, 17).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(size: 13)).scrollBounceBehavior(.basedOnSize)
    }

    private func audio(_ levels: RecordedLevels) -> some View {
        VStack(spacing: 9) {
            HStack {
                Label("Audio mix", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Button("Reset") {
                    var next = model.recipe
                    next.audio = RecordedLevels()
                    model.update(next, repaint: false)
                }.controlSize(.small).disabled(levels == RecordedLevels())
            }
            adjustment(
                "System audio", text: "\(Int((100*levels.system).rounded()))%",
                value: model.recordedVolume(\.system), range: 0...1, step: 0.01)
            adjustment(
                "Microphone", text: "\(Int((100*levels.mic).rounded()))%",
                value: model.recordedVolume(\.mic), range: 0...1, step: 0.01)
        }.help("100% keeps the recorded level. Export a copy to apply this mix.")
    }

    private var camera: some View {
        VStack(spacing: 10) {
            HStack {
                Label("Webcam", systemImage: "video.fill").font(.headline)
                Spacer()
                Toggle("Show webcam", isOn: model.binding(\.cameraEnabled)).labelsHidden().toggleStyle(.switch)
                    .controlSize(.small)
            }
            if model.recipe.cameraEnabled {
                HStack {
                    Text("Position")
                    Spacer()
                    Picker("Position", selection: model.binding(\.cameraPosition)) {
                        ForEach(
                            BubblePosition.allCases.filter { $0 != .custom || model.recipe.customCenter != nil },
                            id: \.self
                        ) { p in Text(p.rawValue).tag(p) }
                    }.labelsHidden().frame(width: 133)
                }
                adjustment(
                    "Size", text: "\(Int((100*model.recipe.cameraSize).rounded()))%",
                    value: model.binding(\.cameraSize, combine: true), range: 0.10...0.45, step: 0.01)
                HStack {
                    Toggle("Mirror", isOn: model.binding(\.mirrorCamera))
                    Spacer()
                    Button("Show file") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.project.files.camera])
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private func adjustment(
        _ title: String, text: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double
    ) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(text).foregroundStyle(tint).monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title).accessibilityValue(text).controlSize(.small)
                .focused($focusedSlider, equals: title)
                .overlay {
                    // Keep the native slider's gestures, keys and VoiceOver.
                    // Use the same round handle and level fill as the recorder.
                    GeometryReader { proxy in
                        let fraction =
                            (value.wrappedValue - range.lowerBound) / (range.upperBound - range.lowerBound)
                        let x = 7 + max(0, proxy.size.width - 14) * fraction
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Style(model.skin).surface)
                            Capsule().fill(.white.opacity(0.16)).frame(height: 5)
                            Capsule().fill(tint).frame(width: x, height: 5)
                            Circle().fill(.white.gradient).frame(width: 14, height: 14)
                                .shadow(color: .black.opacity(0.4), radius: 1.5, y: 1).offset(x: x - 7)
                        }
                    }
                    .overlay {
                        if focusedSlider == title {
                            RoundedRectangle(cornerRadius: 5).stroke(tint, lineWidth: 2).padding(-2)
                        }
                    }
                    .accessibilityHidden(true).allowsHitTesting(false)
                }
        }
    }

    private var zoom: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Click zoom", systemImage: "plus.magnifyingglass").font(.headline)
                Spacer()
                Toggle("Enable zoom", isOn: model.binding(\.zoomEnabled)).labelsHidden().toggleStyle(.switch)
                    .controlSize(.small)
            }
            if model.recipe.zoomEnabled {
                adjustment(
                    "Zoom", text: String(format: "%.2f×", model.recipe.magnification),
                    value: model.binding(\.magnification, combine: true), range: 1.1...3, step: 0.05)
                adjustment(
                    "Hold", text: String(format: "%.1f s", model.recipe.hold),
                    value: model.binding(\.hold, combine: true), range: 0.4...4.0, step: 0.1)
                Toggle("Show click ripple", isOn: model.binding(\.showRing))
                Divider()
                HStack {
                    Text("Zoom points").fontWeight(.semibold)
                    Text("\(model.recipe.points.count)").foregroundStyle(.secondary)
                    Spacer()
                    Tool(symbol: "minus.circle", hint: "Remove selected zoom") { model.removeSelected() }
                        .disabled(model.selected == nil)
                    Tool(
                        symbol: model.adding ? "xmark.circle" : "plus.circle.fill",
                        hint: model.adding ? "Cancel" : "Add zoom at the playhead", size: 17
                    ) {
                        model.pause()
                        model.adding.toggle()
                    }.foregroundStyle(tint)
                }
                if model.recipe.points.isEmpty {
                    Text("Pause at a detail, press +, then click it in the video.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    LazyVStack(spacing: 3) {
                        ForEach(model.recipe.points) { point in
                            Button {
                                model.select(point)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: point.manual ? "scope" : "cursorarrow.click")
                                        .frame(width: 16).foregroundStyle(tint)
                                    Text(stamp(point.time, precise: true)).monospacedDigit()
                                    Spacer()
                                    Text(point.manual ? "Manual" : "Click").foregroundStyle(.secondary)
                                }.padding(.horizontal, 9).frame(height: 28)
                                    .background(
                                        model.selected == point.id
                                            ? tint.opacity(0.24) : Color.white.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain).help("Jump to zoom at " + stamp(point.time, precise: true))
                        }
                    }
                }
            }
        }
    }
}
