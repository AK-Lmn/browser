import Cocoa

// Measured alignment checks for the popovers: the quick panel (+), Tools, Ports, Connections, Remote, Resources, Usage,
// Updates and Downloads. Every position is read on screen with convert(bounds, to: nil), in the popover's own window,
// not from constraints. Each check opens the popover the way the app does (the chip press or the toggle), measures it,
// closes it, and reports every offender with its measured values. Tolerance is 1 pt unless a check says otherwise.
//
// A check whose popover has nothing on screen to measure (no resource rows, no download, no update card) skips with a
// reason instead of passing.
//
// Registered by seedAlign_popovers(app). Call it from seedChecks() next to seedAlign(app).

// MARK: helpers (file-private)

/// What one measured pass found: how many things it measured, and one line per offender.
fileprivate struct APOut {
    var checked = 0
    var bad: [String] = []
}

fileprivate func apSum(_ outs: [APOut]) -> APOut {
    var o = APOut()
    for x in outs { o.checked += x.checked; o.bad += x.bad }
    return o
}

/// One popover the checks open: how to open it (as the app does), whether it is shown, its content view, and how to close it.
fileprivate struct APPop {
    let name: String
    let open: (App) -> Void
    let shown: (App) -> Bool
    let root: (App) -> NSView?
    let close: (App) -> Void
}

fileprivate func apStatus(_ name: String, _ key: String, _ pop: @escaping (App) -> NSPopover) -> APPop {
    APPop(name: name,
          open: { app in
              let p = pop(app)
              if p.isShown { p.close() }
              _ = app.statusBar.chips[key]?.accessibilityPerformPress()
          },
          shown: { pop($0).isShown },
          root: { pop($0).contentViewController?.view },
          close: { pop($0).close() })
}

fileprivate func apPlus() -> APPop {
    APPop(name: "quick panel",
          open: { $0.togglePlus() },
          shown: { $0.plus.isShown },
          root: { $0.plus.contentViewController?.view },
          close: { $0.plus.close() })
}

fileprivate func apTools() -> APPop {
    APPop(name: "tools",
          open: { $0.toggleTools() },
          shown: { $0.toolsPop.isShown },
          root: { $0.toolsPop.contentViewController?.view },
          close: { $0.toolsPop.close() })
}

fileprivate func apDownloads() -> APPop {
    APPop(name: "downloads",
          open: { $0.toggleDownloads() },
          shown: { _ in DownloadsPopover.shared.isShown },
          root: { _ in DownloadsPopover.shared.contentViewController?.view },
          close: { _ in DownloadsPopover.shared.close() })
}

fileprivate func apPorts() -> APPop { apStatus("ports", "ports") { $0.portsPop } }
fileprivate func apConnections() -> APPop { apStatus("connections", "connections") { $0.connectionsPop } }
fileprivate func apRemote() -> APPop { apStatus("remote", "remote") { $0.remotePop } }
fileprivate func apResourcesPop() -> APPop { apStatus("resources", "resources") { $0.resourcesPop } }
fileprivate func apUsage() -> APPop { apStatus("usage", "usage") { $0.usagePop } }
fileprivate func apUpdates() -> APPop { apStatus("updates", "updates") { $0.updatesPop } }

/// Opens each popover in turn, runs `measure` on its content view once it has laid out, then closes it.
/// Ends with one result: a fail lists every offender, a skip says nothing was on screen to measure.
fileprivate func apRun(_ app: App, _ pops: [APPop], _ done: @escaping SelfTest.Done, measure: @escaping (NSView) -> APOut) {
    var total = APOut()
    var names: [String] = []

    func finish() {
        for p in pops where p.shown(app) { p.close(app) }
        if total.checked == 0 && total.bad.isEmpty {
            return done(.skip("nothing on screen to measure in " + pops.map { $0.name }.joined(separator: ", ")))
        }
        if total.bad.isEmpty {
            done(.pass("\(total.checked) measured in " + names.joined(separator: ", ") + ", all within tolerance"))
        } else {
            done(.fail(total.bad.joined(separator: " | ")))
        }
    }

    func step(_ i: Int) {
        guard i < pops.count else { return finish() }
        let p = pops[i]
        if p.shown(app) { p.close(app) }
        p.open(app)
        apPoll(2, { p.shown(app) }) { shown in
            guard shown, let root = p.root(app) else {
                total.bad.append("\(p.name) did not open")
                return step(i + 1)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                root.layoutSubtreeIfNeeded()
                let r = measure(root)
                total.checked += r.checked
                total.bad += r.bad
                names.append(p.name)
                p.close(app)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { step(i + 1) }
            }
        }
    }
    step(0)
}

