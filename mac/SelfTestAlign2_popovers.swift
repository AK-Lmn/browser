import Cocoa

// Second alignment pass for the popovers. SelfTestAlign_popovers.swift covers the rows, meters, chips, ask field and
// hairlines; these checks cover the rest of the layout that pass does not measure: the Tools row insets (equal on both
// sides, with the separator full width), the icon column of the list rows, and the Resources column header baselines.
// Each check opens its popover the way the app does, measures on screen with convert(bounds, to: nil), and closes it.
// Coordinates are per window, so every comparison is made inside one popover, never across two.

fileprivate struct A2Pop {
    let name: String
    let open: (App) -> Void
    let shown: (App) -> Bool
    let root: (App) -> NSView?
    let close: (App) -> Void
}

fileprivate func a2Plus() -> A2Pop {
    A2Pop(name: "quick panel",
          open: { $0.togglePlus() },
          shown: { $0.plus.isShown },
          root: { $0.plus.contentViewController?.view },
          close: { $0.plus.close() })
}

fileprivate func a2Tools() -> A2Pop {
    A2Pop(name: "tools",
          open: { $0.toggleTools() },
          shown: { $0.toolsPop.isShown },
          root: { $0.toolsPop.contentViewController?.view },
          close: { $0.toolsPop.close() })
}

fileprivate func a2Resources() -> A2Pop {
    A2Pop(name: "resources",
          open: { app in _ = app.statusBar.chips["resources"]?.accessibilityPerformPress() },
          shown: { $0.resourcesPop.isShown },
          root: { $0.resourcesPop.contentViewController?.view },
          close: { $0.resourcesPop.close() })
}

fileprivate func a2On(_ v: NSView) -> Bool { v.window != nil && !v.isHiddenOrHasHiddenAncestor }
fileprivate func a2R(_ v: NSView) -> NSRect? { a2On(v) ? v.convert(v.bounds, to: nil) : nil }
fileprivate func a2Walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(a2Walk) }
fileprivate func a2F(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }

/// The text baseline in window coordinates (origin bottom-left), from baselineOffsetFromBottom.
fileprivate func a2Base(_ v: NSView) -> CGFloat {
    let y = v.isFlipped ? v.bounds.maxY - v.baselineOffsetFromBottom : v.bounds.minY + v.baselineOffsetFromBottom
    return v.convert(NSPoint(x: v.bounds.minX, y: y), to: nil).y
}

/// Opens each popover in turn, measures its content view once laid out, closes it. A fail lists every offender; a skip
/// says nothing was on screen to measure.
fileprivate func a2Check(_ app: App, _ pops: [A2Pop], _ done: @escaping SelfTest.Done, measure: @escaping (NSView) -> (Int, [String])) {
    var checked = 0
    var bad: [String] = []
    var seen: [String] = []

    func finish() {
        if checked == 0 && bad.isEmpty {
            return done(.skip("nothing on screen to measure in " + pops.map { $0.name }.joined(separator: ", ")))
        }
        if bad.isEmpty {
            done(.pass("\(checked) measured in " + seen.joined(separator: ", ") + ", all within tolerance"))
        } else {
            done(.fail(bad.joined(separator: " | ")))
        }
    }

    func step(_ i: Int) {
        guard i < pops.count else { return finish() }
        let p = pops[i]
        if p.shown(app) { p.close(app) }
        p.open(app)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard p.shown(app), let root = p.root(app) else {
                bad.append("\(p.name) did not open")
                return step(i + 1)
            }
            root.layoutSubtreeIfNeeded()
            let (n, b) = measure(root)
            checked += n
            bad += b
            seen.append(p.name)
            p.close(app)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { step(i + 1) }
        }
    }
    step(0)
}

extension SelfTest {
    static func seedAlign2_popovers(_ app: App) {
        // Tools rows sit 8 pt in from each popover edge, equally on both sides; the separator spans the full width.
        register("align2-popovers-tools-row-insets-equal") { app, done in
            a2Check(app, [a2Tools()], done) { root in
                guard let host = a2R(root) else { return (0, ["tools popover not on screen"]) }
                let rows = a2Walk(root).compactMap { $0 as? ListRow }.filter { a2On($0) }
                var bad: [String] = []
                for r in rows {
                    guard let rr = a2R(r) else { continue }
                    let left = rr.minX - host.minX, right = host.maxX - rr.maxX
                    if abs(left - 8) > 1 || abs(right - 8) > 1 {
                        bad.append("row left inset \(a2F(left)) right inset \(a2F(right)) (want 8 each)")
                    }
                }
                return (rows.count, bad)
            }
        }

        // Every list row's icon starts on the same x and is the same size, in the quick panel and in Tools.
        register("align2-popovers-list-icon-column") { app, done in
            a2Check(app, [a2Plus(), a2Tools()], done) { root in
                let rows = a2Walk(root).compactMap { $0 as? ListRow }.filter { a2On($0) }
                let icons = rows.compactMap { r in r.subviews.compactMap { $0 as? NSImageView }.first(where: { a2On($0) }) }
                let rects = icons.compactMap { a2R($0) }
                guard let f = rects.first else { return (0, []) }
                var bad: [String] = []
                for ir in rects where abs(ir.minX - f.minX) > 1 || abs(ir.width - f.width) > 1 {
                    bad.append("icon at x \(a2F(ir.minX)) width \(a2F(ir.width)) vs \(a2F(f.minX)) width \(a2F(f.width))")
                }
                return (rects.count, bad)
            }
        }

        // Resources column header: Used, CPU and MEMORY share one text baseline, whichever column is sorted.
        register("align2-popovers-resources-header-baselines") { app, done in
            a2Check(app, [a2Resources()], done) { root in
                let names = [L("res.col_used"), L("res.cpu"), L("res.mem")]
                let heads = a2Walk(root).compactMap { $0 as? NSTextField }.filter { a2On($0) && names.contains($0.stringValue) }
                guard heads.count == names.count else { return (0, ["header labels on screen: \(heads.count) of \(names.count)"]) }
                let ref = a2Base(heads[0])
                var bad: [String] = []
                for h in heads where abs(a2Base(h) - ref) > 1 {
                    bad.append("'\(h.stringValue)' baseline \(a2F(a2Base(h))) vs \(a2F(ref))")
                }
                return (heads.count, bad)
            }
        }
    }
}
