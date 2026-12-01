import Cocoa
import WebKit

// Press checks for the status area: the status bar (engine, trackers and refresh pills, and the eight chips) and the
// controls inside the Keep Awake menu, Updates, Ports, Connections, Remote and profile menu.
//
// Each check presses its control the way a user does (accessibilityPerformPress on a Pressable, performClick on a
// button, a mouse-down on a stat pill, a menu item's action) and then waits with expect or psWait for a visible effect
// before it reports. A control that cannot be found fails the check.
//
// Skipped ids: none. SelfTest.swift has related checks (ports-chip-click-closes-open-popover, usage-chip-*,
// resources-engine-row-opens-connections, updates-card-button-says-what-it-does), but none presses these controls.
//
// Wiring-only checks (the control is found, enabled and given its action, but not pressed, because a press would block
// on a modal sheet or open something outside the app): profile-menu-new (NSAlert.runModal),
// profile-menu-signin-flisk (opens the Flisk sign-in window), updates-notes (opens the default browser).
//
// Keep Awake's span and Off items are sent their menu actions directly: the chip's menu pops up modally.
// The remote-connect check runs `ssh <first Host in ~/.ssh/config>` in the terminal and cancels it with Ctrl-C after 1 s.
//
// Cleanup: each check closes the popovers it opened, stops keep-awake it started, puts back the engine, blocking,
// terminal pane, profile and clipboard settings, closes the tabs it opened, restores the update rows it injected and
// clears any line it typed into the terminal (Ctrl-U; no Return is ever sent except by the ssh connect path).
//
// Registered by seedPress_status(app). Call it from seedChecks() after `checks = []`.

// MARK: helpers (file-private)

fileprivate func psWalk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(psWalk) }

/// The time origin of the page's current document, or nil when the page cannot run script yet.
fileprivate func psDocumentStamp(_ w: WKWebView, _ got: @escaping (String?) -> Void) {
    w.evaluateJavaScript("String(performance.timeOrigin)") { v, _ in got(v as? String) }
}

/// Polls the document stamp every 0.1 s; `done` gets true once it differs from `before` (a new document), false at the deadline.
fileprivate func psDocumentStampChanged(_ w: WKWebView, from before: String?, within: TimeInterval, _ done: @escaping (Bool) -> Void) {
    let deadline = Date().addingTimeInterval(within)
    func tick() {
        psDocumentStamp(w) { now in
            if let now = now, now != before { done(true) }
            else if Date() >= deadline { done(false) }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick) }
        }
    }
    tick()
}

fileprivate func psVisible(_ v: NSView) -> Bool { v.window != nil && !v.isHiddenOrHasHiddenAncestor }

fileprivate func psRoot(_ p: NSPopover) -> NSView? { p.contentViewController?.view }

/// Polls every 0.1 s for up to `within` seconds; `done` gets the first non-nil value, or nil at the deadline.
fileprivate func psWait<T>(_ within: TimeInterval, _ find: @escaping () -> T?, _ done: @escaping (T?) -> Void) {
    let deadline = Date().addingTimeInterval(within)
    func tick() {
        if let v = find() { done(v) }
        else if Date() >= deadline { done(nil) }
        else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: tick) }
    }
    tick()
}

/// A button (HoverButton from textBtn or iconBtn) by its accessibility label, which the UI sets to the same L() string.
fileprivate func psButton(_ root: NSView?, _ label: String) -> HoverButton? {
    guard let root = root else { return nil }
    return psWalk(root).compactMap { $0 as? HoverButton }.first { $0.accessibilityLabel() == label && psVisible($0) }
}

/// Any visible view by accessibility label (used for the Ports disclosure row, a Pressable).
fileprivate func psAX(_ root: NSView?, _ label: String) -> NSView? {
    guard let root = root else { return nil }
    return psWalk(root).first { $0.accessibilityLabel() == label && psVisible($0) }
}

fileprivate func psHasText(_ root: NSView?, _ text: String) -> Bool {
    guard let root = root else { return false }
    return psWalk(root).contains { ($0 as? NSTextField)?.stringValue == text }
}

