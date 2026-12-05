import Cocoa
import WebKit

// Self-test for Agent Control (AgentControl.swift): turns it on for this run only (nothing saved), loads a local fixture page
// with a button and a form into a new tab, and drives click, fill, submit, wait, assert and the console log through the real
// Unix socket, the way engine/mcp.ts does. Then turns it off again and checks the socket is gone.
// Wiring: seedChecks() in SelfTest.swift calls `seedAgentControl(app)` after its own registrations.
extension SelfTest {
    private static let agentFixture = """
    <!doctype html><html><head><meta charset=utf-8><title>Fixture</title></head><body>
    <main id="app"><h1>Fixture</h1>
    <button id="go" type="button">Go</button><p id="status">idle</p>
    <form id="f"><label for="name">Name</label><input id="name" name="name" required>
    <label for="email">Email</label><input id="email" name="email" type="email" required>
    <button type="submit">Send</button></form><p id="result"></p></main>
    <script>
    document.getElementById('go').addEventListener('click',function(){
      document.getElementById('status').textContent='clicked';
      console.error('fixture-boom');
      fetch('http://127.0.0.1:9/x').catch(function(){});
      setTimeout(function(){var p=document.createElement('p');p.id='late';p.textContent='late arrival';document.body.appendChild(p)},300)});
    document.getElementById('f').addEventListener('submit',function(e){e.preventDefault();
      document.getElementById('result').textContent='Hello '+document.getElementById('name').value});
    </script></body></html>
    """

    static func seedAgentControl(_ app: App) {
        seedAgentControlIsolation(app)
        seedAgentControlConsent(app)
        register("agent-control-drives-fixture-page-over-socket") { app, done in
            let was = AgentControl.shared.isOn
            AgentControl.shared.setEnabled(true, persist: false)
            app.addTab(url: nil)
            let t = app.tab
            t.web.loadHTMLString(agentFixture, baseURL: URL(string: "https://fixture.test/"))
            expect(within: 5, { !t.web.isLoading && t.web.title == "Fixture" }, pass: "loaded", fail: "fixture page did not load") { o in
                if case .pass = o {} else { if !was { AgentControl.shared.setEnabled(false, persist: false) }; return done(o) }
                DispatchQueue.global().async {
                    var notes: [String] = []
                    func finish(_ fail: String?) {
                        DispatchQueue.main.async {
                            AgentControl.shared.setEnabled(was, persist: false)
                            done(fail.map { .fail($0) } ?? .pass(notes.joined(separator: "; ")))
                        }
                    }
                    var tabID = ""
                    func ev(_ js: String) -> [String: Any]? {
                        let r = AgentControl.call(["op": "eval", "tab": tabID, "js": js])
                        guard r?["ok"] as? Bool == true, let s = r?["result"] as? String,
                              let d = s.data(using: .utf8) else { return nil }
                        return (try? JSONSerialization.jsonObject(with: d, options: [.fragmentsAllowed])) as? [String: Any] ?? ["value": s]
                    }
                    // the socket exists, is 0600, and lists the fixture tab
                    var st = stat()
                    guard stat(AgentControl.socketURL.path, &st) == 0, st.st_mode & 0o777 == 0o600 else { return finish("socket missing or not mode 0600") }
                    notes.append("socket 0600")
                    guard let tabs = (AgentControl.call(["op": "tabs"])?["tabs"]) as? [[String: Any]],
                          let me = tabs.first(where: { ($0["url"] as? String ?? "").contains("fixture.test") }), let id = me["id"] as? String
                    else { return finish("tabs op did not list the fixture tab") }
                    tabID = id; notes.append("tabs lists it")
                    // navigate refuses anything but http(s)
                    if AgentControl.call(["op": "navigate", "tab": tabID, "url": "javascript:alert(1)"])?["ok"] as? Bool != false { return finish("navigate accepted a javascript: URL") }
                    // click
                    guard ev("return JSON.stringify(__fb.click({selector:'#go'}))")?["ok"] as? Bool == true else { return finish("click failed") }
                    guard (ev("await __fb.settle(1500); return JSON.stringify({v:document.getElementById('status').textContent})")?["v"] as? String) == "clicked" else { return finish("click did not change #status") }
                    guard ev("return JSON.stringify(await __fb.waitFor({selector:'#late'},3000))")?["met"] as? Bool == true else { return finish("wait_for #late not met") }
                    notes.append("click + wait")
                    // fill with an invalid email: validation message comes back and nothing is submitted
                    _ = ev("return JSON.stringify(__fb.fill({'#name':'Ada','#email':'nope'}))")
                    _ = ev("return JSON.stringify(__fb.submit('#f'))")
                    guard let prob = ev("return JSON.stringify({p:__fb.problems({'#email':1})})")?["p"] as? [[String: Any]], !prob.isEmpty else { return finish("no validation message for a bad email") }
                    _ = ev("return JSON.stringify(__fb.fill({'#email':'ada@example.com'}))")
                    _ = ev("return JSON.stringify(__fb.submit('#f'))")
                    guard ev("return JSON.stringify(await __fb.waitFor({text:'Hello Ada'},3000))")?["met"] as? Bool == true else { return finish("form submit did not show the result") }
                    notes.append("fill + submit")
                    // assert: one passes, one fails with the actual value
                    let a = ev("return JSON.stringify({a:__fb.check({selector:'#result',text_contains:'Ada'}),b:__fb.check({selector:'#status',text_contains:'nope'})})")
                    guard (a?["a"] as? [String: Any])?["pass"] as? Bool == true, (a?["b"] as? [String: Any])?["pass"] as? Bool == false else { return finish("assert results wrong: \(String(describing: a))") }
                    notes.append("assert pass/fail")
                    // console and failed request were recorded
                    let lg = ev("return JSON.stringify(__fb.logs(0))")
                    let entries = lg?["entries"] as? [[String: Any]] ?? []
                    guard entries.contains(where: { ($0["msg"] as? String ?? "").contains("fixture-boom") }) else { return finish("console.error not recorded") }
                    guard entries.contains(where: { $0["type"] as? String == "net" && ($0["status"] as? Int) == 0 }) else { return finish("failed fetch not recorded") }
                    notes.append("console + failed fetch logged")
                    let tr = ev("return JSON.stringify({l:__fb.tree({}).lines})")?["l"] as? [String] ?? []
                    guard tr.contains(where: { $0.contains("button \"Go\"") && $0.contains("#go") }) else { return finish("outline lacks the Go button: \(tr)") }
                    notes.append("outline")
                    // off: the socket is gone
                    DispatchQueue.main.sync { AgentControl.shared.setEnabled(false, persist: false) }
                    guard !FileManager.default.fileExists(atPath: AgentControl.socketURL.path), AgentControl.call(["op": "tabs"]) == nil else { return finish("socket still there after switching off") }
                    notes.append("off removes socket")
                    finish(nil)
                }
            }
        }
    }
}

