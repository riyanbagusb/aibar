import AppKit
import ObjectiveC

/// Presents a system-modal NSTouchBar on top of whatever app is frontmost.
///
/// Supports two modes via DFRFoundation private APIs:
/// - **Tray mode** (`showControlStrip: true`, `showCloseBox: false`): registers a
///   Control Strip tray item and calls `presentSystemModalTouchBar:systemTrayItemIdentifier:`
///   so macOS keeps the right-side Control Strip (volume/brightness) visible while hiding `✕`.
/// - **Overlay mode** (`showControlStrip: false` or `showCloseBox: true`): uses
///   `presentSystemModalTouchBar:placement:systemTrayItemIdentifier:` (`placement: 1` or `0`).
@MainActor
enum SystemModalTouchBar {
    private static let dfr = dlopen(
        "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation",
        RTLD_NOW
    )

    private static let presentPlacementSelector =
        NSSelectorFromString("presentSystemModalTouchBar:placement:systemTrayItemIdentifier:")
    private static let presentLegacySelector =
        NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
    private static let addSystemTrayItemSelector =
        NSSelectorFromString("addSystemTrayItem:")
    private static let minimizeSelector =
        NSSelectorFromString("minimizeSystemModalTouchBar:")
    private static let dismissSelector =
        NSSelectorFromString("dismissSystemModalTouchBar:")

    private typealias CloseBoxFn = @convention(c) (Bool) -> Void
    private typealias ControlStripPresenceFn = @convention(c) (CFString, Bool) -> Void
    private typealias AddTrayItemFn = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
    private typealias PresentPlacementFn = @convention(c) (
        AnyClass, Selector, NSTouchBar, Int64, NSTouchBarItem.Identifier?
    ) -> Void
    private typealias PresentTrayFn = @convention(c) (
        AnyClass, Selector, NSTouchBar, NSString
    ) -> Void
    private typealias BarActionFn = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void

    private static let setShowsCloseBoxFn: CloseBoxFn? = {
        guard let dfr, let sym = dlsym(dfr, "DFRSystemModalShowsCloseBoxWhenFrontMost") else {
            return nil
        }
        return unsafeBitCast(sym, to: CloseBoxFn.self)
    }()

    private static let setControlStripPresenceFn: ControlStripPresenceFn? = {
        guard let dfr, let sym = dlsym(dfr, "DFRElementSetControlStripPresenceForIdentifier") else {
            return nil
        }
        return unsafeBitCast(sym, to: ControlStripPresenceFn.self)
    }()

    static var isSupported: Bool {
        (NSTouchBar.self as AnyObject).responds(to: presentPlacementSelector)
            || (NSTouchBar.self as AnyObject).responds(to: presentLegacySelector)
    }

    static func addSystemTrayItem(_ item: NSTouchBarItem) {
        guard let method = class_getClassMethod(NSTouchBarItem.self, addSystemTrayItemSelector) else {
            return
        }
        let fn = unsafeBitCast(method_getImplementation(method), to: AddTrayItemFn.self)
        fn(NSTouchBarItem.self, addSystemTrayItemSelector, item)
    }

    static func setControlStripPresence(_ identifier: NSTouchBarItem.Identifier, present: Bool) {
        setControlStripPresenceFn?(identifier.rawValue as CFString, present)
    }

    static func present(
        _ bar: NSTouchBar,
        showCloseBox: Bool = false,
        trayIdentifier: NSTouchBarItem.Identifier? = nil
    ) {
        setShowsCloseBoxFn?(showCloseBox)

        if let trayIdentifier,
           let method = class_getClassMethod(NSTouchBar.self, presentLegacySelector) {
            let fn = unsafeBitCast(method_getImplementation(method), to: PresentTrayFn.self)
            fn(NSTouchBar.self, presentLegacySelector, bar, trayIdentifier.rawValue as NSString)
            return
        }

        if let method = class_getClassMethod(NSTouchBar.self, presentPlacementSelector) {
            let fn = unsafeBitCast(method_getImplementation(method), to: PresentPlacementFn.self)
            let placement: Int64 = showCloseBox ? 0 : 1
            fn(NSTouchBar.self, presentPlacementSelector, bar, placement, nil)
            return
        }

        if (NSTouchBar.self as AnyObject).responds(to: presentLegacySelector) {
            _ = (NSTouchBar.self as AnyObject).perform(presentLegacySelector, with: bar, with: nil)
        }
    }

    static func dismiss(_ bar: NSTouchBar, minimizeToTray: Bool = false) {
        if minimizeToTray,
           let method = class_getClassMethod(NSTouchBar.self, minimizeSelector) {
            let fn = unsafeBitCast(method_getImplementation(method), to: BarActionFn.self)
            fn(NSTouchBar.self, minimizeSelector, bar)
            return
        }

        guard let method = class_getClassMethod(NSTouchBar.self, dismissSelector) else { return }
        let fn = unsafeBitCast(method_getImplementation(method), to: BarActionFn.self)
        fn(NSTouchBar.self, dismissSelector, bar)
    }
}
