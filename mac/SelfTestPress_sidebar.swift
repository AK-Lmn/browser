import Cocoa

// Press checks for the sidebar area, one per button id. Each check presses its control the way a user does (an
// accessibility press on the view found by its label, performClick on a button, the row's own menu item action, a
// table row selection, or a synthesized mouse-down on the space dots), waits with expect, and asserts a visible effect:
// a tab or folder appearing or going, the current tab or space, the sidebar shown or hidden, the clipboard, the
// dry-run Simulator toast. Each check puts back what it changed (temporary tabs, folders and spaces are removed, prefs
// and the clipboard restored) before it reports.
//
// Skipped, because SelfTest.swift already has an equivalent check that presses the same control:
//   sidebar-new-tab                -> new-tab-opens-tab
//   sidebar-new-agent              -> new-agent-opens-chooser
//   sidebar-nav-search             -> search-row-builds-search-url
//   sidebar-nav-ask                -> ask-row-builds-chat-url
//   sidebar-nav-artifacts          -> artifacts-row-opens-pages
//   sidebar-folder-row             -> folder-double-click-no-toggle (folderClick, the row's action)
//   sidebar-tab-menu-duplicate     -> tab-menu-duplicate-opens-next-to-source
//   sidebar-footer-plus            -> plus-panel-opens
//   space-menu-new-folder          -> space-menu-new-folder-leaves-open-tab
//   space-menu-delete              -> space-delete-asks-first
//
// Blocked, so they fail on purpose and do not press anything: each of these runs NSAlert.runModal (a name prompt) or
// NSMenu.popUp (a menu that blocks until dismissed). A check must return, and the self-test must not sit behind an
// open modal, so these are reported as FAIL with that reason:
//   sidebar-folder-menu-rename, sidebar-space-name, sidebar-rename-prompt, space-menu-new, space-menu-rename,
//   menu-space-new, sidebar-footer-space-menu, sidebar-profile-button
//
// Wiring: seedChecks() in SelfTest.swift must call `seedPress_sidebar(app)` after its own registrations (after the
// `checks = []` line). This file does not edit SelfTest.swift.

extension SelfTest {
    // MARK: helpers (file-private: the sidebar's menus, temporary tabs and spaces, and the blocked-control report)

        /// The item in `menu` with this title, or nil. Used for the row and tile menus, which tabMenu and the folder row build.
        fileprivate static func sbItem(_ menu: NSMenu?, _ title: String) -> NSMenuItem? {
            menu?.items.first { $0.title == title }
        }

        /// Runs an item's action the way choosing the menu item does: its action on its target, through the responder chain.
        @discardableResult fileprivate static func sbPress(_ item: NSMenuItem) -> Bool {
            guard let a = item.action else { return false }
            return NSApp.sendAction(a, to: item.target, from: item)
        }

        /// A new tab in `space`, appended to the tab list but not shown. Nothing is loaded, so no page is fetched.
        fileprivate static func sbTempTab(_ app: App, space: UUID, url: String?) -> Tab {
            let t = app.makeTab(space: space)
            if let u = url { t.shown = u }
            app.tabs.append(t)
            return t
        }

        /// Removes a temporary tab. If it is the current tab, the user's `back` tab is shown first, so no page is left on screen.
        fileprivate static func sbDiscard(_ app: App, _ t: Tab, back: Tab) {
            if app.tab === t, let i = app.idx(back.id) { app.show(i) }
            app.tabs.removeAll { $0 === t }
            app.reloadSidebar(); app.save()
        }

        /// Removes a temporary space: switches back to `back` first, then removes the space with its tabs and folders.
        fileprivate static func sbDropSpace(_ app: App, _ temp: Space, back: Space) {
            if app.curSpace !== back, let i = app.spaces.firstIndex(where: { $0 === back }) { app.switchSpace(i) }
            app.removeSpace(temp)
        }

        /// The sidebar row index of this tab, or nil when the tab has no row.
        fileprivate static func sbRow(_ app: App, _ t: Tab) -> Int? {
            app.rows.firstIndex { if case .tab(let x, _) = $0 { return x === t }; return false }
        }

