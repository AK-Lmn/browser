import Cocoa
import WebKit

// Window chrome: URL field, top toolbar, bottom status bar, local stats model, tracker counter.

final class URLField: NSTextField {
    var onEditing: ((Bool) -> Void)?
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onEditing?(true) }; return ok }
    override func textDidEndEditing(_ n: Notification) { super.textDidEndEditing(n); onEditing?(false) }
}

final class PageToolbar: NSView {
    let toggle = HoverButton(symbol: "sidebar.left", label: "Toggle sidebar", size: 15)
    let back = HoverButton(symbol: "chevron.left", label: "Back", weight: .semibold)
    let forward = HoverButton(symbol: "chevron.right", label: "Forward", weight: .semibold)
    let reload = HoverButton(symbol: "arrow.clockwise", label: "Reload")
    let chat = HoverButton(frame: .zero)
    let device = HoverButton(symbol: "iphone.and.ipad", label: "Device preview", size: 14)
    let tools = HoverButton(symbol: "square.grid.2x2", label: "Tools", size: 14)
    let box = Surface()
    let url: URLField
    var lead: NSLayoutConstraint!
    private var obs: [NSKeyValueObservation] = []

    init(url: URLField) {
        self.url = url
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        box.radius = 8
        url.translatesAutoresizingMaskIntoConstraints = false
        url.onEditing = { [weak self] on in
            self?.box.fill = on ? Theme.fieldBG : nil
            self?.box.stroke = on ? Theme.cardBorder : nil
        }
        box.addSubview(url)

        chat.setAccessibilityLabel("Chat")
        chat.restFill = Theme.hover; chat.hoverFill = Theme.hoverStrong
        chat.layer?.cornerRadius = 8
        chat.imagePosition = .imageLeading
        chat.image = NSImage(systemSymbolName: "bubble.left.fill", accessibilityDescription: "Chat")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular).applying(.init(paletteColors: [.systemOrange])))
        chat.attributedTitle = NSAttributedString(string: " Chat", attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: Theme.text])
        chat.heightAnchor.constraint(equalToConstant: 28).isActive = true
        chat.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let line = Surface(); line.fill = Theme.hairline; line.passthrough = true
        for v in [toggle, back, forward, reload, box, device, tools, chat, line] as [NSView] { addSubview(v) }
        lead = toggle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12)
        NSLayoutConstraint.activate([
            lead, toggle.centerYAnchor.constraint(equalTo: centerYAnchor),
            back.leadingAnchor.constraint(equalTo: toggle.trailingAnchor, constant: 4), back.centerYAnchor.constraint(equalTo: centerYAnchor),
            forward.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 2), forward.centerYAnchor.constraint(equalTo: centerYAnchor),
            reload.leadingAnchor.constraint(equalTo: forward.trailingAnchor, constant: 2), reload.centerYAnchor.constraint(equalTo: centerYAnchor),
            box.leadingAnchor.constraint(equalTo: reload.trailingAnchor, constant: 10), box.centerYAnchor.constraint(equalTo: centerYAnchor),
            box.heightAnchor.constraint(equalToConstant: 28),
            device.leadingAnchor.constraint(equalTo: box.trailingAnchor, constant: 8), device.centerYAnchor.constraint(equalTo: centerYAnchor),
            tools.leadingAnchor.constraint(equalTo: device.trailingAnchor, constant: 4), tools.centerYAnchor.constraint(equalTo: centerYAnchor),
            chat.leadingAnchor.constraint(equalTo: tools.trailingAnchor, constant: 8),
            chat.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), chat.centerYAnchor.constraint(equalTo: centerYAnchor),
            url.leadingAnchor.constraint(equalTo: box.leadingAnchor), url.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            url.centerYAnchor.constraint(equalTo: box.centerYAnchor), url.heightAnchor.constraint(equalToConstant: 24),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.bottomAnchor.constraint(equalTo: bottomAnchor), line.heightAnchor.constraint(equalToConstant: 1),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { true }

    func bind(to web: WKWebView) {
        obs = [
            web.observe(\.canGoBack, options: [.initial, .new]) { [weak self] w, _ in self?.back.isEnabled = w.canGoBack },
            web.observe(\.canGoForward, options: [.initial, .new]) { [weak self] w, _ in self?.forward.isEnabled = w.canGoForward },
            web.observe(\.isLoading, options: [.initial, .new]) { [weak self] w, _ in
                if w.isLoading { self?.reload.setSymbol("xmark", "Stop loading") } else { self?.reload.setSymbol("arrow.clockwise", "Reload") }
            },
        ]
    }
}

