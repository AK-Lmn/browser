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
