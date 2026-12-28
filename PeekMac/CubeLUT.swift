import Foundation
import CoreImage
import AppKit

/// A 3D LUT: size^3 RGBA float entries, red varying fastest (CIColorCube order).
struct CubeLUT {
    let size: Int
    var data: [Float]   // size^3 * 4

    static func identity(size: Int) -> CubeLUT {
        var d = [Float](repeating: 0, count: size * size * size * 4)
        let denom = Float(size - 1)
        var i = 0
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            d[i] = Float(r) / denom; d[i+1] = Float(g) / denom; d[i+2] = Float(b) / denom; d[i+3] = 1
            i += 4
        }}}
        return CubeLUT(size: size, data: d)
    }

    func sample(r: Double, g: Double, b: Double) -> (Double, Double, Double) {
        let n = size
        guard n >= 2, data.count >= n * n * n * 4 else { return (r, g, b) }
        func axis(_ v: Double) -> (Int, Int, Double) {
            let safe = v.isFinite ? v : 0
            let x = min(max(safe, 0), 1) * Double(n - 1)
            let lo = Int(floor(x)); let hi = min(lo + 1, n - 1)
            return (lo, hi, x - Double(lo))
        }
        let (r0, r1, fr) = axis(r); let (g0, g1, fg) = axis(g); let (b0, b1, fb) = axis(b)
        func px(_ rr: Int, _ gg: Int, _ bb: Int) -> (Double, Double, Double) {
            let idx = ((bb * n + gg) * n + rr) * 4
            return (Double(data[idx]), Double(data[idx+1]), Double(data[idx+2]))
        }
        func lerp(_ a: (Double,Double,Double), _ b: (Double,Double,Double), _ t: Double) -> (Double,Double,Double) {
            (a.0 + (b.0-a.0)*t, a.1 + (b.1-a.1)*t, a.2 + (b.2-a.2)*t)
        }
        let c00 = lerp(px(r0,g0,b0), px(r1,g0,b0), fr)
        let c10 = lerp(px(r0,g1,b0), px(r1,g1,b0), fr)
        let c01 = lerp(px(r0,g0,b1), px(r1,g0,b1), fr)
        let c11 = lerp(px(r0,g1,b1), px(r1,g1,b1), fr)
        return lerp(lerp(c00, c10, fg), lerp(c01, c11, fg), fb)
    }

    var ciData: Data { data.withUnsafeBufferPointer { Data(buffer: $0) } }

    func cubeText(title: String) -> String {
        var out = "TITLE \"\(title)\"\nLUT_3D_SIZE \(size)\nDOMAIN_MIN 0.0 0.0 0.0\nDOMAIN_MAX 1.0 1.0 1.0\n"
        var i = 0
        while i < data.count {
            out += String(format: "%.6f %.6f %.6f\n", data[i], data[i+1], data[i+2])
            i += 4
        }
        return out
    }
}

