import Adhan
import XCTest
@testable import PrayerNotch

final class PrayerScheduleTests: XCTestCase {
    private func date(_ string: String, _ zone: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: zone)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: string)!
    }

    private func clock(_ time: PrayerTime?, _ zone: String) -> String {
        guard let time else { return "-" }
        let formatter = DateFormatter()
        formatter.timeZone = TimeZone(identifier: zone)
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: time.date)
    }

    private func calculator(lat: Double, lon: Double, zone: String, country: String?, settings: PrayerSettings = PrayerSettings()) -> PrayerCalculator {
        let location = SavedLocation(name: "Test", latitude: lat, longitude: lon, timeZoneID: zone, countryCode: country, isCurrent: false)
        return PrayerCalculator(latitude: lat, longitude: lon, timeZone: location.timeZone, parameters: settings.parameters(for: location))
    }

    /// Published Umm al-Qura times for Makkah on 5 January 2016, within a minute.
    func testMakkahMatchesUmmAlQura() {
        let zone = "Asia/Riyadh"
        let calc = calculator(lat: 21.427009, lon: 39.828685, zone: zone, country: "SA")
        let times = calc.times(on: date("2016-01-05 12:00", zone))
        let expected = ["05:38", "07:00", "12:26", "15:31", "17:52", "19:22"]
        for (time, want) in zip(times, expected) {
            let got = clock(time, zone)
            let minutes = { (s: String) in Int(s.prefix(2))! * 60 + Int(s.suffix(2))! }
            XCTAssertLessThanOrEqual(abs(minutes(got) - minutes(want)), 1, "\(time.name.title): \(got), expected \(want)")
        }
    }

    /// moonsighting.com's London times for 1 January 2016 (Hanafi Asr), within a minute.
    func testLondonMatchesMoonsightingCommittee() {
        let zone = "Europe/London"
        var settings = PrayerSettings()
        settings.automaticMethod = false
        settings.method = .moonsightingCommittee
        settings.madhab = .hanafi
        let calc = calculator(lat: 51.507194, lon: -0.116711, zone: zone, country: "GB", settings: settings)
        let times = calc.times(on: date("2016-01-01 12:00", zone))
        // Fajr 06:25, sunrise 08:06, Dhuhr 12:09, Asr 14:15, Maghrib 16:05, Isha 17:38
        let expected = ["06:25", "08:06", "12:09", "14:15", "16:05", "17:38"]
        for (time, want) in zip(times, expected) {
            let got = clock(time, zone)
            let minutes = { (s: String) in Int(s.prefix(2))! * 60 + Int(s.suffix(2))! }
            XCTAssertLessThanOrEqual(abs(minutes(got) - minutes(want)), 1, "\(time.name.title): \(got), expected \(want)")
        }
    }

    func testCountrySuggestions() {
        XCTAssertEqual(PrayerSettings.suggestedMethod(for: "SA"), .ummAlQura)
        XCTAssertEqual(PrayerSettings.suggestedMethod(for: "us"), .northAmerica)
        XCTAssertEqual(PrayerSettings.suggestedMethod(for: "NL"), .muslimWorldLeague)
        XCTAssertEqual(PrayerSettings.suggestedMethod(for: nil), .muslimWorldLeague)
        XCTAssertEqual(PrayerSettings.suggestedMadhab(for: "PK"), .hanafi)
        XCTAssertEqual(PrayerSettings.suggestedMadhab(for: "MA"), .shafi)
    }

    func testAdjustmentsShiftTimes() {
        let zone = "Europe/Amsterdam"
        var settings = PrayerSettings()
        let plain = calculator(lat: 52.37, lon: 4.9, zone: zone, country: "NL", settings: settings)
        settings.adjustments[.maghrib] = 3
        let adjusted = calculator(lat: 52.37, lon: 4.9, zone: zone, country: "NL", settings: settings)
        let day = date("2026-06-01 12:00", zone)
        let before = plain.times(on: day).first { $0.name == .maghrib }!.date
        let after = adjusted.times(on: day).first { $0.name == .maghrib }!.date
        XCTAssertEqual(after.timeIntervalSince(before), 180, accuracy: 60)
    }

    /// Amsterdam in June: twilight never ends, so Isha and Fajr rely on a high latitude rule.
    func testHighLatitudeSummerStillHasEveryTime() {
        let zone = "Europe/Amsterdam"
        let calc = calculator(lat: 52.37, lon: 4.9, zone: zone, country: "NL")
        let times = calc.times(on: date("2026-06-21 12:00", zone))
        XCTAssertEqual(times.map(\.name), PrayerName.allCases)
        XCTAssertEqual(times.map(\.date), times.map(\.date).sorted())
    }

    func testMomentAcrossMidnight() {
        let zone = "Europe/Amsterdam"
        let calc = calculator(lat: 52.37, lon: 4.9, zone: zone, country: "NL")
        // Just after midnight: Isha (yesterday's) is current, Fajr is next.
        let lateNight = date("2026-12-02 00:30", zone)
        let night = PrayerMoment(at: lateNight, in: calc.timeline(around: lateNight))
        XCTAssertEqual(night.current?.name, .isha)
        XCTAssertEqual(night.next?.name, .fajr)

        // Between sunrise and Dhuhr: no current prayer; the next is Dhuhr, sunrise is skipped.
        let morning = date("2026-12-02 10:00", zone)
        let midMorning = PrayerMoment(at: morning, in: calc.timeline(around: morning))
        XCTAssertNil(midMorning.current)
        XCTAssertEqual(midMorning.next?.name, .dhuhr)

        // After Isha: tomorrow's Fajr is next.
        let evening = date("2026-12-02 23:00", zone)
        let late = PrayerMoment(at: evening, in: calc.timeline(around: evening))
        XCTAssertEqual(late.current?.name, .isha)
        XCTAssertEqual(late.next?.name, .fajr)
        XCTAssertGreaterThan(late.next!.date, evening)
    }

    func testRamadanFastingWindows() {
        let zone = "Asia/Riyadh"
        let calc = calculator(lat: 21.427009, lon: 39.828685, zone: zone, country: "SA")
        let hijri = HijriCalendar(timeZone: TimeZone(identifier: zone)!, offsetDays: 0)

        // Mid-Ramadan 1448 (late February 2027 by Umm al-Qura).
        let midday = date("2027-02-25 13:00", zone)
        XCTAssertTrue(hijri.isRamadan(midday))
        guard case .fasting(let start, let iftar) = FastingState.at(midday, calculator: calc, mode: .automatic, hijri: hijri) else {
            return XCTFail("Expected to be fasting")
        }
        XCTAssertLessThan(start, midday)
        XCTAssertGreaterThan(iftar, midday)
        XCTAssertNotNil(FastingState.fasting(startedAt: start, iftarAt: iftar).progress(at: midday))

        // Before dawn: suhoor.
        guard case .suhoor = FastingState.at(date("2027-02-25 03:00", zone), calculator: calc, mode: .automatic, hijri: hijri) else {
            return XCTFail("Expected suhoor before Fajr")
        }

        // Outside Ramadan, nothing unless asked for every day.
        let june = date("2027-06-10 13:00", zone)
        XCTAssertNil(FastingState.at(june, calculator: calc, mode: .automatic, hijri: hijri))
        XCTAssertNotNil(FastingState.at(june, calculator: calc, mode: .always, hijri: hijri))
        XCTAssertNil(FastingState.at(midday, calculator: calc, mode: .off, hijri: hijri))
    }

    func testEidEvening() {
        let zone = "Asia/Riyadh"
        let calc = calculator(lat: 21.427009, lon: 39.828685, zone: zone, country: "SA")
        let hijri = HijriCalendar(timeZone: TimeZone(identifier: zone)!, offsetDays: 0)
        // Find the last day of Ramadan 1448 and check its evening reads as Eid.
        var day = date("2027-03-01 21:00", zone)
        for _ in 0..<20 where !hijri.isEid(day.addingTimeInterval(86_400)) { day.addTimeInterval(86_400) }
        XCTAssertTrue(hijri.isRamadan(day))
        XCTAssertEqual(FastingState.at(day, calculator: calc, mode: .automatic, hijri: hijri), .eid)
    }

    func testHijriFormatAndOffset() {
        let zone = TimeZone(identifier: "Asia/Riyadh")!
        let day = date("2027-02-25 13:00", "Asia/Riyadh")
        let base = HijriCalendar(timeZone: zone, offsetDays: 0).components(day)
        let shifted = HijriCalendar(timeZone: zone, offsetDays: 1).components(day)
        XCTAssertEqual(base.month, 9)
        XCTAssertNotEqual(base.day, shifted.day)
        XCTAssertTrue(HijriCalendar(timeZone: zone, offsetDays: 0).format(day).contains("Ramadan"))
    }

    func testSettingsRoundTrip() throws {
        var settings = PrayerSettings()
        settings.adjustments[.isha] = -2
        settings.alerts[.fajr] = .silent
        settings.sound = .file("/tmp/adhan.mp3")
        settings.automaticMethod = false
        settings.method = .turkey
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(PrayerSettings.self, from: data), settings)
    }

    func testOldOrPartialSettingsKeepDefaults() throws {
        let partial = Data(#"{"fasting":"always","reminderMinutes":10,"earDisplay":"somethingNew"}"#.utf8)
        let settings = try JSONDecoder().decode(PrayerSettings.self, from: partial)
        XCTAssertEqual(settings.fasting, .always)
        XCTAssertEqual(settings.reminderMinutes, 10)
        XCTAssertEqual(settings.earDisplay, .always) // unknown value falls back to the default
        XCTAssertTrue(settings.automaticMethod)
    }

    func testNotchShowsIftarAlwaysAndSuhoorOnlyNearDawn() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fasting = FastingState.fasting(startedAt: now.addingTimeInterval(-3600), iftarAt: now.addingTimeInterval(9 * 3600))
        XCTAssertNotNil(fasting.earTarget(at: now))
        XCTAssertNil(FastingState.suhoor(endsAt: now.addingTimeInterval(10 * 3600)).earTarget(at: now))
        XCTAssertNotNil(FastingState.suhoor(endsAt: now.addingTimeInterval(2 * 3600)).earTarget(at: now))
        XCTAssertNil(FastingState.eid.earTarget(at: now))
        XCTAssertEqual(now.addingTimeInterval(9 * 3600 - 30).countdown(from: now), "9h")
        XCTAssertEqual(now.addingTimeInterval(83 * 60 - 10).countdown(from: now), "1h 23m")
        XCTAssertEqual(now.addingTimeInterval(20).countdown(from: now), "1m")
        XCTAssertEqual(now.countdown(from: now), "now")
    }

    func testVersePickingIsSteadyAndCoversTheCollection() {
        XCTAssertGreaterThanOrEqual(Verse.all.count, 40)
        XCTAssertEqual(Set(Verse.all.map(\.id)).count, Verse.all.count, "no verse twice")
        XCTAssertEqual(Verse.pick(for: "isha-123-0", inRamadan: false), Verse.pick(for: "isha-123-0", inRamadan: false))
        // Ramadan verses only in Ramadan.
        let outside = Set((0..<500).compactMap { Verse.pick(for: "k\($0)", inRamadan: false)?.id })
        XCTAssertFalse(outside.contains("97:3"))
        let inside = Set((0..<2000).compactMap { Verse.pick(for: "k\($0)", inRamadan: true)?.id })
        XCTAssertTrue(inside.contains("97:3"))
        // Shuffling usually lands somewhere else.
        let shuffled = Set((0..<10).compactMap { Verse.pick(for: "fajr-1-\($0)", inRamadan: false)?.id })
        XCTAssertGreaterThan(shuffled.count, 5)
        XCTAssertTrue(Verse.all.allSatisfy { !$0.arabic.isEmpty && !$0.english.isEmpty })
    }

    func testSkyFollowsTheDay() {
        let zone = "Europe/Amsterdam"
        let calc = calculator(lat: 52.37, lon: 4.9, zone: zone, country: "NL")
        let noon = date("2026-12-02 13:00", zone), night = date("2026-12-02 23:30", zone)
        XCTAssertEqual(SkyLook.at(noon, timeline: calc.timeline(around: noon)).stars, 0)
        XCTAssertEqual(SkyLook.at(night, timeline: calc.timeline(around: night)), .night)
        // The sun is up at noon, halfway-ish across; the moon is out at night.
        guard case .sun(let progress) = SkyBody.at(noon, timeline: calc.timeline(around: noon)) else { return XCTFail("sun") }
        XCTAssertGreaterThan(progress, 0.4)
        XCTAssertLessThan(progress, 0.8)
        guard case .moon = SkyBody.at(night, timeline: calc.timeline(around: night)) else { return XCTFail("moon") }
        // No jumps: a minute apart, the sky barely changes, even across Maghrib.
        let maghrib = calc.times(on: noon).first { $0.name == .maghrib }!.date
        let before = SkyLook.at(maghrib.addingTimeInterval(-30), timeline: calc.timeline(around: maghrib))
        let after = SkyLook.at(maghrib.addingTimeInterval(30), timeline: calc.timeline(around: maghrib))
        XCTAssertLessThan(abs(before.horizon.r - after.horizon.r) + abs(before.horizon.g - after.horizon.g), 0.05)
    }
}
