import Cocoa

// Measured alignment checks for the sidebar: tab rows (favicon, title, close), folder rows (chevron, icon, name),
// nav rows (icon, label or field), the New Tab | New Agent split row, the space header, the footer (library, plus,
// dots, chevron) and the pinned tiles. Every position is read from the view on screen, converted to the window or to
// the sidebar, never taken from the constraints that placed it. Same-line and same-edge tolerance is 1 pt, as in
// SelfTestAlign.swift.
//
// Wiring: seedChecks() in SelfTest.swift must call `seedAlign_sidebar(app)` after its own registrations, after the
// `checks = []` line. This file does not edit SelfTest.swift.
//
// No check opens a popover, sheet or menu, so nothing has to be closed. Each check scrolls the sidebar table to its
// top row and reads views; it changes no tab, folder, space or preference.
//
// A check skips (reported, not failed) when the sidebar is hidden or the row it measures is not on screen. Otherwise
// it fails with every offender and its measured values.

extension SelfTest {
    /// Same-line and same-edge tolerance, in points.
    fileprivate static var sbaTol: CGFloat { 1 }
    /// The most a sidebar hairline may be inset from either edge and still span the full width (the sidebar's gutter).
    fileprivate static var sbaMaxInset: CGFloat { 12 }

    fileprivate static func sbaF(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }

    /// True when the view or any ancestor is hidden. Local copy, so this file does not depend on another helper.
    fileprivate static func sbaHidden(_ v: NSView) -> Bool {
        var cur: NSView? = v
        while let c = cur {
            if c.isHidden { return true }
            cur = c.superview
        }
        return false
    }

    /// The sidebar is on screen and wide enough to show its rows.
    fileprivate static func sbaOn(_ app: App) -> Bool {
        guard let side = app.sideView, !sbaHidden(side), app.window != nil else { return false }
        return app.sideW.constant >= 1
    }

    /// The sidebar's visible rows, top to bottom, with their row model and their cell.
    fileprivate static func sbaRows(_ app: App) -> [(index: Int, row: Row, cell: RowCell)] {
        guard !app.rows.isEmpty else { return [] }
        app.table.scrollRowToVisible(0); app.table.layoutSubtreeIfNeeded()
        let vis = app.table.rows(in: app.table.visibleRect)
        var out: [(index: Int, row: Row, cell: RowCell)] = []
        for r in vis.location..<(vis.location + vis.length) where app.rows.indices.contains(r) {
            if let c = app.table.view(atColumn: 0, row: r, makeIfNecessary: true) as? RowCell {
                out.append((index: r, row: app.rows[r], cell: c))
            }
        }
        return out
    }

