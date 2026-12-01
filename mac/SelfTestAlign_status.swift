import Cocoa

// Measured alignment checks for the bottom status bar (StatusBar in Chrome.swift): the stat pills and their dots and
// separators, the left and right groups, the status chips, the usage chip and the hairline on top. Every number is read on
// screen with view.convert(bounds, to: nil), never from constraints. A check that needs a shown bar switches to layout A
// (the one that has a status bar), as the press-status checks do, and skips when the bar still is not on screen.
//
//   align-status-row-shares-centre          every visible item of the bar sits on one centre line (1 pt)
//   align-status-label-value-baselines      a stat pill's name and value text share a baseline (1 pt); skips with no pair
//   align-status-hairline-full-width        the top hairline spans the bar, sits on its top edge, on whole pixels
//   align-status-separators-whole-pixels    the vertical separators sit on whole pixels, inside the bar, one height
//   align-status-chips-equal-height-padding chips and refresh share one height; icon/text padding is equal across chips
//   align-status-bar-edge-insets            the left group starts 14 pt and the right group ends 12 pt from the bar edges
//   align-status-text-not-clipped           every visible status-bar text fits its frame
//   align-status-usage-popover-under-chip   the usage popover opens over the usage chip's centre, then closes
//
// Ids are unique across seedChecks(); this file only adds the seedAlign_status(_:) call's checks.

extension SelfTest {

    // MARK: helpers (file-private: only these checks use them)

    /// Layout A has the status bar. Switch to it when the bar is hidden, lay out, and report whether the bar is on screen.
    fileprivate static func sbReady(_ app: App) -> Bool {
        if app.statusBar.isHidden { app.switchLayout(.A) }
        app.statusBar.window?.contentView?.layoutSubtreeIfNeeded()
        return app.statusBar.window != nil && !app.statusBar.isHiddenOrHasHiddenAncestor
    }

    /// A view's bounds in window coordinates, or nil when it is not on screen.
    fileprivate static func sbRect(_ v: NSView) -> NSRect? {
        guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v.convert(v.bounds, to: nil)
    }

    /// Distance of a window-space y from the top edge of the window that holds `v`.
    fileprivate static func sbFromTop(_ y: CGFloat, in v: NSView) -> CGFloat {
        (v.window?.frame.height ?? 0) - y
    }

    /// Every visible view under the status bar (the bar itself excluded), depth first.
    fileprivate static func sbTree(_ app: App) -> [NSView] {
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        return walk(app.statusBar).dropFirst().filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
    }

    /// The items that make up the bar's row: icons, shown text, dots and separators. Containers (stacks, chips, buttons),
    /// the hairline and a chip's badge (it sits on the icon's corner on purpose) are not part of the row.
    fileprivate static func sbRowItems(_ app: App) -> [NSView] {
        sbTree(app).filter { v in
            if v is NSStackView || v is Pressable || v is StatusBar { return false }
            if let s = v as? Surface {
                if s.passthrough || v.superview is StatusChip { return false }
                return s.fill != nil || s.stroke != nil
            }
            if let t = v as? NSTextField { return !t.stringValue.isEmpty }
            return v is NSImageView
        }
    }

    /// A short name for a row item, for the fail message.
    fileprivate static func sbName(_ v: NSView) -> String {
        if let t = v as? NSTextField { return "text '\(t.stringValue)'" }
        if v is NSImageView { return "icon" }
        return "dot/separator \(Int(v.frame.width))x\(Int(v.frame.height))"
    }

    /// The baseline of a view's last line, as a distance from the window's top edge.
    fileprivate static func sbBaselineFromTop(_ v: NSView) -> CGFloat? {
        guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        let off = v.lastBaselineOffsetFromBottom
        let y = v.isFlipped ? v.bounds.maxY - off : v.bounds.minY + off
        return sbFromTop(v.convert(NSPoint(x: v.bounds.midX, y: y), to: nil).y, in: v)
    }

