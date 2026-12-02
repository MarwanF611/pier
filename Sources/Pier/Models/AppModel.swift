import AppKit
import Carbon.HIToolbox
import Observation
import ServiceManagement

/// A reading that can be pinned beside the notch so it shows even while Pier is closed.
enum NotchStat: String, CaseIterable, Identifiable {
    case cpu, gpu, temperature, memory, disk, battery

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .temperature: "CPU Temperature"
        case .memory: "Memory"
        case .disk: "Free Disk Space"
        case .battery: "Battery"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "square.stack.3d.up"
        case .temperature: "thermometer.medium"
        case .memory: "memorychip"
        case .disk: "internaldrive"
        case .battery: "battery.75percent"
        }
    }
}

/// What the open panel shows: the Mac at a glance, or the agents at work on it.
enum PanelTab: String, CaseIterable, Identifiable {
    case home, claude

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: "Home"
        case .claude: "Agents"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house"
        case .claude: "sparkle"
        }
    }
}

/// UI state of the dock window itself.
@MainActor
@Observable
final class DockState {
    var isExpanded = false
    /// Frame of the visible surface in the dock window's coordinates (top-left origin).
    var surfaceRect: CGRect = .zero
    var tab = PanelTab(rawValue: UserDefaults.standard.string(forKey: "tab") ?? "") ?? .home {
        didSet { UserDefaults.standard.set(tab.rawValue, forKey: "tab") }
    }
    /// While set, the panel stays open even without the pointer over it.
    var peekUntil: Date?
    /// Set while typing in the panel, so it stays open with the pointer elsewhere until a
    /// click outside Pier, Escape, or sending closes it.
    var isHeldOpen = false

    var isPinned = UserDefaults.standard.bool(forKey: "pinned") {
        didSet { UserDefaults.standard.set(isPinned, forKey: "pinned") }
    }
    var openOnHover = UserDefaults.standard.object(forKey: "openOnHover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(openOnHover, forKey: "openOnHover") }
    }
    /// Size of the camera housing at the top of the screen, or of a stand-in hover target on
    /// displays without one. Set by the window controller.
    var notchSize = CGSize(width: 200, height: 32)
    var isVisible = true {
        didSet { onLayoutChange?() }
    }

    /// Readings that stay visible beside the notch while Pier is closed, in the order pinned.
    var notchPins: [NotchStat] = (UserDefaults.standard.stringArray(forKey: "notchPins") ?? []).compactMap(NotchStat.init) {
        didSet { UserDefaults.standard.set(notchPins.map(\.rawValue), forKey: "notchPins") }
    }
    /// Show the charger, headphones, and critical readings beside the notch for a moment.
    var notchShowsActivities = UserDefaults.standard.object(forKey: "notchShowsActivities") as? Bool ?? true {
        didSet { UserDefaults.standard.set(notchShowsActivities, forKey: "notchShowsActivities") }
    }
    /// Show artwork and a waveform beside the notch while music plays. Off unless asked for, so
    /// closed Pier is just the camera housing.
    var notchShowsMusic = UserDefaults.standard.bool(forKey: "notchShowsMusic") {
        didSet { UserDefaults.standard.set(notchShowsMusic, forKey: "notchShowsMusic") }
    }

    func isPinnedToNotch(_ stat: NotchStat) -> Bool { notchPins.contains(stat) }

    func toggleNotchPin(_ stat: NotchStat) {
        if let index = notchPins.firstIndex(of: stat) { notchPins.remove(at: index) } else { notchPins.append(stat) }
    }

    @ObservationIgnored var onLayoutChange: (() -> Void)?
    /// Makes the dock window take the keyboard, set by the window controller.
    @ObservationIgnored var onRequestKeyboard: (() -> Void)?

    /// Ends a hold from typing and closes the panel, unless it's pinned open.
    func closeHeld() {
        isHeldOpen = false
        if !isPinned { isExpanded = false }
    }

    /// Opens the panel for a moment, e.g. when an agent asks for permission.
    func peek(for seconds: TimeInterval = 2.5) {
        peekUntil = .now.addingTimeInterval(seconds)
        isExpanded = true
    }
}

@MainActor
@Observable
final class AppModel {
    let dock = DockState()
    let monitor = SystemMonitor()
    let music = MusicController()
    let cleaner = StorageCleaner()
    let activities = LiveActivities()
    let keepAwake = KeepAwake()
    @ObservationIgnored private(set) lazy var claude = ClaudeSessions(activities: activities)

    private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled
    @ObservationIgnored private var agentsHotKey: HotKey?

    static let agentsShortcut = "⌃⌥A"

    func start() {
        monitor.onSample = { [weak self] in self?.activities.observe($0) }
        monitor.start()
        music.start()
        activities.start()
        claude.onAttention = { [weak self] in self?.showAgents(holding: true) }
        claude.start()
        agentsHotKey = HotKey(keyCode: kVK_ANSI_A, modifiers: controlKey | optionKey) { [weak self] in
            MainActor.assumeIsolated { self?.toggleAgents() }
        }
    }

    /// Drops the Agents tab out of the notch. Held open, it stays until you answer or click
    /// elsewhere, so a permission request isn't gone before you've read it.
    func showAgents(holding: Bool = false) {
        dock.isVisible = true
        dock.tab = .claude
        if holding {
            dock.peek(for: 20)
        } else {
            dock.isExpanded = true
        }
    }

    private func toggleAgents() {
        if dock.isExpanded, dock.tab == .claude {
            dock.isHeldOpen = false
            dock.isExpanded = false
        } else {
            dock.tab = .claude
            dock.isVisible = true
            dock.isExpanded = true
            dock.isHeldOpen = true
            dock.onRequestKeyboard?()
        }
    }

    func setLaunchesAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Pier: launch at login change failed: \(error.localizedDescription)")
        }
        launchesAtLogin = SMAppService.mainApp.status == .enabled
    }
}
