import Cocoa

// Press checks for the Tools area: one per Tools popover row (press-tools-row-*) and one per Tools menu item (press-menu-tools-*).
//
// Each check presses its control the way a user does: an accessibility press on the popover row (the row's own click
// action, which closes the popover and then runs the action), or the menu item's action sent through the responder chain
// as a click on the item sends it. Each waits with expect and asserts a visible effect: the page taking focus, a pane shown,
// the tab count, the device or keep-awake state, an overlay or popover shown, Finder or Simulator in front or running.
// Each restores what it changed (pane, device, device.last default, auto-layout default, layout, keep-awake, open popovers).
//
// Skipped, because SelfTest.swift already has an equivalent check:
//   menu-tools-layout-pick: layout-key-* checks every Tools > Layout pick item (pickLayout by tag) for its key and stored choice.
//
// Not pressed, because the press would block the run:
//   press-tools-row-profile, press-menu-tools-profiles: showProfileMenu pops an NSMenu with popUp(positioning:at:in:), which
//   runs a blocking tracking loop until dismissed. These two checks verify the control is on screen and enabled, the anchor is
//   visible, and the menu it would open lists enabled profile items. They do not pop the menu up.
//
// Wiring: this file only defines SelfTest.seedPress_tools(_:). Nothing calls it yet. seedChecks(_:) in SelfTest.swift must
// call seedPress_tools(app) after its own registrations, because seedChecks clears the list first.

