import Foundation
import CoreImage
import AppKit

/// Grade pipeline: all color math (adjustments, LUT, wheels, curves, HSL)
/// is baked into a generated 3D cube applied with CIColorCube; spatial
/// effects (grain, halation, bloom, vignette) run as CIFilter chain after.
enum GradeEngine {
    static let context = CIContext(options: [.cacheIntermediates: false])

    // MARK: - Cube generation

    static func makeCube(settings: GradeSettings, lut: CubeLUT?, size: Int = 33) -> CubeLUT {
        var cube = CubeLUT.identity(size: size)
        var i = 0
        while i < cube.data.count {
            var r = Double(cube.data[i]), g = Double(cube.data[i+1]), b = Double(cube.data[i+2])
            (r, g, b) = applyColorMath(r: r, g: g, b: b, settings: settings, lut: lut)
            cube.data[i] = Float(clamp(r)); cube.data[i+1] = Float(clamp(g)); cube.data[i+2] = Float(clamp(b))
            i += 4
        }
        return cube
    }

    static func clamp(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0 }
    static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126*r + 0.7152*g + 0.0722*b }

    static func applyColorMath(r inR: Double, g inG: Double, b inB: Double,
                               settings s: GradeSettings, lut: CubeLUT?) -> (Double, Double, Double) {
        var r = inR, g = inG, b = inB

        // White balance (temperature / tint)
        let temp = s.temperature / 100, tint = s.tint / 100
        r *= 1 + temp * 0.18
        b *= 1 - temp * 0.18
        g *= 1 - tint * 0.12
        r *= 1 + tint * 0.05
        b *= 1 + tint * 0.05

        // Exposure
        let ev = pow(2.0, s.exposure)
        r *= ev; g *= ev; b *= ev

        // LUT (intensity blend)
        if let lut, s.lutIntensity > 0 {
            let (lr, lg, lb) = lut.sample(r: clamp(r), g: clamp(g), b: clamp(b))
            let t = s.lutIntensity
            r = r + (lr - r) * t; g = g + (lg - g) * t; b = b + (lb - b) * t
        }

        // Lift / Gamma / Gain / Offset wheels
        (r, g, b) = applyWheel(r, g, b, wheel: s.lift, mode: .lift)
        (r, g, b) = applyWheel(r, g, b, wheel: s.gamma, mode: .gamma)
        (r, g, b) = applyWheel(r, g, b, wheel: s.gain, mode: .gain)
        (r, g, b) = applyWheel(r, g, b, wheel: s.offset, mode: .offset)

        // Contrast
        let cAmt = 1 + s.contrast / 100 + s.filmContrast / 200
        let pv = s.pivot
        r = (r - pv) * cAmt + pv; g = (g - pv) * cAmt + pv; b = (b - pv) * cAmt + pv
        if s.shadowToe != 0 {
            func toe(_ v: Double) -> Double { v + (s.shadowToe/100) * 0.15 * pow(1-clamp(v), 3) }
            r = toe(r); g = toe(g); b = toe(b)
        }
        if s.filmBlend > 0 {
            // Film Look approximation: warm print-stock curve blended in.
            let t = s.filmBlend / 100
            func film(_ v: Double, _ warm: Double) -> Double {
                let x = clamp(v); let sc = x*x*(3-2*x)
                return v + ((x + (sc-x)*0.45) * warm - v) * t
            }
            r = film(r, 1.05); g = film(g, 1.0); b = film(b, 0.93)
        }

        // Highlights / shadows / whites / blacks / fade (per channel, luma-weighted)
        func tone(_ v: Double) -> Double {
            var v = v
            let hiW = pow(clamp(v), 2), shW = pow(1 - clamp(v), 2)
            v += (s.highlights / 100) * 0.35 * hiW * (1 - clamp(v))
            v += (s.shadows / 100) * 0.35 * shW * clamp(v + 0.15)
            v += (s.whites / 100) * 0.2 * pow(clamp(v), 4)
            v += (s.blacks / 100) * 0.15 * pow(1 - clamp(v), 3)
            v = v * (1 - s.fade / 100 * 0.35) + s.fade / 100 * 0.18
            return v
        }
        r = tone(r); g = tone(g); b = tone(b)

        // Saturation + vibrance
        let l = luma(r, g, b)
        let satAmt = 1 + s.saturation / 100
        r = l + (r - l) * satAmt; g = l + (g - l) * satAmt; b = l + (b - l) * satAmt
        if s.vibrance != 0 {
            let maxC = max(r, g, b), minC = min(r, g, b)
            let curSat = maxC - minC
            let vib = 1 + (s.vibrance / 100) * (1 - curSat)
            let l2 = luma(r, g, b)
            r = l2 + (r - l2) * vib; g = l2 + (g - l2) * vib; b = l2 + (b - l2) * vib
        }

        if s.hueShift != 50 {
            var (h, sat, lum) = rgbToHSL(clamp(r), clamp(g), clamp(b))
            h += (s.hueShift - 50) * 1.8
            h = h.truncatingRemainder(dividingBy: 360); if h < 0 { h += 360 }
            (r, g, b) = hslToRGB(h, sat, lum)
        }
        // HSL mixer
        (r, g, b) = applyHSL(r, g, b, bands: s.hslBands)

        // Curves: master then per-channel
        r = evalCurve(s.curveMaster, clamp(r)); g = evalCurve(s.curveMaster, clamp(g)); b = evalCurve(s.curveMaster, clamp(b))
        r = evalCurve(s.curveRed, clamp(r)); g = evalCurve(s.curveGreen, clamp(g)); b = evalCurve(s.curveBlue, clamp(b))

        return (r, g, b)
    }

    enum WheelMode { case lift, gamma, gain, offset }
    static func applyWheel(_ r: Double, _ g: Double, _ b: Double, wheel w: WheelValue, mode: WheelMode) -> (Double,Double,Double) {
        if w.isNeutral { return (r, g, b) }
        let c = w.rgb
        let strength = 0.25
        switch mode {
        case .lift:
            func f(_ v: Double, _ off: Double) -> Double { v + (off * strength + w.lum * 0.2) * pow(1 - clamp(v), 2) }
            return (f(r, c.r), f(g, c.g), f(b, c.b))
        case .gamma:
            func f(_ v: Double, _ off: Double) -> Double {
                let p = 1.0 / max(0.2, 1 + w.lum * 0.6 + off * strength)
                return pow(clamp(v), p)
            }
            return (f(r, c.r), f(g, c.g), f(b, c.b))
        case .gain:
            func f(_ v: Double, _ off: Double) -> Double { v * (1 + w.lum * 0.5 + off * strength) }
            return (f(r, c.r), f(g, c.g), f(b, c.b))
        case .offset:
            return (r + c.r * strength * 0.5 + w.lum * 0.1,
                    g + c.g * strength * 0.5 + w.lum * 0.1,
                    b + c.b * strength * 0.5 + w.lum * 0.1)
        }
    }

    static func evalCurve(_ points: [CurvePoint], _ x: Double) -> Double {
        let pts = points.sorted { $0.x < $1.x }
        guard pts.count >= 2, let first = pts.first, let last = pts.last else { return x }
        if x <= first.x { return first.y }
        if x >= last.x { return last.y }
        for idx in 0..<(pts.count - 1) {
            let p0 = pts[idx], p1 = pts[idx + 1]
            if x >= p0.x && x <= p1.x {
                let t = (x - p0.x) / max(p1.x - p0.x, 0.0001)
                // Smoothstep interpolation for a filmic feel.
                let st = t * t * (3 - 2 * t)
                return p0.y + (p1.y - p0.y) * st
            }
        }
        return x
    }

    static func applyHSL(_ r: Double, _ g: Double, _ b: Double, bands: [HSLBand]) -> (Double,Double,Double) {
        let active = bands.filter { $0.hue != 0 || $0.saturation != 0 || $0.luminance != 0 }
        if active.isEmpty { return (r, g, b) }
        var (h, sat, lum) = rgbToHSL(clamp(r), clamp(g), clamp(b))
        if sat < 0.01 { return (r, g, b) }
        for band in active {
            var dist = abs(h - band.centerHue)
            if dist > 180 { dist = 360 - dist }
            let weight = max(0, 1 - dist / 60)   // smooth 60° falloff
            let w = weight * weight * (3 - 2 * weight)
            h += band.hue * 0.5 * w
            sat *= 1 + (band.saturation / 100) * w
            lum += (band.luminance / 100) * 0.25 * w
        }
        h = h.truncatingRemainder(dividingBy: 360); if h < 0 { h += 360 }
        return hslToRGB(h, clamp(sat), clamp(lum))
    }

    static func rgbToHSL(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        let mx = max(r, g, b), mn = min(r, g, b)
        let lum = (mx + mn) / 2
        if mx == mn { return (0, 0, lum) }
        let d = mx - mn
        let sat = lum > 0.5 ? d / (2 - mx - mn) : d / (mx + mn)
        var h: Double
        switch mx {
        case r: h = (g - b) / d + (g < b ? 6 : 0)
        case g: h = (b - r) / d + 2
        default: h = (r - g) / d + 4
        }
        return (h * 60, sat, lum)
    }

    static func hslToRGB(_ h: Double, _ s: Double, _ l: Double) -> (Double,Double,Double) {
        if s == 0 { return (l, l, l) }
        let c = (1 - abs(2 * l - 1)) * s
        let x = c * (1 - abs((h / 60).truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let (r, g, b): (Double, Double, Double)
        switch h {
        case 0..<60: (r, g, b) = (c, x, 0)
        case 60..<120: (r, g, b) = (x, c, 0)
        case 120..<180: (r, g, b) = (0, c, x)
        case 180..<240: (r, g, b) = (0, x, c)
        case 240..<300: (r, g, b) = (x, 0, c)
        default: (r, g, b) = (c, 0, x)
        }
        return (r + m, g + m, b + m)
    }

    // MARK: - Image pipeline

    static func apply(to image: CIImage, cube: CubeLUT, settings s: GradeSettings,
                      includeSpatial: Bool = true) -> CIImage {
        var img = image
        if let f = CIFilter(name: "CIColorCubeWithColorSpace") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(cube.size, forKey: "inputCubeDimension")
            f.setValue(cube.ciData, forKey: "inputCubeData")
            f.setValue(CGColorSpaceCreateDeviceRGB(), forKey: "inputColorSpace")
            img = f.outputImage ?? img
        }
        guard includeSpatial else { return img.cropped(to: image.extent) }
        let extent = image.extent

        if s.bloom > 0, let f = CIFilter(name: "CIBloom") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(s.bloom / 100 * 12, forKey: kCIInputRadiusKey)
            f.setValue(s.bloom / 100 * 0.7, forKey: kCIInputIntensityKey)
            img = (f.outputImage ?? img).cropped(to: extent)
        }
        if s.halation > 0 {
            // Warm glow bleeding from highlights: blurred, red-tinted screen blend.
            if let blur = CIFilter(name: "CIGaussianBlur") {
                blur.setValue(img, forKey: kCIInputImageKey)
                blur.setValue(6 + s.halation / 100 * 22, forKey: kCIInputRadiusKey)
                if let blurred = blur.outputImage?.cropped(to: extent),
                   let tint = CIFilter(name: "CIColorMatrix") {
                    tint.setValue(blurred, forKey: kCIInputImageKey)
                    let a = s.halation / 100
                    tint.setValue(CIVector(x: CGFloat(0.9*a), y: 0, z: 0, w: 0), forKey: "inputRVector")
                    tint.setValue(CIVector(x: 0, y: CGFloat(0.25*a), z: 0, w: 0), forKey: "inputGVector")
                    tint.setValue(CIVector(x: 0, y: 0, z: CGFloat(0.08*a), w: 0), forKey: "inputBVector")
                    tint.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                    if let glow = tint.outputImage,
                       let screen = CIFilter(name: "CIScreenBlendMode") {
                        screen.setValue(glow, forKey: kCIInputImageKey)
                        screen.setValue(img, forKey: kCIInputBackgroundImageKey)
                        img = (screen.outputImage ?? img).cropped(to: extent)
                    }
                }
            }
        }
        if s.sharpness != 0 || s.clarity != 0, let f = CIFilter(name: "CISharpenLuminance") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(max(0, (s.sharpness + s.clarity) / 100 * 1.2), forKey: kCIInputSharpnessKey)
            img = (f.outputImage ?? img).cropped(to: extent)
        }
        if s.vignette != 0, let f = CIFilter(name: "CIVignette") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(abs(s.vignette) / 100 * 1.6, forKey: kCIInputRadiusKey)
            f.setValue(s.vignette / 100, forKey: kCIInputIntensityKey)
            img = (f.outputImage ?? img).cropped(to: extent)
        }
        if s.grain > 0 {
            if let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
                var grainImg = noise.cropped(to: extent)
                if s.grainSize > 1.05, let scale = CIFilter(name: "CILanczosScaleTransform") {
                    // Downscale noise then upscale for chunkier grain.
                    scale.setValue(grainImg, forKey: kCIInputImageKey)
                    scale.setValue(1.0 / s.grainSize, forKey: kCIInputScaleKey)
                    scale.setValue(1.0, forKey: kCIInputAspectRatioKey)
                    if let small = scale.outputImage {
                        let up = small.transformed(by: CGAffineTransform(scaleX: CGFloat(s.grainSize), y: CGFloat(s.grainSize)))
                        grainImg = up.cropped(to: extent)
                    }
                }
                if let mono = CIFilter(name: "CIColorControls") {
                    mono.setValue(grainImg, forKey: kCIInputImageKey)
                    mono.setValue(0, forKey: kCIInputSaturationKey)
                    grainImg = mono.outputImage ?? grainImg
                }
                if let blend = CIFilter(name: "CIOverlayBlendMode") {
                    // Fade grain via alpha.
                    if let fade = CIFilter(name: "CIColorMatrix") {
                        fade.setValue(grainImg, forKey: kCIInputImageKey)
                        fade.setValue(CIVector(x: 0, y: 0, z: 0, w: CGFloat(s.grain / 100 * 0.55)), forKey: "inputAVector")
                        grainImg = fade.outputImage ?? grainImg
                    }
                    blend.setValue(grainImg, forKey: kCIInputImageKey)
                    blend.setValue(img, forKey: kCIInputBackgroundImageKey)
                    img = (blend.outputImage ?? img).cropped(to: extent)
                }
            }
        }
        return img.cropped(to: extent)
    }

    static func render(_ image: CIImage, maxDimension: CGFloat? = nil) -> NSImage? {
        var img = image
        if let maxDimension, max(image.extent.width, image.extent.height) > maxDimension {
            let scale = maxDimension / max(image.extent.width, image.extent.height)
            img = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        guard let cg = context.createCGImage(img, from: img.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// RGB histogram bins (64 per channel), normalized 0...1.
    static func histogram(of image: CIImage) -> (r: [Double], g: [Double], b: [Double]) {
        let small = image.transformed(by: CGAffineTransform(
            scaleX: 128 / max(image.extent.width, 1), y: 128 / max(image.extent.height, 1)))
        guard let cg = context.createCGImage(small, from: small.extent) else {
            return ([], [], [])
        }
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = [Double](repeating: 0, count: 64), g = r, b = r
        var i = 0
        while i < pixels.count {
            r[Int(pixels[i]) / 4] += 1; g[Int(pixels[i+1]) / 4] += 1; b[Int(pixels[i+2]) / 4] += 1
            i += 4
        }
        let peak = max(r.max() ?? 1, g.max() ?? 1, b.max() ?? 1, 1)
        return (r.map { $0 / peak }, g.map { $0 / peak }, b.map { $0 / peak })
    }
}
