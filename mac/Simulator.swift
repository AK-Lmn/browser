import Cocoa

// Open the current page in Mobile Safari inside an iOS Simulator via xcrun simctl.
// Every command is an argv array (never a shell), runs off the main thread with a timeout, and every failure
// ends in a toast. SIMULATOR_DRYRUN=1 reports the argv lists instead of running them.

final class Simulator {
    static let shared = Simulator()
    static let xcrun = "/usr/bin/xcrun"
    static var dryRun: Bool { ProcessInfo.processInfo.environment["SIMULATOR_DRYRUN"] == "1" }
    private var running = false
    private let q = DispatchQueue(label: "sim", qos: .userInitiated)

    /// The real http(s) URL for a tab URL; nil when the page cannot open in a Simulator.
    static func webURL(for s: String) -> URL? {
        guard var u = URL(string: s), let sc = u.scheme?.lowercased(), sc == "http" || sc == "https", u.host != nil else { return nil }
        if u.host == "127.0.0.1", u.port == 7777, let c = URLComponents(url: u, resolvingAgainstBaseURL: false),
           let raw = c.queryItems?.first(where: { $0.name == "url" })?.value, let inner = URL(string: raw), inner.scheme?.hasPrefix("http") == true { u = inner }
        return u
    }

    struct Result { var code: Int32; var out: String; var err: String; var timedOut = false }
    func run(_ args: [String], timeout: TimeInterval = 20) -> Result {
        let p = Process(); p.executableURL = URL(fileURLWithPath: Simulator.xcrun); p.arguments = args
        let o = Pipe(), e = Pipe(); p.standardOutput = o; p.standardError = e
        do { try p.run() } catch { return Result(code: 127, out: "", err: "\(error.localizedDescription)") }
        var timedOut = false
        let kill = DispatchWorkItem { timedOut = true; p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: kill)
        var od = Data(), ed = Data()
        let g = DispatchGroup()
        g.enter(); DispatchQueue.global().async { od = o.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        g.enter(); DispatchQueue.global().async { ed = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
        p.waitUntilExit(); kill.cancel(); g.wait()
        return Result(code: p.terminationStatus, out: String(decoding: od, as: UTF8.self), err: String(decoding: ed, as: UTF8.self), timedOut: timedOut)
    }

    private func toast(_ title: String?, _ body: String, sticky: Bool = false, action: (String, () -> Void)? = nil) {
        DispatchQueue.main.async { ToastCenter.show(ToastSpec(title: title, body: body, actionTitle: action?.0, action: action?.1, sticky: sticky, id: "sim")) }
    }
    private func fail(_ short: String, details: String) {
        let line = details.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? short
        let body = String((line.isEmpty ? short : line).prefix(140))
        toast("Simulator error", body, action: ("Copy details", { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(details, forType: .string) }))
        DispatchQueue.main.async { (NSApp.delegate as? App)?.statusBar.flash("Simulator: \(short)") }
        running = false
    }

    func open(_ url: URL) {
        if running { toast(nil, "Already opening in the Simulator..."); return }
        running = true
        let ustr = url.absoluteString
        if Simulator.dryRun {
            let lines = ["xcrun --find simctl", "xcrun simctl list devices booted --json", "xcrun simctl boot <udid>", "open -a Simulator", "xcrun simctl bootstatus <udid>", "xcrun simctl openurl booted \(ustr)"]
            FileHandle.standardError.write(Data(("SIMULATOR_DRYRUN\n" + lines.joined(separator: "\n") + "\n").utf8))
            toast("Dry run", "Would open \(url.host ?? ustr) in the Simulator"); running = false; return
        }
        q.async { [self] in
            guard FileManager.default.isExecutableFile(atPath: Simulator.xcrun) else {
                toast("Xcode tools missing", "Xcode command line tools not found. Install Xcode, then run xcode-select --install",
                      action: ("Copy command", { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("xcode-select --install", forType: .string) }))
                running = false; return
            }
            let f = run(["--find", "simctl"], timeout: 10)
            if f.code != 0 { fail("simctl unavailable", details: "simctl unavailable. Install Xcode and open it once to finish setup.\n\nxcrun --find simctl\n\(f.err)"); return }
            let shown = DispatchWorkItem { [self] in toast(nil, "Opening in iOS Simulator...") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: shown)
            func done() { shown.cancel() }

            var target = "booted", name = "Simulator"
            let b = run(["simctl", "list", "devices", "booted", "--json"], timeout: 15)
            if b.code != 0 { done(); fail("could not list devices", details: "xcrun simctl list devices booted --json\n\(b.err)"); return }
            let booted = Simulator.devices(b.out).filter { $0.runtime.contains("iOS") && $0.state == "Booted" }
            if let d = booted.first { name = d.name }
            else {
                let a = run(["simctl", "list", "devices", "available", "--json"], timeout: 15)
                let avail = Simulator.devices(a.out).filter { $0.runtime.contains("iOS") && $0.name.hasPrefix("iPhone") }
                guard let pick = Simulator.prefer(avail, last: UserDefaults.standard.string(forKey: "sim.lastUDID")) else {
                    done(); fail("no iPhone simulator", details: "No iPhone simulator is installed. Add one in Xcode > Settings > Platforms"); return
                }
                name = pick.name; target = pick.udid
                toast(nil, "Booting \(name)...", sticky: true)
                let bt = run(["simctl", "boot", pick.udid], timeout: 30)
                if bt.code != 0 && bt.code != 149 && !bt.err.contains("current state: Booted") {
                    done(); fail("boot failed", details: "xcrun simctl boot \(pick.udid)\n\(bt.err)"); return
                }
                UserDefaults.standard.set(pick.udid, forKey: "sim.lastUDID")
            }
            Simulator.openApp()
            if target != "booted" {
                let bs = run(["simctl", "bootstatus", target], timeout: 60)
                if bs.timedOut { done(); fail("boot timed out", details: "xcrun simctl bootstatus \(target) did not finish in 60 s"); return }
                if bs.code != 0 { done(); fail("boot failed", details: "xcrun simctl bootstatus \(target)\n\(bs.err)"); return }
            }
            let r = run(["simctl", "openurl", target, ustr], timeout: 20)
            done()
            if r.code != 0 { fail("could not open the page", details: "xcrun simctl openurl \(target) \(ustr)\n\(r.err)"); return }
            toast(nil, "Opened in \(name)"); running = false
        }
    }
    static func openApp() {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-a", "Simulator"]
        try? p.run(); p.waitUntilExit()
    }

    struct Dev { let udid: String, name: String, state: String, runtime: String }
    static func devices(_ json: String) -> [Dev] {
        guard let d = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let m = d["devices"] as? [String: [[String: Any]]] else { return [] }
        var out: [Dev] = []
        for (rt, list) in m { for e in list {
            guard let u = e["udid"] as? String, let n = e["name"] as? String else { continue }
            if (e["isAvailable"] as? Bool) == false { continue }
            out.append(Dev(udid: u, name: n, state: e["state"] as? String ?? "", runtime: rt))
        } }
        return out
    }
    /// Last used, else newest runtime's newest "iPhone N Pro", else any iPhone.
    static func prefer(_ l: [Dev], last: String?) -> Dev? {
        if let x = last, let d = l.first(where: { $0.udid == x }) { return d }
        func ver(_ s: String) -> [Int] { s.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) } }
        func newer(_ a: [Int], _ b: [Int]) -> Bool { for (x, y) in zip(a, b) where x != y { return x > y }; return a.count > b.count }
        func model(_ n: String) -> Int { ver(n).first ?? 0 }
        return l.sorted { a, b in
            if a.runtime != b.runtime { return newer(ver(a.runtime), ver(b.runtime)) }
            let ap = a.name.contains("Pro") && !a.name.contains("Max"), bp = b.name.contains("Pro") && !b.name.contains("Max")
            if ap != bp { return ap }
            return model(a.name) > model(b.name)
        }.first
    }
}

extension App {
    @objc func openInSimulator() {
        guard !tabs.isEmpty else { return }
        openInSimulatorTab(tab)
    }
    func openInSimulatorTab(_ t: Tab) {
        guard let u = Simulator.webURL(for: tabURL(t)) else {
            ToastCenter.show(ToastSpec(body: "Only web pages (http/https) can open in the Simulator", id: "sim")); return
        }
        Simulator.shared.open(u)
    }
    @objc func menuSimulator(_ s: NSMenuItem) { if let t = tabFrom(s) { openInSimulatorTab(t) } }
}
