import Cocoa
import WebKit

// Press checks for the menus: the app menu's Quit, the Tab menu (menu-tab-*) and the Edit menu (menu-edit-*).
// Each check finds the NSMenuItem by action and tag (SelfTest.menuItem), validates it the way AppKit does, sends its
// action to its target the way a click or a shortcut does (NSApp.sendAction), then waits with expect or a JS poll and
// asserts an effect: tab count or selection, a popover, tip or find bar shown, a flag, the page title or navigation
// type, the find selection, or a private window.
//
// Skipped ids: none. SelfTest.swift has no check for any of these menu items (its menu checks cover the Tab menu's
// duplicate item, the Space menu's New Folder and Delete, and the Layouts items).
//
// Not performed, checked as wired instead (item target, action, key equivalent, title). Performing them would end the
// run or leave a modal panel open:
//   press-menu-app-quit      Quit ends the app
//   press-menu-tab-print     Print opens the system print panel (modal)
//   press-menu-tab-save-pdf  Save Page as PDF opens a save sheet
//
// Cleanup: each check opens its own tab where it needs one, closes it, and puts back any flag it changed (blocking,
// bunMode, sidebar, pins, folders). The Bun engine process that press-menu-tab-engine may start is not stopped; the
// mode itself is toggled back.
//
// Wiring: this file only adds checks. seedPress_menus(_:) must be called from seedChecks(_:) in SelfTest.swift, after
// `checks = []`, for these checks to run. That file is not edited here.
extension SelfTest {
    static func seedPress_menus(_ app: App) {

        // MARK: app menu

        register("press-menu-app-quit") { app, done in
            guard let item = menuItem(action: #selector(NSApplication.terminate(_:)), tag: 0) else {
                return done(.fail("Quit item not in the app menu"))
            }
            // not performed: Quit would end the run
            let wired = item.target == nil && item.keyEquivalent == "q"
                && item.keyEquivalentModifierMask.contains(.command) && item.title == L("menu.quit")
            done(wired ? .pass("Quit item in the app menu, Cmd+Q, wired to terminate (not performed)")
                       : .fail("Quit item wrong: target \(String(describing: item.target)), key '\(item.keyEquivalent)', title '\(item.title)'"))
        }

        // MARK: Tab menu, tabs

        register("press-menu-tab-new") { app, done in
            guard let item = menuItem(action: #selector(App.newTab), tag: 0) else {
                return done(.fail("New Tab item not in the Tab menu"))
            }
            let before = app.tabs.count
            guard pmPress(app, item) else { return done(.fail("New Tab item disabled or not sent")) }
            expect(within: 2, { app.tabs.count == before + 1 && app.cur == app.tabs.count - 1 },
                   pass: "tabs \(before) -> \(app.tabs.count), new tab selected",
                   fail: "tabs \(before) -> \(app.tabs.count), no new selected tab") { o in
                if app.tabs.count > before, let t = app.tabs.last { pmClose(app, t) }
                done(o)
            }
        }

        register("press-menu-tab-close") { app, done in
            guard let item = menuItem(action: #selector(App.closeTab), tag: 0) else {
                return done(.fail("Close Tab item not in the Tab menu"))
            }
            // two spare tabs: closing the only visible tab would load home instead of closing it
            let spare = pmNewTab(app)
            let t = pmNewTab(app)
            let before = app.tabs.count
            guard pmPress(app, item) else {
                pmClose(app, t); pmClose(app, spare)
                return done(.fail("Close Tab item disabled or not sent"))
            }
            expect(within: 2, { app.idx(t.id) == nil && app.tabs.count == before - 1 },
                   pass: "tab closed, tabs \(before) -> \(app.tabs.count)",
                   fail: "tabs \(before) -> \(app.tabs.count), tab still open: \(app.idx(t.id) != nil)") { o in
                pmClose(app, t); pmClose(app, spare)
                done(o)
            }
        }

        register("press-menu-tab-pin") { app, done in
            guard let item = menuItem(action: #selector(App.togglePin), tag: 0) else {
                return done(.fail("Pin item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Pin item disabled or not sent")) }
            expect(within: 2, { t.pinned }, pass: "tab pinned by the Tab menu item",
                   fail: "tab not pinned after the Tab menu item") { o in
                if t.pinned { _ = pmPress(app, item) }   // unpin, so the tab can close
                pmClose(app, t)
                done(o)
            }
        }

        register("press-menu-tab-new-folder") { app, done in
            guard let item = menuItem(action: #selector(App.newFolderCmd), tag: 0) else {
                return done(.fail("New Folder item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            let before = Set(app.folders.map { $0.id })
            guard pmPress(app, item) else { pmClose(app, t); return done(.fail("New Folder item disabled or not sent")) }
            expect(within: 2, { app.folders.contains { !before.contains($0.id) && $0.id == t.folder } },
                   pass: "new folder made and the open tab moved into it",
                   fail: "folders \(before.count) -> \(app.folders.count), open tab's folder is \(String(describing: t.folder))") { o in
                // remove the folders this check made and un-file the tab, then close it
                app.folders.removeAll { !before.contains($0.id) }
                t.folder = nil
                app.reloadSidebar(); app.save()
                pmClose(app, t)
                done(o)
            }
        }

        register("press-menu-tab-new-private") { app, done in
            guard let item = menuItem(action: #selector(App.newPrivateWindow), tag: 0) else {
                return done(.fail("New Private Window item not in the File menu"))
            }
            func privateWindows() -> [NSWindow] { NSApp.windows.filter { $0.delegate is PrivateWindowController } }
            let before = Set(privateWindows().map { ObjectIdentifier($0) })
            guard pmPress(app, item) else { return done(.fail("New Private Window item disabled or not sent")) }
            expect(within: 3, { privateWindows().contains { !before.contains(ObjectIdentifier($0)) } },
                   pass: "private window opened",
                   fail: "no new private window after the menu item") { o in
                for w in privateWindows() where !before.contains(ObjectIdentifier(w)) { w.close() }
                // Closing the private window hands the menu back only when the main window is key again, and that
                // happens on a later run-loop turn. Do it now, so the next check does not press items that still
                // target the closed window's App.
                app.window.makeKeyAndOrderFront(nil)
                app.claimFocus()
                done(o)
            }
        }

        register("press-menu-tab-focus-bar") { app, done in
            guard let item = menuItem(action: #selector(App.focusBar), tag: 0) else {
                return done(.fail("Focus Address Bar item not in the Tab menu"))
            }
            let t = pmNewTab(app)     // a new tab focuses the bar by itself, so move focus into the page first
            _ = app.window.makeFirstResponder(app.tab.web)
            guard !pmBarHasFocus(app) else { pmClose(app, t); return done(.fail("focus did not leave the address bar")) }
            guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Focus Address Bar item disabled or not sent")) }
            expect(within: 2, { pmBarHasFocus(app) }, pass: "address bar has focus",
                   fail: "first responder is \(String(describing: app.window.firstResponder))") { o in
                pmClose(app, t)
                done(o)
            }
        }

        register("press-menu-tab-sidebar") { app, done in
            guard let item = menuItem(action: #selector(App.toggleSidebar), tag: 0) else {
                return done(.fail("Sidebar item not in the Tab menu"))
            }
            let before = app.sideShown
            guard pmPress(app, item) else { return done(.fail("Sidebar item disabled or not sent")) }
            expect(within: 2, { app.sideShown != before },
                   pass: "sidebar \(before ? "shown" : "hidden") -> \(app.sideShown ? "shown" : "hidden")",
                   fail: "sidebar still \(before ? "shown" : "hidden")") { o in
                if app.sideShown != before { _ = pmPress(app, item) }   // put the sidebar back
                done(o)
            }
        }

        register("press-menu-tab-goto-n") { app, done in
            guard let item = menuItem(action: #selector(App.goTab(_:)), tag: 1) else {
                return done(.fail("Go to Tab 2 item not in the Tab menu"))
            }
            let a = pmNewTab(app)
            let b = pmNewTab(app)
            func cleanup() { pmClose(app, b); pmClose(app, a) }
            let order = app.orderedVisible()
            guard order.count >= 2, order[1] !== b else {
                cleanup()
                return done(.fail("cannot tell tab 2 apart from the open tabs"))
            }
            let want = order[1]
            guard pmPress(app, item) else { cleanup(); return done(.fail("Go to Tab 2 item disabled or not sent")) }
            expect(within: 2, { app.tab === want }, pass: "Go to Tab 2 selected the second visible tab",
                   fail: "current tab is not the second visible tab") { o in
                cleanup()
                done(o)
            }
        }

        register("press-menu-tab-next-prev") { app, done in
            guard let prevItem = menuItem(action: #selector(App.prevTab), tag: 0),
                  let nextItem = menuItem(action: #selector(App.nextTab), tag: 0) else {
                return done(.fail("Previous or Next Tab item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            let order = app.orderedVisible()
            guard order.count >= 2, let p = order.firstIndex(where: { $0 === t }) else {
                pmClose(app, t)
                return done(.fail("need at least two visible tabs to step between them"))
            }
            let wantPrev = order[(p - 1 + order.count) % order.count]
            guard pmPress(app, prevItem) else { pmClose(app, t); return done(.fail("Previous Tab item disabled or not sent")) }
            expect(within: 2, { app.tab === wantPrev }, pass: "Previous Tab selected the tab before it",
                   fail: "current tab is not the previous tab") { o1 in
                guard pmPress(app, nextItem) else {
                    pmClose(app, t)
                    return done(pmFirstFailure(o1, .fail("Next Tab item disabled or not sent")))
                }
                expect(within: 2, { app.tab === t }, pass: "Next Tab came back to the tab",
                       fail: "Next Tab did not return to the tab") { o2 in
                    pmClose(app, t)
                    done(pmFirstFailure(o1, o2))
                }
            }
        }

        register("press-menu-tab-stats") { app, done in
            guard let item = menuItem(action: #selector(App.showStats), tag: 0) else {
                return done(.fail("Stats item not in the Tab menu"))
            }
            let before = app.tabs.count
            guard pmPress(app, item) else { return done(.fail("Stats item disabled or not sent")) }
            expect(within: 2, { app.tabs.count == before + 1 && app.tab.title == L("stats.tab_title") },
                   pass: "stats tab opened: \(L("stats.tab_title"))",
                   fail: "tabs \(before) -> \(app.tabs.count), current title '\(app.tab.title)'") { o in
                if app.tabs.count > before, let t = app.tabs.last { pmClose(app, t) }
                done(o)
            }
        }

        // MARK: Tab menu, page

        register("press-menu-tab-back") { app, done in
            guard let item = menuItem(action: #selector(App.goBack), tag: 0) else {
                return done(.fail("Back item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            pmTwoPages(t, "pm-back") { problem in
                if let p = problem { pmClose(app, t); return done(.fail(p)) }
                guard t.web.canGoBack else { pmClose(app, t); return done(.fail("no back history after two loads")) }
                guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Back item disabled or not sent")) }
                pmAwaitJS(t.web, "document.title", equals: "pm-back-a", within: 2.5) { ok, got in
                    pmClose(app, t)
                    done(ok ? .pass("Back went from pm-back-b to pm-back-a")
                            : .fail("after Back the title is '\(got)', not pm-back-a"))
                }
            }
        }

        register("press-menu-tab-forward") { app, done in
            guard let item = menuItem(action: #selector(App.goForward), tag: 0) else {
                return done(.fail("Forward item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            pmTwoPages(t, "pm-fwd") { problem in
                if let p = problem { pmClose(app, t); return done(.fail(p)) }
                t.web.goBack()   // set up: step back so Forward has somewhere to go
                pmAwaitJS(t.web, "document.title", equals: "pm-fwd-a", within: 2.5) { ok, got in
                    guard ok else { pmClose(app, t); return done(.fail("could not step back first, title '\(got)'")) }
                    guard t.web.canGoForward else { pmClose(app, t); return done(.fail("no forward history after Back")) }
                    guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Forward item disabled or not sent")) }
                    pmAwaitJS(t.web, "document.title", equals: "pm-fwd-b", within: 2.5) { ok2, got2 in
                        pmClose(app, t)
                        done(ok2 ? .pass("Forward went from pm-fwd-a to pm-fwd-b")
                                 : .fail("after Forward the title is '\(got2)', not pm-fwd-b"))
                    }
                }
            }
        }

        register("press-menu-tab-reload") { app, done in
            guard let item = menuItem(action: #selector(App.reloadPage), tag: 0) else {
                return done(.fail("Reload item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            let bunWas = app.bunMode
            app.bunMode = false   // in Bun mode reloadPage takes the reader path; this checks the plain WebKit reload
            pmLoad(t, title: "pm-reload", body: "reload me")
            pmAwaitJS(t.web, "document.title", equals: "pm-reload", within: 2.5) { ok, got in
                guard ok else {
                    app.bunMode = bunWas; pmClose(app, t)
                    return done(.fail("page did not load, title '\(got)'"))
                }
                guard pmPress(app, item) else {
                    app.bunMode = bunWas; pmClose(app, t)
                    return done(.fail("Reload item disabled or not sent"))
                }
                pmAwaitJS(t.web, pmNavType, equals: "reload", within: 3) { ok2, got2 in
                    app.bunMode = bunWas
                    pmClose(app, t)
                    done(ok2 ? .pass("page reloaded (navigation type reload)")
                             : .fail("navigation type '\(got2)', not reload"))
                }
            }
        }

        register("press-menu-tab-print") { app, done in
            guard let item = menuItem(action: #selector(App.printPage), tag: 0) else {
                return done(.fail("Print item not in the Tab menu"))
            }
            // not performed: the print panel is modal and would block the run
            let wired = item.target === app && item.keyEquivalent == "p" && item.title == L("menu.print")
            done(wired ? .pass("Print item wired to printPage, Cmd+P (not performed: modal panel)")
                       : .fail("Print item wrong: target \(String(describing: item.target)), key '\(item.keyEquivalent)', title '\(item.title)'"))
        }

        register("press-menu-tab-save-pdf") { app, done in
            guard let item = menuItem(action: #selector(App.savePageAsPDF), tag: 0) else {
                return done(.fail("Save Page as PDF item not in the Tab menu"))
            }
            // not performed: the save sheet is modal and would block the run
            let wired = item.target === app && item.title == L("menu.save_pdf")
            done(wired ? .pass("Save Page as PDF item wired to savePageAsPDF (not performed: save sheet)")
                       : .fail("Save Page as PDF item wrong: target \(String(describing: item.target)), title '\(item.title)'"))
        }

        register("press-menu-tab-engine") { app, done in
            guard let item = menuItem(action: #selector(App.toggleEngine), tag: 0) else {
                return done(.fail("Engine item not in the Tab menu"))
            }
            let before = app.bunMode
            guard pmPress(app, item) else { return done(.fail("Engine item disabled or not sent")) }
            expect(within: 2, { app.bunMode != before }, pass: "Bun engine mode \(before) -> \(app.bunMode)",
                   fail: "Bun engine mode still \(before)") { o in
                if app.bunMode != before { _ = pmPress(app, item) }   // put the mode back
                done(o)
            }
        }

        register("press-menu-tab-block") { app, done in
            guard let item = menuItem(action: #selector(App.toggleBlocking), tag: 0) else {
                return done(.fail("Block item not in the Tab menu"))
            }
            let t = pmNewTab(app)
            let before = app.blocking
            guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Block item disabled or not sent")) }
            expect(within: 2, { app.blocking != before }, pass: "blocking \(before) -> \(app.blocking)",
                   fail: "blocking still \(before)") { o in
                if app.blocking != before { _ = pmPress(app, item) }   // put the setting back
                pmClose(app, t)
                done(o)
            }
        }

        register("press-menu-tab-quick-panel") { app, done in
            guard let item = menuItem(action: #selector(App.togglePlus), tag: 0) else {
                return done(.fail("Quick Panel item not in the Tab menu"))
            }
            // Start from a settled closed state. A close is animated and isShown stays true until it ends, so a press made
            // right after performClose would read the popover as open and close it again. Wait for the close, then 0.5 s.
            func press() {
                // A menu is pressed in the active app; a transient popover closes when its app is not active.
                NSApp.activate(ignoringOtherApps: true)
                app.window.makeKeyAndOrderFront(nil)
                guard pmPress(app, item) else { return done(.fail("Quick Panel item disabled or not sent")) }
                let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
                let state = "side shown \(app.sideShown), button hidden \(app.plusBtn.isHiddenOrHasHiddenAncestor), button in window \(app.plusBtn.window != nil), item target is app \(item.target === app), shown at once \(app.plus.isShown), key \(app.window.isKeyWindow), app active \(NSApp.isActive), frontmost \(front), justClosed \(PopoverToggle.justClosed(app.plus)), button visible rect \(app.plusBtn.visibleRect), button frame \(app.plusBtn.frame), window visible \(app.plusBtn.window?.isVisible ?? false), tabs \(app.tabs.count)"
                expect(within: 2, { app.plus.isShown }, pass: "quick panel popover shown",
                       fail: "quick panel not shown after the menu item (\(state))") { o in
                    if app.plus.isShown { app.plus.performClose(nil) }
                    done(o)
                }
            }
            let settle = { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { press() } }
            if app.plus.isShown {
                app.plus.performClose(nil)
                expect(within: 2, { !app.plus.isShown }, pass: "quick panel closed before the press",
                       fail: "quick panel still shown 2 s after performClose") { o in
                    guard case .pass = o else { return done(o) }
                    settle()
                }
            } else {
                settle()
            }
        }

        register("press-menu-tab-palette") { app, done in
            guard let item = menuItem(action: #selector(App.showPalette), tag: 0) else {
                return done(.fail("Command Palette item not in the Tab menu"))
            }
            if app.palette.isOpen { app.palette.close() }
            guard pmPress(app, item) else { return done(.fail("Command Palette item disabled or not sent")) }
            expect(within: 2, { app.palette.isOpen }, pass: "command palette open",
                   fail: "command palette not open after the menu item") { o in
                if app.palette.isOpen { app.palette.close() }
                done(o)
            }
        }

        register("press-menu-tab-tips") { app, done in
            guard let item = menuItem(action: #selector(App.showTips), tag: 0) else {
                return done(.fail("Tips item not in the Tab menu"))
            }
            TipModal.current?.dismiss(animated: false)
            guard pmPress(app, item) else { return done(.fail("Tips item disabled or not sent")) }
            expect(within: 2, { TipModal.current != nil }, pass: "tips sheet shown",
                   fail: "no tips sheet after the menu item") { o in
                TipModal.current?.dismiss(animated: false)
                done(o)
            }
        }

        // MARK: Edit menu

        register("press-menu-edit-find") { app, done in
            guard let item = menuItem(action: #selector(App.showFind), tag: 0) else {
                return done(.fail("Find item not in the Edit menu"))
            }
            let t = pmNewTab(app)
            guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Find item disabled or not sent")) }
            expect(within: 2, { t.findIfMade?.isShown == true }, pass: "find bar shown over the tab",
                   fail: "find bar not shown after the menu item") { o in
                t.findIfMade?.hide()
                pmClose(app, t)
                done(o)
            }
        }

        register("press-menu-edit-find-next") { app, done in
            guard let item = menuItem(action: #selector(App.findNext), tag: 0) else {
                return done(.fail("Find Next item not in the Edit menu"))
            }
            let t = pmNewTab(app)
            pmFindPage(app, t) { problem in
                if let p = problem { pmClose(app, t); return done(.fail(p)) }
                guard pmPress(app, item) else { pmClose(app, t); return done(.fail("Find Next item disabled or not sent")) }
                pmAwaitJS(t.web, pmSelectedID, equals: "a", within: 2.5) { ok, got in
                    t.findIfMade?.hide()
                    pmClose(app, t)
                    done(ok ? .pass("Find Next selected the first match (#a)")
                            : .fail("Find Next selected '\(got)', not the first match #a"))
                }
            }
        }

        register("press-menu-edit-find-prev") { app, done in
            guard let nextItem = menuItem(action: #selector(App.findNext), tag: 0),
                  let prevItem = menuItem(action: #selector(App.findPrevious), tag: 0) else {
                return done(.fail("Find Previous or Find Next item not in the Edit menu"))
            }
            let t = pmNewTab(app)
            func cleanup() { t.findIfMade?.hide(); pmClose(app, t) }
            pmFindPage(app, t) { problem in
                if let p = problem { cleanup(); return done(.fail(p)) }
                // walk to the second match first, so Find Previous has a real step to take back to the first
                guard pmPress(app, nextItem) else { cleanup(); return done(.fail("Find Next item disabled or not sent")) }
                pmAwaitJS(t.web, pmSelectedID, equals: "a", within: 2.5) { ok1, got1 in
                    guard ok1 else { cleanup(); return done(.fail("setup: first match is '\(got1)', not #a")) }
                    guard pmPress(app, nextItem) else { cleanup(); return done(.fail("Find Next item disabled or not sent")) }
                    pmAwaitJS(t.web, pmSelectedID, equals: "b", within: 2.5) { ok2, got2 in
                        guard ok2 else { cleanup(); return done(.fail("setup: second match is '\(got2)', not #b")) }
                        guard pmPress(app, prevItem) else { cleanup(); return done(.fail("Find Previous item disabled or not sent")) }
                        pmAwaitJS(t.web, pmSelectedID, equals: "a", within: 2.5) { ok3, got3 in
                            cleanup()
                            done(ok3 ? .pass("Find Previous stepped back from #b to #a")
                                     : .fail("Find Previous selected '\(got3)', not #a"))
                        }
                    }
                }
            }
        }
    }

    // MARK: helpers for the menu checks

    /// Validates a main-menu item the way AppKit does, then sends its action to its target, as a click or shortcut does.
    private static func pmPress(_ app: App, _ item: NSMenuItem) -> Bool {
        guard app.validateMenuItem(item), let action = item.action else { return false }
        return NSApp.sendAction(action, to: item.target, from: item)
    }

    /// Opens a new tab in the current space and makes it the current one.
    private static func pmNewTab(_ app: App) -> Tab {
        app.addTab(url: nil)
        return app.tab
    }

    /// Closes a tab the check opened, if it is still open. Pinned tabs do not close, so checks unpin before this.
    private static func pmClose(_ app: App, _ t: Tab) {
        t.findIfMade?.hide()
        if let i = app.idx(t.id) { app.close(at: i) }
    }

    /// Loads a small page whose title identifies it, so a check can wait for it by title.
    private static func pmLoad(_ t: Tab, title: String, body: String) {
        let html = "<!doctype html><html><head><meta charset=utf-8><title>\(title)</title></head><body>\(body)</body></html>"
        // A data: URL is a real navigation, so Back, Forward and Reload have history to act on (loadHTMLString adds none).
        let enc = html.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        if let u = URL(string: "data:text/html;charset=utf-8," + enc) { t.web.load(URLRequest(url: u)) }
    }

    /// Loads page a, then page b, into the tab, waiting for each title. Calls back with nil, or with the reason it failed.
    private static func pmTwoPages(_ t: Tab, _ prefix: String, then: @escaping (String?) -> Void) {
        pmLoad(t, title: prefix + "-a", body: "first page")
        pmAwaitJS(t.web, "document.title", equals: prefix + "-a", within: 2.5) { ok, got in
            guard ok else { return then("first page did not load, title '\(got)'") }
            pmLoad(t, title: prefix + "-b", body: "second page")
            pmAwaitJS(t.web, "document.title", equals: prefix + "-b", within: 2.5) { ok2, got2 in
                guard ok2 else { return then("second page did not load, title '\(got2)'") }
                then(nil)
            }
        }
    }

    /// Loads the find page (two matches, #a then #b), opens the find bar on the tab and types the query into it.
    private static func pmFindPage(_ app: App, _ t: Tab, then: @escaping (String?) -> Void) {
        pmLoad(t, title: "pm-find", body: "<p id=a>needle</p><p id=b>needle</p>")
        pmAwaitJS(t.web, "document.title", equals: "pm-find", within: 2.5) { ok, got in
            guard ok else { return then("find page did not load, title '\(got)'") }
            t.find.open(in: app.container)
            guard let field = pmFindField(t) else { return then("find bar has no text field") }
            field.stringValue = "needle"
            then(nil)
        }
    }

    /// The text field inside a tab's find bar.
    private static func pmFindField(_ t: Tab) -> NSTextField? {
        func walk(_ v: NSView) -> NSTextField? {
            if let f = v as? NSTextField { return f }
            for s in v.subviews { if let f = walk(s) { return f } }
            return nil
        }
        return walk(t.find)
    }

    /// The id of the element that holds the page's current selection, or "" when there is none.
    private static var pmSelectedID: String {
        "(function(){var s=window.getSelection();return (s.anchorNode&&s.anchorNode.parentNode)?s.anchorNode.parentNode.id:''})()"
    }

    /// The navigation type of the current document: "navigate", "reload", "back_forward" and so on.
    private static var pmNavType: String {
        "((performance.getEntriesByType('navigation')[0]||{}).type)||''"
    }

    /// True when the address bar or its text editor holds keyboard focus.
    private static func pmBarHasFocus(_ app: App) -> Bool {
        let r = app.window.firstResponder
        return r === app.bar || (r as? NSText)?.delegate === app.bar
    }

    /// Polls a JS expression in the page until its result equals `want`, or the time runs out. Calls back with the last value.
    private static func pmAwaitJS(_ web: WKWebView, _ js: String, equals want: String, within: TimeInterval,
                                  then: @escaping (Bool, String) -> Void) {
        let deadline = Date().addingTimeInterval(within)
        func tick() {
            web.evaluateJavaScript(js) { result, _ in
                let got = result.map { "\($0)" } ?? "nil"
                if got == want { then(true, got) }
                else if Date() >= deadline { then(false, got) }
                else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: tick) }
            }
        }
        tick()
    }

    /// The first failure of two outcomes, or the second when both passed.
    private static func pmFirstFailure(_ a: Outcome, _ b: Outcome) -> Outcome {
        if case .fail = a { return a }
        return b
    }
}
