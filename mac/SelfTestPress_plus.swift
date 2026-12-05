import Cocoa

// Press checks for the "+" quick panel, one per button id. Each check opens the panel the way a click does, presses the
// control by its accessibility label (accessibilityPerformPress, the VoiceOver path; performClick for the switch), waits
// with expect, and asserts a visible effect: a new tab and its address, the focused address bar, a tab's pinned state,
// the engine flag, the blocking flag. Each check puts back what it changed and closes the panel before it reports.
//
// Skipped, because SelfTest.swift already has an equivalent check:
//   plus-chip-maps        -> plus-chip-maps-opens-maps
//   plus-row-mcp-setup    -> plus-mcp-setup-row-opens-config
//   plus-row-open-files   -> plus-open-files-opens-chosen
//   plus-row-block        -> plus-block-row-toggles-blocking
// (plus-row-block-switch is the NSSwitch inside the block row, a separate control, so it is checked here.)
//
// Wiring: seedChecks() in SelfTest.swift must call `seedPress_plus(app)` after its own registrations. This file does not
// edit SelfTest.swift.

extension SelfTest {
    // MARK: helpers (file-private: the "+" panel's view tree, the open-and-press path, the close-before-report wrap)

        /// Every view in the "+" panel, depth first. Empty when the panel has no content yet.
        fileprivate static func ppViews(_ app: App) -> [NSView] {
            func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
            guard let root = app.plus.contentViewController?.view else { return [] }
            return walk(root)
        }

        /// Presses the panel control with this accessibility label. False when no such control is in the panel.
        fileprivate static func ppPress(_ app: App, _ label: String) -> Bool {
            guard let p = ppViews(app).compactMap({ $0 as? Pressable }).first(where: { $0.accessibilityLabel() == label }) else {
                return false
            }
            return p.accessibilityPerformPress()
        }

        /// The Ask composer in the panel (its text view, send button and Return handling).
        fileprivate static func ppAsk(_ app: App) -> AskComposer? {
            ppViews(app).compactMap { $0 as? AskComposer }.first
        }

        /// Opens the "+" panel by clicking its button, then runs `body` once the panel is up. Fails if the button or panel is missing.
        fileprivate static func ppWithPanel(_ app: App, _ done: @escaping Done, _ body: @escaping (App, @escaping Done) -> Void) {
            guard let button = allViews(app).compactMap({ $0 as? NSButton }).first(where: { $0.action == #selector(App.togglePlus) }) else {
                return done(.fail("quick panel button not on screen"))
            }
            if app.plus.isShown { app.plus.performClose(nil) }
            button.performClick(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard app.plus.isShown else { return done(.fail("quick panel did not open")) }
                body(app, done)
            }
        }

        /// Wraps `done` so the panel is closed before the result is reported, whatever the outcome.
        fileprivate static func ppClosing(_ app: App, _ done: @escaping Done) -> Done {
            return { o in
                if app.plus.isShown { app.plus.performClose(nil) }
                done(o)
            }
        }

        /// A control that opens one new tab: passes when exactly one tab was added, it is selected, and the panel closed.
        /// The added tab is closed again afterwards.
        fileprivate static func ppOpensNewTab(_ app: App, _ done: @escaping Done, label: String, what: String) {
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                let before = app.tabs.count
                let pressed = ppPress(app, label)
                expect(within: 3, { app.tabs.count == before + 1 && app.cur == app.tabs.count - 1 && !app.plus.isShown },
                       pass: "\(what): one new tab, selected, panel closed",
                       fail: "pressed \(pressed), tabs \(before) -> \(app.tabs.count), panel shown \(app.plus.isShown)") { o in
                    if app.tabs.count == before + 1 { app.close(at: app.tabs.count - 1) }
                    finish(o)
                }
            }
        }

