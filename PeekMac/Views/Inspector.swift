import SwiftUI

enum ToolPanel: String, CaseIterable, Identifiable {
    case colorManagement = "Color Management"
    case luts = "LUTs"
    case balance = "Balance"
    case light = "Light"
    case hdrGrade = "HDR Grade"
    case colorWheels = "Color Wheels"
    case toneWheels = "Tone Wheels"
    case curves = "Curves"
    case hsl = "HSL Color Mixer"
    case details = "Details"
    case filmLook = "Film Look"
    case filmEffects = "Film Effects"
    case presets = "Presets"
    var id: String { rawValue }
}

struct PanelHeader: View {
    let title: String
    var onReset: () -> Void
    var body: some View {
        HStack {
            Text(title).font(.headline).foregroundStyle(.white)
            Spacer()
            Button(action: onReset) { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.plain).foregroundStyle(.gray)
            Image(systemName: "info.circle").foregroundStyle(.gray)
        }
    }
}

struct InspectorView: View {
    @EnvironmentObject var state: AppState
    @Binding var panel: ToolPanel
    @State private var curveChannel = 0
    @State private var hslIndex = 0
    @State private var lutCategory = "All"
    @State private var presetName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                switch panel {
                case .colorManagement: colorManagement
                case .luts: lutPanel
                case .balance: balance
                case .light: light
                case .hdrGrade: hdrGrade
                case .colorWheels: colorWheels
                case .toneWheels: toneWheels
                case .curves: curves
                case .hsl: hslMixer
                case .details: details
                case .filmLook: filmLook
                case .filmEffects: filmEffects
                case .presets: presets
                }
            }
            .padding(14)
        }
    }

    // MARK: Panels

    private var colorManagement: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(title: "Color Management") {}
            HStack {
                Text("Input Transform").foregroundStyle(.white)
                Spacer()
                Menu("Apply CST") {
                    ForEach(state.lutItems.filter { $0.category == "CST" }) { item in
                        Button(item.name) { state.selectedLUTID = item.id }
                    }
                }
            }
            Text("Sony S-Log3 / Apple Log / generic Log → Rec.709 transforms are in the LUTs panel under CST. Apply one, then grade on top.")
                .font(.caption).foregroundStyle(.gray)
            HStack {
                VStack(alignment: .leading) {
                    Text("Color Space").font(.caption).foregroundStyle(.gray)
                    Text("Rec.709").foregroundStyle(.white)
                }
                Spacer()
                VStack(alignment: .leading) {
                    Text("Gamma").font(.caption).foregroundStyle(.gray)
                    Text("Rec.709").foregroundStyle(.white)
                }
                Spacer()
            }
        }
    }

    private var lutPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("LUTs").font(.headline).foregroundStyle(.white)
                Spacer()
                Menu(lutCategory) {
                    ForEach(["All", "Creative", "Film", "CST", "User LUTs", "Favorite LUTs"], id: \.self) { c in
                        Button(c) { lutCategory = c }
                    }
                }
                Button { state.importLUTsPanel() } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.white)
            }
            SliderRow(label: "Intensity", value: Binding(
                get: { state.settings.lutIntensity * 100 },
                set: { state.settings.lutIntensity = $0 / 100 }), range: 0...100)
            let items = state.lutItems.filter {
                lutCategory == "All" || $0.category == lutCategory ||
                (lutCategory == "Favorite LUTs" && $0.isFavorite)
            }
            if items.isEmpty {
                Text("Nothing here...yet 👀\nImported LUTs will appear here")
                    .foregroundStyle(.gray).font(.callout)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            if let thumb = state.lutThumbnail(for: item) {
                                Image(nsImage: thumb).resizable().aspectRatio(16/9, contentMode: .fill)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            Button { state.toggleFavorite(item) } label: {
                                Image(systemName: item.isFavorite ? "star.fill" : "star")
                                    .foregroundStyle(item.isFavorite ? .yellow : .white)
                                    .shadow(radius: 2)
                            }.buttonStyle(.plain).padding(4)
                        }
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(state.selectedLUTID == item.id ? Color(red: 0.04, green: 0.52, blue: 1) : .clear, lineWidth: 2))
                        .onTapGesture {
                            state.selectedLUTID = state.selectedLUTID == item.id ? nil : item.id
                        }
                        .contextMenu {
                            if item.fileURL != nil {
                                Button("Delete LUT", role: .destructive) { state.deleteLUT(item) }
                            }
                        }
                        Text(item.name).font(.caption2).foregroundStyle(.gray).lineLimit(1)
                    }
                }
            }
            Text("Import .cube or HaldCLUT image LUTs with the + button. Tap a LUT to apply, tap again to remove.")
                .font(.caption2).foregroundStyle(.gray)
        }
    }

    private var balance: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Balance") {
                state.settings.temperature = 0; state.settings.tint = 0
            }
            SliderRow(label: "Temperature", value: $state.settings.temperature)
            SliderRow(label: "Tint", value: $state.settings.tint)
        }
    }

    private var light: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Light") { state.settings.resetAdjustments() }
            SliderRow(label: "Exposure", value: Binding(
                get: { state.settings.exposure * 100 },
                set: { state.settings.exposure = $0 / 100 }), range: -300...300)
            SliderRow(label: "Contrast", value: $state.settings.contrast)
            SliderRow(label: "Pivot", value: $state.settings.pivot, range: 0...1, format: "%.3f")
            SliderRow(label: "Film Contrast", value: $state.settings.filmContrast)
            SliderRow(label: "Shadow Toe", value: $state.settings.shadowToe)
            SliderRow(label: "Highlights", value: $state.settings.highlights)
            SliderRow(label: "Shadows", value: $state.settings.shadows)
            SliderRow(label: "Blacks", value: $state.settings.blacks)
            SliderRow(label: "Whites", value: $state.settings.whites)
            SliderRow(label: "Saturation", value: $state.settings.saturation)
            SliderRow(label: "Hue", value: $state.settings.hueShift, range: 0...100)
            SliderRow(label: "Vibrance", value: $state.settings.vibrance)
            SliderRow(label: "Fade", value: $state.settings.fade, range: 0...100)
        }
    }

    private var hdrGrade: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "HDR Grade") { state.settings.resetWheels() }
            Text("Global · Black · Dark · Shadow · Light · Highlight · Specular")
                .font(.caption).foregroundStyle(.gray)
            HStack(spacing: 16) {
                ColorWheelPad(title: "Lift", wheel: $state.settings.lift)
                ColorWheelPad(title: "Gain", wheel: $state.settings.gain)
            }
            SliderRow(label: "Exposure", value: Binding(
                get: { state.settings.exposure }, set: { state.settings.exposure = $0 }),
                range: -3...3, format: "%.2f")
            SliderRow(label: "Saturation", value: Binding(
                get: { 1 + state.settings.saturation / 100 },
                set: { state.settings.saturation = ($0 - 1) * 100 }),
                range: 0...2, format: "%.2f")
        }
    }

    private var colorWheels: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Color Wheels") { state.settings.resetWheels() }
            HStack(spacing: 12) {
                ColorWheelPad(title: "Lift", wheel: $state.settings.lift)
                ColorWheelPad(title: "Gamma", wheel: $state.settings.gamma)
                ColorWheelPad(title: "Gain", wheel: $state.settings.gain)
                ColorWheelPad(title: "Offset", wheel: $state.settings.offset)
            }
        }
    }

    private var toneWheels: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Tone Wheels") { state.settings.resetWheels() }
            HStack(spacing: 16) {
                ColorWheelPad(title: "Shadow", wheel: $state.settings.lift)
                ColorWheelPad(title: "Midtone", wheel: $state.settings.gamma)
                ColorWheelPad(title: "Highlight", wheel: $state.settings.gain)
            }
            Text("Low Range 0.333 · High Range 0.550").font(.caption).foregroundStyle(.gray)
        }
    }

    private var curves: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Curves") { state.settings.resetCurves() }
            Picker("", selection: $curveChannel) {
                Text("Master").tag(0); Text("Red").tag(1); Text("Green").tag(2); Text("Blue").tag(3)
            }.pickerStyle(.segmented)
            switch curveChannel {
            case 1: CurveEditor(points: $state.settings.curveRed, color: .red)
            case 2: CurveEditor(points: $state.settings.curveGreen, color: .green)
            case 3: CurveEditor(points: $state.settings.curveBlue, color: .blue)
            default: CurveEditor(points: $state.settings.curveMaster, color: .white)
            }
            Text("Drag points. Double-click a slider elsewhere to reset it.")
                .font(.caption2).foregroundStyle(.gray)
        }
    }

    private var hslMixer: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "HSL Color Mixer") { state.settings.resetHSL() }
            HStack(spacing: 6) {
                ForEach(Array(state.settings.hslBands.enumerated()), id: \.offset) { idx, band in
                    RoundedRectangle(cornerRadius: 4).fill(band.color)
                        .frame(width: 26, height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 4)
                            .stroke(hslIndex == idx ? Color.white : .clear, lineWidth: 2))
                        .onTapGesture { hslIndex = idx }
                }
            }
            if state.settings.hslBands.indices.contains(hslIndex) {
                Text(state.settings.hslBands[hslIndex].name).foregroundStyle(.white).font(.callout)
                SliderRow(label: "Hue", value: $state.settings.hslBands[hslIndex].hue)
                SliderRow(label: "Saturation", value: $state.settings.hslBands[hslIndex].saturation)
                SliderRow(label: "Luminance", value: $state.settings.hslBands[hslIndex].luminance)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Details") {
                state.settings.clarity = 0; state.settings.sharpness = 0; state.settings.dehaze = 0
            }
            SliderRow(label: "Clarity", value: $state.settings.clarity)
            SliderRow(label: "Sharpness", value: $state.settings.sharpness)
            SliderRow(label: "Dehaze", value: $state.settings.dehaze)
            SliderRow(label: "Fade", value: $state.settings.fade, range: 0...100)
        }
    }

    private var filmLook: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Film Look") { state.settings.filmBlend = 0 }
            SliderRow(label: "Blend", value: $state.settings.filmBlend, range: 0...100)
            HStack {
                Text("Stock").foregroundStyle(.gray).font(.caption)
                Picker("", selection: $state.settings.filmStock) {
                    Text("500T").tag("500T"); Text("250D").tag("250D")
                }.pickerStyle(.segmented).frame(width: 160)
                Text("Format 35mm · Print Stock Kodak 2383 D65")
                    .font(.caption).foregroundStyle(.gray)
            }
            Text("Texture controls are in Film Effects (Grain, Halation).")
                .font(.caption2).foregroundStyle(.gray)
        }
    }

    private var filmEffects: some View {
        VStack(alignment: .leading, spacing: 8) {
            PanelHeader(title: "Film Effects") { state.settings.resetFilm() }
            SliderRow(label: "Grain", value: $state.settings.grain, range: 0...100)
            SliderRow(label: "Grain Size", value: $state.settings.grainSize, range: 0.5...3, format: "%.2f")
            SliderRow(label: "Halation", value: $state.settings.halation, range: 0...100)
            SliderRow(label: "Bloom", value: $state.settings.bloom, range: 0...100)
            SliderRow(label: "Vignette", value: $state.settings.vignette)
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelHeader(title: "My Presets") {}
            HStack {
                TextField("Preset name", text: $presetName).textFieldStyle(.roundedBorder)
                Button("Save Preset") {
                    state.savePreset(name: presetName.isEmpty ? "My Preset" : presetName)
                    presetName = ""
                }
            }
            ForEach(state.presets, id: \.name) { preset in
                HStack {
                    Text(preset.name).foregroundStyle(.white)
                    Spacer()
                    Button("Apply") { state.applyPreset(preset) }
                    Button(role: .destructive) { state.deletePreset(preset) } label: {
                        Image(systemName: "trash")
                    }.buttonStyle(.plain).foregroundStyle(.red)
                }
            }
            if state.presets.isEmpty {
                Text("Save your current grade as a preset to reuse it.")
                    .font(.caption).foregroundStyle(.gray)
            }
        }
    }
}
