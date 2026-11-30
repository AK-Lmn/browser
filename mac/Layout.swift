import Cocoa

// Layouts A to G: which panes (browser, terminal, side chat) are visible and where.
// The browser pane is always in the view tree, so switching layouts never tears down a tab.
// Terminal and chat are created lazily and kept alive when hidden. Everything here is local UI;
// only the side chat (once opened) talks to the network.

enum Pane: String { case browser, terminal, chat }
enum Side { case left, right, bottom }

enum LayoutID: String, CaseIterable {
    case A, B, C, D, E, F, G
    var spec: LayoutSpec {
        switch self {
        case .A: return LayoutSpec(id: self, title: L("layout.A.title"), blurb: L("layout.A.blurb"), term: nil, chat: nil, sidebar: true)
        case .B: return LayoutSpec(id: self, title: L("layout.B.title"), blurb: L("layout.B.blurb"), term: .bottom, chat: nil, sidebar: true)
        case .C: return LayoutSpec(id: self, title: L("layout.C.title"), blurb: L("layout.C.blurb"), term: nil, chat: .right, sidebar: true)
        case .D: return LayoutSpec(id: self, title: L("layout.D.title"), blurb: L("layout.D.blurb"), term: .bottom, chat: .right, sidebar: true)
        case .E: return LayoutSpec(id: self, title: L("layout.E.title"), blurb: L("layout.E.blurb"), term: .left, chat: nil, sidebar: true)
        case .F: return LayoutSpec(id: self, title: L("layout.F.title"), blurb: L("layout.F.blurb"), term: nil, chat: .left, sidebar: true)
        case .G: return LayoutSpec(id: self, title: L("layout.G.title"), blurb: L("layout.G.blurb"), term: nil, chat: nil, sidebar: false)
        }
    }
    /// Closest named layout for a set of visible panes (used by the Tools menu and cmd+J / cmd+;).
    static func match(terminal: Bool, chat: Bool) -> LayoutID {
        switch (terminal, chat) { case (false, false): return .A; case (true, false): return .B; case (false, true): return .C; case (true, true): return .D }
    }
}

struct LayoutSpec {
    let id: LayoutID, title: String, blurb: String
    let term: Side?, chat: Side?, sidebar: Bool
    var hasTerminal: Bool { term != nil }
    var hasChat: Bool { chat != nil }
}

// MARK: App integration

extension App {
    static let layoutKey = "layout.id", chosenKey = "layout.chosen", showOnLaunchKey = "layout.showOnLaunch"
    static var storedLayout: LayoutID { LayoutID(rawValue: UserDefaults.standard.string(forKey: layoutKey) ?? "") ?? .A }
    var visibleTerminal: Bool { curLayout.spec.hasTerminal }
    var visibleChat: Bool { curLayout.spec.hasChat }

    func applyLayout(_ id: LayoutID) {
        guard let root = rootView else { return }
        let was = curLayout, spec = id.spec
        curLayout = id
        if ProcessInfo.processInfo.environment["BROWSER_DEMO"] == nil { UserDefaults.standard.set(id.rawValue, forKey: App.layoutKey) }   // demo launches never change the saved layout
        // sidebar + status bar: only the Focus layout hides them, and leaving Focus restores them
        if id == .G && was != .G { sidebarBeforeFocus = sideShown; if sideShown { toggleSidebar() } }
        else if id != .G && was == .G && sidebarBeforeFocus && !sideShown { toggleSidebar() }
        statusBar.isHidden = id == .G
        statusBar.hC.constant = id == .G ? 0 : Theme.statusH

        term.setDock(spec.term == .left ? .left : .bottom)
        chat.isHidden = !spec.hasChat
        NSLayoutConstraint.deactivate(layoutC)
        layoutC = buildConstraints(root, spec)
        NSLayoutConstraint.activate(layoutC)
        if spec.hasChat {
            chat.ensureLoaded()
            let avail = root.bounds.width - (sideShown ? SB.width : 0) - 10
            chat.sizeC.constant = spec.chat == .left ? max(300, (avail * 0.62).rounded()) : chat.width
        } else { chat.sizeC.constant = 0 }
        term.setVisible(spec.hasTerminal)
        root.layoutSubtreeIfNeeded()
        refreshChrome()
        // focus: the pane the layout is about
        if spec.chat == .left { chat.focus() }
        else if spec.term == .left { term.focus() }
        else if !spec.hasTerminal || !term.shown, tabs.indices.contains(cur) { window.makeFirstResponder(tab.web) }
    }

