import Foundation
import SwiftUI
import AVFoundation
import CoreImage
import UniformTypeIdentifiers

@MainActor
final class AppState: ObservableObject {
    @Published var settings = GradeSettings() { didSet { scheduleRefresh() } }
    @Published var mediaURL: URL?
    @Published var mediaKind: MediaKind?
    @Published var previewImage: NSImage?
    @Published var originalImage: NSImage?
    @Published var histogram: (r: [Double], g: [Double], b: [Double]) = ([], [], [])
    @Published var statusMessage: String = "Open a photo or video to start grading"
    @Published var isExporting = false
    @Published var exportProgress: Double = 0

    // LUT library
    @Published var lutItems: [LUTItem] = []
    @Published var selectedLUTID: String? { didSet { loadSelectedLUT(); scheduleRefresh() } }
    private(set) var activeLUT: CubeLUT?
    private var lutCache: [String: CubeLUT] = [:]
    private var favorites: Set<String> = []

    // Video
    let player = AVPlayer()
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    private var timeObserver: Any?
    private var videoAsset: AVURLAsset?

    private var sourceCIImage: CIImage?
    private var refreshTask: Task<Void, Never>?
    private var currentCube: CubeLUT = .identity(size: 33)

    init() {
        loadLibrary()
        loadPresets()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in self?.currentTime = t.seconds }
        }
    }

    // MARK: - Library

    private var lutDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let base = support.appendingPathComponent("PeekMac/LUTs", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    func loadLibrary() {
        favorites = Set(UserDefaults.standard.stringArray(forKey: "favoriteLUTs") ?? [])
        var items: [LUTItem] = BuiltinLooks.all.map {
            LUTItem(id: "builtin:\($0.key)", name: $0.name, category: $0.category,
                    fileURL: nil, builtinKey: $0.key, isFavorite: favorites.contains("builtin:\($0.key)"))
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: lutDirectory, includingPropertiesForKeys: nil)) ?? []
        for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let id = "file:\(f.lastPathComponent)"
            items.append(LUTItem(id: id, name: f.deletingPathExtension().lastPathComponent,
                                 category: "User LUTs", fileURL: f, builtinKey: nil,
                                 isFavorite: favorites.contains(id)))
        }
        lutItems = items
    }

    func toggleFavorite(_ item: LUTItem) {
        if favorites.contains(item.id) { favorites.remove(item.id) } else { favorites.insert(item.id) }
        UserDefaults.standard.set(Array(favorites), forKey: "favoriteLUTs")
        loadLibrary()
        loadPresets()
    }

    func importLUTs(urls: [URL]) {
        var imported = 0
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                _ = try LUTParser.load(url: url)  // validate
                let dest = lutDirectory.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: dest.path) {
                    try FileManager.default.removeItem(at: dest)
                }
                try FileManager.default.copyItem(at: url, to: dest)
                imported += 1
            } catch {
                statusMessage = "Could not import \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
        if imported > 0 { statusMessage = "Imported \(imported) LUT\(imported == 1 ? "" : "s")" }
        loadLibrary()
        loadPresets()
    }

    func deleteLUT(_ item: LUTItem) {
        guard let url = item.fileURL else { return }
        try? FileManager.default.removeItem(at: url)
        if selectedLUTID == item.id { selectedLUTID = nil }
        loadLibrary()
        loadPresets()
    }

    private func loadSelectedLUT() {
        guard let id = selectedLUTID, let item = lutItems.first(where: { $0.id == id }) else {
            activeLUT = nil; return
        }
        if let cached = lutCache[id] { activeLUT = cached; return }
        do {
            let cube: CubeLUT
            if let key = item.builtinKey {
                cube = BuiltinLooks.cube(key: key)
            } else if let url = item.fileURL {
                cube = try LUTParser.load(url: url)
            } else { activeLUT = nil; return }
            lutCache[id] = cube
            activeLUT = cube
        } catch {
            statusMessage = "LUT load failed: \(error.localizedDescription)"
            activeLUT = nil
        }
    }

    func lutThumbnail(for item: LUTItem) -> NSImage? {
        // Grade a small synthetic gradient strip through the LUT.
        let key = "thumb:\(item.id)"
        if let cached = thumbCache[key] { return cached }
        let cube: CubeLUT?
        if let k = item.builtinKey { cube = BuiltinLooks.cube(key: k, size: 17) }
        else if let url = item.fileURL { cube = try? LUTParser.load(url: url) }
        else { cube = nil }
        guard let cube else { return nil }
        let w = 96, h = 54
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let r = Double(x) / Double(w - 1)
            let g = 1 - Double(y) / Double(h - 1)
            let b = 0.35 + 0.4 * Double(x) / Double(w - 1)
            let (nr, ng, nb) = cube.sample(r: r, g: g, b: b)
            let i = (y * w + x) * 4
            pixels[i] = UInt8(GradeEngine.clamp(nr) * 255)
            pixels[i+1] = UInt8(GradeEngine.clamp(ng) * 255)
            pixels[i+2] = UInt8(GradeEngine.clamp(nb) * 255)
            pixels[i+3] = 255
        }}
        // Copy pixel data into a provider so the image never references a
        // stack/array buffer that is freed after this function returns.
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: false,
                               intent: .defaultIntent) else { return nil }
        let img = NSImage(cgImage: cg, size: NSSize(width: w, height: h))
        thumbCache[key] = img
        return img
    }
    private var thumbCache: [String: NSImage] = [:]

    // MARK: - Media

    func openMedia(url: URL) {
        let ext = url.pathExtension.lowercased()
        let videoExts = ["mov", "mp4", "m4v", "avi", "mkv"]
        mediaURL = url
        if videoExts.contains(ext) {
            mediaKind = .video
            let asset = AVURLAsset(url: url)
            videoAsset = asset
            let item = AVPlayerItem(asset: asset)
            player.replaceCurrentItem(with: item)
            Task {
                if let d = try? await asset.load(.duration) { duration = d.seconds }
                refreshVideoComposition()
                updateVideoFramePreview()
            }
            statusMessage = url.lastPathComponent
        } else {
            mediaKind = .photo
            player.pause(); isPlaying = false
            if let img = CIImage(contentsOf: url) {
                sourceCIImage = img
                originalImage = GradeEngine.render(img, maxDimension: 1600)
                statusMessage = "\(url.lastPathComponent) · \(Int(img.extent.width))×\(Int(img.extent.height))"
                scheduleRefresh(immediate: true)
            } else {
                statusMessage = "Could not open \(url.lastPathComponent)"
            }
        }
    }

    func togglePlay() {
        if isPlaying { player.pause() } else {
            if currentTime >= duration - 0.05 { player.seek(to: .zero) }
            player.play()
        }
        isPlaying.toggle()
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = seconds
        updateVideoFramePreview()
    }

    // MARK: - Refresh pipeline

    private func scheduleRefresh(immediate: Bool = false) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if !immediate { try? await Task.sleep(nanoseconds: 120_000_000) }
            guard !Task.isCancelled, let self else { return }
            self.rebuildCubeAndPreview()
        }
    }

    private func rebuildCubeAndPreview() {
        currentCube = GradeEngine.makeCube(settings: settings, lut: activeLUT)
        switch mediaKind {
        case .photo:
            guard let src = sourceCIImage else { return }
            let graded = GradeEngine.apply(to: src, cube: currentCube, settings: settings)
            previewImage = GradeEngine.render(graded, maxDimension: 1600)
            histogram = GradeEngine.histogram(of: graded)
        case .video:
            refreshVideoComposition()
            updateVideoFramePreview()
        case .none:
            break
        }
    }

    private func refreshVideoComposition() {
        guard let asset = videoAsset, let item = player.currentItem else { return }
        let cube = currentCube
        let s = settings
        let composition = AVVideoComposition(asset: asset) { request in
            let graded = GradeEngine.apply(to: request.sourceImage, cube: cube, settings: s)
            request.finish(with: graded, context: nil)
        }
        item.videoComposition = composition
    }

    private func updateVideoFramePreview() {
        guard let asset = videoAsset else { return }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        let time = CMTime(seconds: currentTime, preferredTimescale: 600)
        let cube = currentCube, s = settings
        gen.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) { [weak self] _, cg, _, _, _ in
            guard let cg else { return }
            let ci = CIImage(cgImage: cg)
            let graded = GradeEngine.apply(to: ci, cube: cube, settings: s)
            let hist = GradeEngine.histogram(of: graded)
            let orig = GradeEngine.render(ci, maxDimension: 1600)
            Task { @MainActor in
                self?.histogram = hist
                self?.originalImage = orig
            }
        }
    }

    // MARK: - Export

    func exportPhoto(to url: URL) {
        guard let src = sourceCIImage else { return }
        let cube = GradeEngine.makeCube(settings: settings, lut: activeLUT, size: 64)
        let graded = GradeEngine.apply(to: src, cube: cube, settings: settings)
        let ext = url.pathExtension.lowercased()
        let format: CIFormat = .RGBA8
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        do {
            if ext == "png" {
                try GradeEngine.context.writePNGRepresentation(of: graded, to: url, format: format, colorSpace: colorSpace)
            } else if ext == "tiff" || ext == "tif" {
                try GradeEngine.context.writeTIFFRepresentation(of: graded, to: url, format: format, colorSpace: colorSpace)
            } else {
                try GradeEngine.context.writeJPEGRepresentation(of: graded, to: url, colorSpace: colorSpace,
                                                                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.95])
            }
            statusMessage = "Exported \(url.lastPathComponent)"
        } catch {
            statusMessage = "Export failed: \(error.localizedDescription)"
        }
    }

    func exportVideo(to url: URL) {
        guard let asset = videoAsset else { return }
        let cube = GradeEngine.makeCube(settings: settings, lut: activeLUT, size: 64)
        let s = settings
        let composition = AVVideoComposition(asset: asset) { request in
            let graded = GradeEngine.apply(to: request.sourceImage, cube: cube, settings: s)
            request.finish(with: graded, context: nil)
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            statusMessage = "Export not available for this video"; return
        }
        session.videoComposition = composition
        session.outputURL = url
        session.outputFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
        session.shouldOptimizeForNetworkUse = true
        isExporting = true; exportProgress = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] t in
            Task { @MainActor in
                self?.exportProgress = Double(session.progress)
                if session.status != .exporting && session.status != .waiting { t.invalidate() }
            }
        }
        session.exportAsynchronously { [weak self] in
            timer.invalidate()
            Task { @MainActor in
                self?.isExporting = false
                if session.status == .completed {
                    self?.statusMessage = "Exported \(url.lastPathComponent)"
                } else {
                    self?.statusMessage = "Video export failed: \(session.error?.localizedDescription ?? "unknown")"
                }
            }
        }
    }

    func exportCube(to url: URL, size: Int) {
        let cube = GradeEngine.makeCube(settings: settings, lut: activeLUT, size: size)
        let title = url.deletingPathExtension().lastPathComponent
        do {
            try cube.cubeText(title: title).write(to: url, atomically: true, encoding: .utf8)
            statusMessage = "Exported LUT \(url.lastPathComponent) (grain/halation/bloom/vignette excluded)"
        } catch {
            statusMessage = "LUT export failed: \(error.localizedDescription)"
        }
    }

    // MARK: - Presets & panels
    struct Preset: Codable { var name: String; var settings: GradeSettings; var lutID: String? }
    @Published var presets: [Preset] = [] {
        didSet {
            if let data = try? JSONEncoder().encode(presets) {
                UserDefaults.standard.set(data, forKey: "peekmac.presets")
            }
        }
    }
    func loadPresets() {
        if let data = UserDefaults.standard.data(forKey: "peekmac.presets"),
           let decoded = try? JSONDecoder().decode([Preset].self, from: data) {
            presets = decoded
        }
    }
    func savePreset(name: String) {
        presets.removeAll { $0.name == name }
        presets.append(Preset(name: name, settings: settings, lutID: selectedLUTID))
        statusMessage = "Saved preset \(name)"
    }
    func applyPreset(_ preset: Preset) {
        settings = preset.settings
        selectedLUTID = preset.lutID
    }
    func deletePreset(_ preset: Preset) { presets.removeAll { $0.name == preset.name } }

    func importLUTsPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data, .png, .jpeg, .tiff]
        panel.message = "Choose .cube or HaldCLUT image LUTs"
        if panel.runModal() == .OK { importLUTs(urls: panel.urls) }
    }

    func openMediaPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.image, .movie, .video, .quickTimeMovie, .mpeg4Movie]
        if panel.runModal() == .OK, let url = panel.url { openMedia(url: url) }
    }

    func resetAll() {
        settings = GradeSettings()
        selectedLUTID = nil
    }
}
