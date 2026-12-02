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
- **Hover to open:** a slim strip across the top of the screen, as wide as Pier's panel and about
  160 points tall. One line with the Hijri date and place (and the fast, when there is one),
  then the day's six times side by side, the next one lit up with how long until it. Right-click
  a time to change its alert. The calculation method and qibla are in Settings.
- **At prayer time** the notch opens with the prayer's name and your sound, which you can stop
  from the notch. Per prayer: sound, silent, or off. Optional reminder 5–45 minutes before.
- **A living sky.** The notch takes on the colors of the hour, from the day's real prayer
  times: violet before Fajr, a peach sunrise, blue at midday, gold through Asr, orange and
  magenta at Maghrib, deep blue with stars after Isha. Open, the whole notch is a field with a
  tree under that sky, alive: clouds drifting over, grass and the tree moving in the wind, birds
  crossing by day, the sun rising from and setting behind the hills, and at night the moon,
  twinkling stars, shooting stars, and fireflies over the grass. The field turns golden at
  sunset and to silhouette at night. It only animates while open, and holds still with Reduce
  Motion.
  At prayer time a little window plays the moment: the sun coming up, going down behind the
  horizon, the moon and stars coming out.
- **Fixed in the notch.** It stays put while you swipe between desktops or into a full-screen app.
- **A verse at prayer time:** a random one of 46 short verses and Quranic duas, in the alert when
  a prayer's time comes. Ramadan adds verses on fasting and the Night of Power.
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

Development flags: `--open` keeps the panel down, `--settings` opens settings,
`--preview-alert maghrib` raises the alert for a prayer, and `--sky-hour 16.3` draws the sky at
that hour.

The verses are generated: `python3 scripts/fetch_verses.py` fetches the list in that script and
writes `Sources/PrayerNotch/Prayer/Verses.swift`. Never edit that file by hand; the Quran text
has to stay exactly as published.

## How it works

| Part | Source |
| --- | --- |
| Prayer times | [Adhan](https://github.com/batoulapps/adhan-swift) 1.5.0 (MIT), pinned exactly |
| Verses | Tanzil Project Arabic text (verbatim, credited), Pickthall's 1930 English, public domain |
| Sky | Colors blended between keyframes set by the day's prayer times |
| Hijri date and Ramadan | Foundation's Umm al-Qura calendar, with a user offset |
| Location | Core Location, and `CLGeocoder` for city search, place names, and time zones |
| Alerts | One timer armed for the next reminder or prayer, re-armed on wake, clock, and time zone changes |
| Sound | `NSSound` for Mac sounds, `AVAudioPlayer` for your own recording |
| Notch | Pier's borderless panel: hover to open, clicks pass through everywhere else |
| Staying in place | A window-server space of its own above every desktop (private `CGSSpace` calls, looked up at run time; without them it's an ordinary all-desktops panel). Rules out the Mac App Store. |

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
- **A modern translation**, if wanted. Pickthall's is free to use but old-fashioned ("thee",
  "ye"); modern ones such as Saheeh International need a license.
- **An adhan recording you're allowed to ship.** Recordings are copyrighted. Until one is
  licensed, the app uses Mac sounds and lets people add their own.
- **Licensing:** checkout, license keys, and a trial (Dodo Payments or Lemon Squeezy).
- **Developer ID signing and notarization**, so macOS opens it without warnings.
- **Arabic, and maybe Urdu, Turkish, Indonesian, French** for the interface.
