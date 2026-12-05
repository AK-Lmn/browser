import Cocoa
import WebKit

// Resource Manager popover: memory and CPU per process and per tab, with per-tab Discard.
// Samples run only while the popover is open (2 s tick, one in flight). Nothing is stored.

final class Sparkline: NSView {
    var values: [Double] = [] { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: 52, height: 16) }
    override func draw(_ r: NSRect) {
        Theme.text3.setStroke()
        let p = NSBezierPath(); p.lineWidth = 1
        guard values.count > 1 else { p.move(to: NSPoint(x: 0, y: 1)); p.line(to: NSPoint(x: bounds.width, y: 1)); p.stroke(); return }
        let top = max(values.max() ?? 1, 5)
        for (i, v) in values.enumerated() {
            let pt = NSPoint(x: bounds.width * CGFloat(i) / CGFloat(values.count - 1), y: 1 + (bounds.height - 2) * CGFloat(min(v, top) / top))
            if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
        }
        p.stroke()
    }
}

/// Several coloured segments in one rounded capsule, widths proportional to the values.
final class StackedBar: NSView {
    var segments: [(value: Double, color: NSColor)] = [] { didSet { needsDisplay = true } }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 8) }
    override func draw(_ r: NSRect) {
        let clip = NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4)
        dyn(0xD9D9DC, 0x3A3A3A).setFill(); clip.fill()
        let total = segments.reduce(0) { $0 + max($1.value, 0) }
        guard total > 0 else { return }
        NSGraphicsContext.saveGraphicsState(); clip.addClip()
        var x: CGFloat = 0
        for s in segments where s.value > 0 {
            let w = bounds.width * CGFloat(s.value / total)
            s.color.setFill(); NSRect(x: x, y: 0, width: max(w - 1, 1), height: bounds.height).fill(); x += w
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

struct ResModel {
    enum Kind { case group, tab, proc }
    var id: String; var kind: Kind
    var title: String; var host = ""; var pill: String?
    var favicon: NSImage?; var pinned = false
    var chevron: Bool?; var indent: CGFloat = 0
    var used = "", cpu = "–", mem = "–"
    var history: [Double]?
    var alpha: CGFloat = 1
    var canDiscard = false
    var onClick: (() -> Void)?, onDiscard: (() -> Void)?
}

enum TabState { case current, live, loading, discarded, notLoaded }

enum Col { static let used: CGFloat = 64, cpu: CGFloat = 48, mem: CGFloat = 64, act: CGFloat = 24, side: CGFloat = 16 }

final class ResRow: Pressable {
    let chevron = NSImageView(), fav = NSImageView(), pin = NSImageView()
    let title = label("", size: 13), host = label("", size: 11, color: Theme.text3)
    let pill = Surface(), pillL = label("", size: 10, weight: .medium, color: Theme.text2)
    let used = label("", size: 11, color: Theme.text3), cpu = label("", size: 12, color: Theme.text2), mem = label("", size: 12)
    let spark = Sparkline(), discard: HoverButton
    private var lead: NSLayoutConstraint!
    private var model: ResModel?
    var rid = ""

    init(height: CGFloat) {
        discard = iconBtn("moon.zzz", L("tip.discard_tab"), box: 22) {}
        super.init(); radius = 6
        for l in [used, cpu, mem] { l.font = .monospacedDigitSystemFont(ofSize: l === used ? 11 : 12, weight: l === mem ? .medium : .regular); l.alignment = .right }
        chevron.contentTintColor = Theme.text3; fav.imageScaling = .scaleProportionallyDown; pin.image = sym("pin.fill", 9); pin.contentTintColor = Theme.text3
        for v in [chevron, fav, pin] { v.translatesAutoresizingMaskIntoConstraints = false }
        pill.radius = 7; pill.fill = Theme.keycapBG; pillL.translatesAutoresizingMaskIntoConstraints = false; pill.addSubview(pillL)
        NSLayoutConstraint.activate([pillL.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 6), pillL.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -6),
                                     pillL.centerYAnchor.constraint(equalTo: pill.centerYAnchor), pill.heightAnchor.constraint(equalToConstant: 14)])
        let name = NSStackView(views: [chevron, fav, pin, title, host, pill]); name.orientation = .horizontal; name.spacing = 5; name.alignment = .centerY; name.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow + 1, for: .horizontal); host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        spark.translatesAutoresizingMaskIntoConstraints = false
        [name, used, spark, cpu, mem, discard].forEach(addSubview)
        discard.alphaValue = 0
        lead = name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Col.side)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height), lead, name.centerYAnchor.constraint(equalTo: centerYAnchor),
            discard.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8), discard.centerYAnchor.constraint(equalTo: centerYAnchor),
            mem.trailingAnchor.constraint(equalTo: discard.leadingAnchor, constant: 0), mem.widthAnchor.constraint(equalToConstant: Col.mem), mem.centerYAnchor.constraint(equalTo: centerYAnchor),
            cpu.trailingAnchor.constraint(equalTo: mem.leadingAnchor), cpu.widthAnchor.constraint(equalToConstant: Col.cpu), cpu.centerYAnchor.constraint(equalTo: centerYAnchor),
            used.trailingAnchor.constraint(equalTo: cpu.leadingAnchor), used.widthAnchor.constraint(equalToConstant: Col.used), used.centerYAnchor.constraint(equalTo: centerYAnchor),
            spark.trailingAnchor.constraint(equalTo: cpu.leadingAnchor, constant: -6), spark.widthAnchor.constraint(equalToConstant: 52), spark.heightAnchor.constraint(equalToConstant: 16), spark.centerYAnchor.constraint(equalTo: centerYAnchor),
            name.trailingAnchor.constraint(lessThanOrEqualTo: used.leadingAnchor, constant: -6),
            chevron.widthAnchor.constraint(equalToConstant: 10), fav.widthAnchor.constraint(equalToConstant: 14), fav.heightAnchor.constraint(equalToConstant: 14), pin.widthAnchor.constraint(equalToConstant: 9),
        ])
        discard.onClick = { [weak self] in self?.model?.onDiscard?() }
        onClick = { [weak self] in self?.model?.onClick?() }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseEntered(with e: NSEvent) { super.mouseEntered(with: e); if model?.canDiscard == true { discard.alphaValue = 1 } }
    override func mouseExited(with e: NSEvent) { super.mouseExited(with: e); discard.alphaValue = 0 }
    /// A row with nothing to open gets no hover fill and no press fill: it does not look clickable.
    var hasAction: Bool { model?.onClick != nil }
    override func mouseDown(with e: NSEvent) { if hasAction { super.mouseDown(with: e) } }

    func apply(_ m: ResModel) {
        model = m
        lead.constant = Col.side + m.indent
        title.stringValue = m.title; title.font = .systemFont(ofSize: 13, weight: m.kind == .group ? .medium : .regular)
        host.stringValue = m.host; host.isHidden = m.host.isEmpty || m.pill != nil
        pill.isHidden = m.pill == nil; pillL.stringValue = m.pill ?? ""
        fav.isHidden = m.kind != .tab; fav.image = m.favicon ?? sym("globe", 11); fav.contentTintColor = m.favicon == nil ? Theme.text3 : nil
        pin.isHidden = !m.pinned
        chevron.isHidden = m.chevron == nil
        if let c = m.chevron { chevron.image = sym(c ? "chevron.down" : "chevron.right", 9, .semibold) }
        used.stringValue = m.used; used.isHidden = m.history != nil
        spark.isHidden = m.history == nil; spark.values = m.history ?? []
        cpu.stringValue = m.cpu; mem.stringValue = m.mem
        alphaValue = m.alpha
        hoverFill = m.onClick == nil ? nil : Theme.hover
        discard.isHidden = !m.canDiscard
        toolTip = m.host.isEmpty ? m.title : "\(m.title)\n\(m.host)"
        setAccessibilityLabel("\(m.title), \(m.mem)")
    }
}

