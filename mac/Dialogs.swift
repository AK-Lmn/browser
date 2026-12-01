import Cocoa
import WebKit

// JavaScript alert, confirm and prompt. WebKit hands each call to its UI delegate and waits for the completion handler,
// so every path here calls `done` exactly once. The dialog is a sheet on the tab's window (run modally when the view has
// no window), titled with the host that asked. After 3 dialogs from one host within 10 seconds, a checkbox offers to stop
// that host's dialogs for the rest of the session; a stopped host gets the cancel value at once.

enum JSDialogs {
    enum Kind { case alert, confirm, prompt(String) }

    static let window: TimeInterval = 10
    static let limit = 3
    private(set) static var muted = Set<String>()          // hosts silenced this session (in memory only)
    private static var recent: [String: [TimeInterval]] = [:]

    /// Pure policy: true when this dialog is the `limit`-th within `window` seconds and the host is not muted yet.
    static func shouldOfferStop(_ times: [TimeInterval], now: TimeInterval) -> Bool {
        times.filter { now - $0 <= window }.count >= limit
    }

    static func silence(_ host: String) { muted.insert(host) }

    /// Calls `done` exactly once: `ok` is true for OK, `text` is the field value (prompt only).
    static func present(_ w: WKWebView, host: String, kind: Kind, message: String, done: @escaping (_ ok: Bool, _ text: String) -> Void) {
        var finished = false
        let defaultText: String = { if case .prompt(let d) = kind { return d }; return "" }()
        let finish: (Bool, String) -> Void = { ok, t in if !finished { finished = true; done(ok, t) } }
        if muted.contains(host) { finish(false, defaultText); return }

        let now = Date().timeIntervalSinceReferenceDate
        let times = (recent[host] ?? []).filter { now - $0 <= window } + [now]
        recent[host] = times
        let offerStop = shouldOfferStop(times, now: now)

        let a = NSAlert()
        a.icon = sym("globe", 40, .regular, desc: host)
        a.messageText = host.isEmpty ? L("dlg.js_page") : host
        a.informativeText = message
        a.addButton(withTitle: L("dlg.ok"))
        if case .alert = kind {} else { a.addButton(withTitle: L("dlg.cancel")) }

        var field: NSTextField?
        if case .prompt = kind {
            let f = NSTextField(string: defaultText)
            f.translatesAutoresizingMaskIntoConstraints = false
            f.widthAnchor.constraint(equalToConstant: 320).isActive = true
            field = f
        }
        let box = offerStop ? NSButton(checkboxWithTitle: L("dlg.js_stop"), target: nil, action: nil) : nil
        let parts = [field, box].compactMap { $0 }
        if !parts.isEmpty {
            let stack = NSStackView(views: parts)
            stack.orientation = .vertical
            stack.alignment = .leading
            stack.layoutSubtreeIfNeeded()
            stack.frame = NSRect(origin: .zero, size: NSSize(width: 320, height: stack.fittingSize.height))
            a.accessoryView = stack
        }

        var observer: NSObjectProtocol?
        let close: (NSApplication.ModalResponse) -> Void = { r in
            if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
            if let b = box, b.state == .on { silence(host) }
            finish(r == .alertFirstButtonReturn, field?.stringValue ?? defaultText)
        }
        guard let win = w.window else { close(a.runModal()); return }
        // Closing the tab's window mid-dialog ends the sheet as a cancel, so the page is never left waiting.
        observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: win, queue: .main) { _ in
            if let o = observer { NotificationCenter.default.removeObserver(o); observer = nil }
            finish(false, defaultText)
            if a.window.sheetParent != nil { win.endSheet(a.window) }
        }
        a.beginSheetModal(for: win, completionHandler: close)
    }
}

extension App {
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
        JSDialogs.present(w, host: f.request.url?.host ?? "", kind: .alert, message: m) { _, _ in completionHandler() }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        JSDialogs.present(w, host: f.request.url?.host ?? "", kind: .confirm, message: m) { ok, _ in completionHandler(ok) }
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText d: String?, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        JSDialogs.present(w, host: f.request.url?.host ?? "", kind: .prompt(d ?? ""), message: p) { ok, t in completionHandler(ok ? t : nil) }
    }
}

extension ChatPane {
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
        JSDialogs.present(w, host: f.request.url?.host ?? "", kind: .alert, message: m) { _, _ in completionHandler() }
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        JSDialogs.present(w, host: f.request.url?.host ?? "", kind: .confirm, message: m) { ok, _ in completionHandler(ok) }
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText d: String?, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        JSDialogs.present(w, host: f.request.url?.host ?? "", kind: .prompt(d ?? ""), message: p) { ok, t in completionHandler(ok ? t : nil) }
    }
}
