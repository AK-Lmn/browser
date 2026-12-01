import Cocoa
import WebKit

// Private windows. Each one is its own App (tabs, sidebar, toolbar) on one non-persistent WKWebsiteDataStore that no
// other window uses, and every tab in it shares that store and its configuration. Nothing a private window does is
// written to disk: no session, stats or history line, no favicon, no blocked count. Closing the window drops its tabs
// and the store's data.

final class PrivateWindowController: NSObject, NSWindowDelegate {
    private static var live: [PrivateWindowController] = []   // keeps each window alive until it closes
    let store = WKWebsiteDataStore.nonPersistent()             // one store per window
    let app = App()

    func start(url: URL?) {
        app.privateStore = store
        if let u = url { app.pendingURLs = [u] }
        app.startWindow()
        app.window.isReleasedWhenClosed = false
        app.window.delegate = self
    }

    func windowWillClose(_ n: Notification) {
        app.shutDown()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        DispatchQueue.main.async { PrivateWindowController.live.removeAll { $0 === self } }
    }

    static func openNew(url: URL?) -> PrivateWindowController {
        let c = PrivateWindowController()
        live.append(c)
        c.start(url: url)
        return c
    }
}

extension App {
    @objc func newPrivateWindow() { _ = PrivateWindowController.openNew(url: nil) }

    /// Opens a private window; the returned controller exposes its App for tests and demos.
    @discardableResult
    func openPrivateWindow(url: URL?) -> PrivateWindowController { PrivateWindowController.openNew(url: url) }

    /// The window's tint: a fixed purple in a private window (this is the title bar tint), the space colour otherwise.
    func spaceTint(_ s: Space) -> NSColor {
        isPrivate ? NSColor(calibratedRed: 0.31, green: 0.17, blue: 0.48, alpha: 1) : s.color.color
    }

    /// Toasts and the menu bar follow the key window: menu actions target the App of the window that is key.
    func claimFocus() {
        ToastCenter.host = rootView; ToastCenter.statusBar = statusBar
        buildMenu()
    }

    /// Stops this window's timers and processes and drops its tabs, so its App is released when a private window closes.
    func shutDown() {
        awakeTimer?.invalidate(); awakeTimer = nil
        autoTimer?.invalidate(); autoTimer = nil
        keepAwake.stop(notify: false)
        term.terminate()
        tabs.forEach { $0.discard() }
        tabs = []
        container.subviews.forEach { $0.removeFromSuperview() }
    }
}
