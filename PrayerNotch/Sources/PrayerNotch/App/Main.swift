import AppKit
import Observation
import ServiceManagement
import SwiftUI

/// The product's name in one place, so renaming it before launch is a small change. The bundle
/// name and identifier in Resources/Info.plist and build.sh follow it.
enum Brand {
    static let name = "PrayerNotch"
    /// Warm gold, like lamplight in a mosque, for whatever is next.
    static let accent = Color(red: 0.98, green: 0.78, blue: 0.38)
}

@main
struct PrayerNotchApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent()
                .environment(delegate.model)
        } label: {
            Image(systemName: "moon.stars")
                .accessibilityLabel(Brand.name)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var panelController: NotchPanelController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        panelController = NotchPanelController(model: model)

        // Development aids, for checking screens without waiting for a prayer:
        // --open drops the panel down and keeps it there, --settings opens settings, and
        // --preview-alert [fajr|sunrise|dhuhr|asr|maghrib|isha] raises the alert,
        // and --sky-hour 13.5 draws the sky at that hour.
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--sky-hour"), index + 1 < arguments.count {
            model.clock.skyHourOverride = Double(arguments[index + 1])
        }
        if arguments.contains("--open") { model.notch.peek(for: 3600) }
        if arguments.contains("--settings") { model.openSettings() }
        if let index = arguments.firstIndex(of: "--preview-alert") {
            let prayer = arguments.indices.contains(index + 1) ? PrayerName(rawValue: arguments[index + 1]) : nil
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                self.model.clock.preview(prayer)
            }
        }
    }

    /// Opening the app again (Finder, Spotlight) brings the panel down, so settings and Quit are
    /// reachable even when the menu bar item hides behind the notch.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model.notch.isVisible = true
        model.notch.peek(for: 5)
        return false
    }
}

@MainActor
@Observable
final class AppModel {
    let notch = NotchState()
    let clock = PrayerClock()
    let locator = LocationService()
    /// Why finding the location failed, shown where it was asked for.
    var locationError: String?
    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

    func start() {
        clock.onAlert = { [weak self] _ in
            guard let self, self.clock.settings.opensOnPrayerTime else { return }
            self.notch.isVisible = true
        }
        clock.start()
        // First launch: drop the panel down so setting a location is the first thing you see.
        if clock.location == nil {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                self.notch.peek(for: 30)
            }
        }
    }

    func useCurrentLocation() {
        locationError = nil
        Task {
            do {
                clock.location = try await locator.current()
            } catch {
                locationError = error.localizedDescription
            }
        }
    }

    func openSettings() {
        notch.isExpanded = false
        SettingsWindowController.shared.show(model: self)
    }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("\(Brand.name): launch at login change failed: \(error.localizedDescription)")
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }
}

/// The menu bar item: a dependable way to see the next prayer, open settings, and quit.
private struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let clock = model.clock
        if let next = clock.moment.next {
            Text("\(next.name.title) at \(clock.format(next.date))")
        } else if clock.location == nil {
            Text("Set your location to see prayer times")
        }
        Divider()
        Button("Show Prayer Times") {
            model.notch.isVisible = true
            model.notch.peek(for: 6)
        }
        Button("Try the Prayer Time Alert") { clock.preview() }
            .disabled(clock.location == nil)
        Divider()
        Button("Settings…") { model.openSettings() }
            .keyboardShortcut(",")
        Button("Quit \(Brand.name)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
