import AppKit
import Observation
import SwiftUI

/// UI state of the notch window.
@MainActor
@Observable
final class NotchState {
    var isExpanded = false
    /// Frame of the visible surface in the window's coordinates (top-left origin).
    var surfaceRect: CGRect = .zero
    /// Size of the camera housing, or of a stand-in hover target on displays without one.
    var notchSize = CGSize(width: 200, height: 32)
    var hasNotch = true
    /// While set, the panel stays open even without the pointer over it.
    var peekUntil: Date?

    var isPinned = UserDefaults.standard.bool(forKey: "pinned") {
        didSet { UserDefaults.standard.set(isPinned, forKey: "pinned") }
    }
    var openOnHover = UserDefaults.standard.object(forKey: "openOnHover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(openOnHover, forKey: "openOnHover") }
    }
    var isVisible = true {
        didSet { onLayoutChange?() }
    }

    @ObservationIgnored var onLayoutChange: (() -> Void)?

    /// Opens the panel for a while, e.g. on first launch.
    func peek(for seconds: TimeInterval) {
        peekUntil = .now.addingTimeInterval(seconds)
        isExpanded = true
    }
}

/// A borderless panel that floats above other windows without stealing focus.
private final class NotchWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Clicks act immediately instead of first focusing the panel.
private final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Hangs the window from the notch and opens or closes it as the pointer comes and goes. The
/// window is as big as the open panel but ignores the mouse outside the visible surface, so the
/// menu bar and the windows beneath stay clickable.
@MainActor
final class NotchPanelController {
    private let model: AppModel
    private let panel: NotchWindow
    private var pointerTimer: Timer?
    /// Holds the window fixed in the notch across Spaces; nil if macOS doesn't allow it.
    private let space = NotchSpace()
    private var hoverStartedAt: Date?
    private var leftAt: Date?

    private static let windowSize = CGSize(width: 900, height: 300)
    private static let openDelay: TimeInterval = 0.2
    private static let closeDelay: TimeInterval = 0.45

    init(model: AppModel) {
        self.model = model
        panel = NotchWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.ignoresMouseEvents = true

        // The panel never becomes key, so without this every control would draw dimmed.
        let root = NotchRootView()
            .environment(model)
            .environment(\.controlActiveState, .key)
        let hostingView = FirstMouseHostingView(rootView: root)
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        model.notch.onLayoutChange = { [weak self] in self?.layout() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }

        layout()
        space?.pin(panel)
        let timer = Timer(timeInterval: 1.0 / 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackPointer() }
        }
        // In the common modes, so it keeps running while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        pointerTimer = timer
    }

    private func layout() {
        let notch = model.notch
        guard notch.isVisible else { panel.orderOut(nil); return }

        // Prefer the built-in display, which is the one with the notch.
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens.first else { return }
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch.notchSize = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
            notch.hasNotch = true
        } else {
            // No notch: a pill in the middle of the menu bar stands in for it.
            notch.notchSize = CGSize(width: 180, height: max(24, screen.frame.maxY - screen.visibleFrame.maxY))
            notch.hasNotch = false
        }
        let size = CGSize(width: Self.windowSize.width, height: min(Self.windowSize.height, screen.frame.height - 40))
        panel.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    /// The visible surface in screen coordinates.
    private var surfaceOnScreen: NSRect {
        let rect = model.notch.surfaceRect
        let frame = panel.frame
        return NSRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private func trackPointer() {
        let notch = model.notch
        guard notch.isVisible else { return }

        let inside = surfaceOnScreen.insetBy(dx: -2, dy: -2).contains(NSEvent.mouseLocation)
        panel.ignoresMouseEvents = !inside
        let now = Date.now

        if inside {
            leftAt = nil
            notch.peekUntil = nil
            if !notch.isExpanded, notch.openOnHover {
                if let started = hoverStartedAt {
                    if now.timeIntervalSince(started) >= Self.openDelay { notch.isExpanded = true }
                } else {
                    hoverStartedAt = now
                }
            }
            return
        }

        hoverStartedAt = nil
        guard notch.isExpanded, !notch.isPinned else { leftAt = nil; return }
        if let peek = notch.peekUntil, peek > now { return }
        if let left = leftAt {
            if now.timeIntervalSince(left) >= Self.closeDelay {
                notch.isExpanded = false
                notch.peekUntil = nil
                leftAt = nil
            }
        } else {
            leftAt = now
        }
    }
}
