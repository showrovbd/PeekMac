import Foundation
import SwiftUI

struct WheelValue: Codable, Equatable {
    var x: Double = 0      // -1...1 (blue <-> yellow-ish axis)
    var y: Double = 0      // -1...1 (green <-> magenta-ish axis)
    var lum: Double = 0    // -1...1
    var isNeutral: Bool { x == 0 && y == 0 && lum == 0 }
    /// RGB offset derived from wheel position.
    var rgb: (r: Double, g: Double, b: Double) {
        // Simple opponent mapping: x pushes R vs B, y pushes G vs R+B.
        let r = x * 0.6 - y * 0.3
        let g = y * 0.6
        let b = -x * 0.6 - y * 0.3
        return (r, g, b)
    }
}

struct HSLBand: Codable, Equatable, Identifiable {
    var id: String { name }
    let name: String
    let centerHue: Double   // degrees 0...360
    let color: Color
    var hue: Double = 0         // -100...100
    var saturation: Double = 0  // -100...100
    var luminance: Double = 0   // -100...100

    enum CodingKeys: String, CodingKey { case name, centerHue, hue, saturation, luminance }
    init(name: String, centerHue: Double, color: Color) {
        self.name = name; self.centerHue = centerHue; self.color = color
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        centerHue = try c.decode(Double.self, forKey: .centerHue)
        hue = try c.decode(Double.self, forKey: .hue)
        saturation = try c.decode(Double.self, forKey: .saturation)
        luminance = try c.decode(Double.self, forKey: .luminance)
        let bandName = name
        color = HSLBand.defaultBands.first(where: { $0.name == bandName })?.color ?? .gray
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(centerHue, forKey: .centerHue)
        try c.encode(hue, forKey: .hue)
        try c.encode(saturation, forKey: .saturation)
        try c.encode(luminance, forKey: .luminance)
    }

    static var defaultBands: [HSLBand] {
        [
            HSLBand(name: "Red", centerHue: 0, color: .red),
            HSLBand(name: "Orange", centerHue: 30, color: .orange),
            HSLBand(name: "Yellow", centerHue: 60, color: .yellow),
            HSLBand(name: "Green", centerHue: 120, color: .green),
            HSLBand(name: "Aqua", centerHue: 180, color: .cyan),
            HSLBand(name: "Blue", centerHue: 240, color: .blue),
            HSLBand(name: "Purple", centerHue: 280, color: .purple),
            HSLBand(name: "Magenta", centerHue: 320, color: .pink),
        ]
    }
}

struct CurvePoint: Codable, Equatable, Identifiable {
    var id = UUID()
    var x: Double
    var y: Double
}

struct GradeSettings: Codable, Equatable {
    // LUT
    var lutIntensity: Double = 1.0        // 0...1
    // Basic adjustments (-100...100 unless noted)
    var exposure: Double = 0              // EV -3...3
    var contrast: Double = 0
    var highlights: Double = 0
    var shadows: Double = 0
    var whites: Double = 0
    var blacks: Double = 0
    var saturation: Double = 0
    var vibrance: Double = 0
    var temperature: Double = 0           // -100 cool ... 100 warm
    var tint: Double = 0                  // -100 green ... 100 magenta
    var fade: Double = 0                  // 0...100 lifted blacks
    var pivot: Double = 0.435
    var filmContrast: Double = 0
    var shadowToe: Double = 0
    var hueShift: Double = 50             // Light panel Hue, 50 = neutral
    var clarity: Double = 0
    var sharpness: Double = 0
    var dehaze: Double = 0
    var filmBlend: Double = 0             // Film Look blend 0...100
    var filmStock: String = "250D"
    // Wheels
    var lift = WheelValue()
    var gamma = WheelValue()
    var gain = WheelValue()
    var offset = WheelValue()
    // Curves (master + RGB), points sorted by x
    var curveMaster: [CurvePoint] = GradeSettings.identityCurve
    var curveRed: [CurvePoint] = GradeSettings.identityCurve
    var curveGreen: [CurvePoint] = GradeSettings.identityCurve
    var curveBlue: [CurvePoint] = GradeSettings.identityCurve
    // HSL mixer
    var hslBands: [HSLBand] = HSLBand.defaultBands
    // Film / spatial effects (0...100)
    var grain: Double = 0
    var grainSize: Double = 1.0           // 0.5...3
    var halation: Double = 0
    var bloom: Double = 0
    var vignette: Double = 0              // -100...100 (negative brightens corners)

    static var identityCurve: [CurvePoint] {
        [CurvePoint(x: 0, y: 0), CurvePoint(x: 0.25, y: 0.25),
         CurvePoint(x: 0.5, y: 0.5), CurvePoint(x: 0.75, y: 0.75),
         CurvePoint(x: 1, y: 1)]
    }

    mutating func resetAdjustments() {
        exposure = 0; contrast = 0; highlights = 0; shadows = 0
        whites = 0; blacks = 0; saturation = 0; vibrance = 0
        temperature = 0; tint = 0; fade = 0
    }
    mutating func resetWheels() { lift = .init(); gamma = .init(); gain = .init(); offset = .init() }
    mutating func resetCurves() {
        curveMaster = Self.identityCurve; curveRed = Self.identityCurve
        curveGreen = Self.identityCurve; curveBlue = Self.identityCurve
    }
    mutating func resetHSL() { hslBands = HSLBand.defaultBands }
    mutating func resetFilm() { grain = 0; halation = 0; bloom = 0; vignette = 0 }
}

struct LUTItem: Identifiable, Equatable {
    let id: String
    var name: String
    var category: String
    var fileURL: URL?          // nil for built-in procedural looks
    var builtinKey: String?     // key into BuiltinLooks
    var isFavorite: Bool = false
}

enum MediaKind { case photo, video }
