import SwiftUI

/// The whole notch window: the notch, which the countdown, the alert, and the panel grow out of.
struct NotchRootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let notch = model.notch
        VStack(spacing: 0) {
            NotchSurface()
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { notch.surfaceRect = $0 }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.82), value: notch.isExpanded)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.78), value: model.clock.activeAlert?.id)
    }
}

/// Closed, the notch with the next prayer beside it. At prayer time it grows into an alert, and
/// on hover into the panel, the way the Dynamic Island grows out of the top of an iPhone.
private struct NotchSurface: View {
    @Environment(AppModel.self) private var model

    private static let flare: CGFloat = 10

    private enum Mode { case closed, alert, open }

    var body: some View {
        let notch = model.notch
        let clock = model.clock
        let mode: Mode = notch.isExpanded ? .open
            : (clock.activeAlert != nil && clock.settings.opensOnPrayerTime) ? .alert : .closed
        let showsEars = mode == .closed && Ears.isShowing(model)

        Group {
            switch mode {
            case .open:
                PrayerPanel()
                    .padding(.top, notch.notchSize.height - 4)
                    .padding(.horizontal, Self.flare + 4)
                    .padding(.bottom, 8)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
            case .alert:
                if let alert = clock.activeAlert {
                    AlertIsland(alert: alert)
                        .padding(.top, notch.notchSize.height)
                        .padding(.horizontal, Self.flare + 4)
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
                }
            case .closed:
                Ears(notch: notch.notchSize, isShowing: showsEars)
                    .padding(.horizontal, Self.flare)
                    .transition(.opacity)
            }
        }
        .background {
            // Closed with nothing to show, the camera housing itself is the notch: a copy drawn
            // over it never lines up exactly, so leave only an invisible hover target.
            let visible = mode != .closed || showsEars || !notch.hasNotch
            let shape = NotchShape(flare: Self.flare, bottomRadius: mode == .open ? 30 : mode == .alert ? 26 : 12)
            shape
                .fill(visible ? Color.black : Color.black.opacity(0.001))
                .overlay {
                    if mode == .open, clock.settings.showsSky {
                        Landscape(look: clock.sky, celestial: clock.celestial, notchHeight: notch.notchSize.height,
                                  treeX: Self.flare + 4 + PrayerPanel.treeX)
                            .clipShape(shape)
                            .transition(.opacity)
                    }
                    if mode == .closed, showsEars, clock.location != nil, clock.settings.showsSky {
                        EarSky(look: clock.sky, earWidth: Ears.width(model), notchWidth: notch.notchSize.width)
                            .padding(.horizontal, Self.flare)
                            .clipShape(shape)
                            .transition(.opacity)
                    }
                }
        }
        .fixedSize()
        .environment(\.colorScheme, .dark)
        .shadow(color: .black.opacity(mode == .closed ? 0 : 0.35), radius: 18, y: 8)
        .contentShape(NotchShape(flare: Self.flare, bottomRadius: 12))
        .onTapGesture { if mode == .closed { notch.isExpanded = true } }
        .contextMenu {
            Button("Settings…") { model.openSettings() }
            Button("Quit \(Brand.name)") { NSApp.terminate(nil) }
        }
        .accessibilityElement(children: mode == .closed ? .combine : .contain)
        .accessibilityLabel(Brand.name)
    }
}

/// Beside the closed notch: the next prayer on the left, how long until it on the right. While
/// fasting, iftar or the end of suhoor takes the right side.
private struct Ears: View {
    @Environment(AppModel.self) private var model
    var notch: CGSize
    var isShowing: Bool

    /// Whether anything shows beside the notch, per the user's choice.
    @MainActor
    static func isShowing(_ model: AppModel) -> Bool {
        let clock = model.clock
        guard clock.location != nil else { return true } // "Set up" until there's a location
        switch clock.settings.earDisplay {
        case .always: return clock.moment.next != nil
        case .lastHour:
            let soon = { (date: Date?) in date.map { $0.timeIntervalSince(clock.tick) <= 3600 } ?? false }
            return soon(clock.moment.next?.date) || soon(clock.fasting?.earTarget(at: clock.tick))
        case .atPrayerTime: return false
        }
    }

    /// Each side's width. Roomy enough for the sky to show around the words.
    @MainActor
    static func width(_ model: AppModel) -> CGFloat {
        model.clock.fasting?.earTarget(at: model.clock.tick) != nil ? 172 : 132
    }

    var body: some View {
        let clock = model.clock
        let fasting = clock.fasting
        let earWidth = Self.width(model)
        HStack(spacing: 0) {
            Group {
                if isShowing { leading(clock, fasting: fasting) }
            }
            .padding(.leading, 16)
            .frame(width: isShowing ? earWidth : 0, alignment: .leading)
            Color.clear.frame(width: notch.width)
            Group {
                if isShowing { trailing(clock, fasting: fasting) }
            }
            .padding(.trailing, 16)
            .frame(width: isShowing ? earWidth : 0, alignment: .trailing)
        }
        .frame(height: notch.height)
        .shadow(color: .black.opacity(0.55), radius: 2.5, y: 0.5) // reads on a bright sky
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .clipped()
    }