final class ResourcesPopover: StatusPopover {
    private enum Mode { case resources, terminal }
    private let header = PopHeader(symbol: "memorychip", title: L("chip.resources"))
    private let strip = NSStackView()
    private var tabBtns: [Pressable] = [], underlines: [Surface] = []
    private let resPane = NSStackView(), termPane = NSStackView()
    private let legend = NSStackView(), bar = StackedBar()
    private var legendLabels: [NSTextField] = []
    private let memHead = label(L("res.mem"), size: 11, weight: .bold, color: Theme.text), cpuHead = label(L("res.cpu"), size: 11, weight: .regular, color: Theme.text3)
    private let list = ScrollList(maxH: 232), termList = ScrollList(maxH: 232)
    private let discardBtn = OutlineButton(L("res.discard_idle")) {}
    private let diskLine = label(L("res.not_scanned"), size: 12, color: Theme.text2)
    private var scanBtn: HoverButton!
    private var mode = Mode.resources
    private(set) var sortMem = true
    private var tabsOpen = true, busy = false
    /// The group and process rows as laid out, for the SelfTest checks.
    var resRows: [ResRow] { list.stack.arrangedSubviews.compactMap { $0 as? ResRow } }
    private var rowViews: [String: ResRow] = [:], structKey = "", termKey = ""
    private var freedBefore: UInt64?, freedTicks = 0
    private var webTotal: UInt64 = 0
    private let sel = NSSelectorFromString("_webProcessIdentifier")