/// A Pressable row that shows `text` in one of its labels (Connections setup row).
fileprivate func psRow(_ root: NSView?, containing text: String) -> Pressable? {
    guard let root = root else { return nil }
    return psWalk(root).compactMap { $0 as? Pressable }.first { p in psVisible(p) && psHasText(p, text) }
}

/// The Ports row for a listener of ours: its tooltip carries the 127.0.0.1 address it copies.
fileprivate func psOursRow(_ root: NSView?) -> Pressable? {
    guard let root = root else { return nil }
    return psWalk(root).compactMap { $0 as? Pressable }.first { psVisible($0) && ($0.toolTip ?? "").contains("127.0.0.1:") }
}

/// The Ports "open in a tab" button of a terminal-owned listener.
fileprivate func psOpenButton(_ root: NSView?) -> HoverButton? {
    guard let root = root else { return nil }
    return psWalk(root).compactMap { $0 as? HoverButton }.first { psVisible($0) && ($0.toolTip ?? "").contains("http://127.0.0.1:") }
}

/// The Ports "other local ports" list (a ScrollList), and whether it is expanded.
fileprivate func psOthers(_ root: NSView?) -> ScrollList? {
    guard let root = root else { return nil }
    return psWalk(root).compactMap { $0 as? ScrollList }.first
}
fileprivate func psOthersOpen(_ root: NSView?) -> Bool { !(psOthers(root)?.isHidden ?? true) }

fileprivate func psOtherRow(_ root: NSView?) -> Pressable? {
    guard psOthersOpen(root), let list = psOthers(root) else { return nil }
    return list.stack.arrangedSubviews.compactMap { $0 as? Pressable }.first { psVisible($0) }
}

/// The Ports footer label, which holds the scan time. It is private to PortsPopover, so it is read by name.
fileprivate func psFooter(_ p: PortsPopover) -> NSTextField? { Mirror(reflecting: p).descendant("footer") as? NSTextField }

fileprivate func psHMS(_ d: Date) -> String {
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f.string(from: d)
}

fileprivate func psClipboard() -> String { NSPasteboard.general.string(forType: .string) ?? "" }
fileprivate func psSetClipboard(_ s: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string) }

/// Sends terminal input (base64, the same way the status popovers do). Nothing here sends a newline unless asked to.
fileprivate func psTerm(_ app: App, _ s: String) { app.term.send(["t": "in", "d": Data(s.utf8).base64EncodedString()]) }

/// A mouse-down on a view that handles it directly (the stat pills), as the user's click does.
fileprivate func psClick(_ v: NSView) -> Bool {
    guard let e = NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                     context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
    v.mouseDown(with: e); return true
}

/// Calls `go` once no Updates check is running. A running check shows its row as "checking" and, when it ends, replaces
/// the update info, so a check that injects a card must wait for it. `go` gets false when one is still running at the deadline.
fileprivate func psUpdatesIdle(_ app: App, within: TimeInterval, _ go: @escaping (Bool) -> Void) {
    psWait(within, { () -> Bool? in
        let running = (Mirror(reflecting: app.updatesPop).descendant("checking") as? Set<String>) ?? []
        return running.isEmpty ? true : nil
    }) { idle in go(idle == true) }
}

/// Presses a status chip, closing its popover first if it is open, so the press always opens it.
fileprivate func psOpen(_ app: App, _ key: String, _ pop: NSPopover) -> Bool {
    guard let chip = app.statusBar.chips[key] else { return false }
    // close() is immediate. performClose() animates, so isShown can stay true for a moment and the press below would
    // see an open popover and close it again.
    if pop.isShown { pop.close() }
    _ = chip.accessibilityPerformPress()
    return true
}