    static func seedPress_plus(_ app: App) {

        // MARK: tiles (the icon strip under the meters)

        register("press-plus-tile-stats") { app, done in
            ppOpensNewTab(app, done, label: L("tip.stats"), what: "stats tile")
        }

        register("press-plus-tile-pin") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                guard app.tabs.indices.contains(app.cur) else { return finish(.fail("no current tab to pin")) }
                let t = app.tab
                let before = t.pinned
                let pressed = ppPress(app, L("tip.pin"))
                expect(within: 2, { t.pinned != before },
                       pass: "pin tile: pinned \(before) -> \(t.pinned)",
                       fail: "pressed \(pressed), pinned stayed \(before)") { o in
                    if t.pinned != before { app.pin(t) }   // put the tab back as it was
                    finish(o)
                }
            }
        }

        register("press-plus-tile-engine") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                let before = app.bunMode
                // the tile's label shows the engine it would switch to from the current state
                let pressed = ppPress(app, before ? L("tip.engine_auto") : L("tip.engine_webkit"))
                expect(within: 2, { app.bunMode != before },
                       pass: "engine tile: bun mode \(before) -> \(app.bunMode)",
                       fail: "pressed \(pressed), bun mode stayed \(before)") { o in
                    if app.bunMode != before { app.toggleEngine() }   // put the engine back as it was
                    finish(o)
                }
            }
        }

        // MARK: chips (quick actions; the Ask question is cleared first so each chip opens its bare target)

        register("press-plus-chip-search") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                ppAsk(app)?.clear()
                let before = app.tabs.count
                let want = "https://search.flisk.si/"
                let pressed = ppPress(app, L("chip.search"))
                expect(within: 4, { app.tabs.count == before + 1 && address(app, app.tab).hasPrefix(want) },
                       pass: "search chip opened \(address(app, app.tab))",
                       fail: "pressed \(pressed), address \(address(app, app.tab)), tabs \(before) -> \(app.tabs.count)") { o in
                    if app.tabs.count == before + 1 { app.close(at: app.tabs.count - 1) }
                    finish(o)
                }
            }
        }

        register("press-plus-chip-weather") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                ppAsk(app)?.clear()
                let before = app.tabs.count
                let want = searchURL("weather")?.absoluteString ?? ""
                let pressed = ppPress(app, L("chip.weather"))
                expect(within: 4, { !want.isEmpty && app.tabs.count == before + 1 && address(app, app.tab).hasPrefix(want) },
                       pass: "weather chip opened \(address(app, app.tab))",
                       fail: "pressed \(pressed), want \(want), address \(address(app, app.tab)), tabs \(before) -> \(app.tabs.count)") { o in
                    if app.tabs.count == before + 1 { app.close(at: app.tabs.count - 1) }
                    finish(o)
                }
            }
        }

        register("press-plus-chip-website") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                ppAsk(app)?.clear()   // an empty question: the chip puts the cursor in the address bar
                let before = app.tabs.count
                let pressed = ppPress(app, L("chip.website"))
                expect(within: 2, { app.bar.currentEditor() != nil && app.tabs.count == before },
                       pass: "address bar has focus, no tab opened",
                       fail: "pressed \(pressed), tabs \(before) -> \(app.tabs.count), address bar not focused") { o in
                    app.window.makeFirstResponder(app.tab.web)   // hand focus back to the page
                    finish(o)
                }
            }
        }

        // MARK: rows

        register("press-plus-row-stats") { app, done in
            ppOpensNewTab(app, done, label: L("plus.stats"), what: "stats row")
        }

        register("press-plus-row-block-switch") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                guard let sw = ppViews(app).compactMap({ $0 as? NSSwitch }).first else {
                    return finish(.fail("blocking switch not in the panel"))
                }
                let before = app.blocking
                sw.performClick(nil)   // the switch's own action, as a click on it sends
                expect(within: 3, {
                    app.blocking != before && ppViews(app).compactMap({ $0 as? NSSwitch }).first?.state == (app.blocking ? .on : .off)
                }, pass: "blocking switch: \(before) -> \(app.blocking), switch shows the new state",
                   fail: "blocking stayed \(before), switch state \(sw.state.rawValue)") { o in
                    if app.blocking != before { app.toggleBlocking() }   // put the user's setting back
                    finish(o)
                }
            }
        }

        // MARK: Ask composer (the text field at the bottom of the panel)

        register("press-plus-ask-send") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                guard let ask = ppAsk(app) else { return finish(.fail("Ask composer not in the panel")) }
                ask.text.string = "selftest question"
                ask.textDidChange(Notification(name: NSText.didChangeNotification))
                let before = app.tabs.count
                let pressed = ppPress(app, L("tip.send"))
                expect(within: 5, {
                    app.tabs.count == before + 1 && address(app, app.tab).hasPrefix("https://chat.flisk.si/?mode=search&q=")
                }, pass: "send opened \(address(app, app.tab))",
                   fail: "pressed \(pressed), address \(address(app, app.tab)), tabs \(before) -> \(app.tabs.count)") { o in
                    if app.tabs.count == before + 1 { app.close(at: app.tabs.count - 1) }
                    finish(o)
                }
            }
        }

        register("press-plus-ask-return") { app, done in
            ppWithPanel(app, done) { app, done in
                let finish = ppClosing(app, done)
                guard let ask = ppAsk(app) else { return finish(.fail("Ask composer not in the panel")) }
                ask.text.string = "selftest question"
                ask.textDidChange(Notification(name: NSText.didChangeNotification))
                let before = app.tabs.count
                // Return in the composer goes through its text view delegate, the same path the keyboard takes
                _ = ask.textView(ask.text, doCommandBy: #selector(NSResponder.insertNewline(_:)))
                expect(within: 5, {
                    app.tabs.count == before + 1 && address(app, app.tab).hasPrefix("https://chat.flisk.si/?mode=search&q=")
                }, pass: "Return opened \(address(app, app.tab))",
                   fail: "address \(address(app, app.tab)), tabs \(before) -> \(app.tabs.count)") { o in
                    if app.tabs.count == before + 1 { app.close(at: app.tabs.count - 1) }
                    finish(o)
                }
            }
        }
    }
}