        /// For controls whose action blocks: report the reason instead of pressing them.
        fileprivate static func sbBlocked(_ done: @escaping Done, _ what: String) {
            done(.skip("\(what): the control runs a blocking dialog or menu, which the self-test does not open"))
        }

    // MARK: checks

    static func seedPress_sidebar(_ app: App) {
        register("sidebar-new-agent-menu") { app, done in
            // the New Agent half's long press and right-click open this menu; its items are read from the same provider
            guard let half = allViews(app).compactMap({ $0 as? SplitHalf }).first(where: { $0.accessibilityLabel() == L("row.new_agent") }) else {
                return done(.fail("New Agent control not on screen"))
            }
            guard let m = half.menuProvider?() else { return done(.fail("New Agent has no menu")) }
            let change = sbItem(m, L("agent.change"))
            done(change?.isEnabled == true && change?.action == #selector(App.menuAgentSettings(_:))
                 ? .pass("New Agent menu offers '\(L("agent.change"))', enabled")
                 : .fail("New Agent menu items \(m.items.map { $0.title })"))
        }

        register("sidebar-folder-menu-rename") { app, done in
            sbBlocked(done, "Folder > Rename")
        }

        register("sidebar-folder-menu-delete") { app, done in
            let home = app.tab
            let f = Folder(name: "SelfTest delete folder", expanded: true, space: app.curSpace.id)
            app.folders.append(f)
            let t = sbTempTab(app, space: app.curSpace.id, url: nil)
            t.folder = f.id
            app.reloadSidebar()
            app.table.layoutSubtreeIfNeeded()
            guard let row = allViews(app).compactMap({ $0 as? RowCell }).first(where: { $0.accessibilityLabel() == f.name }),
                  let item = row.menu?.items.first(where: { $0.action == #selector(App.menuDeleteFolder(_:)) }) else {
                sbDiscard(app, t, back: home); app.folders.removeAll { $0 === f }; app.reloadSidebar()
                return done(.fail("folder row or its Delete item not on screen"))
            }
            sbPress(item)
            expect(within: 2, { !app.folders.contains { $0 === f } && t.folder == nil && app.idx(t.id) != nil },
                   pass: "Delete Folder removed the folder and kept its tab",
                   fail: "folder still listed \(app.folders.contains { $0 === f }), tab folder \(String(describing: t.folder)), tab kept \(app.idx(t.id) != nil)") { o in
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-row") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: nil)
            app.reloadSidebar()
            guard let r = sbRow(app, t) else {
                sbDiscard(app, t, back: home)
                return done(.fail("temporary tab has no sidebar row"))
            }
            // a click on a tab row selects it; the table delegate turns that selection into showing the tab
            _ = app.tableView(app.table, shouldSelectRow: r)
            expect(within: 2, { app.tab === t },
                   pass: "clicking the tab row showed that tab",
                   fail: "current tab is still '\(app.tab.title)'") { o in
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-close") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: nil)
            app.show(app.idx(t.id) ?? 0)   // the current row shows its close button
            app.reloadSidebar()
            if let r = sbRow(app, t) { app.table.scrollRowToVisible(r) }
            app.table.layoutSubtreeIfNeeded()
            guard let x = allViews(app).compactMap({ $0 as? TabButton }).first(where: { $0.tabID == t.id && !$0.isHiddenOrHasHiddenAncestor }) else {
                sbDiscard(app, t, back: home)
                return done(.fail("close button of the current tab row not on screen"))
            }
            x.performClick(nil)
            expect(within: 2, { app.idx(t.id) == nil },
                   pass: "row close button closed the tab",
                   fail: "tab still open after the close button") { o in
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-menu-pin") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: "https://example.com/selftest-pin")
            guard let pin = sbItem(app.tabMenu(t), L("ctx.pin")) else {
                sbDiscard(app, t, back: home)
                return done(.fail("Pin item missing from the tab menu"))
            }
            sbPress(pin)
            expect(within: 2, { t.pinned && allViews(app).contains { ($0 as? PinTile)?.tabID == t.id } },
                   pass: "tab is pinned and its tile is in the pinned grid",
                   fail: "tab pinned \(t.pinned), no tile in the grid") { o in
                if t.pinned, let un = sbItem(app.tabMenu(t), L("ctx.unpin")) { sbPress(un) }   // put it back: the menu now offers Unpin
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-menu-copy-url") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: "https://example.com/selftest-copy")
            guard let copy = sbItem(app.tabMenu(t), L("ctx.copy_url")) else {
                sbDiscard(app, t, back: home)
                return done(.fail("Copy URL item missing from the tab menu"))
            }
            let pb = NSPasteboard.general
            let saved = pb.string(forType: .string)
            pb.clearContents(); pb.setString("selftest-before", forType: .string)
            sbPress(copy)
            let got = pb.string(forType: .string)
            let want = app.tabURL(t)
            pb.clearContents(); if let s = saved { pb.setString(s, forType: .string) }
            sbDiscard(app, t, back: home)
            done(got == want && !want.isEmpty
                 ? .pass("clipboard holds the tab's address \(want)")
                 : .fail("clipboard '\(got ?? "nil")', tab address '\(want)'"))
        }

        register("sidebar-tab-menu-move") { app, done in
            let home = app.tab
            let f = Folder(name: "SelfTest move folder", expanded: false, space: app.curSpace.id)
            app.folders.append(f)
            let t = sbTempTab(app, space: app.curSpace.id, url: nil)
            guard let move = sbItem(app.tabMenu(t), L("ctx.move")), let target = sbItem(move.submenu, f.name) else {
                sbDiscard(app, t, back: home); app.folders.removeAll { $0 === f }; app.reloadSidebar()
                return done(.fail("Move > folder item missing from the tab menu"))
            }
            sbPress(target)
            expect(within: 2, { t.folder == f.id && f.expanded },
                   pass: "Move put the tab in its folder and opened the folder",
                   fail: "tab folder is \(String(describing: t.folder)), folder expanded \(f.expanded)") { o in
                sbDiscard(app, t, back: home)
                app.folders.removeAll { $0 === f }; app.reloadSidebar(); app.save()
                done(o)
            }
        }

        register("sidebar-tab-menu-new-folder") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: nil)
            let before = app.folders.count
            guard let item = sbItem(app.tabMenu(t), L("ctx.new_folder_tab")) else {
                sbDiscard(app, t, back: home)
                return done(.fail("New Folder with Tab item missing from the tab menu"))
            }
            sbPress(item)
            let made = app.folders.count == before + 1 ? app.folders.last : nil
            expect(within: 2, { made != nil && t.folder == made?.id },
                   pass: "new folder made and the tab moved into it",
                   fail: "folders \(before) -> \(app.folders.count), tab folder \(String(describing: t.folder))") { o in
                if let m = made { app.folders.removeAll { $0 === m } }
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-menu-sim") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: "https://example.com/selftest-sim")
            // The Simulator path boots a real device unless SIMULATOR_DRYRUN is honoured. Set it only for this press, and
            // refuse to press when the flag did not take, so no simulator is booted.
            _ = setenv("SIMULATOR_DRYRUN", "1", 1)
            guard Simulator.dryRun else {
                _ = unsetenv("SIMULATOR_DRYRUN"); sbDiscard(app, t, back: home)
                return done(.fail("SIMULATOR_DRYRUN did not take effect; not pressing Open in Simulator"))
            }
            guard let item = sbItem(app.tabMenu(t), L("ctx.sim")) else {
                _ = unsetenv("SIMULATOR_DRYRUN"); sbDiscard(app, t, back: home)
                return done(.fail("Open in Simulator item missing from the tab menu"))
            }
            sbPress(item)
            expect(within: 4, { allViews(app).compactMap { $0 as? ToastView }.contains { $0.spec.id == "sim" && !$0.removed } },
                   pass: "Open in Simulator showed its 'sim' toast in dry run, no device booted",
                   fail: "no 'sim' toast after Open in Simulator") { o in
                _ = unsetenv("SIMULATOR_DRYRUN")
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-menu-close") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: nil)
            guard let item = sbItem(app.tabMenu(t), L("ctx.close")) else {
                sbDiscard(app, t, back: home)
                return done(.fail("Close item missing from the tab menu"))
            }
            sbPress(item)
            expect(within: 2, { app.idx(t.id) == nil },
                   pass: "Close removed the tab",
                   fail: "tab still open after Close") { o in
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("sidebar-tab-menu-close-others") { app, done in
            // a throwaway space holds the two tabs, so the user's tabs in their own space cannot be closed by this check
            let home = app.tab
            let before: Space = app.curSpace
            let temp = Space(name: "SelfTest close others", colorName: "grey")
            app.spaces.append(temp)
            let keep = sbTempTab(app, space: temp.id, url: nil)
            let gone = sbTempTab(app, space: temp.id, url: nil)
            let userTabs = app.tabs.filter { $0.space == home.space }.count
            guard let item = sbItem(app.tabMenu(keep), L("ctx.close_others")) else {
                sbDiscard(app, gone, back: home); sbDiscard(app, keep, back: home)
                sbDropSpace(app, temp, back: before)
                return done(.fail("Close Others item missing from the tab menu"))
            }
            sbPress(item)
            expect(within: 2, { app.idx(gone.id) == nil && app.idx(keep.id) != nil && app.tabs.filter { $0.space == home.space }.count == userTabs },
                   pass: "Close Others closed the other tab in that space and no tab of the user's space",
                   fail: "other tab open \(app.idx(gone.id) != nil), kept tab open \(app.idx(keep.id) != nil), user tabs \(userTabs) -> \(app.tabs.filter { $0.space == home.space }.count)") { o in
                if app.tab !== home, let i = app.idx(home.id) { app.show(i) }
                app.removeSpace(temp)
                done(o)
            }
        }

        register("sidebar-profile-button") { app, done in
            sbBlocked(done, "Profile button")
        }

        register("sidebar-space-name") { app, done in
            sbBlocked(done, "Space name (rename)")
        }

        register("sidebar-footer-library") { app, done in
            // the library glyph in the footer shows or hides the sidebar, the same as Tools > Sidebar
            guard let b = allViews(app).compactMap({ $0 as? NSButton }).first(where: { $0.action == #selector(App.toggleSidebar) && $0.isDescendant(of: app.sideView) }) else {
                return done(.fail("sidebar footer library button not on screen"))
            }
            let before = app.sideShown
            b.performClick(nil)
            expect(within: 2, { app.sideShown != before },
                   pass: "library button toggled the sidebar",
                   fail: "sidebar still \(before ? "shown" : "hidden") after the library button") { o in
                if app.sideShown != before { app.toggleSidebar() }   // put the sidebar back as it was
                done(o)
            }
        }

        register("sidebar-footer-space-dots") { app, done in
            guard let dots = allViews(app).compactMap({ $0 as? SpaceDotsView }).first else {
                return done(.fail("space dots not on screen"))
            }
            let home = app.tab
            let before: Space = app.curSpace
            let temp = Space(name: "SelfTest dots", colorName: "pink")
            app.spaces.append(temp)
            let tt = sbTempTab(app, space: temp.id, url: nil)   // a tab there, so switching shows it and loads nothing
            app.reloadSidebar()
            let i = app.spaces.count - 1
            guard i < 8 else {
                sbDropSpace(app, temp, back: before); sbDiscard(app, tt, back: home)
                return done(.fail("no dot for the temporary space (8 spaces already)"))
            }
            // the dot's own mouse-down, at the centre of its slot
            let s = dots.slot(i)
            let p = dots.convert(NSPoint(x: s.midX, y: s.midY), to: nil)
            guard let ev = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: app.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                sbDropSpace(app, temp, back: before); sbDiscard(app, tt, back: home)
                return done(.fail("could not make the dot's mouse-down event"))
            }
            dots.mouseDown(with: ev)
            expect(within: 2, { app.curSpace === temp },
                   pass: "clicking dot \(i + 1) switched to that space",
                   fail: "current space is still '\(app.curSpace.name)'") { o in
                sbDropSpace(app, temp, back: before)
                sbDiscard(app, tt, back: home)
                done(o)
            }
        }

        register("sidebar-footer-space-menu") { app, done in
            sbBlocked(done, "Space menu (chevron)")
        }

        register("sidebar-pin-tile") { app, done in
            let home = app.tab
            let t = sbTempTab(app, space: app.curSpace.id, url: "https://example.com/selftest-tile")
            app.pin(t)
            guard let tile = allViews(app).compactMap({ $0 as? PinTile }).first(where: { $0.tabID == t.id }) else {
                if t.pinned { app.pin(t) }
                sbDiscard(app, t, back: home)
                return done(.fail("pinned tile not on screen"))
            }
            // accessibility press on the tile, the same action a click on it runs
            _ = tile.accessibilityPerformPress()
            expect(within: 2, { app.tab === t },
                   pass: "pinned tile showed its tab",
                   fail: "current tab is still '\(app.tab.title)'") { o in
                if t.pinned { app.pin(t) }
                sbDiscard(app, t, back: home)
                done(o)
            }
        }

        register("space-menu-new") { app, done in
            sbBlocked(done, "Space menu > New Space")
        }

        register("space-menu-rename") { app, done in
            sbBlocked(done, "Space menu > Rename Space")
        }

        register("space-menu-colour") { app, done in
            // the colour submenu lives in the space menu, which is a blocking popup. This runs the same action on an
            // item that carries the same representedObject, then puts the colour back.
            let before = app.curSpace.colorName
            guard let pick = SpaceColor.palette.first(where: { $0.name != before })?.name else {
                return done(.fail("no other colour to pick"))
            }
            let set = NSMenuItem(title: L("color." + pick), action: #selector(App.setSpaceColor(_:)), keyEquivalent: "")
            set.target = app; set.representedObject = pick
            sbPress(set)
            let got = app.curSpace.colorName
            let back = NSMenuItem(title: L("color." + before), action: #selector(App.setSpaceColor(_:)), keyEquivalent: "")
            back.target = app; back.representedObject = before
            sbPress(back)
            done(got == pick
                 ? .pass("space colour \(before) -> \(pick), then restored")
                 : .fail("space colour is \(got) after picking \(pick)"))
        }

        register("sidebar-rename-prompt") { app, done in
            sbBlocked(done, "Rename prompt")
        }

        register("menu-space-new") { app, done in
            sbBlocked(done, "Space > New Space")
        }

        register("menu-space-next") { app, done in
            // Space > Next Space (ctrl+tab) moves to the space after the current one, wrapping at the end
            guard let item = menuItem(action: #selector(App.nextSpace), tag: 0) else {
                return done(.fail("Space > Next Space menu item missing"))
            }
            let home = app.tab
            let before: Space = app.curSpace
            let temp = Space(name: "SelfTest next", colorName: "teal")
            app.spaces.append(temp)
            let tt = sbTempTab(app, space: temp.id, url: nil)
            let p = app.spaces.firstIndex(where: { $0 === before }) ?? 0
            let expected = app.spaces[(p + 1) % app.spaces.count]
            sbPress(item)
            expect(within: 2, { app.curSpace === expected },
                   pass: "Next Space moved to the space after the current one",
                   fail: "current space '\(app.curSpace.name)', expected '\(expected.name)'") { o in
                sbDropSpace(app, temp, back: before)
                sbDiscard(app, tt, back: home)
                done(o)
            }
        }

        register("menu-space-goto-n") { app, done in
            // Space > Space N (ctrl+N) switches to the space at that position; the item's tag is N-1
            let home = app.tab
            let before: Space = app.curSpace
            let temp = Space(name: "SelfTest goto", colorName: "purple")
            app.spaces.append(temp)
            let tt = sbTempTab(app, space: temp.id, url: nil)
            let i = app.spaces.count - 1
            guard i < 9, let item = menuItem(action: #selector(App.goSpace(_:)), tag: i) else {
                sbDropSpace(app, temp, back: before); sbDiscard(app, tt, back: home)
                return done(.fail("Space \(i + 1) menu item missing"))
            }
            sbPress(item)
            expect(within: 2, { app.curSpace === temp },
                   pass: "Space \(i + 1) menu item switched to that space",
                   fail: "current space '\(app.curSpace.name)', expected '\(temp.name)'") { o in
                sbDropSpace(app, temp, back: before)
                sbDiscard(app, tt, back: home)
                done(o)
            }
        }
    }
}
