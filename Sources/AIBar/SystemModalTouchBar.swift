import AppKit
import ObjectiveC

/// Presents an NSTouchBar on top of whatever app is frontmost.
///
/// Uses the runtime-checked AppKit class methods that Touch Bar customizers
/// (Pock, MTMR, …) rely on, plus `DFRSystemModalShowsCloseBoxWhenFrontMost`
/// and `placement: 1` when hiding the system `✕` close box. Degrades safely
/// if any private symbol is absent on future macOS releases.
@MainActor
enum SystemModalTouchBar {
    private static let presentPlacementSelector =
        NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
    private static let presentLegacySelector =
        NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
    private static let dismissSelector =
        NSSelectorFromString("dismissSystemModalTouchBar:")

    private typealias CloseBoxFn = @convention(c) (Bool) -> Void
    private typealias PresentPlacementFn = @convention(c) (
        AnyClass, Selector, NSTouchBar, Int64, NSTouchBarItem.Identifier?
    ) -> Void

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
        (NSTouchBar.self as AnyObject).responds(to: presentPlacementSelector)
            || (NSTouchBar.self as AnyObject).responds(to: presentLegacySelector)
    }

    static func present(_ bar: NSTouchBar, showCloseBox: Bool = false) {
        setShowsCloseBox?(showCloseBox)

        if let method = class_getClassMethod(NSTouchBar.self, presentPlacementSelector) {
            let fn = unsafeBitCast(method_getImplementation(method), to: PresentPlacementFn.self)
            // placement: 1 replaces the Control Strip without a close box; 0 shows the overlay close box.
            let placement: Int64 = showCloseBox ? 0 : 1
            fn(NSTouchBar.self, presentPlacementSelector, bar, placement, nil)
            return
        }

        if (NSTouchBar.self as AnyObject).responds(to: presentLegacySelector) {
            _ = (NSTouchBar.self as AnyObject).perform(presentLegacySelector, with: bar, with: nil)
        }
    }

    static func dismiss(_ bar: NSTouchBar) {
        guard (NSTouchBar.self as AnyObject).responds(to: dismissSelector) else { return }
        _ = (NSTouchBar.self as AnyObject).perform(dismissSelector, with: bar)
    }
}
