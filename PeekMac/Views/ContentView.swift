import SwiftUI
import AVKit
import UniformTypeIdentifiers

let peekBlue = Color(red: 0.04, green: 0.52, blue: 1.0)
let peekPanel = Color(red: 0.10, green: 0.10, blue: 0.11)

struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var panel: ToolPanel = .luts
    @State private var wipe: Double = 1.0     // 1 = full graded, drag to reveal original
    @State private var showOriginal = false
    @State private var cubeSize = 33

    var body: some View {
        VStack(spacing: 0) {
            topBar
            preview
            if state.mediaKind == .video { transport }
            toolPills
            InspectorView(panel: $panel)
                .frame(height: 300)
                .background(peekPanel)
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 10)
            statusBar
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .frame(minWidth: 980, minHeight: 760)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { Task { @MainActor in state.openMedia(url: url) } }
            }
            return true
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { state.openMediaPanel() } label: {
                Label("Add Media", systemImage: "plus.circle.fill")
            }
            Button { state.resetAll() } label: {
                Image(systemName: "arrow.counterclockwise")
            }.help("Reset grade")
            Spacer()
            Text("Grade").font(.headline).foregroundStyle(.white)
            Spacer()
            Menu {
                Button("Export Photo (JPEG)") { exportPhoto(ext: "jpg") }
                Button("Export Photo (PNG)") { exportPhoto(ext: "png") }
                Button("Export Photo (TIFF)") { exportPhoto(ext: "tiff") }
                Divider()
                Button("Export Video (MP4)") { exportVideo(ext: "mp4") }
                Button("Export Video (MOV)") { exportVideo(ext: "mov") }
                Divider()
                Picker("Cube LUT Size", selection: $cubeSize) {
                    Text("Cube 33").tag(33); Text("Cube 64").tag(64); Text("Cube 65").tag(65)
                }
                Button("Export Filters As LUT (.cube)") { exportCube() }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .foregroundStyle(.white)
    }

    private var preview: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Color.black
                if state.mediaKind == .video {
                    VideoPlayerView(player: state.player)
                        .overlay(alignment: .leading) {
                            if wipe < 1, let orig = state.originalImage {
                                Image(nsImage: orig).resizable().scaledToFit()
                                    .frame(width: geo.size.width * CGFloat(1 - wipe))
                                    .clipped()
                            }
                        }
                } else if let img = showOriginal ? state.originalImage : state.previewImage {
                    Image(nsImage: img).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .leading) {
                            if wipe < 1, let orig = state.originalImage {
                                Image(nsImage: orig).resizable().scaledToFit()
                                    .frame(width: geo.size.width * CGFloat(1 - wipe))
                                    .clipped()
                            }
                        }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "circle.hexagongrid.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(AngularGradient(
                                colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                center: .center))
                        Text("No projects yet").font(.title3.bold()).foregroundStyle(.white)
                        Text("Edits you save will show up here.").foregroundStyle(.gray)
                        Button("Add Media") { state.openMediaPanel() }
                            .buttonStyle(.borderedProminent).tint(peekBlue)
                        Text("or drag a photo / video here").font(.caption).foregroundStyle(.gray)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if state.mediaURL != nil {
                    HistogramView(r: state.histogram.r, g: state.histogram.g, b: state.histogram.b)
                        .frame(width: 150, height: 64)
                        .padding(10)
                }
            }
        }
        .frame(minHeight: 320)
        .overlay(alignment: .bottom) {
            if state.mediaURL != nil {
                HStack(spacing: 10) {
                    Text("Before").font(.caption2).foregroundStyle(.gray)
                    Slider(value: $wipe, in: 0...1)
                    Text("After").font(.caption2).foregroundStyle(.gray)
                    Button(showOriginal ? "Graded" : "Original") { showOriginal.toggle() }
                        .font(.caption)
                }
                .padding(.horizontal, 16).padding(.vertical, 4)
                .background(Color.black.opacity(0.6))
            }
        }
    }

    private var transport: some View {
        HStack(spacing: 12) {
            Button { state.togglePlay() } label: {
                Image(systemName: state.isPlaying ? "pause.fill" : "play.fill")
            }.buttonStyle(.plain).foregroundStyle(.white)
            Text(timeString(state.currentTime)).font(.caption.monospacedDigit()).foregroundStyle(.gray)
            Slider(value: Binding(get: { state.currentTime },
                                   set: { state.seek(to: $0) }),
                   in: 0...max(state.duration, 0.01))
            Text(timeString(state.duration)).font(.caption.monospacedDigit()).foregroundStyle(.gray)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private func timeString(_ s: Double) -> String {
        let total = Int(s.rounded())
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    private var toolPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ToolPanel.allCases) { p in
                    Button(p.rawValue) { panel = p }
                        .buttonStyle(.plain)
                        .font(.callout)
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(panel == p ? peekBlue : Color(white: 0.16))
                        .foregroundStyle(panel == p ? .white : Color(white: 0.75))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private var statusBar: some View {
        HStack {
            Text(state.statusMessage).font(.caption).foregroundStyle(.gray).lineLimit(1)
            Spacer()
            if state.isExporting {
                ProgressView(value: state.exportProgress).frame(width: 160)
                Text("Exporting…").font(.caption).foregroundStyle(.gray)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    // MARK: Export helpers

    private func savePanel(name: String, ext: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .data]
        return panel.runModal() == .OK ? panel.url : nil
    }
    private func exportPhoto(ext: String) {
        let base = state.mediaURL?.deletingPathExtension().lastPathComponent ?? "PeekMac"
        if let url = savePanel(name: "\(base)-graded.\(ext)", ext: ext) { state.exportPhoto(to: url) }
    }
    private func exportVideo(ext: String) {
        let base = state.mediaURL?.deletingPathExtension().lastPathComponent ?? "PeekMac"
        if let url = savePanel(name: "\(base)-graded.\(ext)", ext: ext) { state.exportVideo(to: url) }
    }
    private func exportCube() {
        if let url = savePanel(name: "PeekMac-Grade.cube", ext: "cube") {
            state.exportCube(to: url, size: cubeSize)
        }
    }
}

struct VideoPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player { nsView.player = player }
    }
}
