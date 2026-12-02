import SwiftUI

/// The open panel: one slim line with the date, then the day's six times side by side, on the
/// sky above the field. Nothing else, so it stays a quiet strip across the top of the screen.
struct PrayerPanel: View {
    @Environment(AppModel.self) private var model

    /// The same width as Pier's panel.
    static let width: CGFloat = 730
    static let inset: CGFloat = 12
    static var columnWidth: CGFloat { (width - inset * 2) / CGFloat(PrayerName.allCases.count) }
    /// Where the tree stands: between Maghrib and Isha, clear of both.
    static var treeX: CGFloat { inset + columnWidth * 5 }

    var body: some View {
        let clock = model.clock
        VStack(spacing: 8) {
            TopLine()
            if clock.location == nil {
                SetupLine()
            } else {
                PrayerRow()
            }
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, 4)
        // Room below for the field to show.
        .padding(.bottom, clock.settings.showsSky ? Landscape.fieldHeight - 6 : 12)
        .frame(width: Self.width)
    }
}

/// The date and place on the left; anything happening now and the panel's buttons on the right.
private struct TopLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let clock = model.clock
        let notch = model.notch
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(clock.hijri.format(clock.tick))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(subtitle(clock))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let alert = clock.activeAlert {
                NowPlaying(alert: alert)
            } else if let fasting = clock.fasting, let target = fasting.target {
                Label("\(fasting.spokenTitle) in \(target.countdown(from: clock.tick))", systemImage: fasting.symbol)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Brand.accent)
            }
            PanelButton(symbol: notch.isPinned ? "pin.fill" : "pin", label: notch.isPinned ? "Let It Close" : "Keep Open") {
                notch.isPinned.toggle()
            }
            .foregroundStyle(notch.isPinned ? Brand.accent : .white.opacity(0.8))
            PanelButton(symbol: "gearshape", label: "Settings") { model.openSettings() }
                .foregroundStyle(.white.opacity(0.8))
        }
        .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.3), radius: 8)
        .frame(height: 26)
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

/// While a prayer's alert is up: its name, and Stop while the sound plays.
private struct NowPlaying: View {
    @Environment(AppModel.self) private var model
    var alert: PrayerAlert

    var body: some View {
        let clock = model.clock
        HStack(spacing: 6) {
            Image(systemName: "speaker.wave.2.fill")
            Text(alert.kind == .time ? "Time for \(alert.prayer.name.title)" : "\(alert.prayer.name.title) soon")
            Button(clock.player.isPlaying ? "Stop" : "Dismiss") {
                if clock.player.isPlaying { clock.player.stop() } else { clock.dismissAlert() }
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
        .foregroundStyle(Brand.accent)
    }
}

/// First run, in one line.
private struct SetupLine: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Assalamu alaikum")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                Text(model.locationError ?? "Where are you? Times are calculated right here on your Mac.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(model.locationError == nil ? .white.opacity(0.75) : .orange)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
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
        .padding(.horizontal, 4)
        .padding(.bottom, 4)
    }
}

/// The day's six times side by side, the next one lit up with how long until it.
private struct PrayerRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let clock = model.clock
        let moment = clock.moment
        HStack(spacing: 0) {
            ForEach(clock.today) { time in
                // After Isha, the next Fajr is tomorrow's: show that one in Fajr's place.
                let shown = (time.name == .fajr && moment.next?.name == .fajr && !clock.today.contains(moment.next!)) ? moment.next! : time
                PrayerColumn(time: shown, isNext: moment.next == shown, isCurrent: moment.current == shown,
                             isPast: shown.date <= clock.tick, isTomorrow: shown != time)
                    .frame(width: PrayerPanel.columnWidth)
            }
        }
    }
}

private struct PrayerColumn: View {
    @Environment(AppModel.self) private var model
    var time: PrayerTime
    var isNext: Bool
    var isCurrent: Bool
    var isPast: Bool
    var isTomorrow: Bool

    var body: some View {
        let clock = model.clock
        let style = clock.settings.alert(for: time.name)
        let dimmed = (isPast && !isCurrent) || !time.name.isPrayer
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: time.name.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(isNext ? Brand.accent : .white.opacity(0.75))
                Text(time.name.title)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                if style == .off, time.name.isPrayer {
                    Image(systemName: "bell.slash")
                        .font(.system(size: 8.5))
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .foregroundStyle(.white.opacity(0.85))
            Text(clock.format(time.date))
                .font(.system(size: 19, weight: isNext ? .semibold : .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isNext ? Brand.accent : .white)
            Group {
                if isNext {
                    Text(isTomorrow ? "tomorrow · \(time.date.countdown(from: clock.tick))" : "in \(time.date.countdown(from: clock.tick))")
                        .foregroundStyle(.black)
                        .padding(.horizontal, 7)
                        .background(Brand.accent, in: .capsule)
                } else if isCurrent {
                    Text("now").foregroundStyle(.white.opacity(0.75))
                } else {
                    Text(time.name.arabic).foregroundStyle(.white.opacity(0.5))
                }
            }
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .frame(height: 15)
        }
        .opacity(dimmed && !isNext ? 0.7 : 1)
        // A tight shadow for the edges and a soft dark glow behind, so the times read over a
        // bright cloud or the sun.
        .shadow(color: .black.opacity(0.55), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.35), radius: 10)
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .contextMenu {
            Picker("Alert for \(time.name.title)", selection: Binding(get: { style }, set: { clock.settings.alerts[time.name] = $0 })) {
                ForEach(AlertStyle.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
        }
        .help("\(time.name.title) at \(clock.format(time.date)). Right-click to change its alert.")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(time.name.title), \(clock.format(time.date))\(isNext ? ", next" : "")")
    }
}

/// A round icon button for the top line.
struct PanelButton: View {
    var symbol: String
    var label: String
    var action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 26, height: 26)
                .background(.white.opacity(isHovered ? 0.16 : 0), in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}
