import SwiftUI

/// A color as plain numbers, so two can be blended.
struct RGB: Equatable {
    var r, g, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) {
        self.r = r; self.g = g; self.b = b
    }

    func mixed(with other: RGB, _ t: Double) -> RGB {
        RGB(r + (other.r - r) * t, g + (other.g - g) * t, b + (other.b - b) * t)
    }

    var color: Color { Color(red: r, green: g, blue: b) }
}

/// What the sky looks like at one moment: the color overhead, at the horizon, and how many
/// stars are out.
struct SkyLook: Equatable {
    var top: RGB
    var horizon: RGB
    var stars: Double

    func mixed(with other: SkyLook, _ t: Double) -> SkyLook {
        SkyLook(top: top.mixed(with: other.top, t), horizon: horizon.mixed(with: other.horizon, t),
                stars: stars + (other.stars - stars) * t)
    }

    static let night = SkyLook(top: RGB(0.04, 0.06, 0.18), horizon: RGB(0.12, 0.14, 0.38), stars: 1)
    static let predawn = SkyLook(top: RGB(0.09, 0.10, 0.30), horizon: RGB(0.38, 0.25, 0.48), stars: 0.6)
    static let dawn = SkyLook(top: RGB(0.26, 0.36, 0.68), horizon: RGB(0.98, 0.62, 0.46), stars: 0)
    static let morning = SkyLook(top: RGB(0.22, 0.48, 0.86), horizon: RGB(0.62, 0.80, 0.97), stars: 0)
    static let noon = SkyLook(top: RGB(0.14, 0.44, 0.88), horizon: RGB(0.52, 0.76, 0.99), stars: 0)
    static let afternoon = SkyLook(top: RGB(0.20, 0.42, 0.80), horizon: RGB(0.96, 0.80, 0.52), stars: 0)
    static let golden = SkyLook(top: RGB(0.32, 0.32, 0.64), horizon: RGB(1.00, 0.64, 0.32), stars: 0)
    static let sunset = SkyLook(top: RGB(0.24, 0.18, 0.48), horizon: RGB(0.98, 0.42, 0.30), stars: 0.15)
    static let dusk = SkyLook(top: RGB(0.12, 0.10, 0.34), horizon: RGB(0.44, 0.22, 0.52), stars: 0.65)

    /// The sky at `now`, following the day's real prayer times: dawn at Fajr, gold at Asr,
    /// sunset at Maghrib, stars after Isha. Blends smoothly between them.
    static func at(_ now: Date, timeline: [PrayerTime]) -> SkyLook {
        var keys: [(date: Date, look: SkyLook)] = []
        for time in timeline {
            let date = time.date
            switch time.name {
            case .fajr: keys += [(date.addingTimeInterval(-60 * 60), .night), (date, .predawn)]
            case .sunrise: keys += [(date, .dawn), (date.addingTimeInterval(75 * 60), .morning)]
            case .dhuhr: keys.append((date, .noon))
            case .asr: keys.append((date, .afternoon))
            case .maghrib: keys += [(date.addingTimeInterval(-35 * 60), .golden), (date, .sunset)]
            case .isha: keys += [(date, .dusk), (date.addingTimeInterval(60 * 60), .night)]
            }
        }
        keys.sort { $0.date < $1.date }
        guard let after = keys.firstIndex(where: { $0.date > now }) else { return keys.last?.look ?? .night }
        guard after > 0 else { return keys[after].look }
        let a = keys[after - 1], b = keys[after]
        let t = now.timeIntervalSince(a.date) / max(1, b.date.timeIntervalSince(a.date))
        return a.look.mixed(with: b.look, min(1, max(0, t)))
    }
}

/// Where the sun, or at night the moon, is on its way across the sky: 0 rising, 1 setting.
enum SkyBody: Equatable {
    case sun(Double)
    case moon(Double)

    static func at(_ now: Date, timeline: [PrayerTime]) -> SkyBody? {
        let rises = timeline.filter { $0.name == .sunrise }.map(\.date)
        let sets = timeline.filter { $0.name == .maghrib }.map(\.date)
        if let rise = rises.last(where: { $0 <= now }), let set = sets.first(where: { $0 > rise }), now < set {
            return .sun(now.timeIntervalSince(rise) / set.timeIntervalSince(rise))
        }
        if let set = sets.last(where: { $0 <= now }), let rise = rises.first(where: { $0 > set }) {
            return .moon(now.timeIntervalSince(set) / rise.timeIntervalSince(set))
        }
        return nil
    }
}

/// A scatter of stars, the same every time it's drawn. With `twinkles`, they shimmer, which
/// costs a redraw ten times a second, so it's only for views that are open briefly.
struct StarField: View {
    var count: Int
    var opacity: Double
    var seed: UInt64 = 7
    var twinkles = false