fileprivate func apPoll(_ within: TimeInterval, _ cond: @escaping () -> Bool, _ done: @escaping (Bool) -> Void) {
    let deadline = Date().addingTimeInterval(within)
    func tick() {
        if cond() { done(true) }
        else if Date() >= deadline { done(false) }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick) }
    }
    tick()
}

fileprivate func apWalk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(apWalk) }
fileprivate func apOn(_ v: NSView) -> Bool { v.window != nil && !v.isHiddenOrHasHiddenAncestor }

/// A view's frame in its window's coordinates (origin bottom-left), nil when it is not on screen.
fileprivate func apRect(_ v: NSView) -> NSRect? { apOn(v) ? v.convert(v.bounds, to: nil) : nil }

fileprivate func apF(_ x: CGFloat) -> String { String(format: "%.1f", Double(x)) }
fileprivate func apFar(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) > 1 }

/// The text baseline in window coordinates, from the view's baselineOffsetFromBottom.
fileprivate func apBaseline(_ v: NSView) -> CGFloat? {
    guard apOn(v) else { return nil }
    let y = v.isFlipped ? v.bounds.maxY - v.baselineOffsetFromBottom : v.bounds.minY + v.baselineOffsetFromBottom
    return v.convert(NSPoint(x: v.bounds.minX, y: y), to: nil).y
}

/// The union of the on-screen frames of `vs`, in window coordinates.
fileprivate func apBlock(_ vs: [NSView]) -> NSRect? {
    let rs = vs.compactMap { apRect($0) }
    guard let f = rs.first else { return nil }
    return rs.dropFirst().reduce(f) { $0.union($1) }
}

fileprivate func apTexts(_ v: NSView) -> [NSTextField] { v.subviews.compactMap { $0 as? NSTextField }.filter { apOn($0) } }
fileprivate func apName(_ v: NSView) -> String { apTexts(v).first?.stringValue ?? "row" }
fileprivate func apIcon(_ v: NSView) -> NSImageView? { v.subviews.compactMap { $0 as? NSImageView }.first(where: { apOn($0) }) }

/// Trailing controls of a ListRow: its switch, or a keycap stack (ListRow adds an empty stack even with no keycaps).
fileprivate func apTrailing(_ r: NSView) -> [NSView] {
    r.subviews.filter { v in
        guard apOn(v) else { return false }
        if v is NSSwitch { return true }
        if let s = v as? NSStackView { return s.arrangedSubviews.contains { $0 is KeyCap } }
        return false
    }
}

fileprivate func apListRows(_ root: NSView) -> [ListRow] { apWalk(root).compactMap { $0 as? ListRow }.filter { apOn($0) } }

/// The icon, text block and trailing controls of each list row must share one vertical centre.
fileprivate func apListCentre(_ rows: [ListRow]) -> APOut {
    var out = APOut()
    for r in rows {
        guard let icon = apIcon(r), let ir = apRect(icon), let block = apBlock(apTexts(r)) else { continue }
        out.checked += 1
        var off = apFar(block.midY, ir.midY)
        var parts = ["icon \(apF(ir.midY))", "text \(apF(block.midY))"]
        for c in apTrailing(r) {
            guard let cr = apRect(c) else { continue }
            parts.append("control \(apF(cr.midY))")
            if apFar(cr.midY, ir.midY) { off = true }
        }
        if off { out.bad.append("'\(apName(r))' centres differ (" + parts.joined(separator: ", ") + ")") }
    }
    return out
}