enum LUTParser {
    static func parseCube(url: URL) throws -> CubeLUT {
        let text = try String(contentsOf: url, encoding: .utf8)
        var size = 0
        var domainMin = (0.0, 0.0, 0.0), domainMax = (1.0, 1.0, 1.0)
        var values: [(Double, Double, Double)] = []
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let upper = line.uppercased()
            if upper.hasPrefix("LUT_3D_SIZE") {
                size = Int(line.split(separator: " ").last ?? "") ?? 0
            } else if upper.hasPrefix("DOMAIN_MIN") {
                let p = line.split(separator: " ").compactMap { Double($0) }
                if p.count >= 3 { domainMin = (p[p.count-3], p[p.count-2], p[p.count-1]) }
            } else if upper.hasPrefix("DOMAIN_MAX") {
                let p = line.split(separator: " ").compactMap { Double($0) }
                if p.count >= 3 { domainMax = (p[p.count-3], p[p.count-2], p[p.count-1]) }
            } else if upper.hasPrefix("TITLE") || upper.hasPrefix("LUT_1D") || upper.hasPrefix("LUT_3D_INPUT_RANGE") {
                continue
            } else {
                let p = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Double($0) }
                if p.count >= 3 { values.append((p[0], p[1], p[2])) }
            }
        }
        if size == 0 {
            let inferred = Int(round(pow(Double(values.count), 1.0/3.0)))
            guard inferred * inferred * inferred == values.count else {
                throw NSError(domain: "PeekMac", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not a valid 3D .cube LUT"])
            }
            size = inferred
        }
        guard values.count >= size * size * size else {
            throw NSError(domain: "PeekMac", code: 2, userInfo: [NSLocalizedDescriptionKey: "LUT data incomplete (\(values.count) entries, expected \(size*size*size))"])
        }
        // Normalize by domain (values are output colors; domain maps input range,
        // for typical 0...1 domains this is a no-op).
        _ = (domainMin, domainMax)
        var d = [Float](repeating: 0, count: size * size * size * 4)
        for (idx, v) in values.prefix(size*size*size).enumerated() {
            d[idx*4] = Float(v.0); d[idx*4+1] = Float(v.1); d[idx*4+2] = Float(v.2); d[idx*4+3] = 1
        }
        return CubeLUT(size: size, data: d)
    }

    /// HaldCLUT image: pixel count must be a perfect cube (e.g. 512x512 -> 64^3).
    static func parseHald(url: URL) throws -> CubeLUT {
        guard let image = NSImage(contentsOf: url),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw NSError(domain: "PeekMac", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not read HaldCLUT image"])
        }
        let w = cg.width, h = cg.height
        let total = w * h
        let size = Int(round(pow(Double(total), 1.0/3.0)))
        guard size * size * size == total, size >= 2 else {
            throw NSError(domain: "PeekMac", code: 4, userInfo: [NSLocalizedDescriptionKey: "Image \(w)x\(h) is not a valid HaldCLUT (pixel count must be a cube)"])
        }
        var pixels = [UInt8](repeating: 0, count: total * 4)
        let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8,
                            bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        ctx?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var d = [Float](repeating: 0, count: total * 4)
        for i in 0..<total {
            d[i*4] = Float(pixels[i*4]) / 255
            d[i*4+1] = Float(pixels[i*4+1]) / 255
            d[i*4+2] = Float(pixels[i*4+2]) / 255
            d[i*4+3] = 1
        }
        return CubeLUT(size: size, data: d)
    }

    static func load(url: URL) throws -> CubeLUT {
        if url.pathExtension.lowercased() == "cube" { return try parseCube(url: url) }
        return try parseHald(url: url)
    }
}

/// Procedural starter looks so the gallery works before importing LUTs.
/// These are original transforms, not vendor content.
enum BuiltinLooks {
    static let all: [(key: String, name: String, category: String)] = [
        ("warm-cinema", "Warm Cinema", "Creative"),
        ("teal-orange", "Teal & Orange", "Creative"),
        ("kodak-ish", "Golden Film", "Film"),
        ("fuji-ish", "Soft Green Film", "Film"),
        ("bleach", "Bleach Bypass", "Film"),
        ("mono", "Classic Mono", "Creative"),
        ("log-to-rec709", "Log → Rec.709", "CST"),
        ("slog3-to-rec709", "S-Log3 → Rec.709", "CST"),
        ("applelog-to-rec709", "Apple Log → Rec.709", "CST"),
        ("pastel", "Pastel Sunday", "Creative"),
        ("night-city", "Night City", "Creative"),
        ("vintage", "Vintage Fade", "Film"),
    ]

