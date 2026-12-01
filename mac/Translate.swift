import Cocoa
import SwiftUI
import Translation

// Optional on-device translation of the app's own interface strings (the ~170 values of en.json) with Apple's Translation framework.
// Offered only where macOS says the language pair is supported. Only static UI strings are fed in: never page text, URLs, tab titles or questions.
// The only network use is macOS downloading a language pack, and only after the person agrees.

enum OnDeviceTranslate {
    enum Offer { case none, installed, download }

    /// Whether this Mac can translate English into `code`. Async: the framework asks the system.
    static func availability(_ code: String, _ done: @escaping (Offer) -> Void) {
        guard #available(macOS 15, *) else { return done(.none) }
        Task { @MainActor in
            let st = await LanguageAvailability().status(from: Locale.Language(identifier: "en"), to: Locale.Language(identifier: code))
            switch st { case .installed: done(.installed); case .supported: done(.download); default: done(.none) }
        }
    }

    private static var host: NSView?

    /// Translate every value of en.json. A result that loses or changes a {placeholder} falls back to English for that key only.
    static func run(code: String, g: Greeting, in root: NSView, done: @escaping (Bool) -> Void) {
        guard #available(macOS 15, *) else { return done(false) }
        let en = Localizer.shared.englishStrings.filter { $0.key != "_meta" }
        // protect {name} as [0], [1] ... so the engine cannot translate the placeholder
        var items: [(key: String, text: String, ph: [String])] = []
        for (k, v) in en.sorted(by: { $0.key < $1.key }) {
            var ph: [String] = [], t = ""
            var name = "", inName = false
            for ch in v {
                if inName { if ch == "}" { t += "[\(ph.count)]"; ph.append(name); inName = false; name = "" } else { name.append(ch) } }
                else if ch == "{" { inName = true } else { t.append(ch) }
            }
            if inName { t += "{" + name }
            items.append((k, t, ph))
        }
        var cfg = TranslationSession.Configuration(source: Locale.Language(identifier: "en"), target: Locale.Language(identifier: code))
        cfg.invalidate()
        let view = NSHostingView(rootView: TranslateHost(config: cfg, items: items.map { ($0.key, $0.text) }) { result in
            host?.removeFromSuperview(); host = nil
            guard let result = result else { return done(false) }
            var out: [String: String] = [:]
            for it in items {
                guard let r = result[it.key] else { continue }
                var s = r, ok = true
                for (i, name) in it.ph.enumerated() {
                    let tok = "[\(i)]"
                    if s.components(separatedBy: tok).count != 2 { ok = false; break }
                    s = s.replacingOccurrences(of: tok, with: "{\(name)}")
                }
                if ok, !s.isEmpty, !s.contains("[") || en[it.key]!.contains("[") { out[it.key] = s }
            }
            done(!out.isEmpty && Localizer.shared.installCache(code: code, name: g.name, native: g.native, rtl: g.rtl, strings: out))
        })
        view.frame = NSRect(x: 0, y: 0, width: 1, height: 1); view.alphaValue = 0.01
        host?.removeFromSuperview(); host = view; root.addSubview(view)
    }
}

@available(macOS 15, *)
private struct TranslateHost: View {
    let config: TranslationSession.Configuration
    let items: [(String, String)]
    let finish: ([String: String]?) -> Void
    var body: some View {
        Color.clear.translationTask(config) { session in
            do {
                let reqs = items.map { TranslationSession.Request(sourceText: $0.1, clientIdentifier: $0.0) }
                var out: [String: String] = [:]
                for r in try await session.translations(from: reqs) { if let id = r.clientIdentifier { out[id] = r.targetText } }
                finish(out)
            } catch { finish(nil) }
        }
    }
}