    private func buildConstraints(_ root: NSView, _ spec: LayoutSpec) -> [NSLayoutConstraint] {
        let top = toolbar.bottomAnchor, bottom = statusBar.topAnchor
        let R = root.trailingAnchor
        var c: [NSLayoutConstraint] = []
        func pri(_ x: NSLayoutConstraint, _ p: NSLayoutConstraint.Priority = .defaultHigh) -> NSLayoutConstraint { x.priority = p; return x }
        // chat
        c += [chat.topAnchor.constraint(equalTo: top), chat.bottomAnchor.constraint(equalTo: bottom, constant: -8)]
        switch spec.chat {
        case .left?: c.append(chat.leadingAnchor.constraint(equalTo: sideView.trailingAnchor))
        default: c.append(chat.trailingAnchor.constraint(equalTo: R, constant: -10))
        }
        // container edges
        let leftEdge: NSLayoutXAxisAnchor, rightEdge: NSLayoutXAxisAnchor
        if spec.chat == .left { leftEdge = chat.trailingAnchor; c.append(container.leadingAnchor.constraint(equalTo: leftEdge, constant: 8)) }
        else if spec.term == .left { c.append(container.leadingAnchor.constraint(equalTo: term.trailingAnchor)) }
        else { c.append(container.leadingAnchor.constraint(equalTo: sideView.trailingAnchor)) }
        if spec.chat == .right { rightEdge = chat.leadingAnchor; c.append(container.trailingAnchor.constraint(equalTo: rightEdge, constant: -8)) }
        else { c.append(container.trailingAnchor.constraint(equalTo: R, constant: -10)) }
        c.append(container.topAnchor.constraint(equalTo: top))
        c.append(container.widthAnchor.constraint(greaterThanOrEqualToConstant: 280))
        // terminal
        if spec.term == .left {
            c += [term.leadingAnchor.constraint(equalTo: sideView.trailingAnchor), term.topAnchor.constraint(equalTo: top),
                  term.bottomAnchor.constraint(equalTo: bottom, constant: -8), container.bottomAnchor.constraint(equalTo: bottom, constant: -8)]
        } else {
            c += [term.leadingAnchor.constraint(equalTo: container.leadingAnchor), term.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                  term.bottomAnchor.constraint(equalTo: bottom, constant: -8), container.bottomAnchor.constraint(equalTo: term.topAnchor)]
        }
        return c.map { $0 }
    }

    func setPane(_ p: Pane, on: Bool) {
        var t = visibleTerminal, ch = visibleChat
        switch p { case .terminal: t = on; case .chat: ch = on; case .browser: break }
        if p == .browser { return }
        applyLayout(LayoutID.match(terminal: t, chat: ch))
    }
    @objc func toggleTerminal() {
        if visibleTerminal && term.shown && !term.isFocused { term.focus(); return }
        setPane(.terminal, on: !visibleTerminal)
    }
    @objc func toggleChat() {
        if visibleChat, let w = chat.web, let r = window.firstResponder as? NSView, !r.isDescendant(of: w) { chat.focus(); return }
        setPane(.chat, on: !visibleChat)
    }
    @objc func focusBrowser() { if tabs.indices.contains(cur) { window.makeFirstResponder(tab.web) } }
    @objc func revealFiles() { NSWorkspace.shared.activateFileViewerSelecting([statsURL.deletingLastPathComponent()]) }

