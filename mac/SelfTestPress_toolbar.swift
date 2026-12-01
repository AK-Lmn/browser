import Cocoa
import WebKit

// Press checks for the page toolbar: its buttons (PageToolbar in Chrome.swift), the usage popover's Refresh (Status.swift),
// the find bar (Find.swift) and the downloads popover (Downloads.swift). Each check presses the control the way a user does
// (accessibilityPerformPress on the button, a focus click on the address field, the find action from the menu), waits with
// expect, asserts a visible effect, and puts the state back before it calls done.
//
// Skipped ids (SelfTest.swift already has an equivalent check):
//   usage-chip            -> usage-chip-opens-breakdown (the chip's onClick is toggleUsage, the same call that check makes)
//   toolbar-private-badge -> private-badge-is-a-label-not-a-button (the badge is a label, not a control)
//
// Downloads: Clear finished, Cancel and Show in Finder exist only on a download row. A row needs a live WKDownload, which a
// self-test cannot make without downloading a file, so those three checks fail with that reason when no row is on screen.

extension SelfTest {

    // MARK: helpers

    /// The view when it is on screen, else nil.
    private static func tbOnScreen(_ v: NSView?) -> NSView? {
        guard let v = v, v.window != nil, !v.isHiddenOrHasHiddenAncestor else { return nil }
        return v
    }

    /// `root` and every view under it, depth first.
    private static func tbSubtree(_ root: NSView?) -> [NSView] {
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        return root.map(walk) ?? []
    }

    /// The button under `root` whose accessibility label is `label`.
    private static func tbButton(_ root: NSView?, label: String) -> HoverButton? {
        tbSubtree(root).compactMap { $0 as? HoverButton }.first { $0.accessibilityLabel() == label }
    }

    /// Presses a control the way VoiceOver and the keyboard do.
    private static func tbPress(_ v: NSView) { _ = v.accessibilityPerformPress() }

    private static func tbDownloadButton(_ label: String) -> HoverButton? {
        tbButton(DownloadsPopover.shared.contentViewController?.view, label: label)
    }

    private static func tbFindField(_ bar: FindBar) -> NSTextField? {
        tbSubtree(bar).compactMap { $0 as? NSTextField }.first { $0.placeholderString == L("find.placeholder") }
    }

    private static func tbChatFocused(_ app: App) -> Bool {
        guard let w = app.chat.web, let r = app.window.firstResponder as? NSView else { return false }
        return r.isDescendant(of: w)
    }

    /// Opens the downloads popover from its toolbar button, then runs `body` once it is shown.
    private static func tbWithDownloads(_ app: App, _ done: @escaping Done, _ body: @escaping () -> Void) {
        guard let b = tbOnScreen(app.toolbar.downloads) else { return done(.fail("Downloads button not on screen")) }
        tbPress(b)
        expect(within: 2, { DownloadsPopover.shared.isShown }, pass: "downloads popover shown", fail: "Downloads popover did not open") { o in
            guard case .pass = o else { return done(o) }
            body()
        }
    }

    /// Adds back-forward history to the current tab with a fragment push, then waits until Back is enabled.
    private static func tbPushHistory(_ app: App, _ tag: String, _ done: @escaping (Outcome) -> Void) {
        let web = app.tab.web
        web.evaluateJavaScript("history.pushState(null, '', location.href.split('#')[0] + '#\(tag)')") { _, err in
            if let err = err { return done(.fail("could not add a history entry: \(err.localizedDescription)")) }
            expect(within: 3, { web.canGoBack }, pass: "history has a step back", fail: "no step back after a history entry was added", done)
        }
    }

    /// Find in page: puts a marker span on the page, presses Next or Previous, and asserts the marker is selected.
    private static func tbFindStep(_ app: App, label: String, marker: String, _ done: @escaping Done) {
        app.showFind()
        let bar = app.tab.find, web = app.tab.web
        guard bar.isShown, let field = tbFindField(bar), let b = tbButton(bar, label: label) else {
            if bar.isShown { bar.hide() }
            return done(.fail("find bar or '\(label)' button not on screen"))
        }
        let add = "(function(){var s=document.createElement('span');s.id='\(marker)';s.textContent='\(marker)';"
            + "document.body.appendChild(s);window.getSelection().removeAllRanges();return true})()"
        web.evaluateJavaScript(add) { _, err in
            if let err = err {
                bar.hide()
                return done(.fail("page did not take the test text: \(err.localizedDescription)"))
            }
            field.stringValue = marker
            tbPress(b)
            var selected = "", asking = false
            expect(within: 4, {
                if !asking {
                    asking = true
                    web.evaluateJavaScript("window.getSelection().toString()") { r, _ in
                        selected = (r as? String) ?? ""
                        asking = false
                    }
                }
                return selected == marker
            }, pass: "'\(label)' selected the match on the page", fail: "'\(label)' did not select the match on the page") { o in
                bar.hide()
                web.evaluateJavaScript("document.getElementById('\(marker)')?.remove()", completionHandler: nil)
                done(o)
            }
        }
    }