fileprivate struct APRowM {
    let name: String
    let h: CGFloat
    let left: CGFloat
    let right: CGFloat?
}

/// Equal rows have equal heights, the same left padding (icon to row edge) and the same right padding (row edge to
/// the rightmost trailing control, for rows that have one).
fileprivate func apListMetrics(_ rows: [ListRow]) -> APOut {
    var out = APOut()
    let ms: [APRowM] = rows.compactMap { r -> APRowM? in
        guard let rr = apRect(r), let icon = apIcon(r), let ir = apRect(icon) else { return nil }
        let rights = apTrailing(r).compactMap { apRect($0)?.maxX }
        let right = rights.max().map { rr.maxX - $0 }
        return APRowM(name: apName(r), h: rr.height, left: ir.minX - rr.minX, right: right)
    }
    out.checked = ms.count
    guard let f = ms.first else { return out }
    let refRight = ms.compactMap { $0.right }.first
    for m in ms {
        var bad: [String] = []
        if apFar(m.h, f.h) { bad.append("height \(apF(m.h)) vs \(apF(f.h))") }
        if apFar(m.left, f.left) { bad.append("left pad \(apF(m.left)) vs \(apF(f.left))") }
        if let r = m.right, let rr = refRight, apFar(r, rr) { bad.append("right pad \(apF(r)) vs \(apF(rr))") }
        if !bad.isEmpty { out.bad.append("'\(m.name)': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Keycaps: one size for all, and each keycap centred on its own stack's centre line.
fileprivate func apKeycaps(_ root: NSView) -> APOut {
    var out = APOut()
    let caps = apWalk(root).compactMap { $0 as? KeyCap }.filter { apOn($0) }
    guard let f = caps.first.flatMap({ apRect($0) }) else { return out }
    for k in caps {
        guard let kr = apRect(k) else { continue }
        out.checked += 1
        var bad: [String] = []
        let label = k.subviews.compactMap { $0 as? NSTextField }.first?.stringValue ?? "?"
        if apFar(kr.height, f.height) || apFar(kr.width, f.width) {
            bad.append("size \(apF(kr.width))x\(apF(kr.height)) vs \(apF(f.width))x\(apF(f.height))")
        }
        if let sv = k.superview, let sr = apRect(sv), apFar(kr.midY, sr.midY) {
            bad.append("centre \(apF(kr.midY)) vs its stack \(apF(sr.midY))")
        }
        if !bad.isEmpty { out.bad.append("keycap '\(label)': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Icon centred in its box and inside it.
fileprivate func apGlyphIssues(_ box: NSView, _ br: NSRect) -> [String] {
    guard let icon = apWalk(box).compactMap({ $0 as? NSImageView }).first(where: { apOn($0) }), let ir = apRect(icon) else {
        return ["no icon on screen"]
    }
    var bad: [String] = []
    if apFar(ir.midX, br.midX) { bad.append("icon x \(apF(ir.midX)) vs box \(apF(br.midX))") }
    if apFar(ir.midY, br.midY) { bad.append("icon y \(apF(ir.midY)) vs box \(apF(br.midY))") }
    if ir.minX < br.minX - 0.5 || ir.maxX > br.maxX + 0.5 || ir.minY < br.minY - 0.5 || ir.maxY > br.maxY + 0.5 {
        bad.append("icon clipped by its box")
    }
    return bad
}

/// Quick panel chips share one centre line and one height; the strip tiles share one height and centre their icons.
fileprivate func apChipsTiles(_ root: NSView) -> APOut {
    var out = APOut()
    let chips = apWalk(root).compactMap { $0 as? ChipButton }.filter { apOn($0) }
    let tiles = apWalk(root).compactMap { $0 as? Pressable }.filter { apOn($0) && !($0 is ChipButton) && !($0 is ListRow) && $0.radius == 10 }
    out.checked = chips.count + tiles.count
    if let c0 = chips.first.flatMap({ apRect($0) }) {
        for c in chips {
            guard let cr = apRect(c) else { continue }
            var bad: [String] = []
            if apFar(cr.midY, c0.midY) { bad.append("centre line \(apF(cr.midY)) vs \(apF(c0.midY))") }
            if apFar(cr.height, c0.height) { bad.append("height \(apF(cr.height)) vs \(apF(c0.height))") }
            bad += apGlyphIssues(c, cr)
            if !bad.isEmpty { out.bad.append("chip '\(c.toolTip ?? "")': " + bad.joined(separator: ", ")) }
        }
    }
    if let t0 = tiles.first.flatMap({ apRect($0) }) {
        for t in tiles {
            guard let tr = apRect(t) else { continue }
            var bad: [String] = []
            if apFar(tr.midY, t0.midY) { bad.append("row centre \(apF(tr.midY)) vs \(apF(t0.midY))") }
            if apFar(tr.height, t0.height) { bad.append("height \(apF(tr.height)) vs \(apF(t0.height))") }
            bad += apGlyphIssues(t, tr)
            if !bad.isEmpty { out.bad.append("tile '\(t.accessibilityLabel() ?? "")': " + bad.joined(separator: ", ")) }
        }
    }
    return out
}

/// Meter rows: icon centred on the title and subtitle block, title and value on one baseline, value and capsule bar
/// trailing edges equal across rows.
fileprivate func apMeters(_ root: NSView) -> APOut {
    var out = APOut()
    var valueRef: CGFloat?
    for m in apWalk(root).compactMap({ $0 as? MeterRow }).filter({ apOn($0) }) {
        let texts = apTexts(m)
        guard let icon = apIcon(m), let ir = apRect(icon),
              let v = texts.first(where: { $0.alignment == .right }), let vr = apRect(v),
              let block = apBlock(texts.filter { $0 !== v }) else { continue }
        out.checked += 1
        var bad: [String] = []
        if apFar(block.midY, ir.midY) { bad.append("icon centre \(apF(ir.midY)) vs text block \(apF(block.midY))") }
        let title = texts.first(where: { $0 !== v })
        if let t = title, let tb = apBaseline(t), let vb = apBaseline(v), apFar(tb, vb) {
            bad.append("title baseline \(apF(tb)) vs value baseline \(apF(vb))")
        }
        if let ref = valueRef {
            if apFar(vr.maxX, ref) { bad.append("value right edge \(apF(vr.maxX)) vs \(apF(ref))") }
        } else {
            valueRef = vr.maxX
        }
        if let bar = m.subviews.first(where: { $0 is CapsuleBar && apOn($0) }), let br = apRect(bar), apFar(br.maxX, vr.maxX) {
            bad.append("bar right edge \(apF(br.maxX)) vs value \(apF(vr.maxX))")
        }
        if !bad.isEmpty { out.bad.append("meter '\(apName(m))': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// The ask field: the send button's arrow and the caption sit on the send button's centre line, the placeholder starts
/// on the text view's left edge, and the caption is not clipped.
fileprivate func apAsk(_ root: NSView) -> APOut {
    var out = APOut()
    guard let ask = apWalk(root).compactMap({ $0 as? AskComposer }).first(where: { apOn($0) }) else {
        out.bad.append("ask field not on screen")
        return out
    }
    let sendLabel = L("tip.send")
    guard let send = apWalk(ask).compactMap({ $0 as? Pressable }).first(where: { $0.accessibilityLabel() == sendLabel }),
          let sr = apRect(send) else {
        out.bad.append("send button not on screen")
        return out
    }
    out.checked = 1
    if let arrow = apWalk(send).compactMap({ $0 as? NSImageView }).first, let ar = apRect(arrow) {
        out.checked += 1
        var bad: [String] = []
        if apFar(ar.midX, sr.midX) { bad.append("arrow x \(apF(ar.midX)) vs send \(apF(sr.midX))") }
        if apFar(ar.midY, sr.midY) { bad.append("arrow y \(apF(ar.midY)) vs send \(apF(sr.midY))") }
        if !bad.isEmpty { out.bad.append("ask send button: " + bad.joined(separator: ", ")) }
    }
    let texts = apWalk(ask).compactMap { $0 as? NSTextField }
    if let caption = texts.first(where: { $0.stringValue == L("plus.ask_caption") }), let cr = apRect(caption) {
        out.checked += 1
        var bad: [String] = []
        if apFar(cr.midY, sr.midY) { bad.append("caption centre \(apF(cr.midY)) vs send \(apF(sr.midY))") }
        let fit = caption.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 100000, height: caption.bounds.height)).width ?? 0
        if fit > cr.width + 1 { bad.append("caption text \(apF(fit)) wider than frame \(apF(cr.width))") }
        if !bad.isEmpty { out.bad.append("ask caption: " + bad.joined(separator: ", ")) }
    }
    let placeholderText = L("plus.ask_ph", ["host": "chat.flisk.si"])
    if let ph = texts.first(where: { $0.stringValue == placeholderText }), let pr = apRect(ph),
       let scroll = ask.text.enclosingScrollView, let scr = apRect(scroll) {
        out.checked += 1
        if apFar(pr.minX, scr.minX) { out.bad.append("ask placeholder left \(apF(pr.minX)) vs text \(apF(scr.minX))") }
    }
    return out
}

/// Rows built by makeRow (Pressable, radius 8, a vertical text stack and a horizontal trailing stack, an optional dot).
fileprivate struct APRowParts {
    let row: Pressable
    let text: NSStackView
    let title: NSTextField
    let trailing: NSStackView?
    let dot: NSView?
}

fileprivate func apRowParts(_ root: NSView) -> [APRowParts] {
    var out: [APRowParts] = []
    for p in apWalk(root).compactMap({ $0 as? Pressable }) where apOn(p) && !(p is ListRow) && !(p is ChipButton) && p.radius == 8 {
        let stacks = p.subviews.compactMap { $0 as? NSStackView }
        guard let text = stacks.first(where: { $0.orientation == .vertical }),
              let title = text.arrangedSubviews.compactMap({ $0 as? NSTextField }).first else { continue }
        let dot = p.subviews.first(where: { $0 is Surface && !($0 is Pressable) })
        out.append(APRowParts(row: p, text: text, title: title, trailing: stacks.first(where: { $0.orientation == .horizontal }), dot: dot))
    }
    return out
}

/// Ports, Connections, Remote and Updates rows: the dot, text block and trailing controls share a centre line; titles
/// share a left edge and trailing controls share a right edge (rows with a dot are compared with rows with a dot).
fileprivate func apStatusRows(_ root: NSView) -> APOut {
    var out = APOut()
    var leadRef: [Bool: CGFloat] = [:]
    var trailRef: CGFloat?
    for p in apRowParts(root) {
        guard let tx = apRect(p.text) else { continue }
        out.checked += 1
        var bad: [String] = []
        if let d = p.dot, let dr = apRect(d), apFar(dr.midY, tx.midY) {
            bad.append("dot centre \(apF(dr.midY)) vs text \(apF(tx.midY))")
        }
        if let tr = p.trailing, !tr.arrangedSubviews.isEmpty, let tRect = apRect(tr) {
            if apFar(tRect.midY, tx.midY) { bad.append("trailing centre \(apF(tRect.midY)) vs text \(apF(tx.midY))") }
            if let ref = trailRef {
                if apFar(tRect.maxX, ref) { bad.append("trailing right edge \(apF(tRect.maxX)) vs \(apF(ref))") }
            } else {
                trailRef = tRect.maxX
            }
        }
        if let tr = apRect(p.title) {
            let key = p.dot != nil
            if let ref = leadRef[key] {
                if apFar(tr.minX, ref) { bad.append("title left \(apF(tr.minX)) vs \(apF(ref))") }
            } else {
                leadRef[key] = tr.minX
            }
        }
        if !bad.isEmpty { out.bad.append("row '\(p.title.stringValue)': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Usage breakdown: title and value on one baseline per row, titles on one left edge, values on one right edge, equal row heights.
fileprivate func apUsageRows(_ root: NSView) -> APOut {
    var out = APOut()
    var titleRef: CGFloat?, valueRef: CGFloat?, heightRef: CGFloat?
    for p in apRowParts(root) {
        guard let rr = apRect(p.row), let tr = apRect(p.title), let tf = p.trailing,
              let v = tf.arrangedSubviews.compactMap({ $0 as? NSTextField }).last, let vr = apRect(v) else { continue }
        out.checked += 1
        var bad: [String] = []
        if let tb = apBaseline(p.title), let vb = apBaseline(v), apFar(tb, vb) {
            bad.append("title baseline \(apF(tb)) vs value baseline \(apF(vb))")
        }
        if let ref = titleRef { if apFar(tr.minX, ref) { bad.append("title left \(apF(tr.minX)) vs \(apF(ref))") } } else { titleRef = tr.minX }
        if let ref = valueRef { if apFar(vr.maxX, ref) { bad.append("value right \(apF(vr.maxX)) vs \(apF(ref))") } } else { valueRef = vr.maxX }
        if let ref = heightRef { if apFar(rr.height, ref) { bad.append("row height \(apF(rr.height)) vs \(apF(ref))") } } else { heightRef = rr.height }
        if !bad.isEmpty { out.bad.append("'\(p.title.stringValue)': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Resources: each column header's right edge matches the right edge of that column's value in every row, and the three
/// values in a row share one baseline. The headers are read from the header row and the private header labels.
fileprivate func apResources(_ root: NSView, _ app: App) -> APOut {
    var out = APOut()
    let pop = app.resourcesPop
    let usedHead = apWalk(root).compactMap { $0 as? NSTextField }.first(where: { $0.stringValue == L("res.col_used") && apOn($0) })
    let cpuHead = Mirror(reflecting: pop).descendant("cpuHead") as? NSTextField
    let memHead = Mirror(reflecting: pop).descendant("memHead") as? NSTextField
    var heads: [(String, NSRect)] = []
    for (name, field) in [("used", usedHead), ("cpu", cpuHead), ("mem", memHead)] {
        if let f = field, let r = apRect(f) { heads.append((name, r)) }
    }
    let rows = pop.resRows.filter { apOn($0) }
    if !rows.isEmpty && heads.count != 3 {
        out.bad.append("column headers not on screen (found \(heads.count) of 3)")
        return out
    }
    for row in rows {
        let values: [(String, NSTextField)] = [("used", row.used), ("cpu", row.cpu), ("mem", row.mem)]
        var bad: [String] = []
        var valueRects: [(String, NSRect, CGFloat?)] = []
        for (n, v) in values {
            guard let r = apRect(v) else { continue }
            valueRects.append((n, r, apBaseline(v)))
        }
        for (n, r, _) in valueRects {
            guard let head = heads.first(where: { $0.0 == n }) else { continue }
            if apFar(r.maxX, head.1.maxX) {
                bad.append("\(n) value right edge \(apF(r.maxX)) vs header \(apF(head.1.maxX))")
            }
        }
        let bases = valueRects.compactMap { $0.2 }
        if let b0 = bases.first, bases.contains(where: { apFar($0, b0) }) {
            bad.append("baselines differ (" + bases.map(apF).joined(separator: ", ") + ")")
        }
        out.checked += 1
        if !bad.isEmpty { out.bad.append("row '\(row.title.stringValue)': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Updates card (shown only when an update is available): title and text share a left padding, the buttons share one
/// centre line, and the left padding equals the right padding to the rightmost button.
fileprivate func apUpdatesCard(_ root: NSView) -> APOut {
    var out = APOut()
    let cards = apWalk(root).compactMap { $0 as? Surface }.filter { apOn($0) && $0.radius == 10 && $0.stroke != nil }
    for card in cards {
        guard let cr = apRect(card) else { continue }
        out.checked += 1
        let texts = apWalk(card).compactMap { $0 as? NSTextField }.filter { apOn($0) }
        let buttons = apWalk(card).compactMap { $0 as? HoverButton }.filter { apOn($0) }
        var bad: [String] = []
        if texts.count >= 2, let tr = apRect(texts[0]), let dr = apRect(texts[1]), apFar(tr.minX, dr.minX) {
            bad.append("title left \(apF(tr.minX)) vs text \(apF(dr.minX))")
        }
        let mids = buttons.compactMap { apRect($0)?.midY }
        if let m0 = mids.first, mids.contains(where: { apFar($0, m0) }) {
            bad.append("buttons on different centres (" + mids.map(apF).joined(separator: ", ") + ")")
        }
        let rightEdge = buttons.compactMap { apRect($0)?.maxX }.max()
        if let t = texts.first, let tr = apRect(t), let re = rightEdge {
            let left = tr.minX - cr.minX, right = cr.maxX - re
            if apFar(left, right) { bad.append("left padding \(apF(left)) vs right padding \(apF(right))") }
        }
        if !bad.isEmpty { out.bad.append("update card: " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Downloads rows: icon, name block and buttons share one centre line; names share one left edge.
fileprivate func apDownloadRows(_ root: NSView) -> APOut {
    var out = APOut()
    var leadRef: CGFloat?
    let rows = ((root as? NSStackView)?.arrangedSubviews ?? []).compactMap { $0 as? NSStackView }
        .filter { $0.orientation == .horizontal && $0.arrangedSubviews.first is NSImageView }
    for row in rows where apOn(row) {
        guard let icon = row.arrangedSubviews.first, let ir = apRect(icon),
              let text = row.arrangedSubviews.dropFirst().first(where: { $0 is NSStackView }), let tr = apRect(text) else { continue }
        out.checked += 1
        var bad: [String] = []
        let name = (text as? NSStackView)?.arrangedSubviews.compactMap { $0 as? NSTextField }.first
        if apFar(tr.midY, ir.midY) { bad.append("text centre \(apF(tr.midY)) vs icon \(apF(ir.midY))") }
        for b in row.arrangedSubviews where b is HoverButton {
            guard let br = apRect(b) else { continue }
            if apFar(br.midY, ir.midY) { bad.append("button centre \(apF(br.midY)) vs icon \(apF(ir.midY))") }
        }
        if let n = name, let nr = apRect(n) {
            if let ref = leadRef { if apFar(nr.minX, ref) { bad.append("name left \(apF(nr.minX)) vs \(apF(ref))") } } else { leadRef = nr.minX }
        }
        if !bad.isEmpty { out.bad.append("download '\(name?.stringValue ?? "")': " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Hairlines (1 pt Surfaces with a fill) span the popover's full width and sit on whole backing pixels.
fileprivate func apHairlines(_ root: NSView) -> APOut {
    var out = APOut()
    guard let host = apRect(root) else { return out }
    let scale = root.window?.backingScaleFactor ?? 1
    let lines = apWalk(root).compactMap { $0 as? Surface }.filter { apOn($0) && $0.fill != nil && $0 !== root }
    for l in lines {
        guard let lr = apRect(l), abs(lr.height - 1) < 0.01 else { continue }
        out.checked += 1
        var bad: [String] = []
        if apFar(lr.minX, host.minX) || apFar(lr.maxX, host.maxX) {
            bad.append("spans \(apF(lr.minX))-\(apF(lr.maxX)) of \(apF(host.minX))-\(apF(host.maxX))")
        }
        let px = lr.minY * scale
        if abs(px - px.rounded()) > 0.01 {
            bad.append(String(format: "y %.2f pt is %.2f px, not a whole pixel", Double(lr.minY), Double(px)))
        }
        if !bad.isEmpty { out.bad.append("hairline at y \(apF(lr.minY)): " + bad.joined(separator: ", ")) }
    }
    return out
}

/// Text fits its frame: a single line is at most as wide as its frame, a wrapped label at most as tall. Truncating
/// labels are skipped, because truncation is their job.
fileprivate func apClipping(_ root: NSView) -> APOut {
    var out = APOut()
    for t in apWalk(root).compactMap({ $0 as? NSTextField }).filter({ apOn($0) && !$0.stringValue.isEmpty }) {
        let mode = t.lineBreakMode
        if mode == .byTruncatingTail || mode == .byTruncatingMiddle || mode == .byTruncatingHead { continue }
        out.checked += 1
        let text = String(t.stringValue.prefix(40))
        if mode == .byWordWrapping {
            let need = t.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: t.bounds.width, height: 100000)).height ?? 0
            if need > t.bounds.height + 1 {
                out.bad.append("'\(text)' wraps to \(apF(need)) pt in a \(apF(t.bounds.height)) pt frame")
            }
        } else {
            let need = t.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: 100000, height: t.bounds.height)).width ?? 0
            if need > t.bounds.width + 1 {
                out.bad.append("'\(text)' is \(apF(need)) pt wide in a \(apF(t.bounds.width)) pt frame")
            }
        }
    }
    return out
}

// MARK: checks

extension SelfTest {
    static func seedAlign_popovers(_ app: App) {
        register("align-popovers-quick-panel-list-row-centre") { app, done in
            apRun(app, [apPlus()], done) { apListCentre(apListRows($0)) }
        }

        register("align-popovers-quick-panel-list-row-metrics") { app, done in
            apRun(app, [apPlus()], done) { apListMetrics(apListRows($0)) }
        }

        register("align-popovers-quick-panel-meter-rows") { app, done in
            apRun(app, [apPlus()], done) { apMeters($0) }
        }

        register("align-popovers-quick-panel-chips-and-tiles") { app, done in
            apRun(app, [apPlus()], done) { apChipsTiles($0) }
        }

        register("align-popovers-quick-panel-ask-field") { app, done in
            apRun(app, [apPlus()], done) { apAsk($0) }
        }

        register("align-popovers-tools-rows-keycaps") { app, done in
            apRun(app, [apTools()], done) { root in
                let rows = apListRows(root)
                return apSum([apListCentre(rows), apListMetrics(rows), apKeycaps(root)])
            }
        }

        register("align-popovers-status-rows-centre-and-columns") { app, done in
            apRun(app, [apPorts(), apConnections(), apRemote(), apUpdates()], done) { apStatusRows($0) }
        }

        register("align-popovers-usage-breakdown-baselines") { app, done in
            apRun(app, [apUsage()], done) { apUsageRows($0) }
        }

        register("align-popovers-resources-columns-vs-values") { app, done in
            apRun(app, [apResourcesPop()], done) { apResources($0, app) }
        }

        register("align-popovers-updates-card") { app, done in
            apRun(app, [apUpdates()], done) { apUpdatesCard($0) }
        }

        register("align-popovers-downloads-rows") { app, done in
            apRun(app, [apDownloads()], done) { apDownloadRows($0) }
        }

        register("align-popovers-hairlines-full-width-whole-pixel") { app, done in
            apRun(app, [apTools(), apPorts(), apConnections(), apRemote(), apResourcesPop(), apUsage(), apUpdates()], done) { apHairlines($0) }
        }

        register("align-popovers-text-not-clipped") { app, done in
            apRun(app, [apPlus(), apTools(), apPorts(), apConnections(), apRemote(), apResourcesPop(), apUsage(), apUpdates(), apDownloads()], done) { apClipping($0) }
        }
    }
}