/// Makes sure the Ports popover lists a listener of ours. If none is listed, starts a small server in the Terminal pane
/// (bound to 127.0.0.1; a child of the shell, so the scan counts it as the terminal's) and waits for it to show. `ready`
/// gets the stop function to call after the check and whether a listener of ours is listed. The popover is open on return.
fileprivate func psEnsureOurs(_ app: App, _ ready: @escaping (_ stop: @escaping () -> Void, _ ok: Bool) -> Void) {
    _ = psOpen(app, "ports", app.portsPop)
    psWait(0.3, { () -> Pressable? in psOursRow(psRoot(app.portsPop)) }) { existing in
        if existing != nil { return ready({}, true) }
        let termWas = app.term.shown, visibleWas = app.visibleTerminal
        if !visibleWas { app.setPane(.terminal, on: true) } else if !app.term.shown { app.term.show() }
        let port = 8765
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            psTerm(app, "python3 -m http.server \(port) --bind 127.0.0.1\n")
            var ticks = 0
            psWait(8, { () -> Pressable? in
                // the popover rescans every 3 s; a scan on each second of waiting shows the server sooner
                ticks += 1; if ticks % 10 == 0 { app.portsPop.refresh() }
                return psOursRow(psRoot(app.portsPop))
            }) { row in
                let stop: () -> Void = {
                    psTerm(app, "\u{03}")                             // Ctrl-C ends the server
                    psTerm(app, "\u{15}")                             // Ctrl-U clears anything typed after it
                    if !termWas { app.setPane(.terminal, on: false) }
                }
                ready(stop, row != nil)
            }
        }
    }
}

/// Presses a chip whose only effect is its popover opening, then closes the popover.
fileprivate func psChipOpens(_ app: App, _ key: String, _ pop: NSPopover, _ done: @escaping SelfTest.Done) {
    guard psOpen(app, key, pop) else { return done(.fail("\(key) chip is not in the status bar")) }
    let chip = app.statusBar.chips[key]
    let state = "popover shown \(pop.isShown), chip in window \(chip?.window != nil), chip hidden \(chip?.isHiddenOrHasHiddenAncestor ?? true), chip frame \(chip?.frame ?? .zero), just closed \(PopoverToggle.justClosed(pop))"
    SelfTest.expect(within: 2, { pop.isShown }, pass: "\(key) chip opened its popover", fail: "\(key) chip opened no popover (\(state))") { o in
        pop.performClose(nil); done(o)
    }
}

/// A tab created by the check: any tab that was not there before it ran.
fileprivate func psNewTabIndex(_ app: App, _ before: Set<ObjectIdentifier>) -> Int? {
    app.tabs.firstIndex { !before.contains(ObjectIdentifier($0)) }
}

