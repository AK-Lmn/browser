import Cocoa

// Second pass of measured sidebar alignment checks (align2-sidebar-*). Every position is read on screen with
// view.convert(bounds, to:), never from the constraints that placed it. Same-line and same-edge tolerance is 1 pt.
//
//   align2-sidebar-rows-drawn               the list shows rows; fails with the sizes that hide them
//   align2-sidebar-split-row-halves-centred the New Tab | New Agent halves sit centred in the band under the divider
//   align2-sidebar-label-centred-in-row     tab, folder and nav labels sit on the vertical centre of their row
//   align2-sidebar-pin-grid-gutters-gaps    pinned tiles: equal side gutters, gaps equal to SB.gridGap
//
// Wiring: seedChecks() in SelfTest.swift calls seedAlign2_sidebar(app). Each check first shows the sidebar and
// layout A, as SelfTest.run does, and waits for the list to be drawn before it measures.

extension SelfTest {
    fileprivate static var a2sTol: CGFloat { 1 }

    fileprivate static func a2sF(_ v: CGFloat) -> String { String(format: "%.1f", Double(v)) }

    fileprivate static func a2sHidden(_ v: NSView) -> Bool {
        var cur: NSView? = v
        while let c = cur {
            if c.isHidden { return true }
            cur = c.superview
        }
        return false
    }

