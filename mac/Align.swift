import Cocoa

// The red/yellow/green buttons sit at the system's title-bar height. The toolbar's icons and URL box are centred on a
// Theme.toolbarH bar, so the two rows did not line up. This puts the buttons on the toolbar's centre line, and keeps
// them there after a resize, a full-screen change or a theme change (AppKit puts them back on its own then).
enum TrafficLights {
    /// Vertical distance from the window's top edge to the centre of the toolbar.
    static var centreFromTop: CGFloat { Theme.toolbarH / 2 }

    static func align(_ w: NSWindow?) {
        guard let w = w, !w.styleMask.contains(.fullScreen) else { return }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let b = w.standardWindowButton(kind), let sv = b.superview else { continue }
            // centre in window coordinates (origin bottom-left), then back into the button's superview
            let wantCentreY = w.frame.height - centreFromTop
            let inSuper = sv.convert(NSPoint(x: 0, y: wantCentreY), from: nil).y
            var f = b.frame
            f.origin.y = (inSuper - f.height / 2).rounded()
            if f != b.frame { b.setFrameOrigin(f.origin) }
        }
    }

    /// Where the buttons' centre is, measured from the window's top edge (for the self-test).
    static func centreY(_ w: NSWindow) -> CGFloat? {
        guard let b = w.standardWindowButton(.closeButton), b.superview != nil else { return nil }
        let r = b.convert(b.bounds, to: nil)
        return w.frame.height - r.midY
    }

    private static var observers: [ObjectIdentifier: [NSObjectProtocol]] = [:]
    static func keepAligned(_ w: NSWindow) {
        align(w)
        let nc = NotificationCenter.default
        let names: [Notification.Name] = [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification,
                                          NSWindow.didEndLiveResizeNotification, NSWindow.didBecomeKeyNotification,
                                          NSWindow.didChangeScreenNotification]
        observers[ObjectIdentifier(w)] = names.map { n in
            nc.addObserver(forName: n, object: w, queue: .main) { [weak w] _ in
                align(w); DispatchQueue.main.async { align(w) }   // AppKit relays them after the notification
            }
        }
    }
}