    @objc func showChooser() {
        guard let root = window.contentView else { return }
        if let t = TipModal.current { t.dismiss(animated: false) }
        LayoutChooser.show(in: root, app: self)
    }
    /// First launch: chooser first, then the cmd+K tip. Later launches: chooser only when the user asked for it.
    func showFirstRunUI(in root: NSView) {
        let d = UserDefaults.standard
        if !d.bool(forKey: "greeter.seen") && ProcessInfo.processInfo.environment["BROWSER_DEMO"] == nil && LanguagePicker.current == nil {
            LanguagePicker.show(in: root, app: self) { [weak self] in self?.showFirstRunUI(in: root) }   // greeter first, then the layout chooser and the tip
            return
        }
        if !d.bool(forKey: App.chosenKey) || d.bool(forKey: App.showOnLaunchKey) {
            if LayoutChooser.current == nil {
                LayoutChooser.show(in: root, app: self) { TipModal.showIfFirstRun(in: root) }
            }
        } else { TipModal.showIfFirstRun(in: root) }
    }
}

// MARK: chooser

final class LayoutThumb: NSView {
    var spec: LayoutSpec
    init(_ s: LayoutSpec) { spec = s; super.init(frame: .zero); translatesAutoresizingMaskIntoConstraints = false }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func draw(_ r: NSRect) {
        let frame = bounds
        func rr(_ rect: NSRect, _ rad: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(roundedRect: rect, xRadius: rad, yRadius: rad).fill() }
        rr(frame, 6, dyn(0xE9E9EE, 0x232323))
        var inner = frame.insetBy(dx: 5, dy: 5)
        if spec.sidebar {
            rr(NSRect(x: inner.minX, y: inner.minY, width: 14, height: inner.height), 3, dyn(0xC9C9D0, 0x3A3A3A))
            inner = NSRect(x: inner.minX + 17, y: inner.minY, width: inner.width - 17, height: inner.height)
        }
        let g: CGFloat = 3
        var main = inner
        var chatR: NSRect?, termR: NSRect?
        if let s = spec.chat {
            let w = s == .left ? inner.width * 0.58 : inner.width * 0.32
            if s == .left { chatR = NSRect(x: inner.minX, y: inner.minY, width: w, height: inner.height); main = NSRect(x: inner.minX + w + g, y: inner.minY, width: inner.width - w - g, height: inner.height) }
            else { chatR = NSRect(x: inner.maxX - w, y: inner.minY, width: w, height: inner.height); main = NSRect(x: inner.minX, y: inner.minY, width: inner.width - w - g, height: inner.height) }
        }
        if let s = spec.term {
            if s == .left { let w = main.width * 0.45; termR = NSRect(x: main.minX, y: main.minY, width: w, height: main.height); main = NSRect(x: main.minX + w + g, y: main.minY, width: main.width - w - g, height: main.height) }
            else { let h = main.height * 0.34; termR = NSRect(x: main.minX, y: main.maxY - h, width: main.width, height: h); main.size.height -= h + g }
        }
        rr(main, 4, dyn(0xFFFFFF, 0x4A4A4A))
        rr(NSRect(x: main.minX + 4, y: main.minY + 4, width: min(24, main.width - 8), height: 3), 1.5, Theme.text3)
        if let t = termR {
            rr(t, 4, NSColor(srgbRed: 0.08, green: 0.08, blue: 0.08, alpha: 1))
            ">_".draw(at: NSPoint(x: t.minX + 4, y: t.minY + 2), withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 7, weight: .bold), .foregroundColor: NSColor(srgbRed: 0.3, green: 0.85, blue: 0.5, alpha: 1)])
        }
        if let c = chatR {
            rr(c, 4, dyn(0xFFF1E3, 0x3B2E22))
            rr(NSRect(x: c.minX + 4, y: c.minY + 5, width: min(c.width - 8, 26), height: 6), 3, .systemOrange)
            rr(NSRect(x: c.maxX - 4 - min(c.width - 8, 20), y: c.minY + 14, width: min(c.width - 8, 20), height: 6), 3, NSColor.systemOrange.withAlphaComponent(0.45))
        }
    }
}