// MARK: stats

final class StatsModel {
    private(set) var lastMs: Int?
    private(set) var lastError: String?
    private(set) var blocked = 0
    private var window: [String: [Int]] = ["bun": [], "webkit": []]
    var onChange: (() -> Void)?

    func seed(from url: URL) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        try? h.seek(toOffset: size > 64_000 ? size - 64_000 : 0)
        guard let d = try? h.readToEnd(), let s = String(data: d, encoding: .utf8) else { return }
        for l in s.split(separator: "\n").suffix(200) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any], o["error"] == nil,
                  let e = o["engine"] as? String, let ms = o["ms"] as? Int else { continue }
            if e == "parallel" { push("webkit", ms); if let b = o["bun_ms"] as? Int { push("bun", b) } } else { push(e, ms) }
        }
    }
    private func push(_ e: String, _ ms: Int) {
        var w = window[e] ?? []; w.append(ms); if w.count > 100 { w.removeFirst(w.count - 100) }; window[e] = w
    }
    func add(engine: String, ms: Int, error: String?) {
        if let e = error { lastError = e; lastMs = nil } else { lastError = nil; lastMs = ms; push(engine, ms) }
        onChange?()
    }
    func avg(engine: String) -> Int? {
        guard let w = window[engine], !w.isEmpty else { return nil }
        return w.reduce(0, +) / w.count
    }
    func resetBlocked() { blocked = 0; onChange?() }
    func bumpBlocked(_ n: Int) { blocked += n; onChange?() }
}

final class StatPill: NSStackView {
    let name = label("", size: 11, color: Theme.text3)
    let value = label("", size: 11.5, weight: .semibold)
    let dot = Surface()
    var onClick: (() -> Void)?
    init(_ title: String, showDot: Bool = false) {
        super.init(frame: .zero)
        orientation = .horizontal; spacing = 5; alignment = .centerY
        translatesAutoresizingMaskIntoConstraints = false
        value.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        name.stringValue = title
        if showDot {
            dot.radius = 3.5
            dot.widthAnchor.constraint(equalToConstant: 7).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 7).isActive = true
            addArrangedSubview(dot)
        }
        if !title.isEmpty { addArrangedSubview(name) }
        addArrangedSubview(value)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with e: NSEvent) { if let c = onClick { c() } else { super.mouseDown(with: e) } }
    override var mouseDownCanMoveWindow: Bool { false }
}

final class StatusBar: Surface {
    let model: StatsModel
    let engine = StatPill("", showDot: true), last = StatPill("last"), trackers = StatPill("trackers"), avg = StatPill("avg")
    let message = label("", size: 11, color: Theme.text3)
    let refresh = HoverButton(symbol: "arrow.clockwise", label: "Reload page", size: 11, box: 20)
    let chips: [String: StatusChip] = {
        var d: [String: StatusChip] = [:]
        for (k, sym, label) in [("keepAwake", "cup.and.saucer", "Keep awake"), ("updates", "arrow.down.circle", "Updates"), ("resources", "memorychip", "Resources"),
                                ("terminal", "terminal", "Terminal"), ("ports", "powerplug", "Ports"), ("connections", "server.rack", "Connections")] {
            d[k] = StatusChip(symbol: sym, label: label)
        }
        return d
    }()
    let cluster = NSStackView()
    private var sepLast: Surface!, sepAvg: Surface!
    private var leftStack: NSStackView!
    private var args: (bun: Bool, fell: Bool, block: Bool, bunMs: Int?, wkMs: Int?) = (true, false, true, nil, nil)
    private var pageTitle = ""
    private var flashWork: DispatchWorkItem?
    lazy var hC: NSLayoutConstraint = heightAnchor.constraint(equalToConstant: Theme.statusH)