    /// The direct subviews of `v` of type T, in the order they were added.
    fileprivate static func sbaKids<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] {
        v.subviews.compactMap { $0 as? T }
    }

    /// Every view of type T under `v`, depth first.
    fileprivate static func sbaDeep<T: NSView>(_ v: NSView, _ t: T.Type) -> [T] {
        var out: [T] = []
        if let x = v as? T { out.append(x) }
        for s in v.subviews { out += sbaDeep(s, t) }
        return out
    }

    /// The view's frame in the sidebar's coordinates (x 0 is the sidebar's left edge).
    fileprivate static func sbaSide(_ v: NSView, _ side: NSView) -> NSRect {
        side.convert(v.bounds, from: v)
    }

    /// Distance from the window's top edge to the view's first text baseline.
    fileprivate static func sbaBaseline(_ v: NSView) -> CGFloat? {
        guard let w = v.window, !sbaHidden(v) else { return nil }
        let topY = v.convert(NSPoint(x: v.bounds.minX, y: v.isFlipped ? v.bounds.minY : v.bounds.maxY), to: nil).y
        return (w.frame.height - topY) + v.firstBaselineOffsetFromTop
    }

    /// Names every value that sits more than the tolerance away from the first one, or nil when they agree.
    fileprivate static func sbaSpread(_ xs: [(String, CGFloat)], _ what: String) -> String? {
        guard let lo = xs.map({ $0.1 }).min(), let hi = xs.map({ $0.1 }).max(), hi - lo > sbaTol else { return nil }
        return "\(what) differ: " + xs.map { "\($0.0) \(sbaF($0.1))" }.joined(separator: ", ")
    }

    static func seedAlign_sidebar(_ app: App) {
        register("align-sidebar-tab-row-centres") { app, done in
            guard sbaOn(app) else { return done(.skip("sidebar not on screen")) }
            var seen = 0
            var off: [String] = []
            for e in sbaRows(app) {
                guard case .tab(let t, _) = e.row else { continue }
                seen += 1
                guard let icon = sbaKids(e.cell, NSImageView.self).first, let title = sbaKids(e.cell, NSTextField.self).first,
                      let ci = centreFromTop(icon), let ct = centreFromTop(title) else {
                    off.append("row \(e.index) '\(t.title)': favicon or title not on screen"); continue
                }
                var line = "favicon \(sbaF(ci)), title \(sbaF(ct))"
                var bad = abs(ci - ct) > sbaTol
                // the close button is shown only on the current row and on a hovered row; a hidden one is not measured
                if let x = e.cell.closeBtn, let cc = centreFromTop(x) {
                    line += ", close \(sbaF(cc))"
                    if abs(cc - ci) > sbaTol { bad = true }
                }
                if bad { off.append("row \(e.index) '\(t.title)': \(line)") }
            }
            guard seen > 0 else { return done(.fail("no tab row on screen")) }
            done(off.isEmpty ? .pass("\(seen) tab rows: favicon, title and close share one centre line")
                             : .fail("tab rows off their centre line: " + off.joined(separator: "; ")))
        }

        register("align-sidebar-folder-row-centres") { app, done in
            guard sbaOn(app) else { return done(.skip("sidebar not on screen")) }
            var seen = 0
            var off: [String] = []
            for e in sbaRows(app) {
                guard case .folder(let f) = e.row else { continue }
                seen += 1
                // added in this order by RowCell: icon (emoji label or symbol), name, chevron
                let k = e.cell.subviews
                guard k.count == 3, let ci = centreFromTop(k[0]), let cn = centreFromTop(k[1]), let cc = centreFromTop(k[2]) else {
                    off.append("row \(e.index) '\(f.name)': icon, name or chevron not on screen"); continue
                }
                if abs(ci - cn) > sbaTol || abs(cc - cn) > sbaTol {
                    off.append("row \(e.index) '\(f.name)': icon \(sbaF(ci)), name \(sbaF(cn)), chevron \(sbaF(cc))")
                }
            }
            guard seen > 0 else { return done(.skip("no folder row on screen")) }
            done(off.isEmpty ? .pass("\(seen) folder rows: icon, name and chevron share one centre line")
                             : .fail("folder rows off their centre line: " + off.joined(separator: "; ")))
        }

        register("align-sidebar-nav-row-centres") { app, done in
            guard sbaOn(app) else { return done(.skip("sidebar not on screen")) }
            var seen = 0
            var off: [String] = []
            for e in sbaRows(app) {
                guard case .nav(let k) = e.row else { continue }
                seen += 1
                // icon first, then the label (Artifacts) or the text field (Search, Ask)
                let s = e.cell.subviews
                guard s.count == 2, let ci = centreFromTop(s[0]), let cl = centreFromTop(s[1]) else {
                    off.append("nav \(k): icon or label/field not on screen"); continue
                }
                if abs(ci - cl) > sbaTol { off.append("nav \(k): icon \(sbaF(ci)), label/field \(sbaF(cl))") }
            }
            guard seen > 0 else { return done(.skip("no nav row on screen")) }
            done(off.isEmpty ? .pass("\(seen) nav rows: icon and label/field share one centre line")
                             : .fail("nav rows off their centre line: " + off.joined(separator: "; ")))
        }

        register("align-sidebar-split-row-centres-and-baselines") { app, done in
            guard sbaOn(app) else { return done(.skip("sidebar not on screen")) }
            guard let split = sbaRows(app).first(where: { e in if case .newTab = e.row { return true }; return false }) else {
                return done(.skip("New Tab row not on screen"))
            }
            let halves = sbaKids(split.cell, SplitHalf.self)
            guard halves.count == 2 else { return done(.fail("split row has \(halves.count) halves, expected 2")) }
            var off: [String] = []
            var centres: [(String, CGFloat)] = []
            var heights: [(String, CGFloat)] = []
            var bases: [(String, CGFloat)] = []
            for h in halves {
                let name = h.accessibilityLabel() ?? "half"
                guard let ic = sbaKids(h, NSImageView.self).first, let lb = sbaKids(h, NSTextField.self).first,
                      let ci = centreFromTop(ic), let cl = centreFromTop(lb), let cc = centreFromTop(h), let bl = sbaBaseline(lb) else {
                    off.append("\(name): icon, label or half not on screen"); continue
                }
                if abs(ci - cl) > sbaTol { off.append("\(name): icon \(sbaF(ci)), label \(sbaF(cl))") }
                centres.append((name, cc))
                heights.append((name, h.frame.height))
                bases.append((name, bl))
            }
            if centres.count == 2 {
                if abs(centres[0].1 - centres[1].1) > sbaTol {
                    off.append("halves centred at \(sbaF(centres[0].1)) and \(sbaF(centres[1].1))")
                }
                if let s = sbaSpread(heights, "half heights") { off.append(s) }
                if abs(bases[0].1 - bases[1].1) > sbaTol {
                    off.append("label baselines \(sbaF(bases[0].1)) (\(bases[0].0)) and \(sbaF(bases[1].1)) (\(bases[1].0))")
                }
            }
            done(off.isEmpty ? .pass("New Tab and New Agent: icon and label share a centre, both labels share a baseline")
                             : .fail("split row: " + off.joined(separator: "; ")))
        }

        register("align-sidebar-title-leading-edges") { app, done in
            guard sbaOn(app), let side = app.sideView else { return done(.skip("sidebar not on screen")) }
            var top: [(String, CGFloat)] = []       // folder names and top-level tab titles
            var indented: [(String, CGFloat)] = []  // tab titles inside a folder
            for e in sbaRows(app) {
                switch e.row {
                case .folder(let f):
                    if let l = sbaKids(e.cell, NSTextField.self).last { top.append((f.name, sbaSide(l, side).minX)) }
                case .tab(let t, let inside):
                    if let l = sbaKids(e.cell, NSTextField.self).first {
                        let item = (t.title, sbaSide(l, side).minX)
                        if inside { indented.append(item) } else { top.append(item) }
                    }
                case .newTab, .nav:
                    break
                }
            }
            guard !top.isEmpty || !indented.isEmpty else { return done(.skip("no titled row on screen")) }
            var off: [String] = []
            if let s = sbaSpread(top, "top-level leading edges") { off.append(s) }
            if let s = sbaSpread(indented, "indented leading edges") { off.append(s) }
            done(off.isEmpty ? .pass("\(top.count) top-level titles on one leading edge, \(indented.count) indented titles on another")
                             : .fail(off.joined(separator: "; ")))
        }

        register("align-sidebar-icon-column-leading-edges") { app, done in
            guard sbaOn(app), let side = app.sideView else { return done(.skip("sidebar not on screen")) }
            var outer: [(String, CGFloat)] = []   // folder, nav and top-level tab icons
            var inner: [(String, CGFloat)] = []   // icons of tabs inside a folder
            for e in sbaRows(app) {
                switch e.row {
                case .folder(let f):
                    if let i = e.cell.subviews.first { outer.append(("folder '\(f.name)'", sbaSide(i, side).minX)) }
                case .nav(let k):
                    if let i = e.cell.subviews.first { outer.append(("nav \(k)", sbaSide(i, side).minX)) }
                case .tab(let t, let inside):
                    if let i = sbaKids(e.cell, NSImageView.self).first {
                        let item = ("tab '\(t.title)'", sbaSide(i, side).minX)
                        if inside { inner.append(item) } else { outer.append(item) }
                    }
                case .newTab:
                    break
                }
            }
            guard !outer.isEmpty || !inner.isEmpty else { return done(.skip("no icon row on screen")) }
            var off: [String] = []
            if let s = sbaSpread(outer, "outer icon leading edges") { off.append(s) }
            if let s = sbaSpread(inner, "indented icon leading edges") { off.append(s) }
            done(off.isEmpty ? .pass("\(outer.count) outer icons on one leading edge, \(inner.count) indented favicons on another")
                             : .fail(off.joined(separator: "; ")))
        }

        register("align-sidebar-trailing-edges-close-and-fields") { app, done in
            guard sbaOn(app), let side = app.sideView else { return done(.skip("sidebar not on screen")) }
            var closes: [(String, CGFloat)] = []   // distance from the row's trailing edge to a shown close button
            var fields: [(String, CGFloat)] = []   // distance from the row's trailing edge to a search or ask field
            for e in sbaRows(app) {
                let rowRight = sbaSide(e.cell, side).maxX
                if let x = e.cell.closeBtn, !sbaHidden(x) {
                    closes.append(("row \(e.index) close", rowRight - sbaSide(x, side).maxX))
                }
                if case .nav(let k) = e.row, k.isInput, let f = sbaKids(e.cell, NavField.self).first {
                    fields.append(("nav \(k) field", rowRight - sbaSide(f, side).maxX))
                }
            }
            guard !closes.isEmpty || !fields.isEmpty else { return done(.skip("no close button or field on screen")) }
            var off: [String] = []
            if let s = sbaSpread(closes, "close-button trailing edges") { off.append(s) }
            if let s = sbaSpread(fields, "field trailing edges") { off.append(s) }
            done(off.isEmpty ? .pass("\(closes.count) close buttons and \(fields.count) fields share their trailing edges")
                             : .fail(off.joined(separator: "; ")))
        }

        register("align-sidebar-row-heights-and-paddings") { app, done in
            guard sbaOn(app), let side = app.sideView else { return done(.skip("sidebar not on screen")) }
            var heights: [(String, CGFloat)] = []
            var outer: [(String, CGFloat)] = []   // left padding of folder, nav and top-level tab rows
            var inner: [(String, CGFloat)] = []   // left padding of tab rows inside a folder
            var closes: [(String, CGFloat)] = []  // right padding of shown close buttons
            for e in sbaRows(app) {
                let name: String
                let inside: Bool
                switch e.row {
                case .newTab:
                    continue   // the split row is taller on purpose; it is checked by its own check
                case .folder(let f):
                    name = "folder '\(f.name)'"; inside = false
                case .nav(let k):
                    name = "nav \(k)"; inside = false
                case .tab(let t, let ind):
                    name = "tab '\(t.title)'"; inside = ind
                }
                let label = "row \(e.index) \(name)"
                let cell = sbaSide(e.cell, side)
                heights.append((label, e.cell.bounds.height))
                if let first = e.cell.subviews.first {
                    let pad: (String, CGFloat) = (label, sbaSide(first, side).minX - cell.minX)
                    if inside { inner.append(pad) } else { outer.append(pad) }
                }
                if case .tab = e.row, let x = e.cell.closeBtn, !sbaHidden(x) {
                    closes.append((label, cell.maxX - sbaSide(x, side).maxX))
                }
            }
            guard !heights.isEmpty else { return done(.skip("no row on screen")) }
            var off: [String] = []
            if let s = sbaSpread(heights, "row heights") { off.append(s) }
            if let s = sbaSpread(outer, "left padding, outer rows") { off.append(s) }
            if let s = sbaSpread(inner, "left padding, indented rows") { off.append(s) }
            if let s = sbaSpread(closes, "right padding, close buttons") { off.append(s) }
            done(off.isEmpty ? .pass("\(heights.count) rows share one height and one left padding per depth")
                             : .fail(off.joined(separator: "; ")))
        }

        register("align-sidebar-hairlines-full-width-whole-pixels") { app, done in
            guard sbaOn(app), let side = app.sideView, let w = app.window else { return done(.skip("sidebar not on screen")) }
            let scale = w.backingScaleFactor
            var lines: [(String, NSRect)] = []   // name, frame in the sidebar's coordinates
            if !sbaHidden(app.sep1) { lines.append(("pin separator", sbaSide(app.sep1, side))) }
            // the divider RowCell.draw paints above the New Tab row: a 1 pt line inset 9 pt, in the cell's own (flipped) coordinates
            if let split = sbaRows(app).first(where: { e in if case .newTab = e.row { return true }; return false }) {
                let r = NSRect(x: 9, y: 4, width: split.cell.bounds.width - 18, height: 1)
                lines.append(("split row divider", side.convert(r, from: split.cell)))
            }
            guard !lines.isEmpty else { return done(.skip("no hairline on screen")) }
            var off: [String] = []
            for (name, r) in lines {
                let left = r.minX - side.bounds.minX
                let right = side.bounds.maxX - r.maxX
                let win = side.convert(r, to: nil)
                var bad: [String] = []
                if abs(left - right) > sbaTol { bad.append("insets \(sbaF(left)) left and \(sbaF(right)) right, not equal") }
                if left > sbaMaxInset || right > sbaMaxInset { bad.append("inset over \(sbaF(sbaMaxInset)) pt, not full width") }
                if abs(r.height - 1) > 0.01 { bad.append("thickness \(sbaF(r.height)) pt") }
                // screen pixel rows of both edges must be whole numbers
                let edgeTop = (w.frame.minY + win.maxY) * scale, edgeBottom = (w.frame.minY + win.minY) * scale
                if abs(edgeTop - edgeTop.rounded()) > 0.01 || abs(edgeBottom - edgeBottom.rounded()) > 0.01 {
                    bad.append("edges at device pixels \(sbaF(edgeBottom)) and \(sbaF(edgeTop)), not whole pixels")
                }
                if !bad.isEmpty {
                    off.append("\(name) (left \(sbaF(left)), right \(sbaF(right)), y \(sbaF(win.minY)) pt): " + bad.joined(separator: ", "))
                }
            }
            done(off.isEmpty ? .pass("\(lines.count) hairlines: equal insets, 1 pt, on whole device pixels")
                             : .fail(off.joined(separator: "; ")))
        }

        register("align-sidebar-text-fits-frame") { app, done in
            guard sbaOn(app) else { return done(.skip("sidebar not on screen")) }
            var seen = 0
            var off: [String] = []
            func check(_ tf: NSTextField, _ what: String) {
                guard !sbaHidden(tf), tf.window != nil else { return }
                seen += 1
                let need = tf.fittingSize.width
                if need > tf.frame.width + sbaTol { off.append("\(what) needs \(sbaF(need)) pt, frame is \(sbaF(tf.frame.width)) pt") }
            }
            for e in sbaRows(app) {
                for tf in sbaDeep(e.cell, NSTextField.self) where !(tf is NavField) {
                    check(tf, "row \(e.index) '\(tf.stringValue)'")
                }
            }
            // the space name sits between the sidebar's edge and the profile button: its frame must hold its title
            let sb = app.spaceBtn
            if sb.window != nil, !sbaHidden(sb) {
                seen += 1
                let need = sb.intrinsicContentSize.width
                if need > sb.frame.width + sbaTol { off.append("space name needs \(sbaF(need)) pt, frame is \(sbaF(sb.frame.width)) pt") }
            }
            guard seen > 0 else { return done(.skip("no text on screen")) }
            done(off.isEmpty ? .pass("\(seen) sidebar labels fit their frames")
                             : .fail("text wider than its frame (clipped): " + off.joined(separator: "; ")))
        }

        register("align-sidebar-footer-centre-line") { app, done in
            guard sbaOn(app), let footer = app.dots.superview else { return done(.skip("footer not on screen")) }
            let buttons = sbaKids(footer, NSButton.self)
            var items: [(String, NSView)] = []
            for (i, b) in buttons.enumerated() { items.append(("footer button \(i + 1) of \(buttons.count)", b)) }
            items.append(("space dots", app.dots))
            var cs: [(String, CGFloat)] = []
            for (n, v) in items {
                guard let c = centreFromTop(v) else { return done(.fail("\(n) not on screen")) }
                cs.append((n, c))
            }
            guard let ref = cs.last?.1 else { return done(.fail("footer has no controls")) }
            let off = cs.filter { abs($0.1 - ref) > sbaTol }
            done(off.isEmpty ? .pass("\(cs.count) footer controls on one centre line (\(sbaF(ref)) pt)")
                             : .fail("footer off the centre line (\(sbaF(ref)) pt, space dots): " + off.map { "\($0.0) \(sbaF($0.1))" }.joined(separator: ", ")))
        }

        register("align-sidebar-space-header-centre-line") { app, done in
            guard sbaOn(app) else { return done(.skip("sidebar not on screen")) }
            guard let ca = centreFromTop(app.spaceBtn), let cb = centreFromTop(app.profileBtn) else {
                return done(.fail("space name or profile button not on screen"))
            }
            done(abs(ca - cb) <= sbaTol ? .pass("space name and profile button share one centre (\(sbaF(ca)) pt)")
                                        : .fail("space name centre \(sbaF(ca)) pt, profile button centre \(sbaF(cb)) pt"))
        }

        register("align-sidebar-pin-tiles-grid") { app, done in
            guard sbaOn(app), let side = app.sideView else { return done(.skip("sidebar not on screen")) }
            let tiles = sbaKids(app.grid, PinTile.self)
            guard !tiles.isEmpty else { return done(.skip("no pinned tiles on screen")) }
            let rects = tiles.map { sbaSide($0, side) }
            let cols = SB.gridCols
            let w0 = rects[0].width, h0 = rects[0].height
            var off: [String] = []
            for (i, r) in rects.enumerated() {
                if abs(r.width - w0) > sbaTol || abs(r.height - h0) > sbaTol {
                    off.append("tile \(i + 1) \(sbaF(r.width))x\(sbaF(r.height)), tile 1 \(sbaF(w0))x\(sbaF(h0))")
                }
                // PinGridView adds tiles in order, so tile i sits in row i / cols and column i % cols
                let rowFirst = rects[(i / cols) * cols]
                if abs(r.minY - rowFirst.minY) > sbaTol { off.append("tile \(i + 1) top \(sbaF(r.minY)), its row starts at \(sbaF(rowFirst.minY))") }
                let colFirst = rects[i % cols]
                if abs(r.minX - colFirst.minX) > sbaTol { off.append("tile \(i + 1) leading \(sbaF(r.minX)), its column starts at \(sbaF(colFirst.minX))") }
                if i % cols > 0 {
                    let gap = r.minX - rects[i - 1].maxX
                    if abs(gap - SB.gridGap) > sbaTol { off.append("tile \(i + 1) gap \(sbaF(gap)) pt, expected \(sbaF(SB.gridGap))") }
                }
            }
            let leftGutter = rects[0].minX - side.bounds.minX
            if abs(leftGutter - SB.gutter) > sbaTol { off.append("left gutter \(sbaF(leftGutter)) pt, expected \(sbaF(SB.gutter))") }
            if rects.count >= cols {
                let rightGutter = side.bounds.maxX - rects[cols - 1].maxX
                if abs(rightGutter - SB.gutter) > sbaTol { off.append("right gutter \(sbaF(rightGutter)) pt, expected \(sbaF(SB.gutter))") }
            }
            done(off.isEmpty ? .pass("\(rects.count) pinned tiles on a \(cols)-column grid with equal sizes, gaps and gutters")
                             : .fail(off.joined(separator: "; ")))
        }
    }
}
