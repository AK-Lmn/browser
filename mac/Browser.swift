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

final class PillRow: NSTableRowView {
    override func drawSelection(in r: NSRect) {
        NSColor.labelColor.withAlphaComponent(0.10).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 8, dy: 2), xRadius: 10, yRadius: 10).fill()
    }
}
final class PaddedCell: NSTextFieldCell {
    func pad(_ r: NSRect) -> NSRect { r.insetBy(dx: 12, dy: 0) }
    override func drawingRect(forBounds r: NSRect) -> NSRect { super.drawingRect(forBounds: pad(r)) }
    override func edit(withFrame r: NSRect, in v: NSView, editor t: NSText, delegate d: Any?, event e: NSEvent?) { super.edit(withFrame: pad(r), in: v, editor: t, delegate: d, event: e) }
    override func select(withFrame r: NSRect, in v: NSView, editor t: NSText, delegate d: Any?, start: Int, length: Int) { super.select(withFrame: pad(r), in: v, editor: t, delegate: d, start: start, length: length) }
}

final class Tab {
    let web: WKWebView
    init(config: WKWebViewConfiguration) { web = WKWebView(frame: .zero, configuration: config) }
    var title = "New tab"
    var shown = ""
    var t0 = Date()
    var status = 200
    var fellBack = false
    var pinned = false
    var pending: URL?   // restored tab: load only when first shown (keeps startup light)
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
    @objc func toggleBlocking() { blocking.toggle(); applyBlocking(); tab.web.reload(); setStatus("tracker blocking: \(blocking ? "ON" : "OFF")") }
    func prewarm(_ host: String) { DispatchQueue.global(qos: .utility).async { var r: UnsafeMutablePointer<addrinfo>?; getaddrinfo(host, "443", nil, &r); if r != nil { freeaddrinfo(r) } } }
    func controlTextDidChange(_ n: Notification) {
        let u = resolve(bar.stringValue)
        if u.host != "search.flisk.si", let h = u.host { prewarm(h) }
    }