    /// Rows the sidebar table draws right now, top to bottom, with their cells.
    fileprivate static func a2sCells(_ app: App) -> [(index: Int, row: Row, cell: RowCell)] {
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

    /// Shows the sidebar in layout A (as SelfTest.run does), waits up to 4 s for the list to be drawn, then runs `body`.
    /// The body returns its outcome; `done` is called once.
    fileprivate static func a2sWith(_ app: App, _ done: @escaping SelfTest.Done, _ body: @escaping (App) -> SelfTest.Outcome) {
        if !app.curLayout.spec.sidebar { app.switchLayout(.A) }
        if !app.sideShown { app.toggleSidebar() }
        let deadline = Date().addingTimeInterval(4)
        func tick() {
            app.window.contentView?.layoutSubtreeIfNeeded()
            let open = app.sideW.constant >= SB.width - 0.5 && !(app.sideView?.isHidden ?? true)
            if (open && !a2sCells(app).isEmpty) || Date() >= deadline {
                done(body(app))
            } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick)
            }
        }
        tick()
    }

    /// What hides the list, for the failure message.
    fileprivate static func a2sSizes(_ app: App) -> String {
        let side = app.sideView.map { "\(a2sF($0.bounds.width)) x \(a2sF($0.bounds.height))" } ?? "nil"
        let scroll = app.table.enclosingScrollView.map { "\(a2sF($0.frame.height)) pt high" } ?? "no scroll view"
        return "sidebar \(side), sidebar width constraint \(a2sF(app.sideW.constant)), list \(scroll), "
            + "visible list rect \(app.table.visibleRect), rows \(app.rows.count), pinned tiles \(app.grid.subviews.count), "
            + "pin grid height \(a2sF(app.gridH.constant)), layout \(app.curLayout.key)"
    }

    static func seedAlign2_sidebar(_ app: App) {
        register("align2-sidebar-rows-drawn") { app, done in
            a2sWith(app, done) { app in
                let n = a2sCells(app).count
                return n > 0 ? .pass("\(n) sidebar rows drawn in the list")
                             : .fail("no sidebar row drawn in the list: " + a2sSizes(app))
            }
        }

        register("align2-sidebar-split-row-halves-centred") { app, done in
            a2sWith(app, done) { app in
                guard let split = a2sCells(app).first(where: { if case .newTab = $0.row { return true }; return false }) else {
                    return .skip("New Tab row not on screen")
                }
                let cell = split.cell
                let halves = cell.subviews.compactMap { $0 as? SplitHalf }
                guard halves.count == 2 else { return .fail("split row has \(halves.count) halves, expected 2") }
                // The divider is a 1 pt line at the top of the row, so the band the halves share starts just below it.
                let band = SB.dividerInset + 1
                var off: [String] = []
                var frames: [NSRect] = []
                for h in halves {
                    let r = cell.convert(h.bounds, from: h)   // cell is flipped: minY is the top
                    frames.append(r)
                    let above = r.minY - band, below = cell.bounds.height - r.maxY
                    if abs(above - below) > a2sTol {
                        off.append("\(h.accessibilityLabel() ?? "half"): \(a2sF(above)) pt above, \(a2sF(below)) pt below in the band")
                    }
                }
                if frames.count == 2 {
                    if abs(frames[0].height - frames[1].height) > a2sTol {
                        off.append("half heights \(a2sF(frames[0].height)) and \(a2sF(frames[1].height))")
                    }
                    if abs(frames[0].midY - frames[1].midY) > a2sTol {
                        off.append("half centres \(a2sF(frames[0].midY)) and \(a2sF(frames[1].midY))")
                    }
                    if abs(frames[0].width - frames[1].width) > a2sTol {
                        off.append("half widths \(a2sF(frames[0].width)) and \(a2sF(frames[1].width))")
                    }
                }
                let divider = cell.subviews.first { !($0 is SplitHalf) && $0.frame.width <= 1.5 }
                if let line = divider, let first = frames.first {
                    let lc = cell.convert(line.bounds, from: line)
                    if abs(lc.midY - first.midY) > a2sTol { off.append("separator centre \(a2sF(lc.midY)) vs halves \(a2sF(first.midY))") }
                }
                return off.isEmpty ? .pass("New Tab and New Agent centred in the band under the divider (\(a2sF(frames.first?.minY ?? 0)) pt top gap)")
                                   : .fail("split row: " + off.joined(separator: "; "))
            }
        }

        register("align2-sidebar-label-centred-in-row") { app, done in
            a2sWith(app, done) { app in
                var seen = 0
                var off: [String] = []
                for e in a2sCells(app) {
                    if case .newTab = e.row { continue }
                    // the row's first text field is its label or title (folder name, tab title, nav label)
                    guard let label = e.cell.subviews.compactMap({ $0 as? NSTextField }).first(where: { !$0.isHidden && $0.stringValue != "" }) else { continue }
                    seen += 1
                    let lc = e.cell.convert(label.bounds, from: label).midY
                    if abs(lc - e.cell.bounds.midY) > a2sTol {
                        off.append("row \(e.index) '\(label.stringValue)': label centre \(a2sF(lc)), row centre \(a2sF(e.cell.bounds.midY))")
                    }
                }
                guard seen > 0 else { return .skip("no labelled row on screen") }
                return off.isEmpty ? .pass("\(seen) row labels on their row's centre line")
                                   : .fail("labels off their row's centre: " + off.joined(separator: "; "))
            }
        }

        register("align2-sidebar-pin-grid-gutters-gaps") { app, done in
            a2sWith(app, done) { app in
                guard let side = app.sideView else { return .skip("sidebar not on screen") }
                let tiles = app.grid.subviews.compactMap { $0 as? PinTile }
                guard !tiles.isEmpty else { return .skip("no pinned tile on screen") }
                let r = tiles.map { side.convert($0.bounds, from: $0) }
                let leftGutter = r.map { $0.minX }.min() ?? 0
                let rightGutter = side.bounds.width - (r.map { $0.maxX }.max() ?? 0)
                let topRow = r.map { $0.minY }.min() ?? 0
                let row0 = r.filter { abs($0.minY - topRow) <= a2sTol }.sorted { $0.minX < $1.minX }
                let col0 = r.filter { abs($0.minX - leftGutter) <= a2sTol }.sorted { $0.minY < $1.minY }
                var off: [String] = []
                if abs(leftGutter - rightGutter) > a2sTol { off.append("side gutters \(a2sF(leftGutter)) left, \(a2sF(rightGutter)) right") }
                if row0.count >= 2 {
                    let h = row0[1].minX - row0[0].maxX
                    if abs(h - SB.gridGap) > a2sTol { off.append("column gap \(a2sF(h)), expected \(a2sF(SB.gridGap))") }
                }
                if col0.count >= 2 {
                    let v = col0[1].minY - col0[0].maxY
                    if abs(v - SB.gridGap) > a2sTol { off.append("row gap \(a2sF(v)), expected \(a2sF(SB.gridGap))") }
                }
                return off.isEmpty ? .pass("\(tiles.count) pinned tiles: gutters \(a2sF(leftGutter)) pt each side, gaps \(a2sF(SB.gridGap)) pt")
                                   : .fail("pin grid: " + off.joined(separator: "; "))
            }
        }
    }
}