    init(model: StatsModel) {
        self.model = model
        super.init()
        fill = Theme.statusBG
        let line = Surface(); line.fill = Theme.hairline; line.passthrough = true
        func sep() -> Surface { let s = Surface(); s.fill = Theme.hairline; s.widthAnchor.constraint(equalToConstant: 1).isActive = true; s.heightAnchor.constraint(equalToConstant: 12).isActive = true; return s }
        sepLast = sep(); sepAvg = sep()
        let left = NSStackView(views: [engine, sepLast, last, sep(), trackers, sepAvg, avg]); leftStack = left
        left.orientation = .horizontal; left.spacing = 12; left.alignment = .centerY; left.translatesAutoresizingMaskIntoConstraints = false
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cluster.orientation = .horizontal; cluster.spacing = 2; cluster.alignment = .centerY; cluster.translatesAutoresizingMaskIntoConstraints = false
        for k in ["keepAwake", "updates", "resources", "terminal", "ports", "connections"] { cluster.addArrangedSubview(chips[k]!) }
        cluster.setContentCompressionResistancePriority(.required, for: .horizontal)
        let right = NSStackView(views: [message, sep(), cluster, refresh])
        right.orientation = .horizontal; right.spacing = 8; right.alignment = .centerY; right.translatesAutoresizingMaskIntoConstraints = false
        addSubview(left); addSubview(right); addSubview(line)
        NSLayoutConstraint.activate([
            hC,
            left.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), left.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), right.centerYAnchor.constraint(equalTo: centerYAnchor),
            right.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 16),
            message.widthAnchor.constraint(lessThanOrEqualToConstant: 220),
            line.leadingAnchor.constraint(equalTo: leadingAnchor), line.trailingAnchor.constraint(equalTo: trailingAnchor),
            line.topAnchor.constraint(equalTo: topAnchor), line.heightAnchor.constraint(equalToConstant: 1),
        ])
        engine.setAccessibilityLabel("Engine, click to switch")
        model.onChange = { [weak self] in self?.render() }
        render()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var mouseDownCanMoveWindow: Bool { false }

    /// Narrow window: hide the title first, then the average, then the last load. Chips never hide.
    override func layout() {
        super.layout()
        let chipsW = cluster.fittingSize.width + 1 + 20 + 8 * 3 + 14 + 12 + 16
        let base = engine.fittingSize.width + trackers.fittingSize.width + 12 * 4 + 12
        let lastW = last.fittingSize.width + 12 + 1, avgW = avg.fittingSize.width + 12 + 1
        let w = bounds.width
        var need = chipsW + base + lastW + avgW
        let showAvg = need <= w; if !showAvg { need -= avgW }
        let showLast = need <= w; if !showLast { need -= lastW }
        let showMsg = showAvg && showLast && need + 120 <= w
        for (v, on) in [(avg as NSView, showAvg), (sepAvg as NSView, showAvg), (last as NSView, showLast), (sepLast as NSView, showLast), (message as NSView, showMsg)] where v.isHidden == on { v.isHidden = !on }
    }

    func update(bunMode: Bool, fellBack: Bool, blocking: Bool, bunMs: Int? = nil, webkitMs: Int? = nil) { args = (bunMode, fellBack, blocking, bunMs, webkitMs); render() }

    func render() {
        let a = args
        var name = "webkit"
        if a.bun {
            let b = a.bunMs.map { "\($0)ms" } ?? (a.fell ? "skipped" : (a.wkMs != nil ? "late" : "…")), w = a.wkMs.map { "\($0)ms" } ?? "…"
            name = a.fell && a.bunMs == nil ? "bun skipped → webkit \(w)" : "bun \(b) → webkit \(w)"
        } else if let w = a.wkMs { name = "webkit \(w)ms" }
        engine.value.stringValue = name
        engine.value.toolTip = a.fell && a.bun ? "This page needs JavaScript; the reader was skipped" : nil
        if a.bun && !a.fell { engine.dot.fill = Theme.ok; engine.dot.stroke = nil }
        else if a.bun { engine.dot.fill = nil; engine.dot.stroke = Theme.warn; engine.dot.strokeWidth = 1.5 }
        else { engine.dot.fill = Theme.text3; engine.dot.stroke = nil }
        engine.value.font = .systemFont(ofSize: 11.5, weight: .medium)
        if let e = model.lastError {
            last.value.stringValue = "error"; last.value.textColor = Theme.bad; last.value.toolTip = e
            last.value.setAccessibilityLabel("Last load failed")
        } else if let ms = model.lastMs {
            last.value.stringValue = "\(ms) ms"; last.value.toolTip = nil
            last.value.textColor = ms > 4000 ? Theme.bad : (ms > 1500 ? Theme.warn : Theme.text)
            last.value.setAccessibilityLabel("Last load \(ms) milliseconds")
        } else { last.value.stringValue = "–"; last.value.textColor = Theme.text3 }
        if !a.block { trackers.value.stringValue = "off"; trackers.value.textColor = Theme.text3 }
        else { trackers.value.stringValue = "\(model.blocked) blocked"; trackers.value.textColor = Theme.text }
        if let v = model.avg(engine: "webkit") { avg.value.stringValue = "\(v) ms"; avg.value.textColor = Theme.text }
        else { avg.value.stringValue = "–"; avg.value.textColor = Theme.text3 }
    }

    func setTitle(_ t: String) { pageTitle = t; if flashWork == nil { message.stringValue = t } }
    func flash(_ text: String) {
        flashWork?.cancel()
        message.stringValue = text
        let w = DispatchWorkItem { [weak self] in guard let s = self else { return }; s.flashWork = nil; s.message.stringValue = s.pageTitle }
        flashWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w)
    }
}