    private static let cBrowser = NSColor(srgbRed: 0x8D / 255.0, green: 0xB8 / 255.0, blue: 1, alpha: 1)
    private static let cTabs = NSColor(srgbRed: 0x3B / 255.0, green: 0x82 / 255.0, blue: 0xF6 / 255.0, alpha: 1)
    private static let cBun = NSColor(srgbRed: 0x19 / 255.0, green: 0xC3 / 255.0, blue: 0x7D / 255.0, alpha: 1)
    private static let cTerm = NSColor(srgbRed: 0x8A / 255.0, green: 0x8A / 255.0, blue: 0x8A / 255.0, alpha: 1)

    init(app: App) { super.init(app: app, width: 440); refreshEvery = 2 }
    required init?(coder: NSCoder) { fatalError() }

    override func build() {
        let r = iconBtn("arrow.clockwise", L("tip.refresh")) { [weak self] in self?.app.sampler.reset(); self?.refresh() }
        let d = iconBtn("moon.zzz", L("tip.discard_idle")) { [weak self] in self?.discardIdle() }
        let h = PopHeader(symbol: "memorychip", title: L("chip.resources"), actions: [r, d]); headerRef = h
        addFull(h)
        // tab strip
        strip.orientation = .horizontal; strip.spacing = 4; strip.translatesAutoresizingMaskIntoConstraints = false
        for (i, (sy, t)) in [("waveform.path.ecg", L("chip.resources")), ("terminal", L("chip.terminal"))].enumerated() {
            let b = Pressable(); b.radius = 6
            let ic = NSImageView(image: sym(sy, 12, .medium) ?? NSImage()); ic.contentTintColor = Theme.text2; ic.translatesAutoresizingMaskIntoConstraints = false
            let l = label(t, size: 13, weight: .medium)
            let u = Surface(); u.fill = Theme.text; u.isHidden = i != 0
            [ic, l, u].forEach(b.addSubview)
            NSLayoutConstraint.activate([b.heightAnchor.constraint(equalToConstant: 38), ic.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 12), ic.centerYAnchor.constraint(equalTo: b.centerYAnchor, constant: 1),
                                         l.leadingAnchor.constraint(equalTo: ic.trailingAnchor, constant: 6), l.centerYAnchor.constraint(equalTo: ic.centerYAnchor), l.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -12),
                                         u.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 8), u.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -8), u.bottomAnchor.constraint(equalTo: b.bottomAnchor), u.heightAnchor.constraint(equalToConstant: 2)])
            b.onClick = { [weak self] in self?.setMode(i == 0 ? .resources : .terminal) }
            b.setAccessibilityRole(.button); b.setAccessibilityLabel(t)
            strip.addArrangedSubview(b); tabBtns.append(b); underlines.append(u)
        }
        let sb = NSView(); sb.translatesAutoresizingMaskIntoConstraints = false; sb.addSubview(strip)
        NSLayoutConstraint.activate([strip.leadingAnchor.constraint(equalTo: sb.leadingAnchor, constant: 8), strip.topAnchor.constraint(equalTo: sb.topAnchor), strip.bottomAnchor.constraint(equalTo: sb.bottomAnchor), sb.heightAnchor.constraint(equalToConstant: 40)])
        addFull(sb); addFull(hair())

        // resources pane: legend, stacked bar, column header, rows
        legend.orientation = .horizontal; legend.spacing = 12; legend.alignment = .centerY; legend.translatesAutoresizingMaskIntoConstraints = false
        for c in [Self.cBrowser, Self.cTabs, Self.cBun, Self.cTerm] {
            let l = label("", size: 12, color: Theme.text2)
            let it = NSStackView(views: [dotView(c), l]); it.spacing = 5; it.alignment = .centerY
            legend.addArrangedSubview(it); legendLabels.append(l)
        }
        let lg = NSView(); lg.translatesAutoresizingMaskIntoConstraints = false; lg.addSubview(legend)
        NSLayoutConstraint.activate([legend.leadingAnchor.constraint(equalTo: lg.leadingAnchor, constant: 16), legend.centerYAnchor.constraint(equalTo: lg.centerYAnchor), lg.heightAnchor.constraint(equalToConstant: 36)])
        bar.translatesAutoresizingMaskIntoConstraints = false
        let bb = NSView(); bb.translatesAutoresizingMaskIntoConstraints = false; bb.addSubview(bar)
        NSLayoutConstraint.activate([bar.leadingAnchor.constraint(equalTo: bb.leadingAnchor, constant: 16), bar.trailingAnchor.constraint(equalTo: bb.trailingAnchor, constant: -16), bar.topAnchor.constraint(equalTo: bb.topAnchor),
                                     bar.heightAnchor.constraint(equalToConstant: 8), bb.heightAnchor.constraint(equalToConstant: 14)])
        let colH = columnHeader()
        for v in [lg, bb, colH] as [NSView] { resPane.addArrangedSubview(v); v.widthAnchor.constraint(equalTo: resPane.widthAnchor).isActive = true }
        resPane.addArrangedSubview(list); list.widthAnchor.constraint(equalTo: resPane.widthAnchor).isActive = true
        resPane.orientation = .vertical; resPane.spacing = 0; resPane.alignment = .leading; resPane.translatesAutoresizingMaskIntoConstraints = false
        addFull(resPane)
        termPane.orientation = .vertical; termPane.spacing = 0; termPane.alignment = .leading; termPane.translatesAutoresizingMaskIntoConstraints = false
        let tcap = label(L("res.term_caption"), size: 11, color: Theme.text3)
        let tc = NSView(); tc.translatesAutoresizingMaskIntoConstraints = false; tc.addSubview(tcap)
        NSLayoutConstraint.activate([tcap.leadingAnchor.constraint(equalTo: tc.leadingAnchor, constant: 16), tcap.centerYAnchor.constraint(equalTo: tc.centerYAnchor), tc.heightAnchor.constraint(equalToConstant: 36)])
        termPane.addArrangedSubview(tc); tc.widthAnchor.constraint(equalTo: termPane.widthAnchor).isActive = true
        termPane.addArrangedSubview(termList); termList.widthAnchor.constraint(equalTo: termPane.widthAnchor).isActive = true
        addFull(termPane); termPane.isHidden = true

        // footer
        addFull(hair())
        let fb = NSView(); fb.translatesAutoresizingMaskIntoConstraints = false
        discardBtn.onClick = { [weak self] in self?.discardIdle() }
        fb.addSubview(discardBtn)
        let disk = NSView(); disk.translatesAutoresizingMaskIntoConstraints = false
        let di = NSImageView(image: sym("internaldrive", 14) ?? NSImage()); di.contentTintColor = Theme.text2; di.translatesAutoresizingMaskIntoConstraints = false
        let dt = label(L("res.local_data"), size: 13, weight: .medium)
        let beta = Surface(); beta.radius = 7; beta.fill = Theme.keycapBG
        let bl = label(L("res.beta"), size: 10, weight: .medium, color: Theme.text2); beta.addSubview(bl)
        NSLayoutConstraint.activate([bl.leadingAnchor.constraint(equalTo: beta.leadingAnchor, constant: 6), bl.trailingAnchor.constraint(equalTo: beta.trailingAnchor, constant: -6), bl.centerYAnchor.constraint(equalTo: beta.centerYAnchor), beta.heightAnchor.constraint(equalToConstant: 14)])
        diskLine.lineBreakMode = .byTruncatingTail
        let sc = textBtn(L("res.scan")) { [weak self] in self?.scanDisk() }; scanBtn = sc
        let cl = textBtn(L("res.clear_caches"), color: Theme.text2) { [weak self] in self?.clearCaches() }
        [di, dt, beta, diskLine, sc, cl].forEach(disk.addSubview)
        fb.addSubview(disk)
        NSLayoutConstraint.activate([
            discardBtn.leadingAnchor.constraint(equalTo: fb.leadingAnchor, constant: 16), discardBtn.trailingAnchor.constraint(equalTo: fb.trailingAnchor, constant: -16), discardBtn.topAnchor.constraint(equalTo: fb.topAnchor, constant: 10),
            disk.topAnchor.constraint(equalTo: discardBtn.bottomAnchor, constant: 10), disk.leadingAnchor.constraint(equalTo: fb.leadingAnchor), disk.trailingAnchor.constraint(equalTo: fb.trailingAnchor), disk.bottomAnchor.constraint(equalTo: fb.bottomAnchor, constant: -10), disk.heightAnchor.constraint(equalToConstant: 50),
            di.leadingAnchor.constraint(equalTo: disk.leadingAnchor, constant: 16), di.widthAnchor.constraint(equalToConstant: 18), di.heightAnchor.constraint(equalToConstant: 16), di.topAnchor.constraint(equalTo: disk.topAnchor, constant: 2),
            dt.leadingAnchor.constraint(equalTo: di.trailingAnchor, constant: 8), dt.centerYAnchor.constraint(equalTo: di.centerYAnchor),
            beta.leadingAnchor.constraint(equalTo: dt.trailingAnchor, constant: 6), beta.centerYAnchor.constraint(equalTo: dt.centerYAnchor),
            diskLine.leadingAnchor.constraint(equalTo: dt.leadingAnchor), diskLine.topAnchor.constraint(equalTo: dt.bottomAnchor, constant: 2), diskLine.trailingAnchor.constraint(equalTo: disk.trailingAnchor, constant: -16),
            sc.trailingAnchor.constraint(equalTo: cl.leadingAnchor, constant: -2), sc.centerYAnchor.constraint(equalTo: dt.centerYAnchor),
            cl.trailingAnchor.constraint(equalTo: disk.trailingAnchor, constant: -10), cl.centerYAnchor.constraint(equalTo: dt.centerYAnchor),
        ])
        addFull(fb)
    }
    private var headerRef: PopHeader?

    private func columnHeader() -> NSView {
        let v = NSView(); v.translatesAutoresizingMaskIntoConstraints = false
        let name = label(L("res.col_name"), size: 11, color: Theme.text3), used = label(L("res.col_used"), size: 11, color: Theme.text3)
        for l in [used, cpuHead, memHead] { l.alignment = .right }
        [name, used, cpuHead, memHead].forEach(v.addSubview)
        let cm = Pressable(); cm.translatesAutoresizingMaskIntoConstraints = false; cm.radius = 4; cm.onClick = { [weak self] in self?.setSort(mem: false) }
        let mm = Pressable(); mm.translatesAutoresizingMaskIntoConstraints = false; mm.radius = 4; mm.onClick = { [weak self] in self?.setSort(mem: true) }
        v.addSubview(cm); v.addSubview(mm)
        NSLayoutConstraint.activate([
            v.heightAnchor.constraint(equalToConstant: 28), name.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16 + 8), name.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            memHead.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8 - 22 - 0), memHead.widthAnchor.constraint(equalToConstant: Col.mem), memHead.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            cpuHead.trailingAnchor.constraint(equalTo: memHead.leadingAnchor), cpuHead.widthAnchor.constraint(equalToConstant: Col.cpu), cpuHead.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            used.trailingAnchor.constraint(equalTo: cpuHead.leadingAnchor), used.widthAnchor.constraint(equalToConstant: Col.used), used.centerYAnchor.constraint(equalTo: v.centerYAnchor),
            cm.leadingAnchor.constraint(equalTo: cpuHead.leadingAnchor), cm.trailingAnchor.constraint(equalTo: cpuHead.trailingAnchor), cm.topAnchor.constraint(equalTo: v.topAnchor), cm.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            mm.leadingAnchor.constraint(equalTo: memHead.leadingAnchor), mm.trailingAnchor.constraint(equalTo: memHead.trailingAnchor), mm.topAnchor.constraint(equalTo: v.topAnchor), mm.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])
        // the hit areas were added after the labels, so they sit on top of them: a click on the text reaches the header
        return v
    }
    private func setSort(mem: Bool) {
        sortMem = mem
        memHead.font = .systemFont(ofSize: 11, weight: mem ? .bold : .regular); memHead.textColor = mem ? Theme.text : Theme.text3
        cpuHead.font = .systemFont(ofSize: 11, weight: mem ? .regular : .bold); cpuHead.textColor = mem ? Theme.text3 : Theme.text
        structKey = ""; render()
    }
    private func setMode(_ m: Mode) {
        mode = m
        underlines[0].isHidden = m != .resources; underlines[1].isHidden = m != .terminal
        resPane.isHidden = m != .resources; termPane.isHidden = m != .terminal
    }

    // MARK: sampling
    private var samples: [Int32: ProcSample] = [:], tabPids: [UUID: Int32] = [:], termProcs: [(pid: Int32, cmd: String)] = [], termRoot: Int32?

    override func refresh() {
        guard !busy else { return }
        busy = true
        var pids: [Int32: ProcRole] = [getpid(): .app]
        var tp: [UUID: Int32] = [:]
        for t in app.tabs {
            if let w = t.webIfLoaded, w.responds(to: sel), let p = (w.value(forKey: "_webProcessIdentifier") as? NSNumber)?.int32Value, p > 0 { tp[t.id] = p; pids[p] = .webkit }
        }
        if let e = app.engine, e.isRunning { pids[e.processIdentifier] = .engine }
        let root: Int32? = app.term.proc?.isRunning == true ? app.term.proc?.processIdentifier : nil
        let sampler = app.sampler, base = pids
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var all = base, tree: [(pid: Int32, cmd: String)] = []
            if let r = root {
                let ps = runTool("/bin/ps", ["-axo", "pid=,ppid=,command="])
                let set = PortScanner.descendants(of: r, ps: ps)
                for l in ps.split(separator: "\n") {
                    let f = l.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
                    if f.count == 3, let p = Int32(f[0]), set.contains(p) { tree.append((p, String(f[2]))); all[p] = .terminal }
                }
            }
            let ss = sampler.sample(pids: all)
            DispatchQueue.main.async {
                guard let s = self else { return }
                s.busy = false
                guard s.isShown else { return }
                s.samples = Dictionary(uniqueKeysWithValues: ss.map { ($0.pid, $0) })
                s.tabPids = tp; s.termProcs = tree; s.termRoot = root
                s.render()
            }
        }
    }
    override func closed() { busy = false; structKey = ""; termKey = ""; rowViews = [:]; app.sampler.reset() }

    // MARK: model
    private func cpuStr(_ v: Double?) -> String { v.map { $0 < 10 ? String(format: "%.1f%%", $0) : String(format: "%.0f%%", $0) } ?? "–" }
    private func ago(_ d: Date) -> String {
        let s = Int(Date().timeIntervalSince(d))
        if s < 60 { return L("res.just_now") }; if s < 3600 { return L("res.min_ago", ["n": s / 60]) }; return L("res.h_ago", ["n": s / 3600])
    }
    private func sum(_ pids: [Int32]) -> (mem: UInt64, cpu: Double?) {
        var m: UInt64 = 0, c: Double?
        for p in pids { if let s = samples[p] { m += s.footprint; if let x = s.cpu { c = (c ?? 0) + x } } }
        return (m, c)
    }
    private func sumHistory(_ pids: [Int32]) -> [Double] {
        let hs = pids.map { app.sampler.history($0) }, n = hs.map { $0.count }.max() ?? 0
        var out = [Double](repeating: 0, count: n)
        for h in hs { let off = n - h.count; for (j, v) in h.enumerated() { out[off + j] += v } }
        return out
    }
    private func tabUsages() -> [(t: Tab, state: TabState, pid: Int32?, share: Int)] {
        var counts: [Int32: Int] = [:]
        for (_, p) in tabPids { counts[p, default: 0] += 1 }
        return app.tabs.map { t in
            let pid = tabPids[t.id]
            let st: TabState = t === app.tab ? .current : (t.isDiscarded ? (t.wasDiscarded ? .discarded : .notLoaded) : (t.webIfLoaded?.isLoading == true ? .loading : .live))
            return (t, st, pid, max(1, pid.flatMap { counts[$0] } ?? 1))
        }
    }

    private func render() {
        let me = getpid()
        let appS = sum([me]), engPids = samples.values.filter { $0.role == .engine }.map { $0.pid }
        let engS = sum(engPids)
        let webPids = Array(Set(tabPids.values)); let webS = sum(webPids)
        let termPids = samples.values.filter { $0.role == .terminal }.map { $0.pid }; let termS = sum(termPids)
        webTotal = webS.mem
        let vals = [appS.mem, webS.mem, engS.mem, termS.mem]
        let names = [L("res.row_app"), L("res.g_tabs"), "Bun", L("chip.terminal")]
        for (i, l) in legendLabels.enumerated() { l.stringValue = "\(names[i]) \(fmtBytes(vals[i]))" }
        bar.segments = [(Double(vals[0]), Self.cBrowser), (Double(vals[1]), Self.cTabs), (Double(vals[2]), Self.cBun), (Double(vals[3]), Self.cTerm)]
        let sumLine = L("res.sum", ["a": fmtBytes(vals[0]), "b": fmtBytes(vals[1]), "c": fmtBytes(vals[2]), "d": fmtBytes(vals[3])])
        app.resSummary = sumLine; app.refreshChips()
        headerRef?.summary.stringValue = L("res.total", ["size": fmtBytes(vals.reduce(0, +))])
        if let b = freedBefore {
            freedTicks += 1
            if webS.mem + 1_048_576 < b { ToastCenter.show(ToastSpec(body: L("toast.freed", ["size": fmtBytes(b - webS.mem)]), id: "discard")); freedBefore = nil }
            else if freedTicks > 4 { freedBefore = nil }
        }

        let uses = tabUsages()
        let live = uses.filter { $0.state != .discarded && $0.state != .notLoaded }
        // idle subtitle on the footer button
        let idle = uses.filter { app.isIdle($0.t, over: 600) && !$0.t.isDiscarded }
        let idleBytes = idle.reduce(UInt64(0)) { $0 + (($1.pid.flatMap { samples[$0]?.footprint }) ?? 0) / UInt64($1.share) }
        discardBtn.setSub(idle.isEmpty ? L("res.idle_none") : L("res.idle_some", ["n": idle.count, "size": fmtBytes(idleBytes)]))

        // rows
        func key(_ mem: UInt64, _ cpu: Double?) -> Double { sortMem ? Double(mem) : (cpu ?? 0) }
        var groups: [(Double, ResModel)] = []
        groups.append((key(appS.mem, appS.cpu), ResModel(id: "g-app", kind: .group, title: L("res.row_app"), cpu: cpuStr(appS.cpu), mem: fmtBytes(appS.mem), history: app.sampler.history(me))))
        groups.append((key(webS.mem, webS.cpu), ResModel(id: "g-tabs", kind: .group, title: L("res.row_tabs", ["n": live.count]), chevron: tabsOpen, cpu: cpuStr(webS.cpu), mem: tabPids.isEmpty ? "–" : fmtBytes(webS.mem), history: sumHistory(webPids),
                                                          onClick: { [weak self] in self?.tabsOpen.toggle(); self?.structKey = ""; self?.render() })))
        if !engPids.isEmpty { groups.append((key(engS.mem, engS.cpu), ResModel(id: "g-engine", kind: .group, title: L("res.row_engine"), cpu: cpuStr(engS.cpu), mem: fmtBytes(engS.mem), history: sumHistory(engPids), onClick: { [weak self] in self?.showEngineDetails() }))) }
        if !termPids.isEmpty { groups.append((key(termS.mem, termS.cpu), ResModel(id: "g-term", kind: .group, title: L("chip.terminal"), cpu: cpuStr(termS.cpu), mem: fmtBytes(termS.mem), history: sumHistory(termPids), onClick: { [weak self] in self?.showTerminalPane() }))) }
        var models: [ResModel] = []
        for (_, g) in groups.sorted(by: { $0.0 > $1.0 }) {
            models.append(g)
            if g.id == "g-tabs" && tabsOpen {
                let sorted = uses.sorted { a, b in
                    func k(_ u: (t: Tab, state: TabState, pid: Int32?, share: Int)) -> Double { let s = u.pid.flatMap { samples[$0] }; return key((s?.footprint ?? 0) / UInt64(u.share), s?.cpu) }
                    return k(a) > k(b)
                }
                for u in sorted { models.append(tabModel(u)) }
            }
        }
        let sk = models.map { "\($0.id)\($0.pill ?? "")" }.joined(separator: ",") + (sortMem ? "m" : "c")
        if sk != structKey {
            structKey = sk; rowViews = [:]
            var views: [NSView] = []
            for m in models { let r = ResRow(height: m.kind == .group ? 32 : 30); rowViews[m.id] = r; r.apply(m); views.append(r) }
            let box = rowsStackViews(views)
            list.setRows(box, total: models.reduce(0) { $0 + ($1.kind == .group ? 32 : 30) })
        } else { for m in models { rowViews[m.id]?.apply(m) } }

        // terminal tab
        let tk = termProcs.map { "\($0.pid)" }.joined(separator: ",")
        let tms: [ResModel] = termProcs.map { p in
            let s = samples[p.pid]
            let exe = (p.cmd.split(separator: " ").first.map(String.init) ?? p.cmd) as NSString
            return ResModel(id: "p\(p.pid)", kind: .proc, title: exe.lastPathComponent, host: p.cmd, cpu: cpuStr(s?.cpu), mem: s.map { fmtBytes($0.footprint) } ?? "–", onClick: { [weak self] in self?.showTerminalPane() })
        }
        if tk != termKey {
            termKey = tk
            var views: [NSView] = []
            for m in tms { let r = ResRow(height: 32); r.apply(m); r.rid = m.id; views.append(r) }
            if tms.isEmpty { let l = label(L("res.term_off"), size: 12, color: Theme.text3); l.alignment = .center; views.append(l) }
            termList.setRows(rowsStackViews(views), total: tms.isEmpty ? 40 : CGFloat(tms.count) * 32)
        } else { for v in termList.stack.arrangedSubviews { if let r = v as? ResRow, let m = tms.first(where: { $0.id == r.rid }) { r.apply(m) } } }
    }
    private func rowsStackViews(_ v: [NSView]) -> [NSView] { v }

    private func tabModel(_ u: (t: Tab, state: TabState, pid: Int32?, share: Int)) -> ResModel {
        let t = u.t, s = u.pid.flatMap { samples[$0] }
        var m = ResModel(id: "t-\(t.id.uuidString)", kind: .tab, title: t.title, host: URL(string: app.tabURL(t))?.host ?? "", favicon: t.favicon, pinned: t.pinned, indent: 18, used: ago(t.lastUsed))
        switch u.state {
        case .discarded: m.pill = L("res.discarded"); m.alpha = 0.55; m.mem = "0"
        case .notLoaded: m.pill = L("res.not_loaded"); m.alpha = 0.7; m.mem = "0"
        default:
            if let s = s { let per = s.footprint / UInt64(u.share); m.mem = (u.share > 1 ? "~" : "") + fmtBytes(per); m.cpu = cpuStr(s.cpu) }
            else { m.mem = "–" }
            m.canDiscard = u.state == .live
        }
        if u.share > 1 { m.host += (m.host.isEmpty ? "" : " · ") + L("res.shared") }
        m.onClick = { [weak self, weak t] in
            guard let s = self, let t = t, let i = s.app.idx(t.id) else { return }
            s.performClose(nil); s.app.show(i)
        }
        m.onDiscard = { [weak self, weak t] in if let s = self, let t = t { s.discardOne(t) } }
        return m
    }

    // MARK: group and process rows: what a click on them does

    /// The Bun engine group: the Connections popover holds the engine's start, stop and restart.
    func showEngineDetails() {
        performClose(nil)
        app.toggleConnections()
    }
    /// The Terminal group and its process rows: the terminal pane, shown and brought forward.
    func showTerminalPane() {
        performClose(nil)
        if !app.visibleTerminal { app.setPane(.terminal, on: true) } else if !app.term.shown { app.term.show() }
    }

    // MARK: actions
    private func discardOne(_ t: Tab) {
        if t.pinned {
            let a = NSAlert(); a.messageText = L("dlg.discard_title"); a.informativeText = L("dlg.discard_body", ["title": t.title])
            a.addButton(withTitle: L("dlg.discard")); a.addButton(withTitle: L("dlg.cancel"))
            if a.runModal() != .alertFirstButtonReturn { return }
        }
        let before = webTotal
        if app.discard(t) {
            freedBefore = before; freedTicks = 0
            ToastCenter.show(ToastSpec(body: L("toast.discarded", ["title": t.title]), id: "discard"))
            structKey = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in if self?.isShown == true { self?.refresh() } }
        } else {
            ToastCenter.show(ToastSpec(body: L("toast.discard_fail"), id: "discard"))
        }
    }
    private func discardIdle() {
        let before = webTotal
        let n = app.discardIdle()
        ToastCenter.show(ToastSpec(body: n == 0 ? L("toast.idle_none") : L("toast.idle_done", ["n": n]), id: "discard"))
        if n > 0 { freedBefore = before; freedTicks = 0; structKey = ""; DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in if self?.isShown == true { self?.refresh() } } }
    }
    private func scanDisk() {
        diskLine.stringValue = L("pop.scanning")
        let fm = FileManager.default, home = NSHomeDirectory()
        let dirs: [(String, String)] = [("Application Support", home + "/Library/Application Support/browser"), ("caches", home + "/Library/Caches/si.flisk.browser"), ("WebKit data", home + "/Library/WebKit/si.flisk.browser")]
        DispatchQueue.global(qos: .utility).async {
            var parts: [String] = []
            for (n, p) in dirs {
                var total: UInt64 = 0
                if let en = fm.enumerator(at: URL(fileURLWithPath: p), includingPropertiesForKeys: [.totalFileAllocatedSizeKey], options: []) {
                    for case let u as URL in en { total += UInt64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0) }
                }
                if total > 0 { parts.append(L("res.disk_part", ["size": fmtBytes(total), "where": n])) }
            }
            DispatchQueue.main.async { self.diskLine.stringValue = parts.isEmpty ? L("res.nothing") : parts.joined(separator: ", ") }
        }
    }
    /// Disk and memory caches only. Cookies, local storage and logins are never touched.
    private func clearCaches() {
        let types: Set<String> = [WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache]
        app.config.websiteDataStore.removeData(ofTypes: types, modifiedSince: .distantPast) {
            ToastCenter.show(ToastSpec(body: L("toast.caches"), id: "caches"))
            self.diskLine.stringValue = L("res.caches_done")
        }
    }
}