    // MARK: checks

    static func seedPress_toolbar(_ app: App) {

        register("toolbar-sidebar-toggle") { app, done in
            guard let b = tbOnScreen(app.toolbar.toggle) else { return done(.fail("sidebar toggle not on screen")) }
            let before = app.sideShown
            tbPress(b)
            expect(within: 2, { app.sideShown != before },
                   pass: "sidebar \(before ? "hidden" : "shown")",
                   fail: "sidebar did not change") { o in
                if app.sideShown != before { tbPress(b) }   // put the sidebar back as it was
                done(o)
            }
        }

        register("toolbar-back") { app, done in
            guard let b = tbOnScreen(app.toolbar.back) else { return done(.fail("Back button not on screen")) }
            tbPushHistory(app, "selftest-back") { o in
                guard case .pass = o else { return done(o) }
                tbPress(b)
                expect(within: 3, { app.tab.web.url?.fragment != "selftest-back" },
                       pass: "Back moved the page off #selftest-back",
                       fail: "Back did not move the page (still on #selftest-back)", done)
            }
        }

        register("toolbar-forward") { app, done in
            guard let f = tbOnScreen(app.toolbar.forward), let b = tbOnScreen(app.toolbar.back) else {
                return done(.fail("Forward or Back button not on screen"))
            }
            tbPushHistory(app, "selftest-fwd") { o in
                guard case .pass = o else { return done(o) }
                tbPress(b)   // step back first so Forward has a page to return to
                expect(within: 3, { app.toolbar.forward.isEnabled && app.tab.web.url?.fragment != "selftest-fwd" },
                       pass: "Forward enabled after going back", fail: "Forward stayed disabled after going back") { o2 in
                    guard case .pass = o2 else { return done(o2) }
                    tbPress(f)
                    expect(within: 3, { app.tab.web.url?.fragment == "selftest-fwd" },
                           pass: "Forward returned to #selftest-fwd",
                           fail: "Forward did not return to #selftest-fwd", done)
                }
            }
        }

        register("toolbar-reload-stop") { app, done in
            guard let r = tbOnScreen(app.toolbar.reload) else { return done(.fail("Reload/Stop button not on screen")) }
            let tab = app.tab
            if tab.web.isLoading {
                tbPress(r)
                expect(within: 3, { !tab.web.isLoading }, pass: "Stop ended the load", fail: "page kept loading after Stop", done)
            } else {
                let before = tab.loadID
                tbPress(r)
                expect(within: 3, { tab.loadID > before || tab.web.isLoading },
                       pass: "Reload started a load (\(before) -> \(tab.loadID))",
                       fail: "Reload started no load", done)
            }
        }

        register("toolbar-chat-pill") { app, done in
            guard let c = tbOnScreen(app.toolbar.chat) else { return done(.fail("Chat pill not on screen")) }
            let before = app.visibleChat
            tbPress(c)
            // with the chat pane open, the same press moves focus into it instead of closing it
            expect(within: 2, { app.visibleChat != before || tbChatFocused(app) },
                   pass: "chat pane \(before ? "was open and took focus" : "opened")",
                   fail: "chat pill did nothing") { o in
                if app.visibleChat != before { app.setPane(.chat, on: before) }   // put the pane back as it was
                done(o)
            }
        }

        register("toolbar-device") { app, done in
            guard let d = tbOnScreen(app.toolbar.device) else { return done(.fail("Device preview button not on screen")) }
            let t = app.tab
            let before = t.device.on
            tbPress(d)
            expect(within: 2, { t.device.on != before },
                   pass: "device preview \(before ? "turned off" : "turned on")",
                   fail: "device preview did not change") { o in
                if app.tab === t, t.device.on != before { app.toggleDevice() }   // put the preview back as it was
                done(o)
            }
        }

        register("toolbar-url-field") { app, done in
            let f = app.bar
            guard f.window != nil, !f.isHiddenOrHasHiddenAncestor, let w = app.window else {
                return done(.fail("address field not on screen"))
            }
            w.makeFirstResponder(f)   // what a click on the field does: it becomes first responder and starts editing
            expect(within: 2, { f.currentEditor() != nil },
                   pass: "address field is editing",
                   fail: "address field did not start editing") { o in
                w.makeFirstResponder(app.tab.web)   // leave the field as it was
                done(o)
            }
        }

        register("toolbar-tools") { app, done in
            guard let b = tbOnScreen(app.toolbar.tools) else { return done(.fail("Tools button not on screen")) }
            tbPress(b)
            expect(within: 2, { app.toolsPop.isShown }, pass: "Tools popover shown", fail: "Tools popover did not open") { o in
                app.toolsPop.performClose(nil)
                done(o)
            }
        }

        register("toolbar-downloads") { app, done in
            guard let b = tbOnScreen(app.toolbar.downloads) else { return done(.fail("Downloads button not on screen")) }
            tbPress(b)
            expect(within: 2, { DownloadsPopover.shared.isShown }, pass: "downloads popover shown", fail: "Downloads popover did not open") { o in
                DownloadsPopover.shared.performClose(nil)
                done(o)
            }
        }

        // usage chip: its press is the toggle that register("usage-chip-opens-breakdown") covers (skipped here)

        register("usage-popover-refresh") { app, done in
            guard let chip = app.statusBar.chips["usage"], tbOnScreen(chip) != nil else {
                return done(.fail("usage chip not on screen"))
            }
            app.toggleUsage()
            expect(within: 2, { app.usagePop.isShown }, pass: "usage popover shown", fail: "usage popover did not open") { o in
                let pop = app.usagePop
                guard case .pass = o else { return done(o) }
                guard let r = tbButton(pop.contentViewController?.view, label: L("tip.refresh")) else {
                    pop.performClose(nil)
                    return done(.fail("Refresh button not on the usage popover"))
                }
                app.usage = nil   // Refresh must read the counts again
                tbPress(r)
                expect(within: 3, { app.usage != nil },
                       pass: "Refresh re-read today's counts",
                       fail: "Refresh left the counts unread") { o2 in
                    pop.performClose(nil)
                    done(o2)
                }
            }
        }

        register("find-field") { app, done in
            app.showFind()
            let bar = app.tab.find
            guard bar.isShown, let field = tbFindField(bar) else {
                if bar.isShown { bar.hide() }
                return done(.fail("find field not on screen after Cmd+F"))
            }
            app.window.makeFirstResponder(field)
            expect(within: 2, { field.currentEditor() != nil },
                   pass: "find field took focus",
                   fail: "find field did not take focus") { o in
                bar.hide()
                done(o)
            }
        }

        register("find-close") { app, done in
            app.showFind()
            let bar = app.tab.find
            guard bar.isShown, let c = tbButton(bar, label: L("find.close")) else {
                if bar.isShown { bar.hide() }
                return done(.fail("Close find button not on screen"))
            }
            tbPress(c)
            expect(within: 2, { !bar.isShown }, pass: "find bar closed", fail: "find bar still open after Close") { o in
                if bar.isShown { bar.hide() }
                done(o)
            }
        }

        register("find-next") { app, done in
            tbFindStep(app, label: L("find.next"), marker: "selftest-find-next", done)
        }

        register("find-prev") { app, done in
            tbFindStep(app, label: L("find.prev"), marker: "selftest-find-prev", done)
        }

        // downloads popover: these need a download row (see the header)

        register("downloads-show-finder") { app, done in
            tbWithDownloads(app, done) {
                let pop = DownloadsPopover.shared
                guard let s = tbDownloadButton(L("tip.download_show")) else {
                    pop.performClose(nil)
                    return done(.fail("no finished download row: Show in Finder is not on screen"))
                }
                tbPress(s)
                expect(within: 4, { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" },
                       pass: "Finder came forward with the file selected",
                       fail: "Finder did not come forward") { o in
                    NSApp.activate(ignoringOtherApps: true)   // hand focus back to the browser
                    pop.performClose(nil)
                    done(o)
                }
            }
        }

        register("downloads-clear") { app, done in
            tbWithDownloads(app, done) {
                let pop = DownloadsPopover.shared
                guard let c = tbDownloadButton(L("tip.download_clear")) else {
                    pop.performClose(nil)
                    return done(.fail("no download row: Clear finished is not on screen"))
                }
                guard c.isEnabled else {
                    pop.performClose(nil)
                    return done(.fail("Clear finished is disabled: no finished download to clear"))
                }
                let before = DownloadManager.shared.items.count
                tbPress(c)
                expect(within: 2, { DownloadManager.shared.items.count < before },
                       pass: "finished downloads were removed from the list",
                       fail: "download list unchanged after Clear finished") { o in
                    pop.performClose(nil)
                    done(o)
                }
            }
        }

        register("downloads-cancel") { app, done in
            tbWithDownloads(app, done) {
                let pop = DownloadsPopover.shared
                guard let c = tbDownloadButton(L("tip.download_cancel")) else {
                    pop.performClose(nil)
                    return done(.fail("no running download: Cancel download is not on screen"))
                }
                let canceled = { DownloadManager.shared.items.filter { $0.state == .canceled }.count }
                let before = canceled()
                tbPress(c)
                expect(within: 4, { canceled() > before },
                       pass: "running download moved to canceled",
                       fail: "download still running after Cancel") { o in
                    pop.performClose(nil)
                    done(o)
                }
            }
        }
    }
}
