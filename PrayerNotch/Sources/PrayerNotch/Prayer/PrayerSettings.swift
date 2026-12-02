@preconcurrency import Adhan
import Foundation

/// A place to calculate for: the Mac's own location, or a city picked by hand.
struct SavedLocation: Codable, Equatable, Sendable {
    var name: String
    var latitude: Double
    var longitude: Double
    var timeZoneID: String?
    /// ISO country code, used to suggest the method people there follow.
    var countryCode: String?
    /// Found through Location Services rather than searched for.
    var isCurrent: Bool

    var timeZone: TimeZone { timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current }
}

/// How each prayer announces itself.
enum AlertStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The notch opens and the sound plays.
    case sound
    /// The notch opens, quietly.
    case silent
    case off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sound: "Sound"
        case .silent: "Silent"
        case .off: "Off"
        }
    }

    var symbol: String {
        switch self {
        case .sound: "bell.fill"
        case .silent: "bell.slash"
        case .off: "bell.slash.fill"
        }
    }

    var nextStyle: AlertStyle {
        switch self {
        case .sound: .silent
        case .silent: .off
        case .off: .sound
        }
    }
}

/// When the countdown shows beside the closed notch.
enum EarDisplay: String, Codable, CaseIterable, Identifiable, Sendable {
    case always
    /// In the last hour before a prayer, and while fasting.
    case lastHour
    /// Only when a prayer's time comes.
    case atPrayerTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .always: "Always"
        case .lastHour: "In the last hour before a prayer"
        case .atPrayerTime: "Only at prayer time"
        }
    }
}

/// Everything the user can choose, saved as one value.
struct PrayerSettings: Codable, Equatable {
    /// Follow the method most used in the location's country.
    var automaticMethod = true
    var method: CalculationMethod = .muslimWorldLeague
    var madhab: Madhab = .shafi
    /// Nil follows Adhan's recommendation for the latitude.
    var highLatitudeRule: HighLatitudeRule?
    /// Minutes added to (or taken from) each calculated time, to match a local mosque.
    var adjustments: [PrayerName: Int] = [:]

    var alerts: [PrayerName: AlertStyle] = [.fajr: .sound, .sunrise: .off, .dhuhr: .sound, .asr: .sound, .maghrib: .sound, .isha: .sound]
    /// A heads-up this many minutes before each prayer. Zero for none.
    var reminderMinutes = 0
    var sound = AlertSound.system("Glass")

    var fasting = FastingMode.automatic
    var hijriOffset = 0

    /// A verse when a prayer's time comes, in the alert.
    var showsVerses = true

    /// The notch takes on the colors of the sky through the day.
    var showsSky = true

    var earDisplay = EarDisplay.always
    var opensOnPrayerTime = true
    var use24Hour = false

    func alert(for prayer: PrayerName) -> AlertStyle { alerts[prayer] ?? (prayer.isPrayer ? .sound : .off) }

    /// The method actually used: the country's, or the one picked.
    func effectiveMethod(for location: SavedLocation?) -> CalculationMethod {
        automaticMethod ? Self.suggestedMethod(for: location?.countryCode) : method
    }

    func effectiveMadhab(for location: SavedLocation?) -> Madhab {
        automaticMethod ? Self.suggestedMadhab(for: location?.countryCode) : madhab
    }

    func parameters(for location: SavedLocation) -> CalculationParameters {
        var parameters = effectiveMethod(for: location).params
        parameters.madhab = effectiveMadhab(for: location)
        parameters.highLatitudeRule = highLatitudeRule
            ?? HighLatitudeRule.recommended(for: Coordinates(latitude: location.latitude, longitude: location.longitude))
        parameters.adjustments = PrayerAdjustments(
            fajr: adjustments[.fajr] ?? 0, sunrise: adjustments[.sunrise] ?? 0, dhuhr: adjustments[.dhuhr] ?? 0,
            asr: adjustments[.asr] ?? 0, maghrib: adjustments[.maghrib] ?? 0, isha: adjustments[.isha] ?? 0)
        return parameters
    }