extension SelfTest {
    static func seedPress_status(_ app: App) {

        // MARK: status bar in view

        register("press-status-bar-visible") { app, done in
            // The layout-key checks end on the last layout (L), which has no sidebar and hides the status bar, so every
            // chip below was out of view. Go back to layout A, which has both.
            if app.statusBar.isHidden { app.switchLayout(.A) }
            expect(within: 2, { !app.statusBar.isHidden }, pass: "status bar shown in layout \(app.curLayout.key)",
                   fail: "status bar still hidden in layout \(app.curLayout.key)", done)
        }

        // MARK: Keep Awake

        register("press-keepawake-chip") { app, done in
            guard let chip = app.statusBar.chips["keepAwake"] else { return done(.fail("keep-awake chip is not in the status bar")) }
            app.keepAwake.stop()
            _ = chip.accessibilityPerformPress()
            expect(within: 2, { app.keepAwake.isOn }, pass: "chip started keep-awake (caffeinate running)",
                   fail: "chip did not start keep-awake") { o in
                app.keepAwake.stop(); done(o)
            }
        }

        register("press-keepawake-menu-span") { app, done in
            guard let idx = KeepAwake.Span.allCases.firstIndex(of: .h1) else { return done(.fail("no 1-hour span")) }
            app.keepAwake.stop()
            // the chip's span menu pops up modally, so its item gets the action the menu would send
            let item = NSMenuItem(title: KeepAwake.Span.h1.title, action: #selector(App.awakeSpan(_:)), keyEquivalent: "")
            item.target = app; item.tag = idx
            _ = NSApp.sendAction(#selector(App.awakeSpan(_:)), to: app, from: item)
            expect(within: 2, { app.keepAwake.isOn && app.keepAwake.until != nil },
                   pass: "1-hour span started keep-awake with a timer", fail: "1-hour span did not start keep-awake") { o in
                app.keepAwake.stop(); done(o)
            }
        }

        register("press-keepawake-menu-off") { app, done in
            app.keepAwake.start(.untilOff)
            guard app.keepAwake.isOn else { return done(.fail("could not start keep-awake to switch off")) }
            let item = NSMenuItem(title: L("awake.off"), action: #selector(App.awakeOff), keyEquivalent: "")
            item.target = app
            _ = NSApp.sendAction(#selector(App.awakeOff), to: app, from: item)
            expect(within: 2, { !app.keepAwake.isOn }, pass: "Off item stopped keep-awake",
                   fail: "Off item left keep-awake running") { o in
                app.keepAwake.stop(); done(o)
            }
        }

        // MARK: Updates

        register("press-updates-chip") { app, done in
            psChipOpens(app, "updates", app.updatesPop, done)
        }

        register("press-updates-check") { app, done in
            // Check runs a network request; this only checks that the press starts it (the row shows "checking").
            guard psOpen(app, "updates", app.updatesPop) else { return done(.fail("updates chip is not in the status bar")) }
            psWait(2, { () -> HoverButton? in psButton(psRoot(app.updatesPop), L("upd.check")) }) { b in
                guard let b = b else { app.updatesPop.performClose(nil); return done(.fail("no Check button on the Updates popover")) }
                b.performClick(nil)
                expect(within: 2, { psHasText(psRoot(app.updatesPop), L("upd.checking")) },
                       pass: "Check started and the row shows it is checking",
                       fail: "Check did not change the row to checking") { o in
                    app.updatesPop.performClose(nil); done(o)
                }
            }
        }

        register("press-updates-notes") { app, done in
            psUpdatesIdle(app, within: 10) { idle in
                guard idle else { return done(.fail("an update check is still running after 10 s")) }
                // Wiring only: the notes button opens the default browser, so it is not pressed.
                let saved = app.updateInfos
                app.updateInfos.removeAll { $0.name == "Bun" }; app.updateInfos.append(UpdateInfo(name: "Bun", current: "1.0.0", latest: "1.1.0", behind: 1, checkedAt: Date(),
                                                  error: nil, notes: URL(string: "https://example.invalid/release-notes")))
                guard psOpen(app, "updates", app.updatesPop) else { app.updateInfos = saved; return done(.fail("updates chip is not in the status bar")) }
                psWait(2, { () -> HoverButton? in psButton(psRoot(app.updatesPop), L("upd.notes")) }) { b in
                    app.updateInfos = saved; app.updatesPop.performClose(nil)
                    guard let b = b, b.isEnabled, b.onClick != nil else { return done(.fail("Release notes button missing or not wired")) }
                    done(.pass("Release notes button is on the update card and wired to its link (not pressed: it opens the browser)"))
                }
            }
        }

        register("press-updates-type-upgrade") { app, done in
            psUpdatesIdle(app, within: 10) { idle in
                guard idle else { return done(.fail("an update check is still running after 10 s")) }
                // Type button: closes the popover, shows the terminal and types the upgrade command with no Return.
                let saved = app.updateInfos, termWas = app.term.shown
                func restore() { app.updateInfos = saved }
                app.updateInfos.removeAll { $0.name == "Bun" }; app.updateInfos.append(UpdateInfo(name: "Bun", current: "1.0.0", latest: "1.1.0", behind: 1, checkedAt: Date(),
                                                  error: nil, notes: nil))
                guard psOpen(app, "updates", app.updatesPop) else { restore(); return done(.fail("updates chip is not in the status bar")) }
                psWait(2, { () -> HoverButton? in psButton(psRoot(app.updatesPop), L("upd.type_term")) }) { b in
                    guard let b = b else { app.updatesPop.performClose(nil); restore(); return done(.fail("no update card with a type button")) }
                    b.performClick(nil)
                    expect(within: 2, { !app.updatesPop.isShown && app.term.shown },
                           pass: "type button closed the popover and showed the terminal",
                           fail: "type button did not show the terminal") { o in
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                            psTerm(app, "\u{15}")                        // Ctrl-U: clear the typed line; nothing ran
                            if !termWas { app.setPane(.terminal, on: false) }
                            restore()
                            done(o)
                        }
                    }
                }
            }
        }

        // MARK: Terminal, Resources

        register("press-terminal-chip") { app, done in
            guard let chip = app.statusBar.chips["terminal"] else { return done(.fail("terminal chip is not in the status bar")) }
            let was = app.term.shown
            if was { app.setPane(.terminal, on: false) }
            _ = chip.accessibilityPerformPress()
            expect(within: 2, { app.term.shown }, pass: "terminal chip showed the terminal pane",
                   fail: "terminal chip did not show the terminal pane") { o in
                if app.term.shown != was { app.setPane(.terminal, on: was) }
                done(o)
            }
        }

        register("press-resources-chip") { app, done in
            psChipOpens(app, "resources", app.resourcesPop, done)
        }

        // MARK: Ports

        register("press-ports-chip") { app, done in
            psChipOpens(app, "ports", app.portsPop, done)
        }

        register("press-ports-row-copy") { app, done in
            let saved = psClipboard()
            psEnsureOurs(app) { stop, listed in
                guard listed else {
                    app.portsPop.performClose(nil); psSetClipboard(saved); stop()
                    return done(.fail("no listener of ours on the Ports popover within 8 s"))
                }
                psWait(5, { () -> Pressable? in psOursRow(psRoot(app.portsPop)) }) { row in
                    guard let row = row else {
                        app.portsPop.performClose(nil); psSetClipboard(saved); stop()
                        return done(.fail("listener of ours disappeared from the Ports popover"))
                    }
                    psSetClipboard("")
                    _ = row.accessibilityPerformPress()
                    expect(within: 2, { psClipboard().hasPrefix("127.0.0.1:") },
                           pass: "listener row copied its 127.0.0.1 address to the clipboard",
                           fail: "listener row did not copy its address") { o in
                        psSetClipboard(saved); app.portsPop.performClose(nil); stop()
                        done(o)
                    }
                }
            }
        }

        register("press-ports-disclosure") { app, done in
            guard psOpen(app, "ports", app.portsPop) else { return done(.fail("ports chip is not in the status bar")) }
            psWait(2, { () -> NSView? in psAX(psRoot(app.portsPop), L("pop.ports_other")) }) { disc in
                guard let disc = disc else { app.portsPop.performClose(nil); return done(.fail("Other local ports disclosure not on screen")) }
                let wasOpen = psOthersOpen(psRoot(app.portsPop))
                _ = disc.accessibilityPerformPress()
                expect(within: 2, { psOthersOpen(psRoot(app.portsPop)) == !wasOpen },
                       pass: wasOpen ? "disclosure collapsed the other ports list" : "disclosure expanded the other ports list",
                       fail: "disclosure did not change the other ports list") { o in
                    app.portsPop.performClose(nil); done(o)
                }
            }
        }

        register("press-ports-row-other") { app, done in
            let saved = psClipboard()
            guard psOpen(app, "ports", app.portsPop) else { return done(.fail("ports chip is not in the status bar")) }
            psWait(2, { () -> NSView? in psAX(psRoot(app.portsPop), L("pop.ports_other")) }) { disc in
                guard let disc = disc else { app.portsPop.performClose(nil); return done(.fail("Other local ports disclosure not on screen")) }
                if !psOthersOpen(psRoot(app.portsPop)) { _ = disc.accessibilityPerformPress() }
                psWait(4, { () -> Pressable? in psOtherRow(psRoot(app.portsPop)) }) { row in
                    guard let row = row else {
                        app.portsPop.performClose(nil); psSetClipboard(saved)
                        return done(.fail("no other local port listed within 4 s"))
                    }
                    psSetClipboard("")
                    _ = row.accessibilityPerformPress()
                    expect(within: 1.5, { Int(psClipboard()) != nil },
                           pass: "other-port row copied its port number",
                           fail: "other-port row did not copy a port number") { o in
                        psSetClipboard(saved); app.portsPop.performClose(nil); done(o)
                    }
                }
            }
        }

        register("press-ports-rescan") { app, done in
            guard psOpen(app, "ports", app.portsPop) else { return done(.fail("ports chip is not in the status bar")) }
            // wait for the open-time scan to finish, so the rescan below is the one being measured
            psWait(3, { () -> Bool? in
                guard let f = psFooter(app.portsPop) else { return nil }
                return f.stringValue != L("pop.scanning") ? true : nil
            }) { ready in
                guard ready == true, let b = psButton(psRoot(app.portsPop), L("tip.rescan")) else {
                    app.portsPop.performClose(nil)
                    return done(.fail("Ports scan never finished, or no rescan button"))
                }
                let t0 = Date()
                b.performClick(nil)
                // the footer shows the time the scan finished, so it reads a second from t0 up to 6 s later
                expect(within: 3, {
                    guard let s = psFooter(app.portsPop)?.stringValue else { return false }
                    return (0...6).contains { k in s == L("pop.ports_footer", ["time": psHMS(t0.addingTimeInterval(TimeInterval(k)))]) }
                }, pass: "rescan rewrote the footer with the new scan time",
                   fail: "rescan did not update the footer time") { o in
                    app.portsPop.performClose(nil); done(o)
                }
            }
        }

        register("press-ports-row-open") { app, done in
            psEnsureOurs(app) { stop, listed in
                psWait(listed ? 4 : 0.1, { () -> HoverButton? in psOpenButton(psRoot(app.portsPop)) }) { b in
                    guard let b = b else {
                        app.portsPop.performClose(nil); stop()
                        return done(.fail("no port owned by the terminal to open (its server did not show within 8 s)"))
                    }
                    let ids = Set(app.tabs.map { ObjectIdentifier($0) }), n = app.tabs.count
                    b.performClick(nil)
                    expect(within: 2, {
                        app.tabs.count == n + 1 && !ids.contains(ObjectIdentifier(app.tab))
                            && SelfTest.address(app, app.tab).hasPrefix("http://127.0.0.1:")
                    }, pass: "open button opened the port in a new selected tab",
                       fail: "open button did not open the port in a new tab") { o in
                        if let i = psNewTabIndex(app, ids) { app.close(at: i) }
                        app.portsPop.performClose(nil); stop()
                        done(o)
                    }
                }
            }
        }

        // MARK: Connections

        register("press-connections-chip") { app, done in
            psChipOpens(app, "connections", app.connectionsPop, done)
        }

        register("press-connections-setup") { app, done in
            guard psOpen(app, "connections", app.connectionsPop) else { return done(.fail("connections chip is not in the status bar")) }
            psWait(2, { () -> Pressable? in psRow(psRoot(app.connectionsPop), containing: L("conn.mcp_setup")) }) { row in
                guard let row = row else { app.connectionsPop.performClose(nil); return done(.fail("MCP setup row not on the Connections popover")) }
                let ids = Set(app.tabs.map { ObjectIdentifier($0) }), n = app.tabs.count
                _ = row.accessibilityPerformPress()
                expect(within: 2, { app.tabs.count == n + 1 && !ids.contains(ObjectIdentifier(app.tab)) },
                       pass: "MCP setup opened a new tab with the config",
                       fail: "MCP setup opened no new tab") { o in
                    if let i = psNewTabIndex(app, ids) { app.close(at: i) }
                    done(o)
                }
            }
        }

        register("press-connections-row-action") { app, done in
            let saved = psClipboard()
            guard psOpen(app, "connections", app.connectionsPop) else { return done(.fail("connections chip is not in the status bar")) }
            psWait(2, { () -> HoverButton? in psButton(psRoot(app.connectionsPop), L("conn.copy_config")) }) { b in
                guard let b = b else { app.connectionsPop.performClose(nil); return done(.fail("no Copy config action on the MCP row")) }
                psSetClipboard("")
                b.performClick(nil)
                expect(within: 2, { psClipboard().contains("mcpServers") },
                       pass: "row action copied the MCP config to the clipboard",
                       fail: "row action did not copy the MCP config") { o in
                    psSetClipboard(saved); app.connectionsPop.performClose(nil); done(o)
                }
            }
        }

        // MARK: Remote

        register("press-remote-chip") { app, done in
            psChipOpens(app, "remote", app.remotePop, done)
        }

        register("press-remote-connect") { app, done in
            guard psOpen(app, "remote", app.remotePop) else { return done(.fail("remote chip is not in the status bar")) }
            psWait(2, { () -> HoverButton? in psButton(psRoot(app.remotePop), L("remote.connect")) }) { b in
                guard let b = b else { app.remotePop.performClose(nil); return done(.fail("no Host in ~/.ssh/config to connect to")) }
                let termWas = app.term.shown
                b.performClick(nil)
                expect(within: 2, { app.term.shown }, pass: "Connect showed the terminal and started ssh",
                       fail: "Connect did not show the terminal") { o in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        psTerm(app, "\u{3}")                          // Ctrl-C: cancel the ssh that Connect started
                        if !termWas { app.setPane(.terminal, on: false) }
                        done(o)
                    }
                }
            }
        }

        // MARK: status bar pills and refresh

        register("press-status-engine-pill") { app, done in
            let before = app.bunMode
            guard psClick(app.statusBar.engine) else { return done(.fail("could not send the click to the engine pill")) }
            expect(within: 2, { app.bunMode != before },
                   pass: "engine pill switched the engine to \(app.bunMode ? "Bun" : "WebKit")",
                   fail: "engine pill did not change the engine mode") { o in
                if app.bunMode != before { app.toggleEngine() }   // put the user's engine back
                done(o)
            }
        }

        register("press-status-trackers-pill") { app, done in
            let before = app.blocking
            guard psClick(app.statusBar.trackers) else { return done(.fail("could not send the click to the trackers pill")) }
            expect(within: 2, { app.blocking != before },
                   pass: "trackers pill switched blocking \(app.blocking ? "on" : "off")",
                   fail: "trackers pill did not change blocking") { o in
                if app.blocking != before { app.toggleBlocking() }   // put the user's setting back
                done(o)
            }
        }

        register("press-status-refresh") { app, done in
            psWait(3, { () -> Bool? in app.tab.web.isLoading ? nil : true }) { idle in
                guard idle == true else { return done(.fail("page still loading after 3 s, so refresh would stop it, not reload")) }
                let web = app.tab.web
                // A reload makes a new document, which has a new time origin. isLoading is too brief to poll for on a
                // local page, so the check watches the document instead.
                psDocumentStamp(web) { before in
                    app.statusBar.refresh.performClick(nil)
                    psDocumentStampChanged(web, from: before, within: 3) { changed in
                        done(changed ? .pass("refresh reloaded the page (new document)")
                                     : .fail("refresh started no reload (document stamp \(before ?? "nil") unchanged, web url \(web.url?.absoluteString ?? "nil"))"))
                    }
                }
            }
        }

        // MARK: profile menu

        register("press-profile-menu-item") { app, done in
            let store = ProfileStore.shared, origin = store.currentID
            guard let item = app.profileMenu().items.first(where: { $0.action == #selector(App.pickProfile(_:)) && $0.state == .off }) else {
                return done(.fail("only one profile, so no other profile item to switch to"))
            }
            let target = (item.representedObject as? String).flatMap { UUID(uuidString: $0) }
            _ = NSApp.sendAction(item.action!, to: item.target, from: item)
            expect(within: 3, { store.currentID == target },
                   pass: "profile item switched to the chosen profile",
                   fail: "profile item did not switch profile") { o in
                // switch back to the profile the user had
                if let back = app.profileMenu().items.first(where: { ($0.representedObject as? String) == origin.uuidString }) {
                    _ = NSApp.sendAction(back.action!, to: back.target, from: back)
                }
                done(o)
            }
        }

        register("press-profile-menu-new") { app, done in
            // Wiring only: New Profile runs an NSAlert modal, which would block the self-test.
            guard let item = app.profileMenu().items.first(where: { $0.action == #selector(App.newProfile) }) else {
                return done(.fail("New Profile item is missing from the profile menu"))
            }
            done(item.isEnabled && item.target != nil
                 ? .pass("New Profile item is enabled and wired to newProfile (not pressed: it opens a modal sheet)")
                 : .fail("New Profile item is disabled or has no target"))
        }

        register("press-profile-menu-signin-flisk") { app, done in
            // Wiring only: Sign in with Flisk opens a sign-in window and a network login, which the self-test does not start.
            guard let item = app.profileMenu().items.first(where: { $0.action == #selector(App.signInWithFlisk) }) else {
                return done(.fail("Sign in with Flisk item is missing from the profile menu"))
            }
            done(item.isEnabled && item.target != nil
                 ? .pass("Sign in with Flisk item is enabled and wired to signInWithFlisk (not pressed: it opens a sign-in window)")
                 : .fail("Sign in with Flisk item is disabled or has no target"))
        }
    }
}
