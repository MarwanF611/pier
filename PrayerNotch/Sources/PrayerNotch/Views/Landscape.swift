import SwiftUI

/// The open notch's background: a field with a tree under the sky, alive while it's open.
/// Clouds drift over, the grass and the tree move in the wind, birds cross by day, and at night
/// the stars come out with fireflies over the grass. The sun rises from behind the hills and sets
/// behind them, all following the day's prayer times. Black along the top, so it still grows out
/// of the camera housing.
struct Landscape: View {
    var look: SkyLook
    var celestial: SkyBody?
    /// Height of the black band along the top, where the notch is.
    var notchHeight: CGFloat
    /// Where the tree stands, from the left edge.
    var treeX: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How tall the field is, from the horizon to the bottom edge.
    static let fieldHeight: CGFloat = 34

    var body: some View {
        if reduceMotion {
            canvas(at: 1000)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                canvas(at: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func canvas(at time: Double) -> some View {
        Canvas { context, size in
            let scene = Scene(size: size, notchHeight: notchHeight, treeX: treeX, look: look, time: time)
            scene.drawSky(in: &context)
            scene.drawStars(in: &context)
            scene.drawCelestial(celestial, in: &context)
            scene.drawClouds(in: &context)
            scene.drawBirds(in: &context)
            scene.drawHills(in: &context)
            scene.drawTree(in: &context)
            scene.drawGrass(in: &context)
            scene.drawFireflies(in: &context)
            scene.drawNotchBand(in: &context)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One frame of the landscape.
private struct Scene {
    let size: CGSize
    let notchHeight: CGFloat
    let treeX: CGFloat
    let look: SkyLook
    let time: Double

    /// 1 by day, 0 at night.
    var daylight: Double { 1 - look.stars }
    var horizon: CGFloat { size.height - Landscape.fieldHeight }
    /// The wind: a steady breeze with slow gusts.
    var wind: Double { 0.55 + 0.45 * sin(time * 0.33) * sin(time * 0.71 + 1) }

    /// A daytime color, dimmed toward a silhouette at night and warmed by the horizon at dusk.
    func lit(_ day: RGB) -> Color {
        let warmed = day.mixed(with: look.horizon, 0.22 * (1 - abs(daylight - 0.5) * 2) + 0.08)
        return warmed.mixed(with: RGB(0.02, 0.04, 0.08), (1 - daylight) * 0.9).color
    }

    // MARK: Sky

    func drawSky(in context: inout GraphicsContext) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(colors: [look.top.color, look.horizon.color]),
            startPoint: CGPoint(x: 0, y: notchHeight), endPoint: CGPoint(x: 0, y: horizon + 10)))
    }

    func drawStars(in context: inout GraphicsContext) {
        guard look.stars > 0.01 else { return }
        var random = SeededRandom(seed: 41)
        for _ in 0..<80 {
            let x = random.next() * size.width
            let y = notchHeight + random.next() * (horizon - notchHeight)
            let radius = 0.5 + random.next() * 1.2
            let phase = random.next() * .pi * 2, speed = 1.2 + random.next() * 2.4
            let shimmer = 0.25 + 0.75 * (0.5 + 0.5 * sin(time * speed + phase))
            context.fill(Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(.white.opacity(look.stars * shimmer)))
        }
        drawShootingStar(in: &context)
    }

    /// One every 11 seconds or so at night, crossing in under a second.
    private func drawShootingStar(in context: inout GraphicsContext) {
        guard look.stars > 0.5 else { return }
        let period = 11.0, duration = 0.9
        let cycle = floor(time / period), t = time - cycle * period
        guard t < duration else { return }
        var random = SeededRandom(seed: UInt64(abs(cycle)) &+ 7)
        let start = CGPoint(x: size.width * (0.1 + random.next() * 0.6), y: notchHeight + 10 + random.next() * 50)
        let progress = t / duration
        let head = CGPoint(x: start.x + progress * 200, y: start.y + progress * 55)
        let tail = CGPoint(x: head.x - 80, y: head.y - 22)
        var path = Path()
        path.move(to: tail)
        path.addLine(to: head)
        context.stroke(path, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.95 * (1 - progress))]),
                                                    startPoint: tail, endPoint: head), lineWidth: 1.5)
    }

    /// The sun, or the moon, on an arc that starts and ends behind the hills.
    func drawCelestial(_ body: SkyBody?, in context: inout GraphicsContext) {
        func point(_ progress: Double) -> CGPoint {
            let angle = Double.pi * (1 - min(1, max(0, progress)))
            // Peaks just below the date along the top, never on it.
            let radiusX = size.width / 2 - 50, radiusY = horizon + 10 - (notchHeight + 40)
            return CGPoint(x: size.width / 2 + radiusX * CGFloat(Foundation.cos(angle)),
                           y: horizon + 12 - radiusY * CGFloat(Foundation.sin(angle)))
        }
        switch body {
        case .sun(let progress):
            let center = point(progress)
            let breath = 1 + 0.12 * sin(time * 1.4)
            var halo = context
            halo.addFilter(.blur(radius: 24))
            let haloRadius = 40 * breath
            halo.fill(Path(ellipseIn: CGRect(x: center.x - haloRadius, y: center.y - haloRadius, width: haloRadius * 2, height: haloRadius * 2)),
                      with: .color(RGB(1, 0.8, 0.45).color.opacity(0.45)))
            context.fill(Path(ellipseIn: CGRect(x: center.x - 11, y: center.y - 11, width: 22, height: 22)),
                         with: .color(RGB(1, 0.92, 0.66).color))
        case .moon(let progress):
            let center = point(progress)
            var halo = context
            halo.addFilter(.blur(radius: 18))
            halo.fill(Path(ellipseIn: CGRect(x: center.x - 26, y: center.y - 26, width: 52, height: 52)),
                      with: .color(.white.opacity(0.22 + 0.06 * sin(time * 0.9))))
            var crescent = Path(ellipseIn: CGRect(x: center.x - 10, y: center.y - 10, width: 20, height: 20))
            crescent = crescent.subtracting(Path(ellipseIn: CGRect(x: center.x - 4, y: center.y - 13, width: 20, height: 20)))
            context.fill(crescent, with: .color(.white.opacity(0.95)))
        case nil:
            break
        }
    }

    /// Soft clouds drifting left to right, white by day, lit by the horizon at dusk, faint at night.
    func drawClouds(in context: inout GraphicsContext) {
        var layer = context
        layer.addFilter(.blur(radius: 5))
        let color = RGB(1, 1, 1).mixed(with: look.horizon, 0.35).mixed(with: RGB(0.25, 0.3, 0.45), 1 - daylight)
        // Light enough that the times read through them.
        let opacity = 0.1 + 0.32 * daylight
        let span = size.width + 260
        for (index, cloud) in Self.clouds.enumerated() {
            let x = (cloud.start * span + time * cloud.speed).truncatingRemainder(dividingBy: span) - 130
            let y = notchHeight + 6 + cloud.height * max(10, horizon - notchHeight - 44)
            for puff in Self.puffs {
                let rect = CGRect(x: x + puff.dx * cloud.scale, y: y + puff.dy * cloud.scale,
                                  width: puff.width * cloud.scale, height: puff.height * cloud.scale)
                layer.fill(Path(ellipseIn: rect), with: .color(color.color.opacity(opacity * (index.isMultiple(of: 2) ? 1 : 0.8))))
            }
        }
    }

    /// A few birds crossing by day, flapping as they go.
    func drawBirds(in context: inout GraphicsContext) {
        guard daylight > 0.4 else { return }
        let period = 19.0, duration = 13.0
        let cycle = floor(time / period), t = time - cycle * period
        guard t < duration else { return }
        var random = SeededRandom(seed: UInt64(abs(cycle)) &+ 99)
        let baseY = notchHeight + 34 + random.next() * max(6, horizon - notchHeight - 60)
        let progress = t / duration
        let leadX = -40 + progress * (size.width + 80)
        for bird in 0..<3 {
            let x = leadX - CGFloat(bird) * 18
            let y = baseY + CGFloat(bird) * 7 + CGFloat(sin(time * 2 + Double(bird))) * 2
            let flap = CGFloat(sin(time * 9 + Double(bird) * 1.3)) * 3.5
            var path = Path()
            path.move(to: CGPoint(x: x - 6, y: y - flap))
            path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - 3, y: y - 3 - flap))
            path.addQuadCurve(to: CGPoint(x: x + 6, y: y - flap), control: CGPoint(x: x + 3, y: y - 3 - flap))
            context.stroke(path, with: .color(RGB(0.1, 0.12, 0.18).color.opacity(0.7 * daylight)), lineWidth: 1.4)
        }
    }

    // MARK: Field

    private func hill(base: CGFloat, amplitude: CGFloat, waves: Double, phase: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: size.height))
        for step in 0...60 {
            let x = size.width * CGFloat(step) / 60
            let y = base + amplitude * CGFloat(sin(Double(x / size.width) * .pi * 2 * waves + phase))
            path.addLine(to: CGPoint(x: x, y: y))
        }
        path.addLine(to: CGPoint(x: size.width, y: size.height))
        path.closeSubpath()
        return path
    }

    /// The ground at a point along the front field, where grass and the tree stand.
    private func groundY(at x: CGFloat) -> CGFloat {
        horizon + 12 + 4 * CGFloat(sin(Double(x / size.width) * .pi * 2 * 0.8 + 2.2))
    }

    func drawHills(in context: inout GraphicsContext) {
        // A glow along the horizon, where the light is.
        context.fill(Path(CGRect(x: 0, y: horizon - 30, width: size.width, height: 40)), with: .linearGradient(
            Gradient(colors: [.clear, look.horizon.color.opacity(0.5)]),
            startPoint: CGPoint(x: 0, y: horizon - 30), endPoint: CGPoint(x: 0, y: horizon + 10)))
        context.fill(hill(base: horizon + 4, amplitude: 5, waves: 1.3, phase: 0.6), with: .color(lit(RGB(0.42, 0.62, 0.38))))
        var front = Path()
        front.move(to: CGPoint(x: 0, y: size.height))
        for step in 0...60 {
            let x = size.width * CGFloat(step) / 60
            front.addLine(to: CGPoint(x: x, y: groundY(at: x)))
        }
        front.addLine(to: CGPoint(x: size.width, y: size.height))
        front.closeSubpath()
        context.fill(front, with: .linearGradient(
            Gradient(colors: [lit(RGB(0.30, 0.54, 0.26)), lit(RGB(0.18, 0.38, 0.17))]),
            startPoint: CGPoint(x: 0, y: horizon + 8), endPoint: CGPoint(x: 0, y: size.height)))
    }

    /// One tree, its crown moving with the wind, standing in the gap between two prayers.
    func drawTree(in context: inout GraphicsContext) {
        let scale: CGFloat = 0.6
        let baseX = treeX
        let ground = groundY(at: baseX)
        let sway = CGFloat(sin(time * 1.1) * 2.2 + sin(time * 2.3) * 0.8) * CGFloat(wind + 0.3)
        let trunkTop = CGPoint(x: baseX + sway * 0.35, y: ground - 52 * scale)

        var trunk = Path()
        trunk.move(to: CGPoint(x: baseX - 4.5, y: ground + 2))
        trunk.addQuadCurve(to: CGPoint(x: trunkTop.x - 2.2, y: trunkTop.y), control: CGPoint(x: baseX - 3, y: ground - 22))
        trunk.addLine(to: CGPoint(x: trunkTop.x + 2.2, y: trunkTop.y))
        trunk.addQuadCurve(to: CGPoint(x: baseX + 4.5, y: ground + 2), control: CGPoint(x: baseX + 3, y: ground - 22))
        trunk.closeSubpath()
        context.fill(trunk, with: .color(lit(RGB(0.32, 0.22, 0.14))))

        // A crown of overlapping clusters, each moving a little on its own.
        for (index, blob) in Self.crown.enumerated() {
            let flutter = CGFloat(sin(time * (1.6 + Double(index) * 0.21) + Double(index))) * 1.2
            let center = CGPoint(x: trunkTop.x + blob.dx * scale + sway * blob.reach + flutter,
                                 y: trunkTop.y + blob.dy * scale + flutter * 0.4)
            let radius = blob.radius * scale * (1 + 0.02 * CGFloat(sin(time * 1.3 + Double(index))))
            let shade = RGB(0.16, 0.40, 0.18).mixed(with: RGB(0.30, 0.56, 0.26), blob.light)
            context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)),
                         with: .color(lit(shade)))
        }
    }

    /// Blades of grass along the front of the field, swaying in waves.
    func drawGrass(in context: inout GraphicsContext) {
        let color = lit(RGB(0.36, 0.62, 0.30))
        var path = Path()
        for blade in Self.grass {
            let x = blade.x * size.width
            let root = CGPoint(x: x, y: groundY(at: x) + 3)
            let bend = (sin(time * 1.9 + Double(x) * 0.045) * 0.6 + 0.4) * wind * 6 * blade.flex
            let tip = CGPoint(x: x + bend, y: root.y - blade.height)
            path.move(to: root)
            path.addQuadCurve(to: tip, control: CGPoint(x: x + bend * 0.2, y: root.y - blade.height * 0.6))
        }
        context.stroke(path, with: .color(color), lineWidth: 1.1)
    }

    /// Fireflies over the grass at night, drifting and blinking.
    func drawFireflies(in context: inout GraphicsContext) {
        guard look.stars > 0.35 else { return }
        var glow = context
        glow.addFilter(.blur(radius: 2.5))
        var random = SeededRandom(seed: 17)
        for _ in 0..<14 {
            let baseX = random.next() * size.width, baseY = random.next()
            let phase = random.next() * .pi * 2, speed = 0.3 + random.next() * 0.4
            let x = baseX + 18 * sin(time * speed + phase)
            let y = horizon - 8 + baseY * (Landscape.fieldHeight - 4) + 5 * cos(time * speed * 1.3 + phase)
            let blink = max(0, sin(time * (1.2 + speed) + phase * 3))
            let alpha = look.stars * blink
            guard alpha > 0.05 else { continue }
            glow.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)),
                      with: .color(RGB(0.95, 0.95, 0.5).color.opacity(alpha * 0.8)))
            context.fill(Path(ellipseIn: CGRect(x: x - 1, y: y - 1, width: 2, height: 2)),
                         with: .color(RGB(1, 1, 0.75).color.opacity(alpha)))
        }
    }

    /// Black along the top, fading into the sky below the camera housing.
    func drawNotchBand(in context: inout GraphicsContext) {
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
            Gradient(stops: [.init(color: .black, location: 0),
                             .init(color: .black, location: notchHeight / size.height * 0.75),
                             .init(color: .clear, location: min(1, notchHeight / size.height * 1.9))]),
            startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
    }

    // MARK: Shapes, fixed so every frame draws the same field

    static let clouds: [(start: Double, speed: Double, height: Double, scale: CGFloat)] = [
        (0.05, 9, 0.15, 1.0), (0.38, 6, 0.55, 0.8), (0.62, 11, 0.3, 1.15), (0.85, 7.5, 0.7, 0.7),
    ]

    static let puffs: [(dx: CGFloat, dy: CGFloat, width: CGFloat, height: CGFloat)] = [
        (0, 10, 70, 22), (14, 0, 36, 28), (36, 4, 30, 24), (-10, 12, 34, 16), (52, 12, 30, 15),
    ]

    static let crown: [(dx: CGFloat, dy: CGFloat, radius: CGFloat, reach: CGFloat, light: Double)] = [
        (0, -18, 24, 1.0, 0.3), (-20, -6, 18, 0.8, 0.0), (20, -8, 19, 0.9, 0.5),
        (-8, -34, 17, 1.2, 0.6), (12, -30, 16, 1.2, 0.8), (-24, -22, 13, 1.0, 0.2), (26, -22, 13, 1.0, 0.7),
    ]

    static let grass: [(x: CGFloat, height: CGFloat, flex: Double)] = {
        var random = SeededRandom(seed: 23)
        return (0..<220).map { _ in
            (CGFloat(random.next()), CGFloat(4 + random.next() * 6), 0.6 + random.next() * 0.8)
        }
    }()
}

/// Repeatable random numbers, so the stars, grass, and clouds sit in the same place every frame.
private struct SeededRandom {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 33) / Double(1 << 31)
    }
}