    /// The method a country's mosques and authorities mostly use.
    static func suggestedMethod(for countryCode: String?) -> CalculationMethod {
        switch countryCode?.uppercased() {
        case "SA", "YE": .ummAlQura
        case "AE", "OM", "BH": .dubai
        case "QA": .qatar
        case "KW": .kuwait
        case "EG", "SD", "LY", "DZ", "MA", "TN", "SY", "LB", "JO", "PS", "IQ": .egyptian
        case "PK", "IN", "BD", "AF", "LK", "NP": .karachi
        case "TR", "AZ": .turkey
        case "IR": .tehran
        case "SG", "MY", "ID", "BN": .singapore
        case "US", "CA", "MX": .northAmerica
        case "GB", "IE": .moonsightingCommittee
        default: .muslimWorldLeague
        }
    }

    /// Hanafi Asr where it's the norm.
    static func suggestedMadhab(for countryCode: String?) -> Madhab {
        switch countryCode?.uppercased() {
        case "PK", "IN", "BD", "AF", "TR", "AZ", "UZ", "TJ", "KZ", "KG", "TM", "BA", "AL", "XK": .hanafi
        default: .shafi
        }
    }
}

extension PrayerSettings {
    /// Reads saved settings leniently: anything missing, say a setting added in a later version,
    /// or anything that no longer reads, keeps its default instead of resetting everything.
    init(from decoder: Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let decoded = try? container.decodeIfPresent(T.self, forKey: key) { value = decoded }
        }
        read(.automaticMethod, into: &automaticMethod)
        read(.method, into: &method)
        read(.madhab, into: &madhab)
        read(.highLatitudeRule, into: &highLatitudeRule)
        read(.adjustments, into: &adjustments)
        read(.alerts, into: &alerts)
        read(.reminderMinutes, into: &reminderMinutes)
        read(.sound, into: &sound)
        read(.fasting, into: &fasting)
        read(.hijriOffset, into: &hijriOffset)
        read(.showsVerses, into: &showsVerses)
        read(.showsSky, into: &showsSky)
        read(.earDisplay, into: &earDisplay)
        read(.opensOnPrayerTime, into: &opensOnPrayerTime)
        read(.use24Hour, into: &use24Hour)
    }
}

/// The sound at prayer time: one of the Mac's own, or an audio file of your choosing, such as a
/// recording of the adhan.
enum AlertSound: Codable, Equatable, Hashable, Sendable {
    case system(String)
    case file(String)

    var title: String {
        switch self {
        case .system(let name): name
        case .file(let path): URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
        }
    }

    static let systemChoices = ["Glass", "Hero", "Ping", "Purr", "Submarine", "Blow", "Tink"]
}

extension CalculationMethod {
    var title: String {
        switch self {
        case .muslimWorldLeague: "Muslim World League"
        case .egyptian: "Egyptian General Authority"
        case .karachi: "University of Islamic Sciences, Karachi"
        case .ummAlQura: "Umm al-Qura, Makkah"
        case .dubai: "Dubai"
        case .moonsightingCommittee: "Moonsighting Committee"
        case .northAmerica: "ISNA (North America)"
        case .kuwait: "Kuwait"
        case .qatar: "Qatar"
        case .singapore: "Singapore, Malaysia, Indonesia"
        case .tehran: "Institute of Geophysics, Tehran"
        case .turkey: "Diyanet, Türkiye"
        case .other: "Custom"
        }
    }

    static var choices: [CalculationMethod] { allCases.filter { $0 != .other } }
}

extension Madhab {
    var title: String {
        switch self {
        case .shafi: "Standard (Shafi'i, Maliki, Hanbali)"
        case .hanafi: "Hanafi"
        }
    }

    var shortTitle: String { self == .hanafi ? "Hanafi Asr" : "Standard Asr" }
}

extension HighLatitudeRule {
    var title: String {
        switch self {
        case .middleOfTheNight: "Middle of the night"
        case .seventhOfTheNight: "Seventh of the night"
        case .twilightAngle: "Twilight angle"
        }
    }
}
