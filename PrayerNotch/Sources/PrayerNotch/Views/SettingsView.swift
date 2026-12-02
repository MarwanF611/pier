@preconcurrency import Adhan
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Owns the settings window. The app has no Dock icon, so the window brings the app forward
/// itself when it opens.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "\(Brand.name) Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView().environment(model))
            window.setContentSize(NSSize(width: 520, height: 640))
            window.minSize = NSSize(width: 460, height: 420)
            window.center()
            self.window = window
        }
        // Opened from the notch, which never activates the app, so a polite activate() can be
        // turned down. Bring the window up regardless, then ask for the keyboard.
        window?.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var clock = model.clock
        Form {
            LocationSection()
            CalculationSection(settings: $clock.settings)
            AlertsSection(settings: $clock.settings)
            FastingSection(settings: $clock.settings)
            NotchSection(settings: $clock.settings)
            AboutSection()
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 420)
    }
}

// MARK: - Location

private struct LocationSection: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [SavedLocation] = []
    @State private var searchError: String?
    @State private var isSearching = false

    var body: some View {
        let clock = model.clock
        Section("Location") {
            LabeledContent("Calculating for") {
                if let location = clock.location {
                    Label(location.name, systemImage: location.isCurrent ? "location.fill" : "mappin")
                } else {
                    Text("Not set").foregroundStyle(.secondary)
                }
            }
            if let qibla = clock.calculator?.qibla {
                LabeledContent("Qibla", value: "\(Int(qibla.rounded()))° from north, \(Self.compass(qibla))")
            }
            HStack {
                TextField("Search for a city", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(search)
                Button("Search", action: search)
                    .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || isSearching)
                Button {
                    model.useCurrentLocation()
                } label: {
                    Label("Use My Location", systemImage: "location")
                }
                .disabled(model.locator.isLocating)
            }
            if let error = searchError ?? model.locationError {
                Text(error).font(.caption).foregroundStyle(.orange)
            }
            ForEach(results, id: \.name) { result in
                Button {
                    clock.location = result
                    results = []
                    query = ""
                } label: {
                    HStack {
                        Label(result.name, systemImage: "mappin")
                        Spacer()
                        Text(String(format: "%.2f°, %.2f°", result.latitude, result.longitude))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    static func compass(_ degrees: Double) -> String {
        ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"][Int((degrees / 45).rounded()) % 8]
    }

    private func search() {
        searchError = nil
        isSearching = true
        Task {
            defer { isSearching = false }
            do {
                results = try await model.locator.search(query)
            } catch {
                results = []
                searchError = error.localizedDescription
            }
        }
    }
}

// MARK: - Calculation

private struct CalculationSection: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: PrayerSettings

    var body: some View {
        let location = model.clock.location
        Section {
            Toggle("Choose for my location", isOn: $settings.automaticMethod)
            if settings.automaticMethod {
                LabeledContent("Method", value: settings.effectiveMethod(for: location).title)
                LabeledContent("Asr", value: settings.effectiveMadhab(for: location).title)
            } else {
                Picker("Method", selection: $settings.method) {
                    ForEach(CalculationMethod.choices, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Asr", selection: $settings.madhab) {
                    ForEach(Madhab.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            }
            Picker("High latitudes", selection: $settings.highLatitudeRule) {
                Text("Automatic").tag(HighLatitudeRule?.none)
                ForEach(HighLatitudeRule.allCases, id: \.self) { Text($0.title).tag(HighLatitudeRule?.some($0)) }
            }
        } header: {
            Text("Calculation")
        } footer: {
            Text("Calculated times can differ from your mosque's by a few minutes. Use the adjustments below to match it.")
        }

        Section("Adjustments") {
            ForEach(PrayerName.allCases) { prayer in
                let minutes = settings.adjustments[prayer] ?? 0
                Stepper(value: Binding(get: { minutes }, set: { settings.adjustments[prayer] = $0 == 0 ? nil : $0 }), in: -30...30) {
                    HStack {
                        Text(prayer.title)
                        Spacer()
                        Text(minutes == 0 ? "As calculated" : "\(minutes > 0 ? "+" : "")\(minutes) min")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }
}

// MARK: - Alerts

private struct AlertsSection: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: PrayerSettings
    @State private var importError: String?

    var body: some View {
        let clock = model.clock
        Section {
            ForEach(PrayerName.allCases) { prayer in
                Picker(prayer.title, selection: Binding(get: { settings.alert(for: prayer) }, set: { settings.alerts[prayer] = $0 })) {
                    ForEach(AlertStyle.allCases) { Text($0.title).tag($0) }
                }
            }
            HStack {
                Picker("Sound", selection: $settings.sound) {
                    ForEach(AlertSound.systemChoices, id: \.self) { Text($0).tag(AlertSound.system($0)) }
                    ForEach(importedSounds, id: \.self) { Text($0.title).tag($0) }
                }
                Button(clock.player.isPlaying ? "Stop" : "Play") {
                    if clock.player.isPlaying { clock.player.stop() } else { clock.player.play(settings.sound) }
                }
            }
            HStack {
                Text("Your own recording, such as an adhan")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Choose Audio File…", action: chooseFile)
            }
            if let importError {
                Text(importError).font(.caption).foregroundStyle(.orange)
            }
            Picker("Reminder before each prayer", selection: $settings.reminderMinutes) {
                Text("None").tag(0)
                ForEach([5, 10, 15, 20, 30, 45], id: \.self) { Text("\($0) minutes").tag($0) }
            }
            Toggle("Open the notch at prayer time", isOn: $settings.opensOnPrayerTime)
            HStack {
                Spacer()
                Button("Try It Now") { clock.preview() }
                    .disabled(clock.location == nil)
            }
        } header: {
            Text("Alerts")
        } footer: {
            Text("Sound plays your chosen sound and opens the notch. Silent only opens the notch.")
        }
    }

    /// Recordings imported before, so switching back to one is a single choice.
    private var importedSounds: [AlertSound] {
        let files = (try? FileManager.default.contentsOfDirectory(at: AlertPlayer.soundsFolder, includingPropertiesForKeys: nil)) ?? []
        var sounds = files.map { AlertSound.file($0.path) }
        if case .file = settings.sound, !sounds.contains(settings.sound) { sounds.append(settings.sound) }
        return sounds
    }

    private func chooseFile() {
        importError = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.prompt = "Use This Sound"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            settings.sound = try AlertPlayer.importSound(from: url)
        } catch {
            importError = "That file couldn't be played. Try an MP3, M4A, or WAV."
        }
    }
}

// MARK: - Fasting

private struct FastingSection: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: PrayerSettings

    var body: some View {
        Section {
            Picker("Fasting countdown", selection: $settings.fasting) {
                ForEach(FastingMode.allCases) { Text($0.title).tag($0) }
            }
            Stepper(value: $settings.hijriOffset, in: -2...2) {
                LabeledContent("Hijri date", value: model.clock.hijri.format(.now))
            }
        } header: {
            Text("Ramadan")
        } footer: {
            Text("Shows a countdown to iftar, and to the end of suhoor, beside the notch. If the month starts on a different day where you live, move the Hijri date to match.")
        }
    }
}

// MARK: - Notch

private struct NotchSection: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: PrayerSettings

    var body: some View {
        @Bindable var notch = model.notch
        Section("Notch") {
            Picker("Show the countdown", selection: $settings.earDisplay) {
                ForEach(EarDisplay.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Sky colors through the day", isOn: $settings.showsSky)
            Toggle("A verse at prayer time", isOn: $settings.showsVerses)
            Toggle("Open when the pointer is over the notch", isOn: $notch.openOnHover)
            Toggle("Use 24-hour time", isOn: $settings.use24Hour)
            Toggle("Open at login", isOn: Binding(get: { model.launchesAtLogin }, set: { model.setLaunchesAtLogin($0) }))
        }
    }
}

private struct AboutSection: View {
    var body: some View {
        Section("About") {
            LabeledContent(Brand.name, value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Development")
            Text("Prayer times are calculated on this Mac with Adhan, © Batoul Apps, under the MIT License. \(Brand.name) has no servers and sends nothing anywhere. Finding your location and searching for a city use Apple's location service.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Quran text from the Tanzil Project (tanzil.net), unchanged. English translation by Marmaduke Pickthall, 1930.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
