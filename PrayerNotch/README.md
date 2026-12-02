# PrayerNotch

*Working name. The name lives in `Brand.name` (Sources/PrayerNotch/App/Main.swift), Resources/Info.plist, and build.sh.*

Prayer times in the MacBook notch. The next prayer and a countdown sit beside the notch; hover
for today's times; at prayer time the notch grows into an alert with your chosen sound. During
Ramadan it counts down to iftar and to the end of suhoor.

Built from Pier's notch engine, as its own app. It runs on macOS 14 Sonoma or later, on Macs
with or without a notch.

## Features

- **Beside the notch:** the next prayer and how long until it ("Asr 1h 23m"), lit up in the last
  ten minutes. Choose to show it always, only in the last hour, or only at prayer time.
- **Today's times** on hover: Fajr, sunrise, Dhuhr, Asr, Maghrib, Isha, with the Hijri and
  Gregorian date, the next prayer picked out, and the qibla bearing.
- **At prayer time** the notch opens with the prayer's name and your sound, which you can stop
  from the notch. Per prayer: sound, silent, or off. Optional reminder 5–45 minutes before.
- **Your own adhan:** choose any audio file. It's copied into the app's folder, so moving the
  original doesn't silence it.
- **Ramadan:** iftar countdown with a progress bar through the fast, suhoor countdown before
  dawn, and "Eid Mubarak" on the last evening. Or turn it on every day for voluntary fasts.
- **Accurate where you are:** the calculation method follows your country automatically (Umm
  al-Qura, ISNA, Muslim World League, Egyptian, Karachi, Diyanet, Dubai, Qatar, Kuwait,
  Singapore, Tehran, Moonsighting Committee), with Hanafi Asr where it's the norm and a rule for
  high latitudes. Everything can be set by hand, plus per-prayer minute adjustments to match
  your mosque and a Hijri date offset of up to two days.

## Build

```bash
./build.sh            # builds build/PrayerNotch.app
./build.sh --install  # also copies it to /Applications and opens it
swift test            # calculation, schedule, and fasting tests
```

Development flags: `--open` keeps the panel down, `--settings` opens settings, and
`--preview-alert` raises the prayer-time alert.

## How it works

| Part | Source |
| --- | --- |
| Prayer times | [Adhan](https://github.com/batoulapps/adhan-swift) 1.5.0 (MIT), pinned exactly |
| Hijri date and Ramadan | Foundation's Umm al-Qura calendar, with a user offset |
| Location | Core Location, and `CLGeocoder` for city search, place names, and time zones |
| Alerts | One timer armed for the next reminder or prayer, re-armed on wake, clock, and time zone changes |
| Sound | `NSSound` for Mac sounds, `AVAudioPlayer` for your own recording |
| Notch | Pier's borderless panel: hover to open, clicks pass through everywhere else |

The tests check the calculation against published Umm al-Qura times for Makkah and
moonsighting.com times for London, both within a minute, plus the next-prayer logic around
midnight, Amsterdam's midsummer nights, the fasting windows, and Eid.

```
Sources/PrayerNotch/App/     entry point, app model, menu bar item
Sources/PrayerNotch/Notch/   notch window and shape
Sources/PrayerNotch/Prayer/  schedule, settings, clock and alerts, location, sound
Sources/PrayerNotch/Views/   the notch, the panel, settings
```

## Privacy

PrayerNotch has no servers, account, or analytics, and sends nothing anywhere. Times are
calculated on the Mac. Finding your location and searching for a city go through Apple's
location service.

## Before selling it

- **A name and icon.** There's no app icon yet.
- **An adhan recording you're allowed to ship.** Recordings are copyrighted. Until one is
  licensed, the app uses Mac sounds and lets people add their own.
- **Licensing:** checkout, license keys, and a trial (Dodo Payments or Lemon Squeezy).
- **Developer ID signing and notarization**, so macOS opens it without warnings.
- **Arabic, and maybe Urdu, Turkish, Indonesian, French** for the interface.