    // MARK: launch / UI
    let status = NSTextField(labelWithString: "")
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 820),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true

        // Whole window is frosted glass (Dia/Arc look); the page floats on top as a rounded card.
        let root = NSVisualEffectView()
        root.material = .sidebar; root.blendingMode = .behindWindow; root.state = .active
        window.contentView = root

        let side = NSView(); side.translatesAutoresizingMaskIntoConstraints = false

        let c = PaddedCell(textCell: ""); c.isEditable = true; c.isScrollable = true; c.usesSingleLineMode = true
        c.font = .systemFont(ofSize: 13); c.placeholderString = "Search or enter URL"
        bar.cell = c
        bar.isBordered = false; bar.drawsBackground = false; bar.focusRingType = .none
        bar.wantsLayer = true
        bar.layer?.cornerRadius = 12
        bar.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
        bar.delegate = self; bar.target = self; bar.action = #selector(go)
        bar.translatesAutoresizingMaskIntoConstraints = false

        let newBtn = NSButton(title: "＋  New Tab", target: self, action: #selector(newTab))
        newBtn.isBordered = false; newBtn.contentTintColor = .secondaryLabelColor
        newBtn.font = .systemFont(ofSize: 13, weight: .medium); newBtn.alignment = .left
        newBtn.translatesAutoresizingMaskIntoConstraints = false

        let col = NSTableColumn(identifier: .init("t")); col.resizingMask = .autoresizingMask
        table.addTableColumn(col); table.headerView = nil
        table.dataSource = self; table.delegate = self
        table.style = .plain; table.rowHeight = 38; table.intercellSpacing = NSSize(width: 0, height: 2)
        table.backgroundColor = .clear; table.selectionHighlightStyle = .regular
        let scroll = NSScrollView(); scroll.documentView = table
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        status.font = .monospacedSystemFont(ofSize: 11, weight: .regular); status.textColor = .tertiaryLabelColor
        status.lineBreakMode = .byTruncatingTail; status.translatesAutoresizingMaskIntoConstraints = false

        side.addSubview(bar); side.addSubview(newBtn); side.addSubview(scroll); side.addSubview(status)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: side.topAnchor, constant: 46),
            bar.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -8),
            bar.heightAnchor.constraint(equalToConstant: 34),
            newBtn.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            newBtn.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 16),
            scroll.topAnchor.constraint(equalTo: newBtn.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: side.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -6),
            status.leadingAnchor.constraint(equalTo: side.leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(equalTo: side.trailingAnchor, constant: -8),
            status.bottomAnchor.constraint(equalTo: side.bottomAnchor, constant: -12),
            side.widthAnchor.constraint(equalToConstant: 256),
        ])

        container.wantsLayer = true
        container.layer?.cornerRadius = 14; container.layer?.masksToBounds = true
        container.layer?.borderWidth = 0.5; container.layer?.borderColor = NSColor.separatorColor.cgColor
        container.layer?.backgroundColor = NSColor.textBackgroundColor.cgColor
        container.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(side); root.addSubview(container)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            side.topAnchor.constraint(equalTo: root.topAnchor),
            side.bottomAnchor.constraint(equalTo: root.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: side.trailingAnchor),
            container.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -10),
            container.topAnchor.constraint(equalTo: root.topAnchor, constant: 10),
            container.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -10),
        ])
        buildMenu()
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        prewarm("search.flisk.si")
        compileRules {
            if ProcessInfo.processInfo.environment["BENCH"] != nil { self.startBench() }
            else {
                // Auto mode: Bun reader first, WebKit (with tracker blocking) when a page needs JS.
                self.bunMode = true; self.startEngine()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    if self.tabs.isEmpty && !self.restore() { self.addTab(url: home) }
                    for u in self.pendingURLs { self.addTab(url: u) }; self.pendingURLs = []
                }
            }
        }
    }
    var pendingURLs: [URL] = []
    // URL scheme flisk-browser://open?url=...  (used by the MCP server's open_in_browser)
    func application(_ application: NSApplication, open urls: [URL]) {
        for u in urls {
            guard let c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.host == "open",
                  let raw = c.queryItems?.first(where: { $0.name == "url" })?.value, let target = URL(string: raw) else { continue }
            if tabs.isEmpty { pendingURLs.append(target) } else { addTab(url: target) }
        }
    }
    // MARK: session restore + pinned tabs (~/Library/Application Support/browser/session.json)
    var sessionURL: URL { statsURL.deletingLastPathComponent().appendingPathComponent("session.json") }
    func save() {
        if benchActive { return }
        let rows: [[String: Any]] = tabs.compactMap { t in
            let u = t.pending?.absoluteString ?? t.shown
            guard u.hasPrefix("http") else { return nil }
            return ["url": u, "title": t.title, "pinned": t.pinned]
        }
        let curURL = tabs.indices.contains(cur) ? (tabs[cur].pending?.absoluteString ?? tabs[cur].shown) : ""
        let obj: [String: Any] = ["tabs": rows, "current": curURL]
        if let d = try? JSONSerialization.data(withJSONObject: obj) { try? d.write(to: sessionURL, options: .atomic) }
    }
    func restore() -> Bool {
        guard let d = try? Data(contentsOf: sessionURL), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let rows = o["tabs"] as? [[String: Any]], !rows.isEmpty else { return false }
        let curURL = o["current"] as? String ?? ""
        var pick = 0
        for (i, r) in rows.enumerated() {
            guard let us = r["url"] as? String, let u = URL(string: us) else { continue }
            let t = Tab(config: config)
            t.web.navigationDelegate = self; t.web.autoresizingMask = [.width, .height]
            t.title = r["title"] as? String ?? us; t.shown = us; t.pinned = r["pinned"] as? Bool ?? false; t.pending = u
            tabs.append(t)
            if us == curURL { pick = tabs.count - 1 }
            _ = i
        }
        if tabs.isEmpty { return false }
        table.reloadData(); show(pick)
        return true
    }
    @objc func togglePin() {
        let t = tab; t.pinned.toggle()
        tabs = tabs.filter { $0.pinned } + tabs.filter { !$0.pinned }
        cur = tabs.firstIndex { $0 === t } ?? 0
        table.reloadData(); show(cur); save()
        setStatus(t.pinned ? "pinned" : "unpinned")
    }
    func setStatus(_ t: String) { status.stringValue = t; window.title = t }

    func buildMenu() {
        func item(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String) { let i = m.addItem(withTitle: t, action: a, keyEquivalent: k); i.target = (k.isEmpty || a == #selector(NSApplication.terminate(_:)) || ["cut:", "copy:", "paste:", "selectAll:"].contains(NSStringFromSelector(a))) ? nil : self }
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem); let app = NSMenu(); appItem.submenu = app
        item(app, "Quit", #selector(NSApplication.terminate(_:)), "q")
        let tabItem = NSMenuItem(title: "Tab", action: nil, keyEquivalent: ""); main.addItem(tabItem); let tm = NSMenu(title: "Tab"); tabItem.submenu = tm
        item(tm, "New Tab", #selector(newTab), "t")
        item(tm, "Close Tab", #selector(closeTab), "w")
        item(tm, "Pin / Unpin Tab", #selector(togglePin), "d")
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
        if let u = tab.pending { tab.pending = nil; load(u) }
        save()
    }
    @objc func newTab() { addTab(url: nil); bar.stringValue = "" }
    @objc func closeTab() {
        if tab.pinned { setStatus("pinned tab: unpin first (⌘D)"); return }
        close(at: cur)
    }
    func close(at i: Int) {
        guard i >= 0 && i < tabs.count, !tabs[i].pinned else { return }
        if tabs.count == 1 { tabs[0].web.load(URLRequest(url: home)); return }
        tabs.remove(at: i)
        if i < cur { cur -= 1 }
        cur = min(cur, tabs.count - 1)
        table.reloadData(); show(cur)
    }
    @objc func nextTab() { show((cur + 1) % tabs.count) }
    func numberOfRows(in t: NSTableView) -> Int { tabs.count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { PillRow() }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < tabs.count else { return nil }
        let cell = NSView()
        let l = NSTextField(labelWithString: (tabs[row].pinned ? "📌 " : "") + tabs[row].title)
        l.font = .systemFont(ofSize: 13, weight: .medium); l.lineBreakMode = .byTruncatingTail
        l.translatesAutoresizingMaskIntoConstraints = false
        let x = NSButton(title: "×", target: self, action: #selector(closeRow(_:)))
        x.isHidden = tabs[row].pinned; x.isBordered = false; x.tag = row; x.contentTintColor = .tertiaryLabelColor; x.font = .systemFont(ofSize: 15)
        x.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(l); cell.addSubview(x)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 16),
            l.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            l.trailingAnchor.constraint(equalTo: x.leadingAnchor, constant: -4),
            x.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10),
            x.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            x.widthAnchor.constraint(equalToConstant: 20),
        ])
        return cell
    }
    @objc func closeRow(_ b: NSButton) { close(at: b.tag) }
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
        save()
        if t === tab { setStatus("[\(bunMode ? (t.fellBack ? "bun→webkit" : "bun") : "webkit")] \(ms) ms · \(t.title)") }
        if !t.shown.isEmpty && t.shown != "about:blank" { record(t, ms: ms, error: nil) }
    }
    func fail(_ w: WKWebView, _ e: Error) {
        if (e as NSError).code == NSURLErrorCancelled || (e as NSError).code == 102 { return }  // our own fallback cancel
        guard let t = owner(w) else { return }
        if benchActive { benchDone(t, ms: Int(Date().timeIntervalSince(t.t0) * 1000), err: e.localizedDescription); return }
        record(t, ms: Int(Date().timeIntervalSince(t.t0) * 1000), error: e.localizedDescription)
        if t === tab { setStatus("error: \(e.localizedDescription)") }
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
