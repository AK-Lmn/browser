import Cocoa
import WebKit

// Measured alignment checks for the overlays: find bar, toasts, sheets and alerts, command palette, greeter and tips,
// language picker, profile and space menus, terminal pane and device preview frame.
//
// Each check opens its surface the way the existing checks do, measures the views on screen with
// view.convert(bounds, to: nil), then closes it again. A check with no view geometry to measure reports SKIP, not PASS:
// native NSMenu rows (AppKit draws them, they have no frames), the rename prompt (a blocking dialog), and terminal
// output lines (drawn inside the web view, not AppKit views).
//
// Wire-up: seedAlign_overlays(app) must be called from seedChecks(app) after `checks = []`, next to seedAlign(app).
extension SelfTest {
    static func seedAlign_overlays(_ app: App) {

        // MARK: find bar

        register("align-overlays-find-bar-row-centre") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to open the find bar in")) }
            app.tab.find.open(in: root)
            ovlAfter(0.4) {
                let bar = app.tab.find
                let stack = bar.subviews.compactMap { $0 as? NSStackView }.first
                let visible = (stack?.arrangedSubviews ?? []).filter { !$0.isHidden }
                let row = ovlRow("find bar", ovlItems(visible), need: 3)
                let fit = ovlTree(bar).compactMap { ovlOverflow($0) }
                bar.hide()
                done(ovlVerdict(row, fit))
            }
        }

        // MARK: toasts

