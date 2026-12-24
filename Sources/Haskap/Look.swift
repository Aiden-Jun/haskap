import SwiftUI

extension Color {
    init(_ hex: UInt32) { self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    static let ink = Color(0x211C3B), panel = Color(0x2A2449), cream = Color(0xF4EFE3), haze = Color(0xB3ABD0)
    static let berry = Color(0x5B51B8), bloom = Color(0xA9A3EA), leaf = Color(0x8DB66F), amber = Color(0xF0A63C)
}

/// A haskap berry that narrows to a tip at its top left, so it can point precisely.
struct Berry: Shape {
    func path(in r: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
        var b = Path(); b.move(to: p(0.02, 0.02))
        b.addCurve(to: p(0.90, 0.46), control1: p(0.36, 0.05), control2: p(0.74, 0.12))
        b.addCurve(to: p(0.80, 0.84), control1: p(0.99, 0.62), control2: p(0.95, 0.76))
        b.addCurve(to: p(0.42, 0.88), control1: p(0.70, 0.96), control2: p(0.56, 0.98))
        b.addCurve(to: p(0.02, 0.02), control1: p(0.12, 0.70), control2: p(0.05, 0.34))
        b.closeSubpath(); return b
    }
}
struct Leaf: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.maxX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY), control: CGPoint(x: r.minX, y: r.maxY)); return p
    }
}
enum Mood { case ready, thinking, asking, stopped }

struct BerryMark: View {
    var size: CGFloat = 26, mood = Mood.ready
    var body: some View {
        let body: [Color] = switch mood { case .asking: [Color(0xF7C46E), .amber]; case .stopped: [Color(0xA9A7B5), Color(0x77748A)]; default: [Color(0x7D74DB), Color(0x3E3591)] }
        ZStack(alignment: .topLeading) {
            Leaf().fill(mood == .stopped ? Color(0x9A9AA5) : .leaf).frame(width: size * 0.36, height: size * 0.36).offset(x: size * 0.72, y: size * 0.74)
            Berry().fill(LinearGradient(colors: body, startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: size, height: size)
            Berry().stroke(Color.cream, lineWidth: max(1, size * 0.055)).frame(width: size, height: size)
            Ellipse().fill(.white.opacity(0.35)).frame(width: size * 0.30, height: size * 0.13).rotationEffect(.degrees(38)).offset(x: size * 0.40, y: size * 0.27)
        }.frame(width: size * 1.1, height: size * 1.12, alignment: .topLeading)
    }
}
