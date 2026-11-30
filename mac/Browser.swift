import Cocoa
import WebKit

// Minimal native shell: system WKWebView + one command bar. Default search: search.flisk.si
let searchTemplate = "https://search.flisk.si/?q="
let home = URL(string: "https://search.flisk.si/")!

func resolve(_ raw: String) -> URL {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.isEmpty { return home }
    if s.contains("://"), let u = URL(string: s) { return u }
    if !s.contains(" "), s.contains("."), let u = URL(string: "https://" + s) { return u }
    let q = s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? s
    return URL(string: searchTemplate + q)!
}

final class App: NSObject, NSApplicationDelegate, NSTextFieldDelegate, WKNavigationDelegate {
    var window: NSWindow!
    let web = WKWebView()
    let bar = NSTextField()

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "browser"
        let back = NSButton(title: "‹", target: self, action: #selector(goBack))
        let fwd = NSButton(title: "›", target: self, action: #selector(goForward))
        let rel = NSButton(title: "⟳", target: self, action: #selector(reloadPage))
        [back, fwd, rel].forEach { $0.bezelStyle = .texturedRounded }
        bar.placeholderString = "Search with search.flisk.si or enter a URL"
        bar.delegate = self
        bar.target = self; bar.action = #selector(go)
        let top = NSStackView(views: [back, fwd, rel, bar])
        top.spacing = 8; top.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        bar.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let col = NSStackView(views: [top, web])
        col.orientation = NSUserInterfaceLayoutOrientation.vertical; col.spacing = 0
        web.navigationDelegate = self
        web.setContentHuggingPriority(.defaultLow, for: .vertical)
        top.widthAnchor.constraint(equalTo: col.widthAnchor).isActive = true
        window.contentView = col
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        web.load(URLRequest(url: home))

        let menu = NSMenu(); let item = NSMenuItem(); menu.addItem(item)
        let sub = NSMenu(); item.submenu = sub
        sub.addItem(withTitle: "Focus Address Bar", action: #selector(focusBar), keyEquivalent: "l").target = self
        sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = menu
    }
    @objc func goBack() { web.goBack() }
    @objc func goForward() { web.goForward() }
    @objc func reloadPage() { web.reload() }
    @objc func focusBar() { window.makeFirstResponder(bar) }
    @objc func go() { web.load(URLRequest(url: resolve(bar.stringValue))) }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) { bar.stringValue = w.url?.absoluteString ?? "" }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { window.title = w.title ?? "browser" }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
