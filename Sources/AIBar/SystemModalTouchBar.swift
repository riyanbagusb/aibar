import AppKit

/// Presents an NSTouchBar on top of whatever app is frontmost.
///
/// Uses the same two runtime-checked AppKit class methods that Touch Bar
/// customizers (Pock, MTMR, …) rely on since macOS 10.14. If Apple ever
/// removes them, AIBar degrades gracefully without crashing.
@MainActor
enum SystemModalTouchBar {
    private static let presentSelector =
        NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
    private static let dismissSelector =
        NSSelectorFromString("dismissSystemModalTouchBar:")

    static var isSupported: Bool {
        (NSTouchBar.self as AnyObject).responds(to: presentSelector)
    }

    static func present(_ bar: NSTouchBar) {
        guard isSupported else { return }
        _ = (NSTouchBar.self as AnyObject).perform(presentSelector, with: bar, with: nil)
    }

    static func dismiss(_ bar: NSTouchBar) {
        guard (NSTouchBar.self as AnyObject).responds(to: dismissSelector) else { return }
        _ = (NSTouchBar.self as AnyObject).perform(dismissSelector, with: bar)
    }
}