    static func cube(key: String, size: Int = 33) -> CubeLUT {
        var lut = CubeLUT.identity(size: size)
        var i = 0
        while i < lut.data.count {
            let r = Double(lut.data[i]), g = Double(lut.data[i+1]), b = Double(lut.data[i+2])
            let (nr, ng, nb) = transform(key: key, r: r, g: g, b: b)
            lut.data[i] = Float(clamp(nr)); lut.data[i+1] = Float(clamp(ng)); lut.data[i+2] = Float(clamp(nb))
            i += 4
        }
        return lut
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }
    private static func luma(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126*r + 0.7152*g + 0.0722*b }
    private static func sat(_ r: Double, _ g: Double, _ b: Double, _ amt: Double) -> (Double,Double,Double) {
        let l = luma(r,g,b); return (l+(r-l)*amt, l+(g-l)*amt, l+(b-l)*amt)
    }
    private static func contrast(_ v: Double, _ amt: Double) -> Double {
        clamp(((v - 0.5) * amt) + 0.5)
    }
    private static func scurve(_ v: Double, _ strength: Double) -> Double {
        let s = v * v * (3 - 2 * v)
        return v + (s - v) * strength
    }

    static func transform(key: String, r: Double, g: Double, b: Double) -> (Double,Double,Double) {
        let l = luma(r,g,b)
        switch key {
        case "warm-cinema":
            var (nr,ng,nb) = sat(r,g,b,1.08)
            nr = scurve(nr*1.06, 0.35); ng = scurve(ng*1.01, 0.35); nb = scurve(nb*0.92, 0.35)
            return (nr,ng,nb)
        case "teal-orange":
            var (nr,ng,nb) = sat(r,g,b,1.12)
            let shadow = pow(1-l, 2), high = pow(l, 2)
            nr += high*0.06 - shadow*0.03; ng += shadow*0.03; nb += shadow*0.07 - high*0.05
            return (scurve(nr,0.3), scurve(ng,0.3), scurve(nb,0.3))
        case "kodak-ish":
            var (nr,ng,nb) = sat(r,g,b,1.05)
            nr = pow(nr, 0.92)*1.04; ng = pow(ng, 0.97); nb = pow(nb, 1.08)*0.94
            return (nr,ng,nb)
        case "fuji-ish":
            var (nr,ng,nb) = sat(r,g,b,0.96)
            nr *= 0.97; ng = pow(ng, 0.95)*1.02; nb *= 0.98
            return (scurve(nr,0.2), scurve(ng,0.2), scurve(nb,0.2))
        case "bleach":
            let (nr,ng,nb) = sat(r,g,b,0.45)
            return (contrast(nr,1.25), contrast(ng,1.25), contrast(nb,1.25))
        case "mono":
            let v = scurve(l, 0.4); return (v,v,v)
        case "log-to-rec709":
            // Generic log decode approximation.
            func dec(_ v: Double) -> Double { clamp(pow(max(v,0), 1.9) * 1.15) }
            return sat(dec(r), dec(g), dec(b), 1.15)
        case "slog3-to-rec709":
            func dec(_ v: Double) -> Double {
                let x = (pow(10, (v*1023 - 420)/261.5) - 0.037584) / (0.18/0.037584 + 1) // rough
                return clamp(pow(max(x,0), 0.45))
            }
            return sat(dec(r), dec(g), dec(b), 1.1)
        case "applelog-to-rec709":
            func dec(_ v: Double) -> Double { clamp(pow(max(v,0), 1.65) * 1.1) }
            return sat(dec(r), dec(g), dec(b), 1.12)
        case "pastel":
            var (nr,ng,nb) = sat(r,g,b,0.8)
            nr = nr*0.88+0.10; ng = ng*0.88+0.09; nb = nb*0.88+0.11
            return (nr,ng,nb)
        case "night-city":
            var (nr,ng,nb) = sat(r,g,b,1.15)
            nr *= 0.94; ng *= 1.0; nb *= 1.10
            return (contrast(nr,1.12), contrast(ng,1.12), contrast(nb,1.12))
        case "vintage":
            var (nr,ng,nb) = sat(r,g,b,0.82)
            nr = nr*0.9+0.07; ng = ng*0.9+0.05; nb = nb*0.88+0.03
            return (nr,ng,nb)
        default:
            return (r,g,b)
        }
    }
}