extension SelfTest {
    /// Two isolated background tabs keep separate localStorage and cookies, ops on one tab run in order while many clients hit
    /// the socket at once, the user's current tab is not touched, the cap holds, and the app's own controls can be pressed.
    static func seedAgentControlIsolation(_ app: App) {
        register("agent-control-isolated-tabs-concurrency-and-app-controls") { app, done in
            let was = AgentControl.shared.isOn
            AgentControl.shared.setEnabled(true, persist: false)
            let userTab = app.tab.id, tabCount = app.tabs.count
            let newTabLabel = L("tip.sidebar")   // the toggle is always on screen; the sidebar rows can be scrolled away
            DispatchQueue.global().async {
                var notes: [String] = []
                func finish(_ fail: String?) {
                    DispatchQueue.main.async {
                        AgentControl.maxTabs = 64
                        AgentControl.shared.setEnabled(was, persist: false)
                        done(fail.map { .fail($0) } ?? .pass(notes.joined(separator: "; ")))
                    }
                }
                func open() -> String? {
                    let r = AgentControl.call(["op": "open_tab", "html": "<!doctype html><title>iso</title><p id=p>hi</p>", "isolated": true])
                    return r?["tab"] as? String
                }
                func ev(_ tab: String, _ js: String) -> String? {
                    let r = AgentControl.call(["op": "eval", "tab": tab, "js": "return JSON.stringify(await (async()=>{" + js + "})())"])
                    return r?["result"] as? String
                }
                guard let a = open(), let b = open() else { return finish("open_tab failed") }
                _ = ev(a, "localStorage.setItem('who','A'); document.cookie='c=A'; return 1")
                _ = ev(b, "localStorage.setItem('who','B'); document.cookie='c=B'; return 1")
                let ra = ev(a, "return [localStorage.getItem('who'), document.cookie]") ?? "", rb = ev(b, "return [localStorage.getItem('who'), document.cookie]") ?? ""
                guard ra.contains("\"A\"") && !ra.contains("B") else { return finish("tab A saw \(ra)") }
                guard rb.contains("\"B\"") && !rb.contains("A") else { return finish("tab B saw \(rb)") }
                notes.append("two isolated tabs keep separate localStorage and cookies")
                // background timers run (the tab is not visible to the user)
                let t0 = Date()
                guard ev(a, "await new Promise(r=>setTimeout(r,400)); return 1") == "1", Date().timeIntervalSince(t0) < 3 else { return finish("timers in a background tab stalled") }
                // per-tab serial order under parallel clients
                var seen = [String](); let lock = NSLock(); let g = DispatchGroup()
                for _ in 0..<20 {
                    g.enter()
                    DispatchQueue.global().async {
                        let v = ev(a, "const v=(window.n||0)+1; await new Promise(r=>setTimeout(r,5)); window.n=v; return v") ?? "nil"
                        lock.lock(); seen.append(v); lock.unlock(); g.leave()
                    }
                }
                g.wait()
                guard Set(seen).count == 20 else { return finish("parallel evals on one tab interleaved: \(seen.sorted())") }
                notes.append("20 parallel evals on one tab ran in order")
                // throughput: 400 tabs ops from 20 client threads
                let start = Date(); var bad = 0
                for _ in 0..<20 {
                    g.enter()
                    DispatchQueue.global().async {
                        for _ in 0..<20 { if AgentControl.call(["op": "tabs"])?["ok"] as? Bool != true { lock.lock(); bad += 1; lock.unlock() } }
                        g.leave()
                    }
                }
                g.wait()
                let rps = Int(400 / max(Date().timeIntervalSince(start), 0.001))
                guard bad == 0 else { return finish("\(bad) of 400 socket requests failed") }
                notes.append("400 requests from 20 clients: \(rps) requests/s")
                // screenshot
                guard let shot = AgentControl.call(["op": "screenshot", "tab": a, "scale": 0.3]), (shot["png"] as? String)?.count ?? 0 > 100 else { return finish("screenshot empty") }
                notes.append("screenshot \(shot["width"] ?? 0)x\(shot["height"] ?? 0)")
                // cap
                DispatchQueue.main.sync { AgentControl.maxTabs = AgentControl.shared.agentTabs.count }
                guard (AgentControl.call(["op": "open_tab", "html": "<p>x"])?["error"] as? String)?.contains("cap") == true else { return finish("tab cap not enforced") }
                DispatchQueue.main.sync { AgentControl.maxTabs = 64 }
                // the user's tabs were not touched
                var untouched = false
                DispatchQueue.main.sync { untouched = app.tab.id == userTab && app.tabs.count == tabCount }
                guard untouched else { return finish("an agent tab changed the user's tabs") }
                notes.append("user's tab untouched")
                // app driving
                guard let st = AgentControl.call(["op": "app_state"])?["state"] as? [String: Any], st["tabs"] as? Int == tabCount else { return finish("app_state wrong") }
                let labels = (AgentControl.call(["op": "list_controls"])?["controls"] as? [[String: Any]])?.compactMap { $0["label"] as? String } ?? []
                guard labels.contains(newTabLabel) else { return finish("list_controls lacks \(newTabLabel): \(labels.prefix(8))") }
                guard let pr = AgentControl.call(["op": "press_control", "label": newTabLabel]), pr["ok"] as? Bool == true,
                      pr["effect"] is [String] else { return finish("press_control sidebar toggle: \(String(describing: AgentControl.call(["op": "app_state"])))") }
                _ = AgentControl.call(["op": "press_control", "label": newTabLabel])   // back to how it was
                let mn = AgentControl.call(["op": "menu", "path": "\(L("menu.tab"))>\(L("menu.sidebar"))"])
                guard mn?["ok"] as? Bool == true, (mn?["effect"] as? [String])?.contains(where: { $0.hasPrefix("sidebar:") }) == true else { return finish("menu failed: \(String(describing: mn))") }
                _ = AgentControl.call(["op": "menu", "path": "\(L("menu.tab"))>\(L("menu.sidebar"))"])
                guard AgentControl.call(["op": "menu", "path": "\(L("menu.tab"))>\(L("menu.quit"))"])?["ok"] as? Bool == false else { return finish("menu path to a missing item succeeded") }
                notes.append("app_state, list_controls, press_control, menu")
                // close
                _ = AgentControl.call(["op": "close_tab", "tab": a]); _ = AgentControl.call(["op": "close_tab", "tab": b])
                let left = (AgentControl.call(["op": "tabs"])?["tabs"] as? [[String: Any]])?.filter { $0["agent"] as? Bool == true }.count ?? -1
                guard left == 0 else { return finish("\(left) agent tabs left after close_tab") }
                notes.append("close_tab")
                finish(nil)
            }
        }
    }
}

