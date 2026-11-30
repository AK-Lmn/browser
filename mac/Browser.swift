import Cocoa
import WebKit

// Arc-style shell: vertical sidebar tabs, command bar, system WebKit or the Bun reader engine.
// Default search: search.flisk.si. Local-only stats.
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

final class Tab {
    let web: WKWebView
    init(config: WKWebViewConfiguration) { web = WKWebView(frame: .zero, configuration: config) }
    var title = "New tab"
    var shown = ""
    var t0 = Date()
    var status = 200
    var fellBack = false
}

final class App: NSObject, NSApplicationDelegate, NSTextFieldDelegate, WKNavigationDelegate, NSTableViewDataSource, NSTableViewDelegate {
    var window: NSWindow!
    let bar = NSTextField()
    let table = NSTableView()
    let container = NSView()
    var tabs: [Tab] = []
    var cur = 0
    var bunMode = false
    var engine: Process?
    var tab: Tab { tabs[cur] }

    // MARK: speed: tracker blocking (WebKit content rules), DNS prewarm
    let config = WKWebViewConfiguration()
    var ruleList: WKContentRuleList?
    var blocking = true
    static let trackerDomains = ["doubleclick.net", "googlesyndication.com", "google-analytics.com", "googletagmanager.com",
        "googleadservices.com", "facebook.net", "connect.facebook.com", "hotjar.com", "scorecardresearch.com", "adnxs.com",
        "taboola.com", "outbrain.com", "criteo.com", "amazon-adsystem.com", "segment.io", "mixpanel.com", "fullstory.com",
        "quantserve.com", "chartbeat.com", "moatads.com", "adsrvr.org", "rubiconproject.com", "pubmatic.com", "openx.net"]
    func compileRules(_ done: @escaping () -> Void) {
        let rules = App.trackerDomains.map { d -> [String: Any] in
            ["trigger": ["url-filter": d.replacingOccurrences(of: ".", with: "\\.")], "action": ["type": "block"]] }
        let json = String(data: try! JSONSerialization.data(withJSONObject: rules), encoding: .utf8)!
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "trackers", encodedContentRuleList: json) { list, _ in
            self.ruleList = list; self.applyBlocking(); done()
        }
    }
    func applyBlocking() {
        guard let l = ruleList else { return }
        let ucs = [config.userContentController] + tabs.map { $0.web.configuration.userContentController }
        for u in ucs { u.remove(l); if blocking { u.add(l) } }
    }
    @objc func toggleBlocking() { blocking.toggle(); applyBlocking(); tab.web.reload(); window.title = "tracker blocking: \(blocking ? "ON" : "OFF")" }
    func prewarm(_ host: String) { DispatchQueue.global(qos: .utility).async { var r: UnsafeMutablePointer<addrinfo>?; getaddrinfo(host, "443", nil, &r); if r != nil { freeaddrinfo(r) } } }
    func controlTextDidChange(_ n: Notification) {
        let u = resolve(bar.stringValue)
        if u.host != "search.flisk.si", let h = u.host { prewarm(h) }
    }

    // MARK: launch / UI
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden

        let side = NSVisualEffectView()
        side.material = .sidebar; side.blendingMode = .behindWindow; side.state = .active
        side.translatesAutoresizingMaskIntoConstraints = false

        bar.placeholderString = "Search or enter URL"
        bar.bezelStyle = .roundedBezel
        bar.delegate = self; bar.target = self; bar.action = #selector(go)
        bar.translatesAutoresizingMaskIntoConstraints = false

        let newBtn = NSButton(title: "+ New Tab", target: self, action: #selector(newTab))
        newBtn.bezelStyle = .inline; newBtn.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: .init("t")); col.resizingMask = .autoresizingMask
        table.addTableColumn(col); table.headerView = nil
        table.dataSource = self; table.delegate = self
        table.style = .sourceList; table.rowHeight = 30
        let scroll = NSScrollView(); scroll.documentView = table
        scroll.drawsBackground = false; table.backgroundColor = .clear
        scroll.translatesAutoresizingMaskIntoConstraints = false

        side.addSubview(bar); side.addSubview(newBtn); side.addSubview(scroll)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: side.topAnchor, constant: 44),
            bar.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 10),
            bar.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -10),
            newBtn.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 8),
            newBtn.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 10),
            scroll.topAnchor.constraint(equalTo: newBtn.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: side.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: side.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 250),
        ])

        container.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView()
        root.addSubview(side); root.addSubview(container)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            container.topAnchor.constraint(equalTo: root.topAnchor),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        window.contentView = root
        buildMenu()
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        prewarm("search.flisk.si")
        compileRules {
            if ProcessInfo.processInfo.environment["BENCH"] != nil { self.startBench() }
            else {
                // Auto mode: Bun reader first, WebKit (with tracker blocking) when a page needs JS.
                self.bunMode = true; self.startEngine()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.addTab(url: home) }
            }
        }
    }

    func buildMenu() {
        func item(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String) { let i = m.addItem(withTitle: t, action: a, keyEquivalent: k); i.target = (k.isEmpty || a == #selector(NSApplication.terminate(_:)) || ["cut:", "copy:", "paste:", "selectAll:"].contains(NSStringFromSelector(a))) ? nil : self }
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem); let app = NSMenu(); appItem.submenu = app
        item(app, "Quit", #selector(NSApplication.terminate(_:)), "q")
        let tabItem = NSMenuItem(title: "Tab", action: nil, keyEquivalent: ""); main.addItem(tabItem); let tm = NSMenu(title: "Tab"); tabItem.submenu = tm
        item(tm, "New Tab", #selector(newTab), "t")
        item(tm, "Close Tab", #selector(closeTab), "w")
        item(tm, "Focus Command Bar", #selector(focusBar), "l")
        item(tm, "Back", #selector(goBack), "[")
        item(tm, "Forward", #selector(goForward), "]")
        item(tm, "Reload", #selector(reloadPage), "r")
        item(tm, "Toggle Auto (Bun reader) / WebKit only", #selector(toggleEngine), "e")
        item(tm, "Show Stats", #selector(showStats), "y")
        item(tm, "Toggle Tracker Blocking", #selector(toggleBlocking), "b")
        item(tm, "Next Tab", #selector(nextTab), "}")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: ""); main.addItem(editItem); let em = NSMenu(title: "Edit"); editItem.submenu = em
        item(em, "Cut", Selector(("cut:")), "x"); item(em, "Copy", Selector(("copy:")), "c")
        item(em, "Paste", Selector(("paste:")), "v"); item(em, "Select All", Selector(("selectAll:")), "a")
        NSApp.mainMenu = main
    }

    // MARK: tabs
    func addTab(url: URL?) {
        let t = Tab(config: config)
        t.web.navigationDelegate = self
        t.web.autoresizingMask = [.width, .height]
        tabs.append(t); cur = tabs.count - 1
        table.reloadData(); show(cur)
        if let u = url { load(u) } else { focusBar() }
    }
    func show(_ i: Int) {
        container.subviews.forEach { $0.removeFromSuperview() }
        cur = i
        tab.web.frame = container.bounds
        container.addSubview(tab.web)
        bar.stringValue = tab.shown
        table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        window.title = tab.title
    }
    @objc func newTab() { addTab(url: nil); bar.stringValue = "" }
    @objc func closeTab() {
        if tabs.count == 1 { tabs[0].web.load(URLRequest(url: home)); return }
        tabs.remove(at: cur); cur = min(cur, tabs.count - 1)
        table.reloadData(); show(cur)
    }
    @objc func nextTab() { show((cur + 1) % tabs.count) }
    func numberOfRows(in t: NSTableView) -> Int { tabs.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < tabs.count else { return nil }
        let l = NSTextField(labelWithString: tabs[row].title)
        l.lineBreakMode = .byTruncatingTail
        return l
    }
    func tableViewSelectionDidChange(_ n: Notification) {
        let r = table.selectedRow
        if r >= 0 && r != cur && r < tabs.count { show(r) }
    }

    // MARK: navigation
    @objc func focusBar() { window.makeFirstResponder(bar) }
    @objc func goBack() { tab.web.goBack() }
    @objc func goForward() { tab.web.goForward() }
    @objc func reloadPage() { tab.web.reload() }
    @objc func go() { load(resolve(bar.stringValue)); window.makeFirstResponder(tab.web) }

    func load(_ u: URL) {
        tab.t0 = Date(); tab.fellBack = false
        if bunMode, u.scheme?.hasPrefix("http") == true, u.host != "127.0.0.1" {
            var c = URLComponents(string: "http://127.0.0.1:7777/")!
            c.queryItems = [URLQueryItem(name: "url", value: u.absoluteString)]
            tab.web.load(URLRequest(url: c.url!))
        } else { tab.web.load(URLRequest(url: u)) }
    }
    func startEngine() {
        let bun = NSHomeDirectory() + "/.bun/bin/bun"
        let script = (CommandLine.arguments[0] as NSString).deletingLastPathComponent + "/../../../../../engine/engine.ts"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bun)
        p.arguments = [URL(fileURLWithPath: script).standardized.path]
        try? p.run(); engine = p
    }
    @objc func toggleEngine() {
        bunMode.toggle()
        if bunMode && engine == nil { startEngine() }
        load(URL(string: tab.shown.isEmpty || tab.shown == "about:blank" ? home.absoluteString : tab.shown)!)
    }

    // MARK: WKNavigationDelegate
    func owner(_ w: WKWebView) -> Tab? { tabs.first { $0.web === w } }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = r.response as? HTTPURLResponse {
            owner(w)?.status = h.statusCode
            // Bun reader can't render this page (needs JS, or it errored): hand the real URL to WebKit.
            if h.url?.host == "127.0.0.1", h.value(forHTTPHeaderField: "x-engine-fallback") != nil,
               let c = URLComponents(url: h.url!, resolvingAgainstBaseURL: false),
               let real = c.queryItems?.first(where: { $0.name == "url" })?.value, let u = URL(string: real), let t = owner(w) {
                t.fellBack = true; t.status = 200
                decisionHandler(.cancel)
                DispatchQueue.main.async { t.web.load(URLRequest(url: u)) }
                return
            }
        }
        decisionHandler(.allow)
    }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) {
        guard let t = owner(w) else { return }
        var u = w.url?.absoluteString ?? ""
        if let c = URLComponents(string: u), c.host == "127.0.0.1", let r = c.queryItems?.first(where: { $0.name == "url" })?.value { u = r }
        t.shown = u
        if t === tab { bar.stringValue = u }
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        guard let t = owner(w) else { return }
        let ms = Int(Date().timeIntervalSince(t.t0) * 1000)
        if benchActive { benchDone(t, ms: ms, err: nil); return }
        t.title = (w.title?.isEmpty == false ? w.title! : t.shown)
        table.reloadData(); table.selectRowIndexes(IndexSet(integer: cur), byExtendingSelection: false)
        if t === tab { window.title = "[\(bunMode ? (t.fellBack ? "bun→webkit" : "bun") : "webkit")] \(ms) ms · \(t.title)" }
        if !t.shown.isEmpty && t.shown != "about:blank" { record(t, ms: ms, error: nil) }
    }
    func fail(_ w: WKWebView, _ e: Error) {
        if (e as NSError).code == NSURLErrorCancelled || (e as NSError).code == 102 { return }  // our own fallback cancel
        guard let t = owner(w) else { return }
        if benchActive { benchDone(t, ms: Int(Date().timeIntervalSince(t.t0) * 1000), err: e.localizedDescription); return }
        record(t, ms: Int(Date().timeIntervalSince(t.t0) * 1000), error: e.localizedDescription)
        if t === tab { window.title = "error: \(e.localizedDescription)" }
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { fail(w, e) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        let code = (e as NSError).code
        if code == NSURLErrorCancelled || code == 102 { return }
        fail(w, e)
        if bunMode { DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { w.reload() } }
    }

    // MARK: local-only stats (~/Library/Application Support/browser/stats.jsonl)
    var statsURL: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("browser")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent("stats.jsonl")
    }
    func record(_ t: Tab, ms: Int, error: String?) {
        var row: [String: Any] = ["ts": Int(Date().timeIntervalSince1970), "engine": bunMode ? "bun" : "webkit", "url": t.shown, "ms": ms, "status": t.status]
        if let e = error { row["error"] = e }
        guard let data = try? JSONSerialization.data(withJSONObject: row), var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        if let h = try? FileHandle(forWritingTo: statsURL) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.write(to: statsURL, atomically: true, encoding: .utf8) }
    }
    @objc func showStats() {
        addTab(url: nil)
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
        var h = "<meta charset=utf-8><body style='font:15px system-ui;margin:2rem'><h2>Browser stats (local only)</h2><table cellpadding=6><tr><th>engine<th>loads<th>avg ms<th>errors"
        for (e, v) in g.sorted(by: { $0.key < $1.key }) { h += "<tr><td>\(e)<td>\(v.n)<td>\(v.ms / max(v.n, 1))<td>\(v.err)" }
        h += "</table><h3>Last 30</h3><pre>" + recent.suffix(30).reversed().joined(separator: "\n").replacingOccurrences(of: "<", with: "&lt;") + "</pre><p>File: \(statsURL.path)</p>"
        tab.title = "Stats"; table.reloadData()
        tab.web.loadHTMLString(h, baseURL: nil)
    }

    // MARK: benchmark: BENCH=1 ./browser  -> cold-cache load of the same URLs in 3 modes, writes bench.md
    static let benchURLs = ["https://example.com/", "https://news.ycombinator.com/", "https://en.wikipedia.org/wiki/WebKit",
        "https://search.flisk.si/", "https://www.bbc.com/news", "https://edition.cnn.com/", "https://www.theverge.com/"]
    static let benchModes = ["webkit", "webkit+block", "bun"]
    var benchActive = false
    var benchQueue: [(String, String)] = []
    var benchRows: [String: [Int?]] = [:]
    var benchCurrent: (String, String)?
    var benchWork: DispatchWorkItem?
    func startBench() {
        benchActive = true
        startEngine()
        for m in App.benchModes { for u in App.benchURLs { benchQueue.append((m, u)) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.benchNext() }
    }
    func benchNext() {
        guard !benchQueue.isEmpty else { return benchFinish() }
        let (m, u) = benchQueue.removeFirst(); benchCurrent = (m, u)
        bunMode = (m == "bun"); blocking = (m == "webkit+block")
        config.websiteDataStore = WKWebsiteDataStore.nonPersistent()   // cold cache every load
        applyBlocking()
        let old = tabs; addTab(url: nil)
        old.forEach { $0.web.removeFromSuperview() }; tabs = [tab]; cur = 0; table.reloadData()
        load(URL(string: u)!)
        let w = DispatchWorkItem { [weak self] in if let t = self?.tabs.first { self?.benchDone(t, ms: 20000, err: "timeout") } }
        benchWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: w)
    }
    func benchDone(_ t: Tab, ms: Int, err: String?) {
        guard let (m, u) = benchCurrent else { return }
        benchCurrent = nil; benchWork?.cancel()
        let bad = err != nil || t.status >= 400
        benchRows[u, default: []].append(bad ? nil : ms)
        if bad { let line = "\(m) \(u) status=\(t.status) err=\(err ?? "none")\n"
            let f = statsURL.deletingLastPathComponent().appendingPathComponent("bench-errors.log")
            if let h = try? FileHandle(forWritingTo: f) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() } else { try? line.write(to: f, atomically: true, encoding: .utf8) } }
        _ = m
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.benchNext() }
    }
    func benchFinish() {
        var md = "# Benchmark: cold-cache load time (ms, lower is better)\n\nwebkit = plain WebKit, webkit+block = with tracker blocking, bun = Bun reader (HTML only, no JS/CSS). `-` = failed.\n\n| URL | webkit | webkit+block | bun |\n|---|---|---|---|\n"
        var sums = [Int](repeating: 0, count: 3), counts = [Int](repeating: 0, count: 3)
        for u in App.benchURLs {
            // rows were appended in mode order for each url: queue is mode-major, so per-url array index == mode index
            let r = benchRows[u] ?? []
            md += "| \(u) | " + (0..<3).map { i in
                if i < r.count, let v = r[i] { sums[i] += v; counts[i] += 1; return String(v) } else { return "-" } }.joined(separator: " | ") + " |\n"
        }
        md += "| **average** | " + (0..<3).map { counts[$0] > 0 ? String(sums[$0] / counts[$0]) : "-" }.joined(separator: " | ") + " |\n"
        try? md.write(to: statsURL.deletingLastPathComponent().appendingPathComponent("bench.md"), atomically: true, encoding: .utf8)
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ n: Notification) { engine?.terminate() }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
