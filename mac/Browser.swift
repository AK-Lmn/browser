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
    var bunMode = false
    var engine: Process?
    var t0 = Date()
    var shown = ""   // the real URL when in bun mode

    func startEngine() {
        let bun = NSHomeDirectory() + "/.bun/bin/bun"
        let script = (CommandLine.arguments[0] as NSString).deletingLastPathComponent + "/../../../../../engine/engine.ts"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bun)
        p.arguments = [URL(fileURLWithPath: script).standardized.path]
        try? p.run(); engine = p
    }
    func load(_ u: URL) {
        t0 = Date()
        if bunMode, u.scheme?.hasPrefix("http") == true, u.host != "127.0.0.1" {
            var c = URLComponents(string: "http://127.0.0.1:7777/")!
            c.queryItems = [URLQueryItem(name: "url", value: u.absoluteString)]
            web.load(URLRequest(url: c.url!))
        } else { web.load(URLRequest(url: u)) }
    }
    @objc func toggleEngine() {
        bunMode.toggle()
        if bunMode && engine == nil { startEngine() }
        load(URL(string: shown.isEmpty ? home.absoluteString : shown)!)
    }
    // Local-only stats: one JSON line per load in ~/Library/Application Support/browser/stats.jsonl
    var lastStatus = 200
    var statsURL: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("browser")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("stats.jsonl")
    }
    func record(ms: Int, error: String?) {
        var row: [String: Any] = ["ts": Int(Date().timeIntervalSince1970), "engine": bunMode ? "bun" : "webkit",
                                  "url": shown, "ms": ms, "status": lastStatus]
        if let e = error { row["error"] = e }
        guard let data = try? JSONSerialization.data(withJSONObject: row), var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let h = try? FileHandle(forWritingTo: statsURL) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.write(to: statsURL, atomically: true, encoding: .utf8) }
    }
    @objc func showStats() {
        let text = (try? String(contentsOf: statsURL, encoding: .utf8)) ?? ""
        var g: [String: (n: Int, ms: Int, err: Int)] = [:]
        var recent: [String] = []
        for l in text.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { continue }
            let e = o["engine"] as? String ?? "?", ms = o["ms"] as? Int ?? 0
            let bad = o["error"] != nil || (o["status"] as? Int ?? 200) >= 400
            var v = g[e] ?? (0, 0, 0); v.n += 1; v.ms += ms; if bad { v.err += 1 }; g[e] = v
            recent.append("\(e) \(ms) ms \(bad ? "ERROR " : "")\(o["url"] as? String ?? "")")
        }
        var h = "<meta charset=utf-8><body style='font:15px system-ui;margin:2rem'><h2>Browser stats (local only)</h2><table cellpadding=6><tr><th>engine<th>loads<th>avg ms<th>errors>"
        for (e, v) in g.sorted(by: { $0.key < $1.key }) { h += "<tr><td>\(e)<td>\(v.n)<td>\(v.ms / max(v.n, 1))<td>\(v.err)" }
        h += "</table><h3>Last 30</h3><pre>" + recent.suffix(30).reversed().joined(separator: "\n").replacingOccurrences(of: "<", with: "&lt;") + "</pre><p>File: \(statsURL.path)</p>"
        web.loadHTMLString(h, baseURL: nil)
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = r.response as? HTTPURLResponse { lastStatus = h.statusCode }
        decisionHandler(.allow)
    }
    func applicationWillTerminate(_ n: Notification) { engine?.terminate() }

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
        load(home)

        let menu = NSMenu(); let item = NSMenuItem(); menu.addItem(item)
        let sub = NSMenu(); item.submenu = sub
        sub.addItem(withTitle: "Focus Address Bar", action: #selector(focusBar), keyEquivalent: "l").target = self
        sub.addItem(withTitle: "Toggle Bun Engine / WebKit", action: #selector(toggleEngine), keyEquivalent: "e").target = self
        sub.addItem(withTitle: "Show Stats", action: #selector(showStats), keyEquivalent: "y").target = self
        sub.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = menu
    }
    @objc func goBack() { web.goBack() }
    @objc func goForward() { web.goForward() }
    @objc func reloadPage() { web.reload() }
    @objc func focusBar() { window.makeFirstResponder(bar) }
    @objc func go() { load(resolve(bar.stringValue)) }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        var u = w.url?.absoluteString ?? ""
        if let c = URLComponents(string: u), c.host == "127.0.0.1", let r = c.queryItems?.first(where: { $0.name == "url" })?.value { u = r }
        shown = u; bar.stringValue = u
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        window.title = "[\(bunMode ? "bun" : "webkit")] \(ms) ms · \(w.title ?? "")"
        if w.url?.scheme != "about" && !shown.isEmpty && shown != "about:blank" { record(ms: ms, error: nil) }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) {
        window.title = "error: \(e.localizedDescription)"; record(ms: Int(Date().timeIntervalSince(t0) * 1000), error: e.localizedDescription)
    }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        window.title = "error: \(e.localizedDescription)"
        record(ms: Int(Date().timeIntervalSince(t0) * 1000), error: e.localizedDescription)
        if bunMode { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.web.reload() } }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