extension SelfTest {
    /// flisk-browser://agent-control?enable=1 shows one sheet; Don't allow keeps it off and silences repeats for 30 s; Allow turns it on.
    static func seedAgentControlConsent(_ app: App) {
        register("agent-control-url-asks-and-needs-a-click") { app, done in
            let wasOn = AgentControl.shared.isOn, wasSaved = AgentControl.savedOn
            AgentControl.shared.setEnabled(false, persist: false)
            AgentControl.denyUntil = .distantPast
            let url = URL(string: "flisk-browser://agent-control?enable=1")!
            func sheetButtons() -> [NSButton] { AgentControl.currentAlert?.buttons ?? [] }
            func restore() {
                AgentControl.denyUntil = .distantPast
                UserDefaults.standard.set(wasSaved, forKey: AgentControl.defaultsKey)
                AgentControl.shared.setEnabled(wasOn, persist: false)
            }
            func fail(_ m: String) { restore(); done(.fail(m)) }
            app.application(NSApp, open: [url])
            expect(within: 3, { app.window.attachedSheet != nil && sheetButtons().count == 3 }, pass: "sheet", fail: "no sheet with three buttons") { o in
                if case .fail = o { return fail("the URL did not show the sheet") }
                guard !AgentControl.shared.isOn else { return fail("it turned on before any click") }
                app.application(NSApp, open: [url])   // a second request while the sheet is up must not stack another
                sheetButtons()[2].performClick(nil)   // Don't allow
                expect(within: 3, { app.window.attachedSheet == nil }, pass: "closed", fail: "sheet stayed") { o2 in
                    if case .fail = o2 { return fail("sheet stayed after Don't allow") }
                    guard !AgentControl.shared.isOn else { return fail("Don't allow turned it on") }
                    app.application(NSApp, open: [url])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        guard app.window.attachedSheet == nil else { return fail("a repeat inside 30 s showed a sheet again") }
                        AgentControl.denyUntil = .distantPast
                        app.application(NSApp, open: [url])
                        expect(within: 3, { app.window.attachedSheet != nil && sheetButtons().count == 3 }, pass: "sheet again", fail: "no second sheet") { o3 in
                            if case .fail = o3 { return fail("no sheet after the pause") }
                            sheetButtons()[1].performClick(nil)   // Allow this session
                            expect(within: 3, { AgentControl.shared.isOn && !AgentControl.savedOn || AgentControl.shared.isOn && wasSaved },
                                   pass: "on", fail: "Allow this session did not turn it on") { o4 in
                                if case .fail = o4 { return fail("Allow this session did not turn it on") }
                                let savedAfterSession = AgentControl.savedOn
                                AgentControl.shared.setEnabled(false, persist: false)
                                AgentControl.denyUntil = .distantPast
                                app.application(NSApp, open: [url])
                                expect(within: 3, { app.window.attachedSheet != nil && sheetButtons().count == 3 }, pass: "sheet", fail: "no third sheet") { o5 in
                                    if case .fail = o5 { return fail("no sheet for Allow always") }
                                    sheetButtons()[0].performClick(nil)   // Allow always
                                    expect(within: 3, { AgentControl.shared.isOn && AgentControl.savedOn }, pass: "on", fail: "Allow always did not turn it on and save it") { o6 in
                                        if case .fail = o6 { return fail("Allow always did not turn it on and save it") }
                                        restore()
                                        done(.pass("one sheet; Don't allow stayed off and silenced repeats; Allow this session on (saved \(savedAfterSession)); Allow always on and saved"))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
