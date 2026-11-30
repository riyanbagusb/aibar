import AppKit

/// Presents an NSTouchBar on top of whatever app is frontmost.
///
/// Uses the runtime-checked AppKit class methods that Touch Bar customizers
/// (Pock, MTMR, …) rely on, plus `DFRSystemModalShowsCloseBoxWhenFrontMost`
/// from DFRFoundation when hiding the system `✕` close box. Degrades safely
/// if any private symbol is absent on future macOS releases.
@MainActor
enum SystemModalTouchBar {
    private static let presentSelector =
        NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
    private static let dismissSelector =
        NSSelectorFromString("dismissSystemModalTouchBar:")

    private typealias CloseBoxFn = @convention(c) (Bool) -> Void

    private static let setShowsCloseBox: CloseBoxFn? = {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
            RTLD_LAZY
        ),
        let sym = dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost") else {
            return nil
        }
        return unsafeBitCast(sym, to: CloseBoxFn.self)
    }()

    static var isSupported: Bool {
        (NSTouchBar.self as AnyObject).responds(to: presentSelector)
    }

    static func present(_ bar: NSTouchBar, showCloseBox: Bool = false) {
        guard isSupported else { return }
        setShowsCloseBox?(showCloseBox)
        _ = (NSTouchBar.self as AnyObject).perform(presentSelector, with: bar, with: nil)
    }

    static func dismiss(_ bar: NSTouchBar) {
        guard (NSTouchBar.self as AnyObject).responds(to: dismissSelector) else { return }
        _ = (NSTouchBar.self as AnyObject).perform(dismissSelector, with: bar)
    }
}