extension SelfTest {
    static func seedPress_tools(_ app: App) {

        // MARK: Tools popover rows

        register("press-tools-row-browser") { app, done in
            pageFocused(app, done, press: { pressToolsRow(app, L("tools.browser")) })
        }

        register("press-tools-row-files") { app, done in
            finderComes(app, done, press: { pressToolsRow(app, L("tools.files")) })
        }

        register("press-tools-row-tasks") { app, done in
            statsTabOpens(app, done, press: { pressToolsRow(app, L("tools.tasks")) })
        }

        register("press-tools-row-chat") { app, done in
            let initial = app.visibleChat
            if initial { app.setPane(.chat, on: false) }
            flagFlips("Chat pane", done, read: { app.visibleChat }, press: { pressToolsRow(app, L("tools.chat")) },
                      restore: { app.setPane(.chat, on: initial) })
        }

        register("press-tools-row-terminal") { app, done in
            let initial = app.visibleTerminal
            if initial { app.setPane(.terminal, on: false) }
            flagFlips("Terminal pane", done, read: { app.visibleTerminal }, press: { pressToolsRow(app, L("tools.terminal")) },
                      restore: { app.setPane(.terminal, on: initial) })
        }

        register("press-tools-row-device") { app, done in
            deviceFlips(app, done, press: { pressToolsRow(app, L("tools.device")) })
        }

        register("press-tools-row-language") { app, done in
            opens("Language picker", done, press: { pressToolsRow(app, L("tools.language")) },
                  isOpen: { LanguagePicker.current != nil },
                  close: { if let p = LanguagePicker.current { p.dismiss(animated: false) } })
        }

        register("press-tools-row-sim") { app, done in
            guard Simulator.webURL(for: app.tabURL(app.tab)) != nil else {
                // Not a web page: the row is dimmed and has no press action.
                guard let row = toolsRow(app, L("tools.sim")) else {
                    app.toolsPop.performClose(nil)
                    return done(.fail("Simulator row not on screen"))
                }
                app.toolsPop.performClose(nil)
                return done(row.onClick == nil ? .pass("Simulator row has no press action on a non-web page")
                                               : .fail("Simulator row has a press action on a non-web page"))
            }
            simPressDryRun(app, done, press: { pressToolsRow(app, L("tools.sim")) }, rowNotFound: "Simulator row not on screen")
        }

        register("press-tools-row-layout") { app, done in
            opens("Layout chooser", done, press: { pressToolsRow(app, L("tools.layout")) },
                  isOpen: { LayoutChooser.current != nil },
                  close: { if let c = LayoutChooser.current { c.dismiss() } })
        }

        register("press-tools-row-profile") { app, done in
            // Not pressed: see the header. The row must be on screen and enabled, and its menu must list profiles.
            guard let row = toolsRow(app, L("tools.profile")) else {
                app.toolsPop.performClose(nil)
                return done(.fail("Profile row not on screen"))
            }
            let enabled = row.onClick != nil
            app.toolsPop.performClose(nil)
            profileMenuReady(app, rowEnabled: enabled, done)
        }

        register("press-tools-row-auto-layout") { app, done in
            autoLayoutFlips(app, done, press: { pressToolsRow(app, L("tools.auto")) })
        }

        // MARK: Tools menu items

        register("press-menu-tools-browser") { app, done in
            pageFocused(app, done, press: { menuAction(#selector(App.focusBrowser)) })
        }

        register("press-menu-tools-files") { app, done in
            finderComes(app, done, press: { menuAction(#selector(App.revealFiles)) })
        }

        register("press-menu-tools-device") { app, done in
            deviceFlips(app, done, press: { menuAction(#selector(App.toggleDevice)) })
        }

        register("press-menu-tools-chat") { app, done in
            let initial = app.visibleChat
            if initial { app.setPane(.chat, on: false) }
            flagFlips("Chat pane", done, read: { app.visibleChat }, press: { menuAction(#selector(App.toggleChat)) },
                      restore: { app.setPane(.chat, on: initial) })
        }

        register("press-menu-tools-rotate") { app, done in
            let wasOn = app.tab.device.on, last = UserDefaults.standard.object(forKey: "device.last")
            if !wasOn { app.toggleDevice() }
            // Rotate is only offered in device mode, and not for a fixed-orientation device.
            guard app.tab.device.preset?.fixedOrientation == false else {
                restoreDevice(app, wasOn, last)
                return done(.fail("current device is fixed-orientation or missing, so rotate does not apply"))
            }
            let before = app.tab.device.landscape
            flagFlips("Device rotation", done, read: { app.tab.device.landscape },
                      press: { menuAction(#selector(App.rotateDevice)) },
                      restore: {
                          if app.tab.device.landscape != before { app.rotateDevice() }
                          restoreDevice(app, wasOn, last)
                      })
        }

        register("press-menu-tools-agent-settings") { app, done in
            opens("Agent chooser", done, press: { menuAction(#selector(App.showAgentSettings)) },
                  isOpen: { AgentChooser.current != nil },
                  close: { if let c = AgentChooser.current { c.dismiss() } })
        }

        register("press-menu-tools-terminal") { app, done in
            let initial = app.visibleTerminal
            if initial { app.setPane(.terminal, on: false) }
            flagFlips("Terminal pane", done, read: { app.visibleTerminal }, press: { menuAction(#selector(App.toggleTerminal)) },
                      restore: { app.setPane(.terminal, on: initial) })
        }

        register("press-menu-tools-prev-next-device") { app, done in
            let wasOn = app.tab.device.on, last = UserDefaults.standard.object(forKey: "device.last")
            if !wasOn { app.toggleDevice() }
            guard let start = app.tab.device.preset?.id else {
                restoreDevice(app, wasOn, last)
                return done(.fail("no device preset to step from"))
            }
            guard menuAction(#selector(App.prevPreset)) else {
                restoreDevice(app, wasOn, last)
                return done(.fail("Tools > Previous Device item missing"))
            }
            expect(within: 2, { app.tab.device.preset?.id != start },
                   pass: "previous device chosen, stepped from \(start)",
                   fail: "previous device did not change from \(start)") { o in
                guard case .pass = o else { restoreDevice(app, wasOn, last); return done(o) }
                _ = menuAction(#selector(App.nextPreset))
                expect(within: 2, { app.tab.device.preset?.id == start },
                       pass: "next device returned to \(start)",
                       fail: "next device did not return to \(start)") { o2 in
                    restoreDevice(app, wasOn, last)
                    done(o2)
                }
            }
        }

        register("press-menu-tools-layout") { app, done in
            opens("Layout chooser", done, press: { menuAction(#selector(App.showChooser)) },
                  isOpen: { LayoutChooser.current != nil },
                  close: { if let c = LayoutChooser.current { c.dismiss() } })
        }

        register("press-menu-tools-sim") { app, done in
            guard let item = menuItem(action: #selector(App.openInSimulator), tag: 0) else {
                return done(.fail("Tools > Simulator item missing"))
            }
            guard Simulator.webURL(for: app.tabURL(app.tab)) != nil else {
                // Not a web page: the item is disabled, so the menu does not offer it.
                return done(app.validateMenuItem(item) ? .fail("Simulator item enabled for a non-web page")
                                                       : .pass("Simulator item disabled for a non-web page"))
            }
            simPressDryRun(app, done, press: {
                NSApp.sendAction(#selector(App.openInSimulator), to: item.target, from: item)
            }, rowNotFound: "Simulator item not pressable")
        }

        register("press-menu-tools-auto-layout") { app, done in
            autoLayoutFlips(app, done, press: { menuAction(#selector(App.toggleAutoLayout)) })
        }

        register("press-menu-tools-tasks") { app, done in
            statsTabOpens(app, done, press: { menuAction(#selector(App.showStats)) })
        }

        register("press-menu-tools-ports") { app, done in
            opens("Ports popover", done, press: { menuAction(#selector(App.togglePorts)) },
                  isOpen: { app.portsPop.isShown }, close: { app.portsPop.performClose(nil) })
        }

        register("press-menu-tools-resources") { app, done in
            opens("Resources popover", done, press: { menuAction(#selector(App.toggleResources)) },
                  isOpen: { app.resourcesPop.isShown }, close: { app.resourcesPop.performClose(nil) })
        }

        register("press-menu-tools-connections") { app, done in
            opens("Connections popover", done, press: { menuAction(#selector(App.toggleConnections)) },
                  isOpen: { app.connectionsPop.isShown }, close: { app.connectionsPop.performClose(nil) })
        }

        register("press-menu-tools-updates") { app, done in
            opens("Updates popover", done, press: { menuAction(#selector(App.toggleUpdates)) },
                  isOpen: { app.updatesPop.isShown }, close: { app.updatesPop.performClose(nil) })
        }

        register("press-menu-tools-profiles") { app, done in
            // Not pressed: see the header. The item must exist, and the menu it would open must list profiles.
            guard let item = menuItem(action: #selector(App.showProfileMenu), tag: 0) else {
                return done(.fail("Tools > Profiles item missing"))
            }
            profileMenuReady(app, rowEnabled: item.isEnabled, done)
        }

        register("press-menu-tools-awake") { app, done in
            let initial = app.keepAwake.isOn
            flagFlips("Keep awake", done, read: { app.keepAwake.isOn },
                      press: { menuAction(#selector(App.toggleKeepAwake)) },
                      restore: { if app.keepAwake.isOn != initial { app.toggleKeepAwake() } })
        }

        register("press-menu-tools-language") { app, done in
            opens("Language picker", done, press: { menuAction(#selector(App.showLanguage)) },
                  isOpen: { LanguagePicker.current != nil },
                  close: { if let p = LanguagePicker.current { p.dismiss(animated: false) } })
        }

        register("press-menu-tools-welcome") { app, done in
            opens("Welcome (language picker)", done, press: { menuAction(#selector(App.showWelcome)) },
                  isOpen: { LanguagePicker.current != nil },
                  close: { if let p = LanguagePicker.current { p.dismiss(animated: false) } })
        }
    }

    // MARK: helpers for the press checks (file-private)

    /// The Tools popover row whose title label is `title`. Opens the popover first if it is shown closed.
    private static func toolsRow(_ app: App, _ title: String) -> ListRow? {
        if !app.toolsPop.isShown { app.toggleTools() }
        guard app.toolsPop.isShown, let root = app.toolsPop.contentViewController?.view else { return nil }
        func walk(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(walk) }
        return walk(root).compactMap { $0 as? ListRow }.first { row in
            row.subviews.contains { ($0 as? NSTextField)?.stringValue == title }
        }
    }

    /// Presses the Tools popover row titled `title` the way a click does. Closes the popover again if the row is missing.
    private static func pressToolsRow(_ app: App, _ title: String) -> Bool {
        guard let row = toolsRow(app, title) else {
            app.toolsPop.performClose(nil)
            return false
        }
        return row.accessibilityPerformPress()
    }

    /// Sends a Tools menu item's action the way a click on the item does. Items with no key have no target, so the
    /// responder chain finds the action, as it does for a click.
    private static func menuAction(_ action: Selector, tag: Int = 0) -> Bool {
        guard let item = menuItem(action: action, tag: tag), let a = item.action else { return false }
        return NSApp.sendAction(a, to: item.target, from: item)
    }

    /// Runs `press`, then waits for an overlay or popover to be shown, then closes it again and reports.
    private static func opens(_ what: String, _ done: @escaping Done, press: () -> Bool,
                              isOpen: @escaping () -> Bool, close: @escaping () -> Void) {
        if isOpen() { close() }
        guard press() else { return done(.fail("\(what): control not found")) }
        expect(within: 2, isOpen, pass: "\(what) shown", fail: "\(what) did not show", { o in
            close()
            done(o)
        })
    }

    /// Runs `press` on a boolean state and waits for it to flip. Calls `restore` afterwards whatever the result.
    private static func flagFlips(_ what: String, _ done: @escaping Done, read: @escaping () -> Bool,
                                  press: () -> Bool, restore: @escaping () -> Void) {
        let was = read()
        guard press() else {
            restore()
            return done(.fail("\(what): control not found"))
        }
        expect(within: 2, { read() != was },
               pass: "\(what) \(was ? "on" : "off") -> \(was ? "off" : "on")",
               fail: "\(what) stayed \(was ? "on" : "off")", { o in
            restore()
            done(o)
        })
    }

    /// The page of the current tab takes keyboard focus.
    private static func pageFocused(_ app: App, _ done: @escaping Done, press: () -> Bool) {
        guard !app.tabs.isEmpty else { return done(.fail("no tab to focus")) }
        guard press() else { return done(.fail("Browser control not found")) }
        expect(within: 2, { app.window.firstResponder === app.tab.web },
               pass: "the page took focus", fail: "focus did not move to the page", done)
    }

    /// Files asks the system to reveal the files folder in Finder. Asserted through the FinderReveal seam: with the screen
    /// locked, loginwindow keeps the front and Finder cannot come forward, so the front-app check cannot be the assertion.
    /// The real reveal still runs, and the front app is written into the PASS line for the record.
    private static func finderComes(_ app: App, _ done: @escaping Done, press: () -> Bool) {
        let folder = app.statsURL.deletingLastPathComponent()
        let real = FinderReveal.show
        var revealed: [URL] = []
        FinderReveal.show = { urls in revealed += urls; real(urls) }
        let restore = { FinderReveal.show = real }
        guard press() else { restore(); return done(.fail("Files control not found")) }
        expect(within: 3, { revealed.contains(folder) },
               pass: "Files asked Finder to reveal the files folder",
               fail: "Files did not reveal the files folder (revealed \(revealed.count) item(s))", { o in
            restore()
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none"
            NSApp.activate(ignoringOtherApps: true)
            app.window.makeKeyAndOrderFront(nil)
            if case .pass(let m) = o { done(.pass("\(m) (frontmost: \(front))")) } else { done(o) }
        })
    }

    /// The stats page opens in a new, selected tab. Closes that tab again afterwards.
    private static func statsTabOpens(_ app: App, _ done: @escaping Done, press: () -> Bool) {
        let before = app.tabs.count
        guard press() else { return done(.fail("Tasks control not found")) }
        expect(within: 2, { app.tabs.count == before + 1 && app.cur == app.tabs.count - 1 },
               pass: "stats tab opened, tabs \(before) -> \(app.tabs.count), new tab selected",
               fail: "tabs \(before) -> \(app.tabs.count), no new selected tab", { o in
            if app.tabs.count == before + 1 { app.closeTab() }
            done(o)
        })
    }

    /// Presses an Open in Simulator control with SIMULATOR_DRYRUN=1 set for this press only, so no device boots (the same
    /// rule as sidebar-tab-menu-sim). Passes when the 'sim' toast shows. Refuses to press when the flag did not take.
    private static func simPressDryRun(_ app: App, _ done: @escaping Done, press: () -> Bool, rowNotFound: String) {
        _ = setenv("SIMULATOR_DRYRUN", "1", 1)
        guard Simulator.dryRun else {
            _ = unsetenv("SIMULATOR_DRYRUN")
            return done(.fail("SIMULATOR_DRYRUN did not take effect; not pressing Open in Simulator"))
        }
        guard press() else {
            _ = unsetenv("SIMULATOR_DRYRUN")
            return done(.fail(rowNotFound))
        }
        expect(within: 4, { allViews(app).compactMap { $0 as? ToastView }.contains { $0.spec.id == "sim" && !$0.removed } },
               pass: "Open in Simulator showed its 'sim' toast in dry run, no device booted",
               fail: "no 'sim' toast after Open in Simulator") { o in
            _ = unsetenv("SIMULATOR_DRYRUN")
            done(o)
        }
    }

    /// Puts device mode back as it was, and the device.last default with it.
    private static func restoreDevice(_ app: App, _ wasOn: Bool, _ last: Any?) {
        if app.tab.device.on != wasOn { app.toggleDevice() }
        if let l = last { UserDefaults.standard.set(l, forKey: "device.last") }
        else { UserDefaults.standard.removeObject(forKey: "device.last") }
    }

    /// Device mode flips on the current tab.
    private static func deviceFlips(_ app: App, _ done: @escaping Done, press: () -> Bool) {
        let wasOn = app.tab.device.on, last = UserDefaults.standard.object(forKey: "device.last")
        flagFlips("Device mode", done, read: { app.tab.device.on }, press: press,
                  restore: { restoreDevice(app, wasOn, last) })
    }

    /// Auto layout flips, and the layout and stored default are put back afterwards.
    private static func autoLayoutFlips(_ app: App, _ done: @escaping Done, press: () -> Bool) {
        let initial = App.autoOn, layout = app.curLayout
        flagFlips("Auto layout", done, read: { App.autoOn }, press: press, restore: {
            UserDefaults.standard.set(initial, forKey: App.autoKey)
            if app.curLayout != layout { app.switchLayout(layout) }
        })
    }

    /// The profile menu the control would open: its anchor is on screen and it lists enabled profile items.
    private static func profileMenuReady(_ app: App, rowEnabled: Bool, _ done: @escaping Done) {
        let anchor = app.profileAnchor()
        let anchored = anchor.window != nil && !anchor.isHiddenOrHasHiddenAncestor
        let picks = app.profileMenu().items.filter { $0.action == #selector(App.pickProfile(_:)) && $0.isEnabled }.count
        done(rowEnabled && anchored && picks >= 1
             ? .pass("profile menu anchored on screen, \(picks) enabled profile items")
             : .fail("control enabled \(rowEnabled), anchor on screen \(anchored), \(picks) enabled profile items"))
    }
}
