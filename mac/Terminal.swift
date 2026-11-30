import Cocoa
import WebKit

// Bottom terminal pane (cmd+J). The shell runs in engine/term.ts; there is NO listening port:
// Swift relays base64 NDJSON over the child's stdin/stdout to xterm.js in a private WKWebView.
// That web view has its own non-persistent data store, no tracker rules, a single script handler,
// and refuses every navigation except its own local page, so no tab page can ever reach the shell.

final class TermWebView: WKWebView {
    // xterm keeps its selection internally, so route Edit > Copy through the page.
    @objc func copy(_ sender: Any?) {
        evaluateJavaScript("window.__term && window.__term.sel()") { r, _ in
            if let s = r as? String, !s.isEmpty { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }
        }
    }
}

final class TerminalPane: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    static let minH: CGFloat = 120, defaultH: CGFloat = 260, gap: CGFloat = 8
    weak var app: App?
    let web: TermWebView
    let card = Surface()
    let grip = NSView()
    var heightC: NSLayoutConstraint!
    var paneH: CGFloat
    var shown = false
    var proc: Process?
    var stdin: FileHandle?
    var pageReady = false
    var pending = Data()
    let pageURL: URL

    init(app: App) {
        self.app = app
        let h = UserDefaults.standard.double(forKey: "termHeight")
        paneH = h >= TerminalPane.minH ? CGFloat(h) : TerminalPane.defaultH
        let root = (CommandLine.arguments[0] as NSString).deletingLastPathComponent + "/../../../../../engine"
        let base = URL(fileURLWithPath: root).standardized
        pageURL = base.appendingPathComponent("vendor/term.html")
        let cfg = WKWebViewConfiguration()           // private: never shares the tabs' configuration
        cfg.websiteDataStore = .nonPersistent()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = TermWebView(frame: .zero, configuration: cfg)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        cfg.userContentController.add(self, name: "term")
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        web.setValue(false, forKey: "drawsBackground")
        card.fill = NSColor(srgbRed: 0x14/255.0, green: 0x14/255.0, blue: 0x14/255.0, alpha: 1)
        card.stroke = Theme.hairline; card.radius = 10; card.clips = true
        addSubview(card); card.addSubview(web)
        grip.translatesAutoresizingMaskIntoConstraints = false; grip.wantsLayer = true
        card.addSubview(grip)
        heightC = heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            heightC,
            card.leadingAnchor.constraint(equalTo: leadingAnchor), card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor, constant: TerminalPane.gap), card.bottomAnchor.constraint(equalTo: bottomAnchor),
            web.leadingAnchor.constraint(equalTo: card.leadingAnchor), web.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            web.topAnchor.constraint(equalTo: card.topAnchor), web.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            grip.leadingAnchor.constraint(equalTo: card.leadingAnchor), grip.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            grip.topAnchor.constraint(equalTo: card.topAnchor), grip.heightAnchor.constraint(equalToConstant: 6),
        ])
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: show / hide
    func toggle() {
        if !shown { show() }
        else if let w = window, w.firstResponder is NSView, !((w.firstResponder as? NSView)?.isDescendant(of: web) ?? false) { focus() }
        else { hide() }
    }
    func show() {
        if proc == nil { launch() }
        shown = true; isHidden = false
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.18; c.allowsImplicitAnimation = true
            heightC.animator().constant = paneH + TerminalPane.gap
            window?.contentView?.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in self?.focus() }
    }
    func hide() {
        shown = false
        if let w = window, let r = w.firstResponder as? NSView, r.isDescendant(of: web), let a = app, a.tabs.indices.contains(a.cur) { w.makeFirstResponder(a.tab.web) }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.15
            heightC.animator().constant = 0
        }, completionHandler: { [weak self] in if self?.shown == false { self?.isHidden = true } })
    }
    func focus() { window?.makeFirstResponder(web); web.evaluateJavaScript("window.__term && window.__term.focus()") }

    // MARK: resize by dragging the top edge
    override func resetCursorRects() { addCursorRect(NSRect(x: 0, y: bounds.height - TerminalPane.gap - 6, width: bounds.width, height: 10), cursor: .resizeUpDown) }
    override func hitTest(_ p: NSPoint) -> NSView? {
        let local = convert(p, from: superview)
        if shown, local.y >= bounds.height - TerminalPane.gap - 4, local.y <= bounds.height - TerminalPane.gap + 4 { return self }
        return super.hitTest(p)
    }
    override func mouseDragged(with e: NSEvent) {
        guard let s = superview else { return }
        let maxH = max(TerminalPane.minH, s.bounds.height - 260)
        paneH = min(maxH, max(TerminalPane.minH, paneH - e.deltaY))
        heightC.constant = paneH + TerminalPane.gap
    }
    override func mouseUp(with e: NSEvent) { UserDefaults.standard.set(Double(paneH), forKey: "termHeight") }

    // MARK: engine/term.ts process
    func launch() {
        let bun = NSHomeDirectory() + "/.bun/bin/bun"
        let script = (CommandLine.arguments[0] as NSString).deletingLastPathComponent + "/../../../../../engine/term.ts"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bun)
        p.arguments = [URL(fileURLWithPath: script).standardized.path]
        var env = ProcessInfo.processInfo.environment
        for k in ["BENCH", "BROWSER_DEMO", "PLUS_SNAP"] { env.removeValue(forKey: k) }
        p.environment = env
        let inP = Pipe(), outP = Pipe()
        p.standardInput = inP; p.standardOutput = outP; p.standardError = FileHandle.nullDevice
        stdin = inP.fileHandleForWriting
        outP.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { self?.consume(d) }
        }
        p.terminationHandler = { [weak self] _ in DispatchQueue.main.async {
            self?.proc = nil; self?.stdin = nil
            self?.web.evaluateJavaScript("window.__term && window.__term.exit('(terminal stopped)')")
        } }
        do { try p.run(); proc = p } catch { return }
        pageReady = false
        web.loadFileURL(pageURL, allowingReadAccessTo: pageURL.deletingLastPathComponent())
    }
    func consume(_ d: Data) {
        pending.append(d)
        while let i = pending.firstIndex(of: 10) {
            let line = pending.subdata(in: pending.startIndex..<i); pending.removeSubrange(pending.startIndex...i)
            guard let m = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let t = m["t"] as? String else { continue }
            if t == "out", let b = m["d"] as? String, b.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+/=".contains($0)) }) {
                web.evaluateJavaScript("window.__term&&window.__term.out('\(b)')")
            } else if t == "exit" {
                let c = (m["code"] as? Int) ?? 0
                web.evaluateJavaScript("window.__term&&window.__term.exit(\(c))")
            }
        }
    }
    func send(_ o: [String: Any]) {
        guard let h = stdin, var d = try? JSONSerialization.data(withJSONObject: o) else { return }
        d.append(10); try? h.write(contentsOf: d)
    }
    func terminate() { stdin = nil; proc?.terminate(); proc = nil }

    // MARK: WKScriptMessageHandler (only our page can post; validated)
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard m.frameInfo.isMainFrame, m.frameInfo.request.url == pageURL, let b = m.body as? [String: Any], let t = b["t"] as? String else { return }
        switch t {
        case "in": if let d = b["d"] as? String, d.count < 262144 { send(["t": "in", "d": d]) }
        case "resize": if let c = b["cols"] as? Int, let r = b["rows"] as? Int { send(["t": "resize", "cols": c, "rows": r]) }
        case "open": if let s = b["url"] as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") { app?.addTab(url: u) }
        case "ready": pageReady = true; if shown { focus() }
        default: break
        }
    }
    // Refuse everything except our own page: a printed link can never navigate the pane.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.request.url == pageURL ? .allow : .cancel)
    }
}