final class LayoutCard: Surface {
    let id: LayoutID
    var onPick: ((LayoutID) -> Void)?
    var onHover: ((LayoutID) -> Void)?
    var selected = false { didSet { fill = selected ? Theme.hoverStrong : nil; stroke = selected ? .controlAccentColor : Theme.cardBorder; strokeWidth = selected ? 2 : 1 } }
    private var tracking: NSTrackingArea?
    init(_ s: LayoutSpec) {
        id = s.id
        super.init()
        radius = 12; stroke = Theme.cardBorder
        let thumb = LayoutThumb(s)
        let badge = Keycap(s.id.rawValue, size: 13, h: 24)
        badge.translatesAutoresizingMaskIntoConstraints = false
        let t = label(s.title, size: 13, weight: .semibold); t.alignment = .center
        let b = label(s.blurb, size: 11, color: Theme.text2); b.alignment = .center
        [thumb, badge, t, b].forEach(addSubview)
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: topAnchor, constant: 12), thumb.centerXAnchor.constraint(equalTo: centerXAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 132), thumb.heightAnchor.constraint(equalToConstant: 80),
            badge.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 8), badge.centerXAnchor.constraint(equalTo: centerXAnchor),
            t.topAnchor.constraint(equalTo: badge.bottomAnchor, constant: 6), t.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            b.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 1), b.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6), b.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            widthAnchor.constraint(equalToConstant: 156), heightAnchor.constraint(equalToConstant: 170),
        ])
        setAccessibilityRole(.button); setAccessibilityLabel(L("layout.card_ax", ["id": s.id.rawValue, "title": s.title]))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(t); tracking = t
    }
    override func mouseEntered(with e: NSEvent) { onHover?(id) }
    override func mouseMoved(with e: NSEvent) { onHover?(id) }
    override func mouseDown(with e: NSEvent) { onPick?(id) }
    override var mouseDownCanMoveWindow: Bool { false }
}

final class LayoutChooser: Surface {
    static weak var current: LayoutChooser?
    private weak var app: App?
    private var cards: [LayoutCard] = []
    private var hi = 0
    private var onDone: (() -> Void)?
    private weak var cardView: NSView?
    private var firstRun = false

    static func show(in root: NSView, app: App, done: (() -> Void)? = nil) {
        guard current == nil else { return }
        let m = LayoutChooser(app: app); current = m; m.onDone = done
        root.addSubview(m)
        NSLayoutConstraint.activate([m.leadingAnchor.constraint(equalTo: root.leadingAnchor), m.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                                     m.topAnchor.constraint(equalTo: root.topAnchor), m.bottomAnchor.constraint(equalTo: root.bottomAnchor)])
        m.alphaValue = 0
        root.window?.makeFirstResponder(m)
        NSAnimationContext.runAnimationGroup { $0.duration = reduceMotion ? 0 : 0.15; m.animator().alphaValue = 1 }
    }
    override var acceptsFirstResponder: Bool { true }