        register("align-overlays-toast-fits-inside-window") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to show a toast in")) }
            ToastCenter.show(ToastSpec(title: "SelfTest", body: "Alignment check toast body text", actionTitle: "Undo", action: {},
                                       sticky: true, id: "selftest-align"))
            ovlAfter(0.6) {
                let toasts = allViews(app).compactMap { $0 as? ToastView }
                let box = ovlFrame(root) ?? .zero
                var bad: [String] = []
                if toasts.isEmpty { bad.append("no toast on screen") }
                for t in toasts {
                    guard let tr = ovlFrame(t) else { continue }
                    if !box.insetBy(dx: -1, dy: -1).contains(tr) {
                        bad.append("toast \(ovlF1(tr.minX))-\(ovlF1(tr.maxX)) pt outside the window content")
                    }
                    for d in ovlTree(t) where !ovlInside(d, tr) { bad.append("\(ovlName(d)) clipped by its toast") }
                    bad += ovlTree(t).compactMap { ovlOverflow($0) }
                }
                ToastCenter.dismiss(id: "selftest-align")
                done(bad.isEmpty ? .pass("\(toasts.count) toast: text fits and nothing is clipped")
                                 : .fail(bad.joined(separator: "; ")))
            }
        }

        // MARK: sheets and alerts

        register("align-overlays-delete-sheet-buttons-centre") { app, done in
            // a throwaway space, as space-delete-asks-first does: the sheet is cancelled, so nothing is removed
            let extra = Space(name: "SelfTest align", colorName: "brown")
            app.spaces.append(extra)
            app.deleteSpace()
            ovlAfter(0.8) {
                let sheet = app.window.attachedSheet
                var verdict: Outcome = .fail("no delete confirmation sheet opened")
                if let s = sheet, let sv = s.contentView {
                    let buttons = ovlTree(sv).compactMap { $0 as? NSButton }
                    let row = ovlRow("delete sheet buttons", ovlItems(buttons), need: 2)
                    let fit = ovlTree(sv).compactMap { ovlOverflow($0) }
                    verdict = ovlVerdict(row, fit)
                }
                if let s = sheet { app.window.endSheet(s, returnCode: .alertSecondButtonReturn) }
                ovlAfter(0.5) {
                    app.spaces.removeAll { $0 === extra }
                    app.reloadSidebar()
                    done(verdict)
                }
            }
        }

        register("align-overlays-agent-chooser-text-fits") { app, done in
            app.showAgentSettings()
            ovlAfter(0.6) {
                guard let c = AgentChooser.current else { return done(.fail("no agent chooser after the Agent settings action")) }
                let texts = ovlTree(c).filter { $0 is NSTextField }
                let fit = texts.compactMap { ovlOverflow($0) }
                c.dismiss()
                done(fit.isEmpty ? .pass("\(texts.count) chooser text fields fit their frames")
                                 : .fail("text does not fit: " + fit.joined(separator: "; ")))
            }
        }

        register("align-overlays-rename-prompt-geometry") { _, done in
            done(.skip("the rename prompt is a blocking dialog; there is no view to measure without opening it"))
        }

        // MARK: command palette

        register("align-overlays-palette-rows-equal") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to open the palette in")) }
            app.palette.present(in: root, focus: app.window)
            ovlAfter(0.5) {
                let p = app.palette
                var head: [NSView] = [p.field]
                head += p.panel.subviews.filter { $0 is Keycap }
                let headRow = ovlRow("palette header", ovlItems(head), need: 2)
                let rows = allViews(app).compactMap { $0 as? PaletteRow }.filter { ovlFrame($0) != nil }
                var bad: [String] = []
                if rows.count < 2 { bad.append("\(rows.count) palette rows on screen, need 2") }
                if let f0 = rows.first.flatMap({ ovlFrame($0) }) {
                    for (i, r) in rows.enumerated() {
                        guard let f = ovlFrame(r) else { continue }
                        if abs(f.height - f0.height) > 1 { bad.append("row \(i) height \(ovlF1(f.height)) pt, row 0 \(ovlF1(f0.height)) pt") }
                        if abs(f.minX - f0.minX) > 1 { bad.append("row \(i) leading edge \(ovlF1(f.minX)) pt, row 0 \(ovlF1(f0.minX)) pt") }
                        if abs(f.width - f0.width) > 1 { bad.append("row \(i) width \(ovlF1(f.width)) pt, row 0 \(ovlF1(f0.width)) pt") }
                    }
                }
                let fit = ovlTree(p).compactMap { ovlOverflow($0) }
                p.close()
                done(ovlVerdict(headRow, bad + fit))
            }
        }

        // MARK: greeter, language picker and tips

        register("align-overlays-language-picker-rows-equal") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to show the language picker in")) }
            LanguagePicker.current?.dismiss(animated: false)
            LanguagePicker.show(in: root, app: app)
            ovlAfter(0.6) {
                let cells = ovlTree(root).compactMap { $0 as? LangCell }.filter { ovlFrame($0) != nil }
                let fit = LanguagePicker.current.map { ovlTree($0).compactMap { ovlOverflow($0) } } ?? []
                var bad: [String] = []
                if cells.count < 2 { bad.append("\(cells.count) language cells on screen, need 2") }
                let heights = cells.compactMap { ovlFrame($0)?.height }
                if let h0 = heights.first {
                    for (i, h) in heights.enumerated() where abs(h - h0) > 1 {
                        bad.append("cell \(i) height \(ovlF1(h)) pt, cell 0 \(ovlF1(h0)) pt")
                    }
                }
                let pads = cells.enumerated().compactMap { i, c in ovlPadding(c).map { (i, $0.0, $0.1) } }
                if let p0 = pads.first {
                    for (i, l, r) in pads where abs(l - p0.1) > 1 || abs(r - p0.2) > 1 {
                        bad.append("cell \(i) padding L \(ovlF1(l)) R \(ovlF1(r)) pt, cell 0 L \(ovlF1(p0.1)) R \(ovlF1(p0.2)) pt")
                    }
                }
                LanguagePicker.current?.dismiss(animated: false)
                let row: Outcome = bad.isEmpty ? .pass("\(cells.count) language cells: equal heights and paddings")
                                               : .fail(bad.joined(separator: "; "))
                done(ovlVerdict(row, fit))
            }
        }

        register("align-overlays-tips-text-fits") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to show the tips in")) }
            TipModal.current?.dismiss(animated: false)
            TipModal.show(in: root)
            ovlAfter(0.6) {
                guard let t = TipModal.current else { return done(.fail("tips sheet did not open")) }
                let texts = ovlTree(t).filter { $0 is NSTextField }
                let fit = texts.compactMap { ovlOverflow($0) }
                t.dismiss(animated: false)
                if texts.isEmpty { return done(.fail("tips sheet shows no text")) }
                done(fit.isEmpty ? .pass("\(texts.count) tip text fields fit their frames")
                                 : .fail("text does not fit: " + fit.joined(separator: "; ")))
            }
        }

        register("align-overlays-hairlines-full-width-whole-pixel") { app, done in
            guard let root = app.window.contentView else { return done(.fail("no window content to open the overlays in")) }
            let scale = app.window.backingScaleFactor
            app.palette.present(in: root, focus: app.window)
            ovlAfter(0.5) {
                let (nPalette, badPalette) = ovlHairlines(app.palette, scale: scale)
                app.palette.close()
                TipModal.current?.dismiss(animated: false)
                TipModal.show(in: root)
                ovlAfter(0.6) {
                    var n = nPalette
                    var bad = badPalette
                    if let t = TipModal.current {
                        let (nTips, badTips) = ovlHairlines(t, scale: scale)
                        n += nTips
                        bad += badTips
                    } else {
                        bad.append("tips sheet did not open")
                    }
                    TipModal.current?.dismiss(animated: false)
                    if n == 0 { return done(.fail("no hairline separator found in the palette or the tips")) }
                    done(bad.isEmpty ? .pass("\(n) hairlines span their full width and sit on whole pixels")
                                     : .fail(bad.joined(separator: "; ")))
                }
            }
        }

        // MARK: terminal pane

        register("align-overlays-terminal-header-row-centre") { app, done in
            let initial = app.visibleTerminal
            if !initial { app.setPane(.terminal, on: true) }
            ovlAfter(0.8) {
                let pane = app.term
                var verdict: Outcome = .fail("terminal pane not on screen after the Terminal pane was shown")
                if let pf = ovlFrame(pane), let w = pane.window {
                    let top = w.frame.height - pf.maxY   // the pane's top edge, measured from the window's top
                    let chrome = ovlChrome(pane)   // AppKit views only: the web view's contents are not views
                    let header = chrome.filter { v in
                        let isControl = v is NSButton || ((v as? NSTextField).map { !$0.stringValue.isEmpty } ?? false)
                        return isControl && ovlInBand(v, top: top, height: 36)
                    }
                    let row = ovlRow("terminal header", ovlItems(header), need: 2)
                    let fit = chrome.compactMap { ovlOverflow($0) }
                    verdict = ovlVerdict(row, fit)
                }
                if !initial { app.setPane(.terminal, on: false) }
                done(verdict)
            }
        }

        register("align-overlays-terminal-output-lines-geometry") { _, done in
            done(.skip("terminal output lines are drawn inside the web view, not AppKit views; no frames to measure"))
        }

        // MARK: menus

        register("align-overlays-profile-space-menus-geometry") { _, done in
            done(.skip("profile and space menus are NSMenu: AppKit draws the rows and they have no frames to measure"))
        }

        // MARK: device preview frame

        register("align-overlays-device-bar-row-centre") { app, done in
            let wasOn = app.tab.device.on
            if !wasOn { app.toggleDevice() }
            ovlAfter(0.8) {
                var verdict: Outcome = .fail("device preview not on screen after Device mode was turned on")
                if let s = app.deviceStage {
                    let bar: [NSView] = [s.picker, s.wField, s.hField, s.times, s.rotate, s.ua, s.sim, s.close, s.zoom]
                    let row = ovlRow("device bar", ovlItems(bar), need: 6)
                    let box = ovlFrame(s) ?? .zero
                    let frame: [NSView] = [s.host, s.frameOutline]
                    let outside = frame.filter { !ovlInside($0, box) }.map { "\(ovlName($0)) outside the device stage" }
                    let fit = ovlTree(s).compactMap { ovlOverflow($0) }
                    verdict = ovlVerdict(row, outside + fit)
                }
                if app.tab.device.on != wasOn { app.toggleDevice() }
                done(verdict)
            }
        }
    }

    // MARK: helpers (file-private to this check set)

    private static func ovlAfter(_ seconds: Double, _ body: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: body)
    }

    /// Visible subviews, depth first, not descending into a web view.
    private static func ovlChrome(_ v: NSView) -> [NSView] {
        v.subviews.filter { !$0.isHidden }.flatMap { (s: NSView) -> [NSView] in
            s is WKWebView ? [] : [s] + ovlChrome(s)
        }
    }

    /// Every visible descendant, depth first.
    private static func ovlTree(_ v: NSView) -> [NSView] {
        v.subviews.filter { !$0.isHidden }.flatMap { (s: NSView) -> [NSView] in [s] + ovlTree(s) }
    }

    /// The view's frame in window coordinates, or nil when it is not on screen.
    private static func ovlFrame(_ v: NSView) -> NSRect? {
        guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v.convert(v.bounds, to: nil)
    }

    private static func ovlName(_ v: NSView) -> String {
        if let t = v as? NSTextField, !t.stringValue.isEmpty { return "\"\(t.stringValue.prefix(24))\"" }
        if let b = v as? NSButton, !b.title.isEmpty { return "button \"\(b.title)\"" }
        return v.accessibilityLabel() ?? String(describing: type(of: v))
    }

    private static func ovlItems<T: NSView>(_ views: [T]) -> [(String, NSView)] {
        views.map { (ovlName($0), $0 as NSView) }
    }

    private static func ovlF1(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }

    /// A row passes when every item's vertical centre (measured from the window's top) is within 1 pt of the median.
    private static func ovlRow(_ what: String, _ items: [(String, NSView)], need: Int) -> Outcome {
        let c: [(String, CGFloat)] = items.compactMap { n, v in centreFromTop(v).map { (n, $0) } }
        guard c.count >= need else { return .fail("\(what): \(c.count) controls on screen, need \(need)") }
        let sorted = c.map { $0.1 }.sorted()
        let ref = sorted[sorted.count / 2]
        let off = c.filter { abs($0.1 - ref) > 1 }
        if off.isEmpty { return .pass("\(what): \(c.count) controls on one centre line (\(ovlF1(ref)) pt)") }
        return .fail("\(what): off the line (\(ovlF1(ref)) pt): " + off.map { "\($0.0) \(ovlF1($0.1)) pt" }.joined(separator: ", "))
    }

    /// A text field whose text does not fit: a single line wider than the field, or a wrapped block taller than it.
    private static func ovlOverflow(_ v: NSView) -> String? {
        guard let tf = v as? NSTextField, tf.window != nil, !tf.isHiddenOrHasHiddenAncestor else { return nil }
        let text = tf.attributedStringValue
        guard text.length > 0 else { return nil }
        let w = tf.bounds.width, h = tf.bounds.height
        if tf.cell?.wraps == true {
            let need = text.boundingRect(with: NSSize(width: w, height: .greatestFiniteMagnitude),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading]).height
            return need > h + 1 ? "\(ovlName(tf)) needs \(ovlF1(need)) pt of height, frame \(ovlF1(h)) pt" : nil
        }
        let need = text.size().width
        return need > w + 1 ? "\(ovlName(tf)) text \(ovlF1(need)) pt wide, frame \(ovlF1(w)) pt" : nil
    }

    /// True when `v` lies inside `box` (1 pt tolerance for rounding).
    private static func ovlInside(_ v: NSView, _ box: NSRect) -> Bool {
        guard let r = ovlFrame(v) else { return false }
        return box.insetBy(dx: -1, dy: -1).contains(r)
    }

    /// True when the view's centre is inside the band of `height` pt below the top edge at `top`.
    private static func ovlInBand(_ v: NSView, top: CGFloat, height: CGFloat) -> Bool {
        guard let c = centreFromTop(v) else { return false }
        return c >= top && c - top <= height
    }

    /// Merges a row verdict with extra offenders: any offender fails the check and every one is listed.
    private static func ovlVerdict(_ row: Outcome, _ extra: [String]) -> Outcome {
        switch row {
        case .fail(let m):
            return .fail(extra.isEmpty ? m : m + "; " + extra.joined(separator: "; "))
        case .skip:
            return row
        case .pass:
            return extra.isEmpty ? row : .fail(extra.joined(separator: "; "))
        }
    }

    /// Leading and trailing padding of a cell: from its edges to the outermost text field's edges.
    private static func ovlPadding(_ cell: NSView) -> (CGFloat, CGFloat)? {
        guard let c = ovlFrame(cell) else { return nil }
        let texts = ovlTree(cell).compactMap { $0 as? NSTextField }.compactMap { ovlFrame($0) }
        guard let minX = texts.map({ $0.minX }).min(), let maxX = texts.map({ $0.maxX }).max() else { return nil }
        return (minX - c.minX, c.maxX - maxX)
    }

    /// Horizontal hairlines (1 pt or less thick) under `root`. Each must span its parent's full width and sit on a whole
    /// device pixel. Returns how many were measured and one message per offender.
    private static func ovlHairlines(_ root: NSView, scale: CGFloat) -> (Int, [String]) {
        var n = 0
        var bad: [String] = []
        for d in ovlTree(root) {
            guard let r = ovlFrame(d), let p = d.superview, let pr = ovlFrame(p) else { continue }
            guard r.height > 0, r.height <= 1, r.width >= 8 else { continue }
            n += 1
            let spans = abs(r.minX - pr.minX) <= 1 && abs(r.maxX - pr.maxX) <= 1
            let px = r.minY * scale
            let whole = abs(px - px.rounded()) <= 0.01
            if !spans || !whole {
                bad.append("\(ovlName(d)) spans \(ovlF1(r.minX))-\(ovlF1(r.maxX)) pt of \(ovlF1(pr.minX))-\(ovlF1(pr.maxX)) pt, at \(String(format: "%.2f", Double(px))) device px")
            }
        }
        return (n, bad)
    }
}