    /// The visible content of a chip: its icon, its dot and its shown text (not the badge, which is a direct child Surface).
    fileprivate static func sbChipContent(_ c: NSView) -> [NSView] {
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        return walk(c).dropFirst().filter { v in
            guard v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return false }
            if let t = v as? NSTextField { return !t.stringValue.isEmpty }
            return v is NSImageView || (v is Surface && v.superview is NSStackView)
        }
    }

    /// Whether a window-space value lies on a whole device pixel at scale `s`.
    fileprivate static func sbOnPixel(_ v: CGFloat, _ s: CGFloat) -> Bool {
        let p = v * s
        return abs(p - p.rounded()) < 0.01
    }

    /// The median of the values, and the items more than 1 pt away from it.
    fileprivate static func sbOutliers(_ xs: [(String, CGFloat)]) -> (CGFloat, [(String, CGFloat)]) {
        guard !xs.isEmpty else { return (0, []) }
        let sorted = xs.map { $0.1 }.sorted()
        let mid = sorted[sorted.count / 2]
        return (mid, xs.filter { abs($0.1 - mid) > 1 })
    }

    // MARK: checks

    static func seedAlign_status(_ app: App) {

        register("align-status-row-shares-centre") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            let items: [(String, CGFloat)] = sbRowItems(app).compactMap { v in
                guard let r = sbRect(v) else { return nil }
                return (sbName(v), sbFromTop(r.midY, in: v))
            }
            guard items.count > 1 else { return done(.fail("status bar shows \(items.count) row items")) }
            let (mid, off) = sbOutliers(items)
            done(off.isEmpty ? .pass("\(items.count) status-bar items on one centre line (\(mid) pt from the top)")
                             : .fail("off the centre line \(mid) pt: " + off.map { "\($0.0) \($0.1)" }.joined(separator: ", ")))
        }

        register("align-status-label-value-baselines") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            var pairs: [(String, CGFloat, CGFloat)] = []
            for pill in sbTree(app).compactMap({ $0 as? StatPill }) {
                // a pill built without a title never adds its name label, so it has no pair to compare
                guard pill.name.window != nil, !pill.name.isHiddenOrHasHiddenAncestor, !pill.name.stringValue.isEmpty,
                      let a = sbBaselineFromTop(pill.name), let b = sbBaselineFromTop(pill.value) else { continue }
                pairs.append((pill.name.stringValue, a, b))
            }
            guard !pairs.isEmpty else { return done(.skip("no label and value pair is shown in the status bar")) }
            let off = pairs.filter { abs($0.1 - $0.2) > 1 }
            done(off.isEmpty ? .pass("\(pairs.count) label/value pairs share a baseline")
                             : .fail("baselines apart: " + off.map { "'\($0.0)' label \($0.1) pt, value \($0.2) pt" }.joined(separator: "; ")))
        }

        register("align-status-hairline-full-width") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            let bar = app.statusBar
            guard let w = bar.window, let br = sbRect(bar) else { return done(.fail("status bar not on screen")) }
            guard let line = sbTree(app).first(where: { ($0 as? Surface)?.passthrough == true && $0.frame.height <= 2 }),
                  let lr = sbRect(line) else { return done(.fail("no hairline on top of the status bar")) }
            let s = w.backingScaleFactor
            var bad: [String] = []
            if abs(lr.minX - br.minX) > 1 || abs(lr.maxX - br.maxX) > 1 {
                bad.append("spans \(lr.minX)–\(lr.maxX) pt, bar is \(br.minX)–\(br.maxX) pt")
            }
            let lineTop = sbFromTop(lr.maxY, in: line), barTop = sbFromTop(br.maxY, in: bar)
            if abs(lineTop - barTop) > 1 { bad.append("top edge \(lineTop) pt from the window top, bar top \(barTop) pt") }
            if ![lr.minX, lr.maxX, lr.minY, lr.maxY].allSatisfy({ sbOnPixel($0, s) }) {
                bad.append("not on whole pixels at \(s)x: x \(lr.minX)–\(lr.maxX), y \(lr.minY)–\(lr.maxY)")
            }
            done(bad.isEmpty ? .pass("hairline spans the bar (\(lr.width) pt) on its top edge, whole pixels at \(s)x")
                             : .fail("hairline " + bad.joined(separator: "; ")))
        }

        register("align-status-separators-whole-pixels") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            let bar = app.statusBar
            guard let w = bar.window, let br = sbRect(bar) else { return done(.fail("status bar not on screen")) }
            // vertical separators: 1 pt wide Surfaces with a fill; the top hairline is passthrough and excluded
            let seps: [(String, NSRect)] = sbTree(app).compactMap { v in
                guard let s = v as? Surface, !s.passthrough, s.fill != nil, let r = sbRect(v),
                      abs(r.width - 1) < 0.01, r.height > 2 else { return nil }
                return ("separator at x \(r.minX)", r)
            }
            guard !seps.isEmpty else { return done(.skip("no separator shown in the status bar")) }
            let s = w.backingScaleFactor
            var bad: [String] = []
            let (mid, off) = sbOutliers(seps.map { ($0.0, $0.1.height) })
            if !off.isEmpty {
                bad.append("separators not \(mid) pt tall: " + off.map { "\($0.0) is \($0.1) pt" }.joined(separator: ", "))
            }
            for (name, r) in seps {
                if !sbOnPixel(r.minX, s) || !sbOnPixel(r.maxX, s) { bad.append("\(name) is off a whole pixel") }
                if r.minY < br.minY - 0.5 || r.maxY > br.maxY + 0.5 { bad.append("\(name) leaves the bar") }
            }
            done(bad.isEmpty ? .pass("\(seps.count) separators on whole pixels, \(mid) pt tall, inside the bar")
                             : .fail(bad.joined(separator: "; ")))
        }

        register("align-status-chips-equal-height-padding") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            let chips = app.statusChipList.map { $0.1 }.filter { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor }
            guard chips.count > 1 else { return done(.fail("status bar shows \(chips.count) chips")) }
            var heights: [(String, CGFloat)] = [], lefts: [(String, CGFloat)] = [], rights: [(String, CGFloat)] = []
            for c in chips {
                guard let cr = sbRect(c) else { continue }
                heights.append((c.base, cr.height))
                let parts = sbChipContent(c).compactMap { sbRect($0) }
                guard let l = parts.map({ $0.minX }).min(), let r = parts.map({ $0.maxX }).max() else { continue }
                lefts.append((c.base, l - cr.minX))
                rights.append((c.base, cr.maxX - r))
            }
            if let rr = sbRect(app.statusBar.refresh) { heights.append(("refresh", rr.height)) }
            var bad: [String] = []
            for (name, xs) in [("height", heights), ("left padding", lefts), ("right padding", rights)] {
                let (mid, off) = sbOutliers(xs)
                if !off.isEmpty {
                    bad.append("\(name) not \(mid) pt: " + off.map { "\($0.0) \($0.1)" }.joined(separator: ", "))
                }
            }
            done(bad.isEmpty ? .pass("\(chips.count) chips and refresh share one height (\(heights.first?.1 ?? 0) pt) with equal padding")
                             : .fail(bad.joined(separator: "; ")))
        }

        register("align-status-bar-edge-insets") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            guard let bar = sbRect(app.statusBar), let left = sbRect(app.statusBar.engine),
                  let right = sbRect(app.statusBar.refresh) else { return done(.fail("status bar edge items not on screen")) }
            let l = left.minX - bar.minX, r = bar.maxX - right.maxX
            let ok = abs(l - 14) <= 1 && abs(r - 12) <= 1
            done(ok ? .pass("left group \(l) pt from the bar's left edge, right group \(r) pt from its right edge")
                    : .fail("left group \(l) pt from the left edge (want 14), right group \(r) pt from the right edge (want 12)"))
        }

        register("align-status-text-not-clipped") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            let texts = sbTree(app).compactMap { $0 as? NSTextField }.filter { !$0.stringValue.isEmpty }
            guard !texts.isEmpty else { return done(.skip("no status-bar text is shown")) }
            let bad = texts.filter { $0.fittingSize.width > $0.frame.width + 1 || $0.fittingSize.height > $0.frame.height + 1 }
            done(bad.isEmpty ? .pass("\(texts.count) status-bar texts fit their frames")
                             : .fail("clipped: " + bad.map { "'\($0.stringValue)' needs \(Int($0.fittingSize.width)) pt, frame \(Int($0.frame.width)) pt" }.joined(separator: "; ")))
        }

        register("align-status-usage-popover-under-chip") { app, done in
            guard sbReady(app) else { return done(.skip("status bar not on screen in this layout")) }
            guard let chip = app.statusBar.chips["usage"], let cr = sbRect(chip), let cw = chip.window else {
                return done(.fail("usage chip not on screen"))
            }
            app.toggleUsage()
            expect(within: 2, { app.usagePop.isShown }, pass: "usage popover opened", fail: "usage chip opened no popover") { o in
                guard case .pass = o else { return done(o) }
                let popWindow = app.usagePop.contentViewController?.view.window
                let chipScreen = cw.convertToScreen(cr)
                app.usagePop.performClose(nil)
                guard let p = popWindow?.frame else { return done(.fail("usage popover has no window")) }
                let x = chipScreen.midX
                done(x >= p.minX && x <= p.maxX
                     ? .pass("usage popover spans the chip centre at x \(Int(x)) pt (popover \(Int(p.minX))–\(Int(p.maxX)) pt)")
                     : .fail("usage chip centre x \(Int(x)) pt is outside the popover \(Int(p.minX))–\(Int(p.maxX)) pt"))
            }
        }
    }
}