    init(app: App) {
        self.app = app
        super.init()
        firstRun = !UserDefaults.standard.bool(forKey: App.chosenKey)
        fill = Theme.scrimLight
        let card = Surface(); card.drop = (0.5, 30, -10); card.radius = 16
        let body = Surface(); body.radius = 16; body.clips = true; body.fill = Theme.cardBG
        let ring = Surface(); ring.stroke = Theme.cardBorder; ring.radius = 16; ring.passthrough = true
        cardView = card
        addSubview(card); card.addSubview(body); card.addSubview(ring)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor), card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 760), card.heightAnchor.constraint(equalToConstant: 520),
        ])
        for v in [body, ring] { NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: card.leadingAnchor), v.trailingAnchor.constraint(equalTo: card.trailingAnchor),
                                                              v.topAnchor.constraint(equalTo: card.topAnchor), v.bottomAnchor.constraint(equalTo: card.bottomAnchor)]) }
        let h = label(L("layout.heading"), size: 22, weight: .semibold)
        let sub = label(L("layout.sub", ["keys": "\u{21E7}\u{2318}L"]), size: 13, color: Theme.text2)
        body.addSubview(h); body.addSubview(sub)
        NSLayoutConstraint.activate([
            h.topAnchor.constraint(equalTo: body.topAnchor, constant: 24), h.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 28),
            sub.topAnchor.constraint(equalTo: h.bottomAnchor, constant: 4), sub.leadingAnchor.constraint(equalTo: h.leadingAnchor),
        ])
        let all = LayoutID.allCases
        hi = all.firstIndex(of: app.curLayout) ?? 0
        let gx: CGFloat = 12, gy: CGFloat = 12
        for (i, id) in all.enumerated() {
            let c = LayoutCard(id.spec)
            c.onPick = { [weak self] id in self?.choose(id) }
            c.onHover = { [weak self] id in self?.setHi(all.firstIndex(of: id) ?? 0) }
            cards.append(c); body.addSubview(c)
            let col = i % 4, row = i / 4
            NSLayoutConstraint.activate([
                c.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 28 + CGFloat(col) * (156 + gx)),
                c.topAnchor.constraint(equalTo: body.topAnchor, constant: 88 + CGFloat(row) * (170 + gy)),
            ])
        }
        let check = NSButton(checkboxWithTitle: L("layout.every_launch"), target: self, action: #selector(toggleLaunch(_:)))
        check.state = UserDefaults.standard.bool(forKey: App.showOnLaunchKey) ? .on : .off
        check.translatesAutoresizingMaskIntoConstraints = false
        let foot = label(L("layout.foot"), size: 12, color: Theme.text3)
        body.addSubview(check); body.addSubview(foot)
        NSLayoutConstraint.activate([
            check.leadingAnchor.constraint(equalTo: body.leadingAnchor, constant: 28), check.bottomAnchor.constraint(equalTo: body.bottomAnchor, constant: -20),
            foot.trailingAnchor.constraint(equalTo: body.trailingAnchor, constant: -28), foot.centerYAnchor.constraint(equalTo: check.centerYAnchor),
        ])
        setHi(hi)
        setAccessibilityRole(.group); setAccessibilityLabel(L("layout.ax"))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func setHi(_ i: Int) { hi = max(0, min(cards.count - 1, i)); for (k, c) in cards.enumerated() { c.selected = k == hi } }
    @objc private func toggleLaunch(_ b: NSButton) {
        UserDefaults.standard.set(b.state == .on, forKey: App.showOnLaunchKey)
        window?.makeFirstResponder(self)
    }
    private func choose(_ id: LayoutID) {
        UserDefaults.standard.set(true, forKey: App.chosenKey)
        app?.applyLayout(id)
        dismiss()
    }
    override func keyDown(with e: NSEvent) {
        let all = LayoutID.allCases
        switch e.keyCode {
        case 53: // esc: keep what is there (A on the very first run)
            if firstRun { UserDefaults.standard.set(true, forKey: App.chosenKey); app?.applyLayout(app?.curLayout ?? .A) }
            dismiss(); return
        case 36, 76: choose(all[hi]); return
        case 123: setHi(hi - 1); return
        case 124: setHi(hi + 1); return
        case 125: setHi(hi + 4 < all.count ? hi + 4 : hi); return
        case 126: setHi(hi - 4 >= 0 ? hi - 4 : hi); return
        default: break
        }
        if let ch = e.charactersIgnoringModifiers?.lowercased(), ch.count == 1 {
            if let i = Array("abcdefg").firstIndex(of: Character(ch)) { choose(all[i]); return }
            if let n = Int(ch), n >= 1, n <= all.count { choose(all[n - 1]); return }
        }
        super.keyDown(with: e)
    }
    override func mouseDown(with e: NSEvent) {
        if let c = cardView, c.frame.contains(convert(e.locationInWindow, from: nil)) { return }
        if firstRun { UserDefaults.standard.set(true, forKey: App.chosenKey) }
        dismiss()
    }
    override var mouseDownCanMoveWindow: Bool { false }

    func dismiss() {
        LayoutChooser.current = nil
        let done = onDone; onDone = nil
        let end = { [weak self] in
            if let w = self?.window, let a = self?.app, w.firstResponder === self, a.tabs.indices.contains(a.cur) { w.makeFirstResponder(a.tab.web) }
            self?.removeFromSuperview(); done?()
        }
        if !reduceMotion { NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; self.animator().alphaValue = 0 }, completionHandler: end) } else { end() }
    }
}
