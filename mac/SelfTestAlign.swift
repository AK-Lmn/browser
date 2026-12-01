import Cocoa

// Alignment checks: every control in a row must share one centre line (within 1 pt), measured on screen, not read from constraints.
extension SelfTest {
    /// A view's vertical centre measured from the window's top edge.
    static func centreFromTop(_ v: NSView) -> CGFloat? {
        guard let w = v.window, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return w.frame.height - v.convert(v.bounds, to: nil).midY
    }

    static func seedAlign(_ app: App) {
        register("align-traffic-lights-on-toolbar-centre") { app, done in
            TrafficLights.align(app.window)
            guard let tl = TrafficLights.centreY(app.window), let t = centreFromTop(app.toolbar.toggle) else { return done(.fail("traffic lights or the sidebar toggle not on screen")) }
            done(abs(tl - t) <= 1 ? .pass("traffic lights centre \(tl) pt, toolbar icons \(t) pt")
                                  : .fail("traffic lights centre \(tl) pt from the top, toolbar icons \(t) pt"))
        }

        register("align-toolbar-controls-share-one-centre") { app, done in
            let tb = app.toolbar
            let named: [(String, NSView)] = [("sidebar", tb.toggle), ("back", tb.back), ("forward", tb.forward), ("reload", tb.reload),
                                             ("address box", tb.box), ("address text", tb.url), ("device", tb.device),
                                             ("downloads", tb.downloads), ("tools", tb.tools), ("chat", tb.chat)]
            let centres = named.compactMap { n, v in centreFromTop(v).map { (n, $0) } }
            guard let ref = centres.first?.1 else { return done(.fail("toolbar not on screen")) }
            let off = centres.filter { abs($0.1 - ref) > 1 }
            done(off.isEmpty ? .pass("\(centres.count) toolbar controls on one centre line (\(ref) pt)")
                             : .fail("off the line (\(ref) pt): " + off.map { "\($0.0) \($0.1)" }.joined(separator: ", ")))
        }
    }
}
