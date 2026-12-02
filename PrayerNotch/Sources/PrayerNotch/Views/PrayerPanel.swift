import SwiftUI

/// The open panel: today's date in both calendars, the fast if there is one, and the five
/// prayers with what's next picked out.
struct PrayerPanel: View {
    @Environment(AppModel.self) private var model

    static let width: CGFloat = 380

    var body: some View {
        let clock = model.clock
        VStack(alignment: .leading, spacing: 12) {
            Header()
            if clock.location == nil {
                SetupCard()
            } else {
                if let alert = clock.activeAlert { InlineAlert(alert: alert) }
                if let fasting = clock.fasting { FastingCard(fasting: fasting) }
                PrayerList()
                Footer()
            }
        }
        .padding(12)
        .frame(width: Self.width)
    }
}

private struct Header: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let clock = model.clock
        let notch = model.notch
        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(clock.hijri.format(clock.tick))
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle(clock))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            PanelButton(symbol: notch.isPinned ? "pin.fill" : "pin", label: notch.isPinned ? "Let It Close" : "Keep Open") {
                notch.isPinned.toggle()
            }
            .foregroundStyle(notch.isPinned ? Brand.accent : .white.opacity(0.8))
            PanelButton(symbol: "gearshape", label: "Settings") { model.openSettings() }
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    private func subtitle(_ clock: PrayerClock) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = clock.location?.timeZone ?? .current
        formatter.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        let date = formatter.string(from: clock.tick)
        guard let location = clock.location else { return date }
        return "\(date) · \(location.name)"
    }
}

/// First run: where are you?
private struct SetupCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Assalamu alaikum")
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            Text("Prayer times depend on where you are. Share this Mac's location, or pick your city. Times are calculated right here on your Mac.")
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                .fixedSize(horizontal: false, vertical: true)
            if let error = model.locationError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button {
                    model.useCurrentLocation()
                } label: {
                    if model.locator.isLocating {
                        ProgressView().controlSize(.small).frame(width: 120)
                    } else {
                        Label("Use My Location", systemImage: "location.fill")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.accent)
                .foregroundStyle(.black)
                Button("Choose City…") { model.openSettings() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.regular)
        }
        .padding(12)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 16))
    }
}

/// The alert, repeated in the panel when it's opened while one is up.
private struct InlineAlert: View {
    @Environment(AppModel.self) private var model
    var alert: PrayerAlert

    var body: some View {
        let clock = model.clock
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2.fill")
                .foregroundStyle(Brand.accent)
            Text(alert.kind == .time ? "It's time for \(alert.prayer.name.title)" : "\(alert.prayer.name.title) is coming up")
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
            Spacer()
            if clock.player.isPlaying {
                Button("Stop") { clock.player.stop() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            Button("Dismiss") { clock.dismissAlert() }
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(10)
        .background(Brand.accent.opacity(0.14), in: .rect(cornerRadius: 12))
    }
}

/// Ramadan, or a voluntary fast: how long until iftar, and how much of the day is behind you.
private struct FastingCard: View {
    @Environment(AppModel.self) private var model
    var fasting: FastingState

    var body: some View {
        let clock = model.clock
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label(heading, systemImage: fasting.symbol)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                if let target = fasting.target {
                    Text(target.countdown(from: clock.tick))
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Brand.accent)
                }
            }
            switch fasting {
            case .fasting(let start, let iftar):
                ProgressView(value: fasting.progress(at: clock.tick) ?? 0)
                    .tint(Brand.accent)
                HStack {
                    Text("Fajr \(clock.format(start))")
                    Spacer()
                    Text("Iftar \(clock.format(iftar))")
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.6))
            case .suhoor(let end):
                Text("Eat and drink until Fajr at \(clock.format(end)).")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            case .eid:
                Text("Taqabbal Allahu minna wa minkum.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(12)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var heading: String {
        let ramadan = model.clock.hijri.isRamadan(model.clock.tick)
        switch fasting {
        case .fasting: return ramadan ? "Ramadan · until iftar" : "Fasting · until iftar"
        case .suhoor: return "Suhoor ends in"
        case .eid: return "Eid Mubarak"
        }
    }
}

/// The six times of the day, with the next prayer lit and how long until it.
private struct PrayerList: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let clock = model.clock
        let moment = clock.moment
        VStack(spacing: 2) {
            ForEach(clock.today) { time in
                PrayerRow(time: time, isNext: moment.next == time,
                          isCurrent: moment.current == time, isPast: time.date <= clock.tick)
            }
            // After Isha, tomorrow's Fajr is next and isn't in today's list.
            if let next = moment.next, !clock.today.contains(next) {
                PrayerRow(time: next, isNext: true, isCurrent: false, isPast: false, dayLabel: "Tomorrow")
            }
        }
    }
}

private struct PrayerRow: View {
    @Environment(AppModel.self) private var model
    var time: PrayerTime
    var isNext: Bool
    var isCurrent: Bool
    var isPast: Bool
    var dayLabel: String?

    var body: some View {
        let clock = model.clock
        let style = clock.settings.alert(for: time.name)
        HStack(spacing: 10) {
            Image(systemName: time.name.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isNext ? Brand.accent : .white.opacity(isPast ? 0.35 : 0.7))
                .frame(width: 20)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(time.name.title)
                    .font(.system(size: 14, weight: isNext ? .semibold : .regular, design: .rounded))
                Text(dayLabel ?? time.name.arabic)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .foregroundStyle(.white.opacity(isPast && !isCurrent ? 0.45 : 1))
            Spacer(minLength: 8)
            if isNext {
                Text("in \(time.date.countdown(from: clock.tick))")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.black)
                    .padding(.horizontal, 7)
                    .frame(height: 18)
                    .background(Brand.accent, in: .capsule)
            }
            Text(clock.format(time.date))
                .font(.system(size: 14, weight: isNext ? .semibold : .regular, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(isPast && !isCurrent ? 0.45 : 1))
            Button { clock.cycleAlert(for: time.name) } label: {
                Image(systemName: style.symbol)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(style == .sound ? .white.opacity(0.75) : .white.opacity(0.3))
                    .frame(width: 24, height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Alert: \(style.title). Click to change.")
            .accessibilityLabel("\(time.name.title) alert")
            .accessibilityValue(style.title)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(isNext ? Brand.accent.opacity(0.13) : isCurrent ? .white.opacity(0.06) : .clear, in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(time.name.title), \(clock.format(time.date))\(isNext ? ", next" : "")")
    }
}

private struct Footer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let clock = model.clock
        HStack(spacing: 8) {
            Button { model.openSettings() } label: {
                Text(clock.methodSummary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .buttonStyle(.plain)
            .help("Change how times are calculated")
            Spacer(minLength: 8)
            if let qibla = clock.calculator?.qibla {
                Label("Qibla \(Int(qibla.rounded()))° \(compass(qibla))", systemImage: "location.north.line")
                    .help("Direction of the Kaaba, clockwise from true north")
            }
        }
        .font(.caption)
        .foregroundStyle(.white.opacity(0.5))
        .padding(.horizontal, 4)
    }

    private func compass(_ degrees: Double) -> String {
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return points[Int((degrees / 45).rounded()) % 8]
    }
}

/// A round icon button for the panel's header.
struct PanelButton: View {
    var symbol: String
    var label: String
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 28, height: 28)
                .background(.white.opacity(isHovered ? 0.12 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
