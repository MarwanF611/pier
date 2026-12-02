import AppKit
import Observation

/// A prayer's time arriving, or a heads-up before it.
struct PrayerAlert: Equatable, Identifiable {
    enum Kind: Equatable {
        case time
        case reminder(minutes: Int)
    }

    let prayer: PrayerTime
    let kind: Kind
    var id: String { prayer.id + (kind == .time ? "" : "-reminder") }
}

/// Today's prayers for the saved location, kept current as time passes, and the alerts they raise.
@MainActor
@Observable
final class PrayerClock {
    var settings: PrayerSettings {
        didSet {
            guard settings != oldValue else { return }
            Self.save(settings, key: "settings")
            recalculate()
        }
    }

    var location: SavedLocation? {
        didSet {
            guard location != oldValue else { return }
            Self.save(location, key: "location")
            recalculate()
        }
    }

    /// Yesterday, today, and tomorrow.
    private(set) var timeline: [PrayerTime] = []
    private(set) var calculator: PrayerCalculator?
    /// The alert on show right now, if any.
    private(set) var activeAlert: PrayerAlert?
    /// Bumped every minute and on every change, so views that read "now" stay current.
    private(set) var tick = Date.now

    /// Called when an alert should bring up the notch.
    @ObservationIgnored var onAlert: ((PrayerAlert) -> Void)?

    @ObservationIgnored let player = AlertPlayer()
    @ObservationIgnored private var nextEventTimer: Timer?
    @ObservationIgnored private var heartbeat: Timer?
    @ObservationIgnored private var dismissTask: Task<Void, Never>?
    @ObservationIgnored private var announced = Set<String>()

    /// An alert this late (after waking from sleep, say) is old news and isn't raised.
    private static let staleAfter: TimeInterval = 120
    private static let alertShownFor: TimeInterval = 90

    init() {
        settings = Self.load(PrayerSettings.self, key: "settings") ?? PrayerSettings()
        location = Self.load(SavedLocation.self, key: "location")
    }

