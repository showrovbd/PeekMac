import SwiftUI

struct SliderRow: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double> = -100...100
    var format: String = "%.0f"
    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.caption).frame(width: 86, alignment: .leading)
            Slider(value: $value, in: range)
            Text(String(format: format, value))
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .onTapGesture(count: 2) { value = range.contains(0) ? 0 : range.lowerBound }
    }
}

struct HistogramView: View {
    let r: [Double]; let g: [Double]; let b: [Double]
    var body: some View {
        Canvas { ctx, size in
            func draw(_ bins: [Double], _ color: Color) {
                guard bins.count > 1 else { return }
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in bins.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(bins.count - 1)
                    path.addLine(to: CGPoint(x: x, y: size.height * (1 - CGFloat(v))))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                ctx.fill(path, with: .color(color.opacity(0.45)))
            }
            draw(r, .red); draw(g, .green); draw(b, .blue)
        }
        .background(Color.black.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct ColorWheelPad: View {
    let title: String
    @Binding var wheel: WheelValue
    var body: some View {
        VStack(spacing: 4) {
            Text(title).font(.caption.bold())
            GeometryReader { geo in
                let size = min(geo.size.width, geo.size.height)
                ZStack {
                    Circle()
                        .fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red],
                                              center: .center))
                        .opacity(0.55)
                    Circle().stroke(Color.white.opacity(0.25))
                    Circle().fill(Color.white).frame(width: 12, height: 12)
                        .shadow(radius: 2)
                        .offset(x: CGFloat(wheel.x) * size * 0.42,
                                y: CGFloat(-wheel.y) * size * 0.42)
                }
                .frame(width: size, height: size)
                .contentShape(Circle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let dx = (v.location.x - size/2) / (size * 0.42)
                    let dy = -(v.location.y - size/2) / (size * 0.42)
                    let len = sqrt(dx*dx + dy*dy)
                    let cl = min(len, 1)
                    if len > 0 {
                        wheel.x = Double(dx / len * cl)
                        wheel.y = Double(dy / len * cl)
                    }
                })
                .onTapGesture(count: 2) { wheel.x = 0; wheel.y = 0 }
            }
            .frame(height: 92)
            Slider(value: $wheel.lum, in: -1...1)
            Text(String(format: "Lum %.2f", wheel.lum))
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct CurveEditor: View {
    @Binding var points: [CurvePoint]
    let color: Color
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.5))
                ForEach(1..<4) { i in
                    Path { p in
                        p.move(to: CGPoint(x: w * CGFloat(i) / 4, y: 0))
                        p.addLine(to: CGPoint(x: w * CGFloat(i) / 4, y: h))
                        p.move(to: CGPoint(x: 0, y: h * CGFloat(i) / 4))
                        p.addLine(to: CGPoint(x: w, y: h * CGFloat(i) / 4))
                    }.stroke(Color.white.opacity(0.12))
                }
                Path { p in
                    p.move(to: CGPoint(x: 0, y: h)); p.addLine(to: CGPoint(x: w, y: 0))
                }.stroke(Color.white.opacity(0.2), style: StrokeStyle(dash: [4, 4]))
                Path { p in
                    let pts = points.sorted { $0.x < $1.x }
                    for (i, pt) in pts.enumerated() {
                        let pos = CGPoint(x: CGFloat(pt.x) * w, y: (1 - CGFloat(pt.y)) * h)
                        if i == 0 { p.move(to: pos) } else { p.addLine(to: pos) }
                    }
                }.stroke(color, lineWidth: 2)
                ForEach(points) { pt in
                    Circle().fill(Color.white).frame(width: 11, height: 11)
                        .overlay(Circle().stroke(color, lineWidth: 2))
                        .position(x: CGFloat(pt.x) * w, y: (1 - CGFloat(pt.y)) * h)
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            guard let idx = points.firstIndex(where: { $0.id == pt.id }) else { return }
                            let sorted = points.sorted { $0.x < $1.x }
                            let pos = sorted.firstIndex(where: { $0.id == pt.id }) ?? 0
                            let minX = pos > 0 ? sorted[pos-1].x + 0.02 : 0
                            let maxX = pos < sorted.count - 1 ? sorted[pos+1].x - 0.02 : 1
                            points[idx].x = min(max(Double(v.location.x / w), minX), maxX)
                            points[idx].y = min(max(1 - Double(v.location.y / h), 0), 1)
                        })
                }
            }
        }
        .frame(height: 180)
    }
}
