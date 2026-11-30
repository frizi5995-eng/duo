import SwiftUI
import UIKit
import DuoCore

/// Full-screen theme backgrounds, drawn natively with Canvas: layered gradients, mountains, sea, snowflakes, hearts,
/// lights, leaves, flowers. No images, no network, no animation. Every element has a fixed place (seeded per theme),
/// so nothing moves when SwiftUI redraws a view.
///
/// `intensity` (0…1) scales how far the colours move away from the plain page and how visible the decoration is.
/// Text, photos and buttons are never touched: this view sits behind them.
struct ThemeArt: View {
    let theme: CollectionTheme
    let intensity: Double
    var grouped = false
    /// Set when rendered off screen into the cached bitmap (no environment there).
    var forcedDark: Bool? = nil
    var forcedCalm: Bool? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Canvas(opaque: true, rendersAsynchronously: false) { context, size in
            let dark = forcedDark ?? (scheme == .dark)
            let page: UInt32 = dark ? 0x000000 : (grouped ? 0xF2F2F7 : 0xFFFFFF)
            // Increased contrast and reduced transparency keep the colours but quieten the decoration.
            let calm = forcedCalm ?? (contrast == .increased || reduceTransparency)
            var painter = ThemePainter(context: context, size: size, dark: dark, page: page,
                                       amount: max(0, min(1, intensity)), decor: max(0, min(1, intensity)) * (calm ? 0.45 : 1))
            painter.paint(theme)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The full-screen background is drawn once per theme, appearance, size and intensity, then shown as a bitmap.
/// A Canvas would be redrawn whenever the screen above it re-renders (for example while a grid loads cells during
/// fast scrolling); a cached image costs nothing per frame. Rendered at 2x: the art is soft, and memory stays small.
@MainActor
final class ThemeArtCache {
    static let shared = ThemeArtCache()
    private struct Key: Hashable {
        let theme: CollectionTheme, width: Int, height: Int, dark: Bool, calm: Bool, intensity: Int, grouped: Bool
    }
    private var images: [Key: UIImage] = [:]
    private var order: [Key] = []
    private let limit = 4

    func image(theme: CollectionTheme, size: CGSize, dark: Bool, calm: Bool, intensity: Int, grouped: Bool) -> UIImage? {
        guard size.width >= 1, size.height >= 1 else { return nil }
        let key = Key(theme: theme, width: Int(size.width), height: Int(size.height), dark: dark, calm: calm, intensity: intensity, grouped: grouped)
        if let hit = images[key] {
            order.removeAll { $0 == key }; order.append(key)
            return hit
        }
        let renderer = ImageRenderer(content: ThemeArt(theme: theme, intensity: Double(intensity) / 100, grouped: grouped,
                                                       forcedDark: dark, forcedCalm: calm)
            .frame(width: size.width, height: size.height))
        renderer.scale = 2
        renderer.isOpaque = true
        guard let image = renderer.uiImage else { return nil }
        images[key] = image
        order.append(key)
        while order.count > limit { images[order.removeFirst()] = nil }
        return image
    }
}

/// Shows the cached bitmap of a theme, sized to the whole screen.
struct ThemeBitmap: View {
    let theme: CollectionTheme
    let intensity: Int
    var grouped = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        GeometryReader { geo in
            if let image = ThemeArtCache.shared.image(theme: theme, size: geo.size, dark: scheme == .dark,
                                                      calm: contrast == .increased || reduceTransparency,
                                                      intensity: intensity, grouped: grouped) {
                Image(uiImage: image).resizable().frame(width: geo.size.width, height: geo.size.height)
            } else {
                ThemeArt(theme: theme, intensity: Double(intensity) / 100, grouped: grouped)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// Deterministic pseudo-random numbers: the same theme always gets the same composition.
struct SeededRandom {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }
    mutating func next() -> Double {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

struct ThemePainter {
    var context: GraphicsContext
    let size: CGSize
    let dark: Bool
    let page: UInt32
    /// How far colours move from the page (0…1).
    let amount: Double
    /// Visibility of decorative elements (0…1).
    let decor: Double

    var w: CGFloat { size.width }
    var h: CGFloat { size.height }

    // MARK: Colour helpers

    func rgb(_ v: UInt32, _ a: Double = 1) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: a)
    }

    /// The page colour moved towards `v` by the intensity (light / dark variant chosen by appearance).
    func tone(_ light: UInt32, _ darkV: UInt32, _ k: Double = 1) -> Color {
        let target = dark ? darkV : light
        let t = min(1, pow(amount, 0.85) * k)
        func ch(_ x: UInt32, _ s: UInt32) -> Double { Double((x >> s) & 0xFF) * (1 - t) + Double((target >> s) & 0xFF) * t }
        return Color(.sRGB, red: ch(page, 16) / 255, green: ch(page, 8) / 255, blue: ch(page, 0) / 255, opacity: 1)
    }

    /// A decoration colour with its opacity scaled by the intensity.
    func ink(_ light: UInt32, _ darkV: UInt32, _ alpha: Double) -> Color { rgb(dark ? darkV : light, alpha * decor) }

    /// Decoration is lighter in the middle column where most text sits.
    func edgeWeight(_ x: CGFloat) -> Double { 0.4 + 0.6 * min(1, abs(Double(x / w) - 0.5) * 2.2) }

    // MARK: Layers

    func sky(_ stops: [(UInt32, UInt32)], _ locations: [CGFloat]? = nil) {
        let colors = stops.map { tone($0.0, $0.1) }
        let gradient: Gradient
        if let locations, locations.count == colors.count {
            gradient = Gradient(stops: zip(colors, locations).map { Gradient.Stop(color: $0.0, location: $0.1) })
        } else {
            gradient = Gradient(colors: colors)
        }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(gradient, startPoint: .zero, endPoint: CGPoint(x: w * 0.25, y: h)))
    }

    func glow(at p: CGPoint, radius: CGFloat, _ light: UInt32, _ darkV: UInt32, _ alpha: Double) {
        let c = ink(light, darkV, alpha)
        let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: rect), with: .radialGradient(Gradient(colors: [c, c.opacity(0)]), center: p, startRadius: 0, endRadius: radius))
    }

    /// A mountain range across the width; `peaks` are (x, height) as fractions of the screen.
    func mountains(baseY: CGFloat, peaks: [(CGFloat, CGFloat)], fill: Color, snow: Color? = nil, sharp: Bool = false) {
        var path = Path()
        path.move(to: CGPoint(x: -10, y: h + 10))
        path.addLine(to: CGPoint(x: -10, y: baseY))
        var points: [CGPoint] = [CGPoint(x: -10, y: baseY)]
        for (i, pk) in peaks.enumerated() {
            let top = CGPoint(x: pk.0 * w, y: baseY - pk.1 * h)
            let nextX = i + 1 < peaks.count ? peaks[i + 1].0 * w : w + 10
            let valley = CGPoint(x: (top.x + nextX) / 2, y: baseY - pk.1 * h * (sharp ? 0.35 : 0.5))
            points.append(top); points.append(valley)
        }
        points.append(CGPoint(x: w + 10, y: baseY))
        for i in 1..<points.count {
            if sharp {
                path.addLine(to: points[i])
            } else {
                let prev = points[i - 1], cur = points[i]
                path.addQuadCurve(to: cur, control: CGPoint(x: (prev.x + cur.x) / 2, y: min(prev.y, cur.y) + abs(prev.y - cur.y) * 0.15))
            }
        }
        path.addLine(to: CGPoint(x: w + 10, y: h + 10))
        path.closeSubpath()
        context.fill(path, with: .color(fill))
        guard let snow else { return }
        for pk in peaks {
            let top = CGPoint(x: pk.0 * w, y: baseY - pk.1 * h)
            let capH = pk.1 * h * 0.28, capW = capH * (sharp ? 0.7 : 1.1)
            var cap = Path()
            cap.move(to: top)
            cap.addLine(to: CGPoint(x: top.x + capW, y: top.y + capH))
            cap.addLine(to: CGPoint(x: top.x + capW * 0.45, y: top.y + capH * 0.8))
            cap.addLine(to: CGPoint(x: top.x + capW * 0.05, y: top.y + capH))
            cap.addLine(to: CGPoint(x: top.x - capW * 0.4, y: top.y + capH * 0.78))
            cap.addLine(to: CGPoint(x: top.x - capW, y: top.y + capH))
            cap.closeSubpath()
            context.fill(cap, with: .color(snow))
        }
    }

    func waves(baseY: CGFloat, amplitude: CGFloat, length: CGFloat, phase: CGFloat, fill: Color) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: h + 10))
        p.addLine(to: CGPoint(x: 0, y: baseY))
        var x: CGFloat = 0
        while x <= w + 8 {
            p.addLine(to: CGPoint(x: x, y: baseY + amplitude * sin((x / length + phase) * 2 * .pi)))
            x += 6
        }
        p.addLine(to: CGPoint(x: w, y: h + 10))
        p.closeSubpath()
        context.fill(p, with: .color(fill))
    }

    func symbol(_ name: String, at p: CGPoint, size s: CGFloat, angle: Double = 0, color: Color) {
        var c = context
        c.translateBy(x: p.x, y: p.y)
        c.rotate(by: .degrees(angle))
        var img = c.resolve(Image(systemName: name))
        img.shading = .color(color)
        c.draw(img, in: CGRect(x: -s / 2, y: -s / 2, width: s, height: s))
    }

    static func heart(in r: CGRect) -> Path {
        var p = Path()
        let x = r.minX, y = r.minY, w = r.width, h = r.height
        p.move(to: CGPoint(x: x + w * 0.5, y: y + h * 0.95))
        p.addCurve(to: CGPoint(x: x, y: y + h * 0.33), control1: CGPoint(x: x + w * 0.2, y: y + h * 0.74), control2: CGPoint(x: x, y: y + h * 0.56))
        p.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h * 0.2), control1: CGPoint(x: x, y: y + h * 0.02), control2: CGPoint(x: x + w * 0.4, y: y - h * 0.02))
        p.addCurve(to: CGPoint(x: x + w, y: y + h * 0.33), control1: CGPoint(x: x + w * 0.6, y: y - h * 0.02), control2: CGPoint(x: x + w, y: y + h * 0.02))
        p.addCurve(to: CGPoint(x: x + w * 0.5, y: y + h * 0.95), control1: CGPoint(x: x + w, y: y + h * 0.56), control2: CGPoint(x: x + w * 0.8, y: y + h * 0.74))
        p.closeSubpath()
        return p
    }

    static func sparkle(at c: CGPoint, r: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + r * 0.15, y: c.y - r * 0.15))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + r * 0.15, y: c.y + r * 0.15))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - r * 0.15, y: c.y + r * 0.15))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - r * 0.15, y: c.y - r * 0.15))
        p.closeSubpath()
        return p
    }

    func hearts(count: Int, seed: UInt64, sizes: ClosedRange<Double>, colors: [(UInt32, UInt32)], alpha: Double, region: CGRect? = nil) {
        var rnd = SeededRandom(seed)
        let area = region ?? CGRect(origin: .zero, size: size)
        for i in 0..<count {
            let s = CGFloat(rnd.range(sizes.lowerBound, sizes.upperBound))
            let x = area.minX + CGFloat(rnd.next()) * area.width, y = area.minY + CGFloat(rnd.next()) * area.height
            let angle = rnd.range(-22, 22)
            let col = colors[i % colors.count]
            let a = alpha * edgeWeight(x) * rnd.range(0.55, 1)
            var c = context
            c.translateBy(x: x, y: y); c.rotate(by: .degrees(angle))
            let path = Self.heart(in: CGRect(x: -s / 2, y: -s / 2, width: s, height: s))
            if i % 4 == 3 {
                c.stroke(path, with: .color(ink(col.0, col.1, a)), lineWidth: max(1.2, s / 18))
            } else {
                c.fill(path, with: .color(ink(col.0, col.1, a)))
            }
        }
    }

    func sparkles(count: Int, seed: UInt64, sizes: ClosedRange<Double>, color: (UInt32, UInt32), alpha: Double) {
        var rnd = SeededRandom(seed)
        for _ in 0..<count {
            let x = CGFloat(rnd.next()) * w, y = CGFloat(rnd.next()) * h
            let r = CGFloat(rnd.range(sizes.lowerBound, sizes.upperBound))
            context.fill(Self.sparkle(at: CGPoint(x: x, y: y), r: r), with: .color(ink(color.0, color.1, alpha * edgeWeight(x) * rnd.range(0.5, 1))))
        }
    }

    func scatterSymbols(_ names: [String], count: Int, seed: UInt64, sizes: ClosedRange<Double>, colors: [(UInt32, UInt32)],
                        alpha: Double, region: CGRect? = nil, angles: ClosedRange<Double> = 0...360) {
        var rnd = SeededRandom(seed)
        let area = region ?? CGRect(origin: .zero, size: size)
        for i in 0..<count {
            let x = area.minX + CGFloat(rnd.next()) * area.width, y = area.minY + CGFloat(rnd.next()) * area.height
            let s = CGFloat(rnd.range(sizes.lowerBound, sizes.upperBound))
            let col = colors[i % colors.count]
            symbol(names[i % names.count], at: CGPoint(x: x, y: y), size: s, angle: rnd.range(angles.lowerBound, angles.upperBound),
                   color: ink(col.0, col.1, alpha * edgeWeight(x) * rnd.range(0.6, 1)))
        }
    }

    func bokeh(count: Int, seed: UInt64, region: CGRect, sizes: ClosedRange<Double>, colors: [(UInt32, UInt32)], alpha: Double) {
        var rnd = SeededRandom(seed)
        for i in 0..<count {
            let p = CGPoint(x: region.minX + CGFloat(rnd.next()) * region.width, y: region.minY + CGFloat(rnd.next()) * region.height)
            let col = colors[i % colors.count]
            glow(at: p, radius: CGFloat(rnd.range(sizes.lowerBound, sizes.upperBound)), col.0, col.1, alpha * rnd.range(0.5, 1))
        }
    }

    func fir(at base: CGPoint, height: CGFloat, color: Color) {
        let tiers = 4
        for t in 0..<tiers {
            let top = base.y - height + CGFloat(t) * height * 0.2
            let bottom = top + height * 0.42
            let half = height * (0.16 + 0.07 * CGFloat(t))
            var p = Path()
            p.move(to: CGPoint(x: base.x, y: top))
            p.addLine(to: CGPoint(x: base.x + half, y: bottom))
            p.addLine(to: CGPoint(x: base.x - half, y: bottom))
            p.closeSubpath()
            context.fill(p, with: .color(color))
        }
        context.fill(Path(CGRect(x: base.x - height * 0.03, y: base.y - height * 0.06, width: height * 0.06, height: height * 0.08)), with: .color(color))
    }

    func palm(at base: CGPoint, height: CGFloat, lean: CGFloat, color: Color) {
        let top = CGPoint(x: base.x + lean, y: base.y - height)
        var trunk = Path()
        trunk.move(to: base)
        trunk.addQuadCurve(to: top, control: CGPoint(x: base.x + lean * 0.2, y: base.y - height * 0.55))
        context.stroke(trunk, with: .color(color), style: StrokeStyle(lineWidth: height * 0.045, lineCap: .round))
        let fronds: [(Double, CGFloat)] = [(-160, 0.55), (-130, 0.62), (-95, 0.5), (-60, 0.6), (-25, 0.55), (10, 0.45), (-200, 0.4)]
        for (deg, len) in fronds {
            let a = deg * .pi / 180
            let end = CGPoint(x: top.x + cos(a) * height * len, y: top.y + sin(a) * height * len * 0.55 + height * len * 0.25)
            let mid = CGPoint(x: (top.x + end.x) / 2, y: min(top.y, end.y) - height * 0.08)
            var leaf = Path()
            leaf.move(to: top)
            leaf.addQuadCurve(to: end, control: CGPoint(x: mid.x, y: mid.y - height * 0.04))
            leaf.addQuadCurve(to: top, control: CGPoint(x: mid.x, y: mid.y + height * 0.07))
            context.fill(leaf, with: .color(color))
        }
    }

    func cypress(at base: CGPoint, height: CGFloat, color: Color) {
        let r = CGRect(x: base.x - height * 0.09, y: base.y - height, width: height * 0.18, height: height)
        context.fill(Path(ellipseIn: r), with: .color(color))
    }

    func cloud(at p: CGPoint, scale s: CGFloat, color: Color) {
        let blobs: [(CGFloat, CGFloat, CGFloat)] = [(0, 0, 0.5), (0.42, -0.18, 0.62), (0.9, 0, 0.48), (0.45, 0.12, 0.5)]
        for b in blobs {
            let r = b.2 * s
            context.fill(Path(ellipseIn: CGRect(x: p.x + b.0 * s - r, y: p.y + b.1 * s - r, width: r * 2, height: r * 2)), with: .color(color))
        }
    }

    func flower(at c: CGPoint, r: CGFloat, petal: Color, center: Color, angle: Double) {
        for i in 0..<5 {
            var ctx = context
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: .degrees(angle + Double(i) * 72))
            ctx.fill(Path(ellipseIn: CGRect(x: -r * 0.42, y: -r * 1.05, width: r * 0.84, height: r * 1.05)), with: .color(petal))
        }
        context.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.3, y: c.y - r * 0.3, width: r * 0.6, height: r * 0.6)), with: .color(center))
    }

    // MARK: Compositions

    mutating func paint(_ theme: CollectionTheme) {
        switch theme {
        case .auto, .neutral:
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(rgb(page)))
        case .winter: winter(alpine: false)
        case .alpine: winter(alpine: true)
        case .christmas: christmas()
        case .romance: romance()
        case .summer: summer(mediterranean: false)
        case .mediterranean: summer(mediterranean: true)
        case .spring: spring()
        case .autumn: autumn()
        case .travel: travel()
        case .classic: classic()
        case .together: together()
        }
    }

    func winter(alpine: Bool) {
        if alpine {
            sky([(0x9FC2E3, 0x0E1C2E), (0xD5E5F4, 0x172A40), (0xF1F6FB, 0x1C2C3F)], [0, 0.5, 1])
            glow(at: CGPoint(x: w * 0.78, y: h * 0.56), radius: w * 0.55, 0xFFF4DE, 0x7C93B8, 0.55)
            mountains(baseY: h * 0.72, peaks: [(0.08, 0.13), (0.3, 0.2), (0.5, 0.15), (0.7, 0.24), (0.92, 0.16)],
                      fill: ink(0xB7CDE3, 0x30455F, 0.85), snow: ink(0xFFFFFF, 0xC9D8EA, 0.7), sharp: true)
            mountains(baseY: h * 0.84, peaks: [(0.0, 0.1), (0.22, 0.17), (0.46, 0.11), (0.68, 0.19), (0.95, 0.12)],
                      fill: ink(0x8FAECC, 0x233650, 0.9), snow: ink(0xFFFFFF, 0xDCE6F3, 0.8), sharp: true)
            mountains(baseY: h * 0.97, peaks: [(0.12, 0.08), (0.42, 0.06), (0.78, 0.09)], fill: ink(0xEDF4FB, 0x2B3F58, 0.95))
            scatterSymbols(["snowflake"], count: 14, seed: 11, sizes: 8...22, colors: [(0xFFFFFF, 0xE3EEFA)], alpha: 0.85,
                           region: CGRect(x: 0, y: 0, width: w, height: h * 0.6))
        } else {
            sky([(0x93BBE2, 0x101E30), (0xCFE2F4, 0x162638), (0xEAF2FB, 0x1A2A3C)], [0, 0.55, 1])
            glow(at: CGPoint(x: w * 0.15, y: h * 0.08), radius: w * 0.7, 0xFFFFFF, 0x5E7FA6, 0.55)
            mountains(baseY: h * 0.86, peaks: [(0.12, 0.1), (0.38, 0.14), (0.62, 0.09), (0.86, 0.13)],
                      fill: ink(0xA9C6E3, 0x2A3E57, 0.85), snow: ink(0xFFFFFF, 0xCEDDEE, 0.9))
            mountains(baseY: h * 0.96, peaks: [(0.25, 0.06), (0.6, 0.08), (0.9, 0.05)], fill: ink(0xDCE9F6, 0x34496A, 0.95))
            // White flakes show on the deeper sky at the top, blue-grey ones on the pale part below.
            scatterSymbols(["snowflake"], count: 30, seed: 7, sizes: 9...34, colors: [(0xFFFFFF, 0xDDE9F7), (0x8FB3D9, 0xB9CCE4), (0xA9C5E4, 0xC9D8EA)], alpha: 0.9)
        }
    }

    func christmas() {
        sky([(0xF4E3D3, 0x2A1013), (0xF8EEE4, 0x1C1512), (0xEFE7DA, 0x0F1A14)], [0, 0.5, 1])
        glow(at: CGPoint(x: w * 0.5, y: h * 0.0), radius: w * 0.9, 0xFFD9A0, 0x8C3A2A, 0.45)
        // A garland across the top with warm lights.
        var garland = Path()
        garland.move(to: CGPoint(x: -10, y: h * 0.17))
        garland.addQuadCurve(to: CGPoint(x: w + 10, y: h * 0.15), control: CGPoint(x: w * 0.5, y: h * 0.27))
        context.stroke(garland, with: .color(ink(0x3E6B4A, 0x4E7F5B, 0.55)), lineWidth: 2)
        var rnd = SeededRandom(23)
        for i in 0..<13 {
            let t = (CGFloat(i) + 0.5) / 13
            let x = -10 + t * (w + 20)
            let y = (1 - t) * (1 - t) * h * 0.17 + 2 * (1 - t) * t * h * 0.27 + t * t * h * 0.15
            let col: (UInt32, UInt32) = [(0xE7A93B, 0xF2C35A), (0xC4453C, 0xE26A5A), (0x4F8A5B, 0x6FB07A)][i % 3]
            glow(at: CGPoint(x: x, y: y + 6), radius: 16 + CGFloat(rnd.range(0, 6)), col.0, col.1, 0.9)
            context.fill(Path(ellipseIn: CGRect(x: x - 3.5, y: y + 2, width: 7, height: 9)), with: .color(ink(col.0, col.1, 1)))
        }
        bokeh(count: 18, seed: 31, region: CGRect(x: 0, y: h * 0.25, width: w, height: h * 0.7), sizes: 10...34,
              colors: [(0xEFC46E, 0xE6B24C), (0xD5675C, 0xC84E44), (0x8DB78F, 0x5F9C6B)], alpha: 0.55)
        sparkles(count: 16, seed: 41, sizes: 3...8, color: (0xC99A3A, 0xF3D58A), alpha: 0.85)
        fir(at: CGPoint(x: w * 0.06, y: h + 6), height: h * 0.2, color: ink(0x2F5E3E, 0x2E5A3B, 0.75))
        fir(at: CGPoint(x: w * 0.2, y: h + 14), height: h * 0.14, color: ink(0x3B6E4A, 0x376A46, 0.65))
        fir(at: CGPoint(x: w * 0.93, y: h + 8), height: h * 0.18, color: ink(0x2F5E3E, 0x2E5A3B, 0.75))
    }

    func romance() {
        sky([(0xF6C9D4, 0x2E1220), (0xFBE5EA, 0x24121B), (0xFFF4F2, 0x1B0F15)], [0, 0.5, 1])
        glow(at: CGPoint(x: w * 0.85, y: h * 0.1), radius: w * 0.6, 0xFFFFFF, 0x8C3557, 0.55)
        glow(at: CGPoint(x: w * 0.1, y: h * 0.72), radius: w * 0.55, 0xF7B7C8, 0x6E2343, 0.45)
        hearts(count: 26, seed: 5, sizes: 12...64, colors: [(0xE07A97, 0xD8668A), (0xF2A5BB, 0xB54B71), (0xB5455F, 0xE893AE)], alpha: 0.42)
        sparkles(count: 12, seed: 9, sizes: 3...7, color: (0xFFFFFF, 0xF7C7D6), alpha: 0.9)
    }

    func summer(mediterranean: Bool) {
        if mediterranean {
            sky([(0x8FCBEA, 0x0C2236), (0xD7EEF7, 0x123048), (0x3E8FC0, 0x0B3552)], [0, 0.55, 1])
            glow(at: CGPoint(x: w * 0.8, y: h * 0.12), radius: w * 0.5, 0xFFF1C9, 0xC79A4E, 0.85)
            context.fill(Path(ellipseIn: CGRect(x: w * 0.8 - 26, y: h * 0.12 - 26, width: 52, height: 52)), with: .color(ink(0xFFE3A3, 0xF0C57A, 0.95)))
            // Coast with cypresses on the right, the sea below.
            mountains(baseY: h * 0.8, peaks: [(0.62, 0.05), (0.85, 0.1), (1.0, 0.13)], fill: ink(0xC9B48F, 0x3D3527, 0.85))
            for (x, ht) in [(0.72, 0.1), (0.78, 0.13), (0.83, 0.09), (0.93, 0.15)] as [(CGFloat, CGFloat)] {
                cypress(at: CGPoint(x: w * x, y: h * 0.8 - h * 0.05 * (x - 0.6) * 3), height: h * ht, color: ink(0x34553A, 0x24402A, 0.85))
            }
            waves(baseY: h * 0.82, amplitude: 5, length: 90, phase: 0.1, fill: ink(0x58A9D3, 0x14507A, 0.85))
            waves(baseY: h * 0.87, amplitude: 6, length: 120, phase: 0.4, fill: ink(0x2F86BC, 0x0F4369, 0.9))
            waves(baseY: h * 0.93, amplitude: 7, length: 150, phase: 0.7, fill: ink(0x1F6FA3, 0x0B3858, 0.95))
            sparkles(count: 10, seed: 17, sizes: 2...5, color: (0xFFFFFF, 0xCFE7F5), alpha: 0.8)
        } else {
            sky([(0x9ADCE6, 0x0D2A33), (0xE6F6F7, 0x12323A), (0xF6E7C8, 0x2E2718)], [0, 0.6, 1])
            glow(at: CGPoint(x: w * 0.82, y: h * 0.1), radius: w * 0.55, 0xFFF0B8, 0xC9963E, 0.9)
            context.fill(Path(ellipseIn: CGRect(x: w * 0.82 - 30, y: h * 0.1 - 30, width: 60, height: 60)), with: .color(ink(0xFFD978, 0xF2C25B, 0.95)))
            waves(baseY: h * 0.8, amplitude: 6, length: 80, phase: 0.2, fill: ink(0x6CCAD6, 0x175A66, 0.75))
            waves(baseY: h * 0.85, amplitude: 7, length: 110, phase: 0.5, fill: ink(0x3FB0C4, 0x10495A, 0.85))
            waves(baseY: h * 0.91, amplitude: 5, length: 140, phase: 0.8, fill: ink(0xF1DDB3, 0x4A3D26, 0.95))
            palm(at: CGPoint(x: w * 0.1, y: h * 0.93), height: h * 0.3, lean: w * 0.1, color: ink(0x2F6B5B, 0x1F4A40, 0.7))
            palm(at: CGPoint(x: w * 0.25, y: h * 0.95), height: h * 0.2, lean: w * 0.06, color: ink(0x3C7B69, 0x245448, 0.55))
            sparkles(count: 8, seed: 19, sizes: 2...5, color: (0xFFFFFF, 0xE9F6F7), alpha: 0.8)
        }
    }

    func spring() {
        sky([(0xCDEBD2, 0x10231A), (0xF0F8EC, 0x15241B), (0xFBEFF2, 0x221822)], [0, 0.55, 1])
        glow(at: CGPoint(x: w * 0.2, y: h * 0.1), radius: w * 0.6, 0xFFFFFF, 0x46705A, 0.5)
        // A blossoming branch from the top-left corner.
        var branch = Path()
        branch.move(to: CGPoint(x: -10, y: h * 0.06))
        branch.addQuadCurve(to: CGPoint(x: w * 0.62, y: h * 0.16), control: CGPoint(x: w * 0.3, y: h * 0.18))
        context.stroke(branch, with: .color(ink(0x7A5A45, 0x8C6A52, 0.55)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        var rnd = SeededRandom(29)
        for i in 0..<9 {
            let t = CGFloat(i) / 8
            let x = -10 + t * (w * 0.62 + 10)
            let y = (1 - t) * (1 - t) * h * 0.06 + 2 * (1 - t) * t * h * 0.18 + t * t * h * 0.16
            let col: (UInt32, UInt32) = i % 2 == 0 ? (0xF4B6C8, 0xD88BA3) : (0xFFFFFF, 0xEDE3EA)
            flower(at: CGPoint(x: x + CGFloat(rnd.range(-8, 8)), y: y + CGFloat(rnd.range(-12, 6))), r: CGFloat(rnd.range(7, 12)),
                   petal: ink(col.0, col.1, 0.85), center: ink(0xE8B04A, 0xE2B45A, 0.9), angle: rnd.range(0, 72))
        }
        var rf = SeededRandom(37)
        for i in 0..<14 {
            let x = CGFloat(rf.next()) * w, y = h * 0.3 + CGFloat(rf.next()) * h * 0.7
            let col: (UInt32, UInt32) = [(0xF4B6C8, 0xC77E97), (0xFFFFFF, 0xE7DDE5), (0xCBB5E8, 0xA08BC7)][i % 3]
            flower(at: CGPoint(x: x, y: y), r: CGFloat(rf.range(6, 15)), petal: ink(col.0, col.1, 0.5 * edgeWeight(x)),
                   center: ink(0xE8B04A, 0xD9A84E, 0.6 * edgeWeight(x)), angle: rf.range(0, 72))
        }
        scatterSymbols(["leaf.fill"], count: 16, seed: 43, sizes: 10...26, colors: [(0x7FB98A, 0x5D9A6B), (0xA8D3A0, 0x7BAF7E)], alpha: 0.5)
    }

    func autumn() {
        sky([(0xF4D3B0, 0x2A160C), (0xF8E7D3, 0x24170F), (0xEBC9A2, 0x33190D)], [0, 0.55, 1])
        glow(at: CGPoint(x: w * 0.5, y: h * 1.02), radius: w * 0.95, 0xF2A65A, 0xA4502A, 0.55)
        glow(at: CGPoint(x: w * 0.9, y: h * 0.08), radius: w * 0.45, 0xFFE2B8, 0x7A4626, 0.45)
        scatterSymbols(["leaf.fill", "leaf.fill", "leaf"], count: 32, seed: 13, sizes: 10...40,
                       colors: [(0xD96B2B, 0xE07B3A), (0xB5452A, 0xC8573A), (0xE0A23A, 0xE3AE4E), (0x8A5A34, 0xA06A40)], alpha: 0.6)
    }

    func travel() {
        sky([(0xBFDCE0, 0x0F2226), (0xEAF3F1, 0x15282B), (0xF1EADB, 0x2A261C)], [0, 0.55, 1])
        glow(at: CGPoint(x: w * 0.25, y: h * 0.12), radius: w * 0.6, 0xFFFFFF, 0x4C7378, 0.45)
        var rnd = SeededRandom(53)
        for i in 0..<5 {
            let p = CGPoint(x: CGFloat(rnd.next()) * w * 0.9, y: h * (0.08 + 0.1 * CGFloat(i)) + CGFloat(rnd.range(-12, 12)))
            cloud(at: p, scale: CGFloat(rnd.range(18, 34)), color: ink(0xFFFFFF, 0x6E8A8E, 0.75 * edgeWeight(p.x)))
        }
        mountains(baseY: h * 0.88, peaks: [(0.1, 0.08), (0.32, 0.13), (0.58, 0.09), (0.82, 0.14)], fill: ink(0x9DBBB2, 0x2A4440, 0.8))
        mountains(baseY: h * 0.96, peaks: [(0.2, 0.05), (0.55, 0.07), (0.9, 0.05)], fill: ink(0xC8D7C6, 0x34504A, 0.9))
        // A dotted route with a small plane.
        var route = Path()
        route.move(to: CGPoint(x: w * 0.06, y: h * 0.62))
        route.addCurve(to: CGPoint(x: w * 0.9, y: h * 0.3), control1: CGPoint(x: w * 0.35, y: h * 0.42), control2: CGPoint(x: w * 0.55, y: h * 0.62))
        context.stroke(route, with: .color(ink(0x3F7C80, 0x8DBFC2, 0.55)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 8]))
        symbol("airplane", at: CGPoint(x: w * 0.9, y: h * 0.3), size: 26, angle: -38, color: ink(0x3F7C80, 0x9ACACC, 0.75))
        symbol("mappin.circle.fill", at: CGPoint(x: w * 0.06, y: h * 0.62), size: 22, color: ink(0xC86F4A, 0xE08A63, 0.75))
    }

    func classic() {
        sky([(0xE4E8EE, 0x15181D), (0xF3F4F7, 0x101216), (0xE9ECF1, 0x16191E)], [0, 0.5, 1])
        // Fine diagonal lines and two large arcs: calm, a little architectural.
        var lines = Path()
        var x: CGFloat = -h
        while x < w + h {
            lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x + h * 0.6, y: h))
            x += 34
        }
        context.stroke(lines, with: .color(ink(0x8A94A3, 0x5A6372, 0.22)), lineWidth: 0.6)
        for (r, a) in [(w * 0.9, 0.35), (w * 0.62, 0.3)] as [(CGFloat, Double)] {
            context.stroke(Path(ellipseIn: CGRect(x: w * 1.05 - r, y: h * 0.12 - r, width: r * 2, height: r * 2)),
                           with: .color(ink(0x7D8796, 0x6B7586, a)), lineWidth: 1.2)
        }
        glow(at: CGPoint(x: w * 0.1, y: h * 0.9), radius: w * 0.6, 0xFFFFFF, 0x2B313B, 0.6)
        sparkles(count: 6, seed: 61, sizes: 3...5, color: (0xB89B63, 0xC8AD72), alpha: 0.7)
    }

    func together() {
        sky([(0xF8D2B8, 0x2C1714), (0xFCEBDD, 0x23130F), (0xF7DCD0, 0x2A1219)], [0, 0.5, 1])
        glow(at: CGPoint(x: w * 0.2, y: h * 0.12), radius: w * 0.6, 0xFFF3E0, 0x8A4A2E, 0.55)
        bokeh(count: 12, seed: 71, region: CGRect(origin: .zero, size: size), sizes: 30...80,
              colors: [(0xFFFFFF, 0xB66A48), (0xF6B79A, 0x8E3F4E)], alpha: 0.35)
        // Two linked rings.
        let c1 = CGPoint(x: w * 0.72, y: h * 0.8), c2 = CGPoint(x: w * 0.84, y: h * 0.8), r: CGFloat = 30
        for c in [c1, c2] {
            context.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(ink(0xC98A5A, 0xE0A877, 0.6)), lineWidth: 3)
        }
        hearts(count: 9, seed: 73, sizes: 12...30, colors: [(0xE08C78, 0xD9826D), (0xC96A6A, 0xE39A86)], alpha: 0.4)
        sparkles(count: 10, seed: 79, sizes: 3...6, color: (0xFFFFFF, 0xF4C9A8), alpha: 0.85)
    }
}