    var body: some View {
        if opacity <= 0.01 {
            Color.clear
        } else if twinkles {
            TimelineView(.animation(minimumInterval: 0.1)) { context in
                stars(at: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            stars(at: nil)
        }
    }

    private func stars(at time: Double?) -> some View {
        Canvas { context, size in
            var state = seed
            func next() -> Double {
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(state >> 33) / Double(1 << 31)
            }
            for _ in 0..<count {
                let x = next() * size.width, y = next() * size.height
                let radius = 0.6 + next() * 1.0
                let phase = next() * .pi * 2
                let shimmer = time.map { 0.55 + 0.45 * sin($0 * 1.6 + phase) } ?? (0.5 + next() * 0.5)
                let rect = CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(opacity * shimmer)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The sky behind the closed notch: a glow rising from the outer ends of the ears in the
/// color of the horizon, black where the camera housing is, so it still reads as the notch.
struct EarSky: View {
    var look: SkyLook
    var earWidth: CGFloat
    var notchWidth: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ear(leading: true)
            Color.clear.frame(width: notchWidth)
            ear(leading: false)
        }
    }

    private func ear(leading: Bool) -> some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: look.horizon.color.opacity(0.95), location: 0),
                .init(color: look.top.color.opacity(0.75), location: 0.45),
                .init(color: .clear, location: 1),
            ], startPoint: leading ? .leading : .trailing, endPoint: leading ? .trailing : .leading)
            StarField(count: 9, opacity: min(1, look.stars * 1.4), seed: leading ? 3 : 11)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: leading ? .leading : .trailing,
                                     endPoint: leading ? .trailing : .leading))
        }
        // Strongest along the bottom, like light on the horizon.
        .mask(LinearGradient(colors: [.black.opacity(0.6), .black], startPoint: .top, endPoint: .bottom))
        .frame(width: earWidth)
    }
}

/// The path of the sun across the sky: a half-ellipse from the left edge to the right.
struct ArcPath {
    var inset: CGFloat
    var lift: CGFloat

    func point(at progress: Double, in size: CGSize) -> CGPoint {
        let t = min(1, max(0, progress))
        let angle = Double.pi * (1 - t)
        let radiusX = (size.width - inset * 2) / 2
        return CGPoint(x: size.width / 2 + radiusX * CGFloat(Foundation.cos(angle)),
                       y: size.height - 6 - lift * CGFloat(Foundation.sin(angle)))
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in 0...48 {
            let point = point(at: Double(step) / 48, in: rect.size)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// A small window onto the sky at a prayer's time, played once when the alert opens: the sun
/// coming up at sunrise, going down at Maghrib, the dawn light at Fajr, the moon and stars at Isha.
struct SkyWindow: View {
    var prayer: PrayerName
    var animates: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: Double = 0

    static let size: CGFloat = 52

    var body: some View {
        let look = look(at: progress)
        ZStack {
            LinearGradient(colors: [look.top.color, look.horizon.color], startPoint: .top, endPoint: .bottom)
            StarField(count: 10, opacity: look.stars, seed: 5)
            celestial
            // A dark strip of land along the bottom, for the sun to rise from and set behind.
            VStack {
                Spacer()
                Rectangle().fill(.black.opacity(0.55)).frame(height: 7)
            }
        }
        .frame(width: Self.size, height: Self.size)
        .clipShape(.rect(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.12), lineWidth: 1))
        .onAppear {
            guard animates, !reduceMotion else { progress = 1; return }
            withAnimation(.easeOut(duration: 2.8)) { progress = 1 }
        }
        .accessibilityHidden(true)
    }

    private func look(at t: Double) -> SkyLook {
        switch prayer {
        case .fajr: SkyLook.night.mixed(with: .predawn, 0.4 + t * 0.6)
        case .sunrise: SkyLook.predawn.mixed(with: .dawn, t)
        case .dhuhr: .noon
        case .asr: .afternoon
        case .maghrib: SkyLook.golden.mixed(with: .sunset, t)
        case .isha: SkyLook.dusk.mixed(with: .night, t)
        }
    }

    /// The sun's height in the window, from 0 at the horizon to 1 at the top, as the animation runs.
    private var sunHeight: Double? {
        switch prayer {
        case .fajr: nil
        case .sunrise: -0.25 + progress * 0.6
        case .dhuhr: 0.72 + progress * 0.08
        case .asr: 0.5 - progress * 0.08
        case .maghrib: 0.4 - progress * 0.62
        case .isha: nil
        }
    }

    @ViewBuilder private var celestial: some View {
        let inner = Self.size - 7
        if let height = sunHeight {
            Circle()
                .fill(prayer == .maghrib ? RGB(1, 0.62, 0.36).color : RGB(1, 0.88, 0.56).color)
                .frame(width: 15, height: 15)
                .shadow(color: RGB(1, 0.75, 0.4).color, radius: 7)
                .offset(x: prayer == .asr ? 8 : prayer == .maghrib ? 6 : 0,
                        y: inner / 2 - 4 - CGFloat(height) * (inner - 12))
        } else if prayer == .isha {
            Image(systemName: "moon.fill")
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .shadow(color: .white.opacity(0.6), radius: 5)
                .opacity(0.3 + progress * 0.7)
                .offset(x: 6, y: -6 - CGFloat(progress) * 4)
        } else {
            // Fajr: no sun yet, only the light gathering at the horizon.
            Ellipse()
                .fill(RGB(1, 0.66, 0.5).color.opacity(0.25 + progress * 0.5))
                .frame(width: 60, height: 22)
                .blur(radius: 8)
                .offset(y: inner / 2)
        }
    }
}