// MARK: tracker counter (WKContentRuleList has no block callback; this counts matching attempts, an upper bound)

final class TrackerCounter: NSObject, WKScriptMessageHandler {
    static let name = "tb"
    weak var app: App?
    static func script(domains: [String]) -> WKUserScript {
        let list = (try? String(data: JSONSerialization.data(withJSONObject: domains), encoding: .utf8)) ?? "[]"
        let js = """
        (function(){var D=\(list),n=0,t=null;
        function m(u){try{var h=new URL(u,location.href).hostname;return D.some(function(d){return h===d||h.endsWith('.'+d)})}catch(e){return false}}
        function bump(u){if(!m(u))return;n++;if(!t)t=setTimeout(function(){var c=n;n=0;t=null;try{webkit.messageHandlers.tb.postMessage(c)}catch(e){}},250)}
        var f=window.fetch;if(f)window.fetch=function(a){try{bump(typeof a==='string'?a:(a&&a.url))}catch(e){}return f.apply(this,arguments)};
        var o=XMLHttpRequest.prototype.open;XMLHttpRequest.prototype.open=function(x,u){try{bump(u)}catch(e){}return o.apply(this,arguments)};
        function scan(el){if(el.nodeType!==1)return;var s=el.getAttribute&&el.getAttribute('src');if(s&&/^(SCRIPT|IMG|IFRAME)$/.test(el.tagName))bump(s);
        if(el.querySelectorAll)el.querySelectorAll('script[src],img[src],iframe[src]').forEach(function(e){bump(e.getAttribute('src'))})}
        new MutationObserver(function(ms){ms.forEach(function(r){r.addedNodes.forEach(scan)})}).observe(document,{childList:true,subtree:true});
        })();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }
    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let n = m.body as? Int, let a = app, a.blocking, a.tabs.indices.contains(a.cur), m.webView === a.tab.web else { return }
        a.stats.bumpBlocked(n); a.blockedCounter.bump(by: n)
    }
}