    func start() {
        recalculate()
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recalculate() }
        }
        for name in [Notification.Name.NSSystemClockDidChange, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.recalculate() }
            }
        }
        // Catches anything a sleeping Mac or a drifting timer missed.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    // MARK: - Reading

    var moment: PrayerMoment { PrayerMoment(at: tick, in: timeline) }

    var fasting: FastingState? {
        guard let calculator else { return nil }
        return FastingState.at(tick, calculator: calculator, mode: settings.fasting, hijri: hijri)
    }

    var hijri: HijriCalendar {
        HijriCalendar(timeZone: location?.timeZone ?? .current, offsetDays: settings.hijriOffset)
    }

    /// Development aid (`--sky-hour 13.5`): draws the sky at that hour today instead of now.
    var skyHourOverride: Double?

    private var skyTime: Date {
        guard let hour = skyHourOverride, let calculator else { return tick }
        let midnight = calculator.calendar.startOfDay(for: tick)
        return midnight.addingTimeInterval(hour * 3600)
    }

    /// The sky right now, from the day's prayer times.
    var sky: SkyLook { SkyLook.at(skyTime, timeline: timeline) }

    /// The sun, or the moon, on its way across the sky.
    var celestial: SkyBody? { SkyBody.at(skyTime, timeline: timeline) }

    /// Bumped by the shuffle button for another verse in the same prayer's time.
    var verseShuffle = 0

    /// The verse for the current prayer's time: random, but steady until the next prayer.
    var verse: Verse? {
        guard settings.showsVerses else { return nil }
        let key = "\(moment.current?.id ?? moment.next?.id ?? "verse")-\(verseShuffle)"
        return Verse.pick(for: key, inRamadan: hijri.isRamadan(tick))
    }

    /// Today's six times, in the location's day.
    var today: [PrayerTime] { calculator?.times(on: tick) ?? [] }

    var methodSummary: String {
        let method = settings.effectiveMethod(for: location).title
        let madhab = settings.effectiveMadhab(for: location).shortTitle
        return "\(method) · \(madhab)"
    }

    func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = location?.timeZone ?? .current
        if settings.use24Hour {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.locale = .current
            formatter.timeStyle = .short
        }
        return formatter.string(from: date)
    }

    // MARK: - Acting

    func cycleAlert(for prayer: PrayerName) {
        settings.alerts[prayer] = settings.alert(for: prayer).nextStyle
    }

    func dismissAlert() {
        player.stop()
        dismissTask?.cancel()
        activeAlert = nil
    }

    /// Shows an alert as if a prayer's time had come, to try the sound and the notch. Without a
    /// prayer named, the next one.
    func preview(_ prayer: PrayerName? = nil) {
        guard let time = prayer.flatMap({ name in today.first { $0.name == name } })
                ?? moment.next ?? today.first(where: \.name.isPrayer) else { return }
        raise(PrayerAlert(prayer: time, kind: .time), playing: settings.alert(for: time.name) != .silent)
    }

    // MARK: - Keeping time

    private func recalculate() {
        guard let location else {
            calculator = nil
            timeline = []
            refresh()
            return
        }
        calculator = PrayerCalculator(latitude: location.latitude, longitude: location.longitude,
                                      timeZone: location.timeZone, parameters: settings.parameters(for: location))
        timeline = calculator?.timeline(around: .now) ?? []
        refresh()
    }

    /// The events still to come: each prayer's time, and its reminder if there is one.
    private var upcomingEvents: [(date: Date, alert: PrayerAlert)] {
        timeline.flatMap { time -> [(date: Date, alert: PrayerAlert)] in
            let style = settings.alert(for: time.name)
            guard style != .off else { return [] }
            var events = [(time.date, PrayerAlert(prayer: time, kind: .time))]
            if settings.reminderMinutes > 0, time.name.isPrayer {
                events.append((time.date.addingTimeInterval(-Double(settings.reminderMinutes) * 60),
                               PrayerAlert(prayer: time, kind: .reminder(minutes: settings.reminderMinutes))))
            }
            return events
        }
        .sorted { $0.date < $1.date }
    }

    private func refresh() {
        let now = Date.now
        tick = now
        // A new day rolls the timeline forward.
        if let calculator, let last = timeline.last, last.date < now.addingTimeInterval(12 * 3600) {
            timeline = calculator.timeline(around: now)
        }
        for event in upcomingEvents where event.date <= now && !announced.contains(event.alert.id) {
            announced.insert(event.alert.id)
            if now.timeIntervalSince(event.date) <= Self.staleAfter {
                let style = settings.alert(for: event.alert.prayer.name)
                raise(event.alert, playing: style == .sound && event.alert.kind == .time)
            }
        }
        announced = announced.filter { id in timeline.contains { id.hasPrefix($0.id) } }
        armTimer(after: now)
    }

    private func armTimer(after now: Date) {
        nextEventTimer?.invalidate()
        // The next alert, or the next minute, whichever is sooner, so countdowns tick over.
        let nextMinute = Calendar.current.nextDate(after: now, matching: DateComponents(second: 0), matchingPolicy: .nextTime) ?? now.addingTimeInterval(60)
        let nextEvent = upcomingEvents.first { $0.date > now && !announced.contains($0.alert.id) }?.date
        let fireAt = min(nextMinute, nextEvent ?? .distantFuture)
        let timer = Timer(fire: fireAt.addingTimeInterval(0.05), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        nextEventTimer = timer
    }

    private func raise(_ alert: PrayerAlert, playing: Bool) {
        activeAlert = alert
        if playing { player.play(settings.sound) }
        onAlert?(alert)
        dismissTask?.cancel()
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.alertShownFor))
            guard !Task.isCancelled, self?.activeAlert == alert else { return }
            // A long adhan keeps playing; only the banner goes.
            self?.activeAlert = nil
        }
    }

    // MARK: - Saving

    private static func save<T: Encodable>(_ value: T?, key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}