    @ViewBuilder
    private func leading(_ clock: PrayerClock, fasting: FastingState?) -> some View {
        if clock.location == nil {
            Label("Set up", systemImage: "moon.stars")
                .foregroundStyle(Brand.accent)
        } else if let next = clock.moment.next {
            HStack(spacing: 5) {
                Image(systemName: next.name.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                Text(next.name.title)
                    .foregroundStyle(.white)
                if fasting?.earTarget(at: clock.tick) != nil {
                    Text(next.date.countdown(from: clock.tick))
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(next.name.title) in \(next.date.spokenCountdown(from: clock.tick))")
        }
    }

    @ViewBuilder
    private func trailing(_ clock: PrayerClock, fasting: FastingState?) -> some View {
        if let fasting, let target = fasting.earTarget(at: clock.tick) {
            HStack(spacing: 5) {
                Image(systemName: fasting.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Brand.accent)
                Text("\(fasting.shortTitle) \(target.countdown(from: clock.tick))")
                    .foregroundStyle(.white)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(fasting.spokenTitle) in \(target.spokenCountdown(from: clock.tick))")
        } else if let next = clock.moment.next {
            Text(next.date.countdown(from: clock.tick))
                .foregroundStyle(next.date.timeIntervalSince(clock.tick) <= 600 ? Brand.accent : .white)
                .accessibilityHidden(true)
        } else if clock.location == nil {
            Image(systemName: "location")
                .foregroundStyle(.white.opacity(0.7))
                .accessibilityHidden(true)
        }
    }
}

/// Grown out of the notch when a prayer's time comes, or a reminder before it.
private struct AlertIsland: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var alert: PrayerAlert

    var body: some View {
        let clock = model.clock
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                if clock.settings.showsSky {
                    SkyWindow(prayer: alert.prayer.name, animates: alert.kind == .time)
                } else {
                    Image(systemName: alert.prayer.name.symbol)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Brand.accent)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && clock.player.isPlaying)
                        .frame(width: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(title)
                            .font(.system(size: 17, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                        if alert.kind == .time, alert.prayer.name.isPrayer {
                            // Its own view, so right-to-left text doesn't reorder the line around it.
                            Text(alert.prayer.name.arabic)
                                .font(.system(size: 14))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                    Text(subtitle)
                        .font(.system(size: 12, design: .rounded))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer(minLength: 16)
                if clock.player.isPlaying {
                    Button {
                        clock.player.stop()
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button {
                    clock.dismissAlert()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(.white.opacity(0.12), in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.8))
                .accessibilityLabel("Dismiss")
            }
            // A verse for the prayer that's begun.
            if alert.kind == .time, alert.prayer.name.isPrayer, let verse = clock.verse {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verse.english)
                        .font(.system(size: 12, design: .serif))
                        .italic()
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verse.reference)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Brand.accent.opacity(0.9))
                }
                .padding(.leading, SkyWindow.size + 14)
            }
        }
        .frame(width: 400)
        .padding(.horizontal, 6)
        .padding(.top, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title). \(subtitle)")
    }

    private var title: String {
        switch alert.kind {
        case .time: alert.prayer.name.isPrayer ? "Time for \(alert.prayer.name.title)" : "Sunrise"
        case .reminder(let minutes): "\(alert.prayer.name.title) in \(minutes) min"
        }
    }

    private var subtitle: String {
        let time = model.clock.format(alert.prayer.date)
        let place = model.clock.location?.name ?? ""
        switch alert.kind {
        case .time: return alert.prayer.name.isPrayer ? "\(time) · \(place)" : "Fajr has ended · \(time)"
        case .reminder: return "At \(time) · \(place)"
        }
    }
}

extension FastingState {
    /// What the countdown runs to.
    var target: Date? {
        switch self {
        case .suhoor(let end): end
        case .fasting(_, let iftar): iftar
        case .eid: nil
        }
    }

    /// What the countdown beside the notch runs to. Suhoor only shows there in the last hours
    /// before Fajr; straight after iftar, a countdown to dawn is more noise than help.
    func earTarget(at now: Date) -> Date? {
        switch self {
        case .fasting(_, let iftar): iftar
        case .suhoor(let end): end.timeIntervalSince(now) <= 3 * 3600 ? end : nil
        case .eid: nil
        }
    }

    var shortTitle: String {
        switch self {
        case .suhoor: "Suhoor"
        case .fasting: "Iftar"
        case .eid: "Eid Mubarak"
        }
    }

    var spokenTitle: String {
        switch self {
        case .suhoor: "Suhoor ends"
        case .fasting: "Iftar"
        case .eid: "Eid Mubarak"
        }
    }

    var symbol: String {
        switch self {
        case .suhoor: "moon.stars.fill"
        case .fasting: "fork.knife"
        case .eid: "sparkles"
        }
    }
}

extension Date {
    /// "1h 23m", "23m": how long until this date, short enough to sit beside the notch.
    /// Minutes round up, so "1m" means the time comes within the minute.
    func countdown(from now: Date) -> String {
        let seconds = timeIntervalSince(now)
        if seconds <= 0 { return "now" }
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// "1 hour, 23 minutes", for VoiceOver.
    func spokenCountdown(from now: Date) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = timeIntervalSince(now) < 60 ? [.second] : [.hour, .minute]
        return formatter.string(from: max(0, timeIntervalSince(now))) ?? ""
    }
}
