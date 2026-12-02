@preconcurrency import Adhan
import Foundation

/// The five prayers, and sunrise, which ends the time for Fajr.
enum PrayerName: String, CaseIterable, Codable, Identifiable, Sendable {
    case fajr, sunrise, dhuhr, asr, maghrib, isha

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fajr: "Fajr"
        case .sunrise: "Sunrise"
        case .dhuhr: "Dhuhr"
        case .asr: "Asr"
        case .maghrib: "Maghrib"
        case .isha: "Isha"
        }
    }

    var arabic: String {
        switch self {
        case .fajr: "الفجر"
        case .sunrise: "الشروق"
        case .dhuhr: "الظهر"
        case .asr: "العصر"
        case .maghrib: "المغرب"
        case .isha: "العشاء"
        }
    }

    /// Sunrise is shown with the prayers but isn't one.
    var isPrayer: Bool { self != .sunrise }

    var symbol: String {
        switch self {
        case .fajr: "sun.horizon"
        case .sunrise: "sunrise"
        case .dhuhr: "sun.max"
        case .asr: "sun.min"
        case .maghrib: "sunset"
        case .isha: "moon.stars"
        }
    }

    static var prayers: [PrayerName] { allCases.filter(\.isPrayer) }
}

/// One prayer on one day.
struct PrayerTime: Hashable, Identifiable, Sendable {
    let name: PrayerName
    let date: Date

    var id: String { "\(name.rawValue)-\(Int(date.timeIntervalSince1970))" }
}

/// Where and how to calculate: coordinates, the location's time zone, and the method's angles.
struct PrayerCalculator: Equatable {
    var latitude: Double
    var longitude: Double
    var timeZone: TimeZone
    var parameters: CalculationParameters

    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    /// Fajr through Isha on the calendar day (in the location's time zone) containing `date`.
    func times(on date: Date) -> [PrayerTime] {
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        guard let times = PrayerTimes(coordinates: Coordinates(latitude: latitude, longitude: longitude),
                                      date: day, calculationParameters: parameters) else { return [] }
        return [
            PrayerTime(name: .fajr, date: times.fajr),
            PrayerTime(name: .sunrise, date: times.sunrise),
            PrayerTime(name: .dhuhr, date: times.dhuhr),
            PrayerTime(name: .asr, date: times.asr),
            PrayerTime(name: .maghrib, date: times.maghrib),
            PrayerTime(name: .isha, date: times.isha),
        ]
    }

    /// Yesterday, today, and tomorrow, so "now" always has a prayer before and after it.
    func timeline(around date: Date) -> [PrayerTime] {
        [-1, 0, 1].flatMap { offset in
            calendar.date(byAdding: .day, value: offset, to: date).map(times(on:)) ?? []
        }
    }

    /// Direction of the Kaaba in degrees clockwise from true north.
    var qibla: Double { Qibla(coordinates: Coordinates(latitude: latitude, longitude: longitude)).direction }
}

/// Where "now" falls among the prayers.
struct PrayerMoment: Equatable, Sendable {
    /// The prayer whose time it is, if any (between sunrise and Dhuhr there is none).
    var current: PrayerTime?
    /// The next prayer, sunrise skipped.
    var next: PrayerTime?
    /// The next time of any kind, sunrise included.
    var upcoming: PrayerTime?

    init(at now: Date, in timeline: [PrayerTime]) {
        let sorted = timeline.sorted { $0.date < $1.date }
        let last = sorted.last { $0.date <= now }
        current = last?.name.isPrayer == true ? last : nil
        next = sorted.first { $0.date > now && $0.name.isPrayer }
        upcoming = sorted.first { $0.date > now }
    }
}

// MARK: - Fasting

enum FastingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// During Ramadan only.
    case automatic
    /// Every day, for voluntary fasts.
    case always
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "During Ramadan"
        case .always: "Every day"
        case .off: "Off"
        }
    }
}

/// What a fasting day looks like right now: waiting for suhoor to end, fasting until iftar, or Eid.
enum FastingState: Equatable, Sendable {
    case suhoor(endsAt: Date)
    case fasting(startedAt: Date, iftarAt: Date)
    case eid

    /// How much of the fast is behind you, from Fajr (0) to Maghrib (1).
    func progress(at now: Date) -> Double? {
        guard case .fasting(let start, let iftar) = self, iftar > start else { return nil }
        return min(1, max(0, now.timeIntervalSince(start) / iftar.timeIntervalSince(start)))
    }

    static func at(_ now: Date, calculator: PrayerCalculator, mode: FastingMode, hijri: HijriCalendar) -> FastingState? {
        guard mode != .off else { return nil }
        let calendar = calculator.calendar
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
        let today = calculator.times(on: now), next = calculator.times(on: tomorrow)
        guard let fajr = today.first(where: { $0.name == .fajr })?.date,
              let maghrib = today.first(where: { $0.name == .maghrib })?.date,
              let tomorrowFajr = next.first(where: { $0.name == .fajr })?.date else { return nil }

        func isFastDay(_ date: Date) -> Bool {
            mode == .always || hijri.isRamadan(date)
        }

        if now < fajr {
            return isFastDay(now) ? .suhoor(endsAt: fajr) : nil
        }
        if now < maghrib {
            return isFastDay(now) ? .fasting(startedAt: fajr, iftarAt: maghrib) : nil
        }
        if isFastDay(tomorrow) { return .suhoor(endsAt: tomorrowFajr) }
        // The evening after the last fast of Ramadan.
        if mode == .automatic, hijri.isRamadan(now), hijri.isEid(tomorrow) { return .eid }
        return nil
    }
}

/// Hijri dates by the Umm al-Qura calendar, shifted by a day or two where the moon is sighted
/// differently.
struct HijriCalendar: Equatable, Sendable {
    var timeZone: TimeZone
    var offsetDays: Int

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .islamicUmmAlQura)
        calendar.timeZone = timeZone
        return calendar
    }

    private func shifted(_ date: Date) -> Date {
        // Noon, so a shifted day never lands on the edge of the one before or after.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        let noon = gregorian.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        return gregorian.date(byAdding: .day, value: offsetDays, to: noon) ?? noon
    }

    func components(_ date: Date) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: shifted(date))
    }

    func isRamadan(_ date: Date) -> Bool { components(date).month == 9 }

    func isEid(_ date: Date) -> Bool {
        let parts = components(date)
        return parts.month == 10 && parts.day == 1
    }

    /// "14 Jumada al-Akhirah 1448".
    func format(_ date: Date) -> String {
        let parts = components(date)
        guard let day = parts.day, let month = parts.month, let year = parts.year else { return "" }
        return "\(day) \(Self.months[(month - 1) % 12]) \(year)"
    }

    static let months = [
        "Muharram", "Safar", "Rabi al-Awwal", "Rabi al-Thani", "Jumada al-Ula", "Jumada al-Akhirah",
        "Rajab", "Shaban", "Ramadan", "Shawwal", "Dhu al-Qadah", "Dhu al-Hijjah",
    ]
}
