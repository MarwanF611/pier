import AppKit
import Darwin

/// Keeps the notch window on a layer of its own above every Space, so it stays fixed in the
/// notch while you swipe between desktops or into a full-screen app, instead of sliding away
/// with the desktop it was on.
///
/// This uses the window server's own space calls, which aren't public API. They're looked up
/// at run time, so if a future macOS drops them the window simply behaves like an ordinary
/// all-Spaces panel instead of failing to launch. Not suitable for the Mac App Store.
@MainActor
final class NotchSpace {
    private typealias Connection = Int32
    private typealias SpaceID = UInt64

    private typealias DefaultConnection = @convention(c) () -> Connection
    private typealias SpaceCreate = @convention(c) (Connection, Int32, CFDictionary?) -> SpaceID
    private typealias SpaceSetLevel = @convention(c) (Connection, SpaceID, Int32) -> Void
    private typealias Spaces = @convention(c) (Connection, CFArray) -> Void
    private typealias WindowsToSpaces = @convention(c) (Connection, CFArray, CFArray) -> Void
    private typealias SpaceDestroy = @convention(c) (Connection, SpaceID) -> Void

    private let connection: Connection
    private let space: SpaceID
    private let addWindows: WindowsToSpaces

    /// Nil when the window server calls aren't there.
    init?() {
        func symbol<T>(_ name: String, as type: T.Type) -> T? {
            dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
        }
        guard let defaultConnection = symbol("_CGSDefaultConnection", as: DefaultConnection.self),
              let create = symbol("CGSSpaceCreate", as: SpaceCreate.self),
              let setLevel = symbol("CGSSpaceSetAbsoluteLevel", as: SpaceSetLevel.self),
              let show = symbol("CGSShowSpaces", as: Spaces.self),
              let add = symbol("CGSAddWindowsToSpaces", as: WindowsToSpaces.self) else { return nil }
        connection = defaultConnection()
        // The flag must be 1; anything else makes Finder draw desktop icons on the new space.
        space = create(connection, 1, nil)
        guard space != 0 else { return nil }
        // As high as it goes, so nothing on any desktop covers it.
        setLevel(connection, space, Int32.max)
        show(connection, [NSNumber(value: space)] as CFArray)
        addWindows = add
    }

    func pin(_ window: NSWindow) {
        addWindows(connection, [NSNumber(value: window.windowNumber)] as CFArray, [NSNumber(value: space)] as CFArray)
    }
}
