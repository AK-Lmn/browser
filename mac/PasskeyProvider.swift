import Cocoa
import WebKit
import CryptoKit
import LocalAuthentication
import Security

// A software WebAuthn authenticator for sites that the OS will not serve (this build has no browser passkey entitlement).
// The page's navigator.credentials.create/get for a public key is routed here (see Passkeys.script). Keys are P-256 (ES256),
// one per site and account, kept in the login keychain. Every create and every sign-in asks the person first, then asks the
// Mac owner to confirm (Touch ID or the login password). Passkeys made here live on this Mac and in this browser only: they
// do not sync, and iCloud Keychain passkeys are not visible here. Not compiled or run in the authoring environment.

enum PKB64 {
    static func enc(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func dec(_ s: String) -> Data? {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }
}

/// The few CBOR shapes WebAuthn needs (definite lengths, canonical key order, keys written in the order given).
enum PKCBOR {
    private static func head(_ major: UInt8, _ n: Int) -> Data {
        let m = major << 5
        if n < 24 { return Data([m | UInt8(n)]) }
        if n < 256 { return Data([m | 24, UInt8(n)]) }
        return Data([m | 25, UInt8((n >> 8) & 255), UInt8(n & 255)])
    }
    static func int(_ n: Int) -> Data { n >= 0 ? head(0, n) : head(1, -1 - n) }
    static func bytes(_ b: Data) -> Data { head(2, b.count) + b }
    static func text(_ s: String) -> Data { let u = Data(s.utf8); return head(3, u.count) + u }
    static func map(_ n: Int) -> Data { head(5, n) }
    static let emptyMap = Data([0xA0])
}

/// What is stored for one passkey. The private key is the 32 byte P-256 scalar.
struct PasskeyRecord: Codable {
    var id: String            // credential id, base64url
    var rpId: String
    var userHandle: String    // base64url
    var userName: String
    var displayName: String
    var key: String           // base64url of the private key bytes
    var signCount: UInt32
    var created: Double
}

enum PasskeyStore {
    static let service = "si.flisk.browser.passkeys"
    static func all() -> [PasskeyRecord] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let arr = out as? [Data] else { return [] }
        return arr.compactMap { try? JSONDecoder().decode(PasskeyRecord.self, from: $0) }
    }
    static func forRP(_ rp: String) -> [PasskeyRecord] { all().filter { $0.rpId == rp } }
    @discardableResult static func save(_ r: PasskeyRecord) -> Bool {
        guard let data = try? JSONEncoder().encode(r) else { return false }
        let key: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: r.id]
        let upd = SecItemUpdate(key as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if upd == errSecSuccess { return true }
        if upd != errSecItemNotFound { return false }   // locked or denied: do not turn it into a confusing add
        var add = key; add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
    static func delete(id: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id] as CFDictionary)
    }
}

/// Pure WebAuthn byte building, kept separate from the UI so it can be self-tested.
enum PasskeyCrypto {
    static func rpIdHash(_ rp: String) -> Data { Data(SHA256.hash(data: Data(rp.utf8))) }
    static func u32(_ n: UInt32) -> Data { Data([UInt8((n >> 24) & 255), UInt8((n >> 16) & 255), UInt8((n >> 8) & 255), UInt8(n & 255)]) }

    /// COSE_Key for an ES256 public key. `x963` is 0x04 | X(32) | Y(32).
    static func coseKey(x963: Data) -> Data? {
        guard x963.count == 65, x963[x963.startIndex] == 4 else { return nil }
        let x = x963.subdata(in: (x963.startIndex + 1)..<(x963.startIndex + 33)), y = x963.subdata(in: (x963.startIndex + 33)..<(x963.startIndex + 65))
        return PKCBOR.map(5) + PKCBOR.int(1) + PKCBOR.int(2) + PKCBOR.int(3) + PKCBOR.int(-7)
            + PKCBOR.int(-1) + PKCBOR.int(1) + PKCBOR.int(-2) + PKCBOR.bytes(x) + PKCBOR.int(-3) + PKCBOR.bytes(y)
    }
    /// flags: UP 0x01, UV 0x04, AT 0x40. Both user presence and verification are real (the Mac owner just confirmed).
    static func authData(rpId: String, signCount: UInt32, credentialId: Data?, cose: Data?) -> Data {
        var d = rpIdHash(rpId)
        d.append(credentialId == nil ? 0x05 : 0x45)
        d.append(u32(signCount))
        if let id = credentialId, let c = cose {
            d.append(Data(repeating: 0, count: 16))   // AAGUID: none
            d.append(Data([UInt8((id.count >> 8) & 255), UInt8(id.count & 255)]))
            d.append(id); d.append(c)
        }
        return d
    }
    /// Attestation "none": no statement, which every relying party that accepts software passkeys allows.
    static func attestationObject(authData: Data) -> Data {
        PKCBOR.map(3) + PKCBOR.text("fmt") + PKCBOR.text("none") + PKCBOR.text("attStmt") + PKCBOR.emptyMap + PKCBOR.text("authData") + PKCBOR.bytes(authData)
    }
    static func clientData(type: String, challenge: String, origin: String) -> Data {
        // Built by hand in a fixed order; challenge is base64url (safe characters) and origin is validated by the caller.
        Data("{\"type\":\"\(type)\",\"challenge\":\"\(challenge)\",\"origin\":\"\(origin)\",\"crossOrigin\":false}".utf8)
    }
    static func sign(key raw: Data, authData: Data, clientDataJSON: Data) -> Data? {
        guard let k = try? P256.Signing.PrivateKey(rawRepresentation: raw) else { return nil }
        var msg = authData; msg.append(Data(SHA256.hash(data: clientDataJSON)))
        return (try? k.signature(for: msg))?.derRepresentation
    }
}

final class PasskeyProvider: NSObject, WKScriptMessageHandlerWithReply {
    static let name = "fliskPasskeyAuth"
    static let shared = PasskeyProvider()

    private func fail(_ name: String, _ msg: String) -> [String: Any] { ["error": name, "message": msg] }

    /// The origin WebKit reports for the calling frame (never the page's own claim). nil when passkeys must not be served.
    private func frameOrigin(_ f: WKFrameInfo) -> (origin: String, host: String)? {
        guard f.isMainFrame else { return nil }   // no passkeys from embedded frames
        let o = f.securityOrigin
        let proto = o.protocol.lowercased(), host = o.host.lowercased()
        guard !host.isEmpty, proto == "https" || (proto == "http" && host == "localhost") else { return nil }
        let defaultPort = proto == "https" ? 443 : 80
        let effPort = o.port == 0 ? defaultPort : o.port
        // The frame's own URL must agree with its security origin (a sandboxed or opaque document must not pass as the real site).
        guard let u = f.request.url, u.scheme?.lowercased() == proto, u.host?.lowercased() == host, (u.port ?? defaultPort) == effPort else { return nil }
        let port = effPort == defaultPort ? "" : ":\(effPort)"
        return ("\(proto)://\(host)\(port)", host)
    }
    /// The relying party id must be the page's host or a parent domain of it, and not a bare top-level name.
    private func validRP(_ rp: String, host: String) -> Bool {
        if isIPHost(host) || isIPHost(rp) { return rp == host }   // an address may only use itself
        guard rp == host || host.hasSuffix("." + rp) else { return false }
        if PasskeyProvider.sharedSuffixes.contains(rp) { return false }   // never a public or multi-tenant suffix
        return rp.contains(".") || rp == "localhost"
    }
    private func isIPHost(_ h: String) -> Bool { h.contains(":") || h.contains("[") || (!h.isEmpty && h.allSatisfy { $0.isNumber || $0 == "." }) }
    /// Not the full Public Suffix List: the common public and multi-tenant suffixes, so one tenant cannot claim the whole suffix.
    /// Anything missing here is a gap; embedding the real list is the follow-up.
    static let sharedSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "com.au", "net.au", "org.au", "co.jp", "co.nz", "co.za", "co.in", "co.kr", "com.br", "com.cn", "com.mx", "com.tr", "com.ar",
        "github.io", "gitlab.io", "herokuapp.com", "vercel.app", "netlify.app", "pages.dev", "workers.dev", "web.app", "firebaseapp.com", "appspot.com",
        "azurewebsites.net", "cloudfront.net", "amazonaws.com", "s3.amazonaws.com", "blogspot.com", "wordpress.com", "onrender.com", "fly.dev", "surge.sh", "glitch.me",
        "repl.co", "trycloudflare.com", "ngrok.io", "ngrok-free.app", "myshopify.com", "cloudflare.net", "azureedge.net", "wixsite.com", "weebly.com", "bitbucket.io"]
    private func clean(_ s: String, _ n: Int = 64) -> String {
        let kept = s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0) && $0.value != 0x202E && $0.value != 0x202D }
        var v = String.UnicodeScalarView(); v.append(contentsOf: kept)
        return String(String(v).prefix(n))
    }
    private static let b64url = try! NSRegularExpression(pattern: "^[A-Za-z0-9_-]+$")
    private func isB64url(_ s: String) -> Bool { PasskeyProvider.b64url.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
    /// One request at a time per web view, and only from a visible tab: a page cannot stack prompts.
    private var busy = Set<ObjectIdentifier>()

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = m.body as? [String: Any], let op = body["op"] as? String, let pk = body["pk"] as? [String: Any] else {
            replyHandler(fail("NotSupportedError", "bad request"), nil); return
        }
        guard let (origin, host) = frameOrigin(m.frameInfo) else {
            replyHandler(fail("NotAllowedError", "passkeys need a secure top-level page"), nil); return
        }
        guard let challenge = pk["challenge"] as? String, isB64url(challenge), PKB64.dec(challenge) != nil else {
            replyHandler(fail("TypeError", "missing challenge"), nil); return
        }
        guard let wv = m.webView, let win = wv.window, !wv.isHiddenOrHasHiddenAncestor else {
            replyHandler(fail("NotAllowedError", "the page is not visible"), nil); return
        }
        let wid = ObjectIdentifier(wv)
        guard busy.insert(wid).inserted else { replyHandler(fail("NotAllowedError", "another passkey request is in progress"), nil); return }
        let reply: (Any?, String?) -> Void = { [weak self] a, b in
            self?.busy.remove(wid)
            replyHandler(a, b)
        }
        // The page must still be on the same origin when the person answers (it may have navigated while the prompt was open).
        let same: () -> Bool = { [weak self, weak wv] in
            guard let self = self, let w = wv, let f = w.url, let h = f.host?.lowercased() else { return false }
            let p = (f.scheme ?? "").lowercased(), dp = p == "https" ? 443 : 80, port = f.port ?? dp
            let suffix = port == dp ? "" : ":\(port)"
            return h == host && "\(p)://\(h)\(suffix)" == origin && self.busy.contains(wid)
        }
        if op == "create" { create(pk, origin: origin, host: host, challenge: challenge, window: win, still: same, reply: reply) }
        else if op == "get" { get(pk, origin: origin, host: host, challenge: challenge, window: win, still: same, reply: reply) }
        else { reply(fail("NotSupportedError", "unknown operation"), nil) }
    }

    // MARK: create

    private func create(_ pk: [String: Any], origin: String, host: String, challenge: String, window: NSWindow?, still: @escaping () -> Bool, reply: @escaping (Any?, String?) -> Void) {
        let rpDict = pk["rp"] as? [String: Any]
        let rpId = ((rpDict?["id"] as? String) ?? host).lowercased()
        guard validRP(rpId, host: host) else { reply(fail("SecurityError", "the relying party id does not match this site"), nil); return }
        guard let user = pk["user"] as? [String: Any], let uid = user["id"] as? String, isB64url(uid), let handle = PKB64.dec(uid), handle.count > 0, handle.count <= 64 else {
            reply(fail("TypeError", "missing user"), nil); return
        }
        let name = clean((user["name"] as? String) ?? ""), display = clean((user["displayName"] as? String) ?? name)
        let algs = (pk["pubKeyCredParams"] as? [[String: Any]])?.compactMap { $0["alg"] as? Int } ?? []
        guard algs.isEmpty || algs.contains(-7) else { reply(fail("NotSupportedError", "only ES256 is supported"), nil); return }
        let existing = PasskeyStore.forRP(rpId)
        let excluded = ((pk["excludeCredentials"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        if existing.contains(where: { excluded.contains($0.id) }) { reply(fail("InvalidStateError", "a passkey for this account already exists"), nil); return }

        let title = L("passkey.create_title", ["host": rpId])
        let detail = L("passkey.create_body", ["name": name.isEmpty ? display : name]) + (rpId == host ? "" : "\n(" + host + ")")
        confirm(window: window, title: title, detail: detail, button: L("passkey.create_action"), choices: nil) { [weak self] ok, _ in
            guard let self = self else { return }
            guard ok else { reply(self.fail("NotAllowedError", "cancelled"), nil); return }
            self.ownerCheck(reason: title) { granted in
                guard granted, still() else { reply(self.fail("NotAllowedError", "not confirmed"), nil); return }
                let key = P256.Signing.PrivateKey()
                var idBytes = Data(count: 32)
                let rc = idBytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
                guard rc == errSecSuccess, let cose = PasskeyCrypto.coseKey(x963: key.publicKey.x963Representation) else {
                    reply(self.fail("UnknownError", "could not create a key"), nil); return
                }
                let rec = PasskeyRecord(id: PKB64.enc(idBytes), rpId: rpId, userHandle: uid, userName: name, displayName: display,
                                        key: PKB64.enc(key.rawRepresentation), signCount: 0, created: Date().timeIntervalSince1970)
                guard PasskeyStore.save(rec) else { reply(self.fail("UnknownError", "could not save the passkey to the keychain"), nil); return }
                let auth = PasskeyCrypto.authData(rpId: rpId, signCount: 0, credentialId: idBytes, cose: cose)
                let cd = PasskeyCrypto.clientData(type: "webauthn.create", challenge: challenge, origin: origin)
                let out: [String: Any] = ["id": rec.id, "rawId": rec.id, "clientDataJSON": PKB64.enc(cd),
                       "attestationObject": PKB64.enc(PasskeyCrypto.attestationObject(authData: auth)),
                       "authData": PKB64.enc(auth), "publicKey": PKB64.enc(key.publicKey.derRepresentation), "publicKeyAlg": -7]
                reply(out, nil)
            }
        }
    }

    // MARK: get

    private func get(_ pk: [String: Any], origin: String, host: String, challenge: String, window: NSWindow?, still: @escaping () -> Bool, reply: @escaping (Any?, String?) -> Void) {
        let rpId = ((pk["rpId"] as? String) ?? host).lowercased()
        guard validRP(rpId, host: host) else { reply(fail("SecurityError", "the relying party id does not match this site"), nil); return }
        let allow = ((pk["allowCredentials"] as? [[String: Any]]) ?? []).compactMap { $0["id"] as? String }
        let cands = PasskeyStore.forRP(rpId).filter { allow.isEmpty || allow.contains($0.id) }
        guard !cands.isEmpty else { reply(fail("NotAllowedError", "no passkey for this site"), nil); return }

        let labels: [String] = cands.map { c in
            if !c.userName.isEmpty { return c.userName }
            if !c.displayName.isEmpty { return c.displayName }
            return String(c.id.prefix(8)) + "…"
        }
        confirm(window: window, title: L("passkey.use_title", ["host": rpId]), detail: L("passkey.use_body"), button: L("passkey.use_action"),
                choices: cands.count > 1 ? labels : nil) { [weak self] ok, index in
            guard let self = self else { return }
            guard ok, cands.indices.contains(index) else { reply(self.fail("NotAllowedError", "cancelled"), nil); return }
            let chosen = cands[index].id
            self.ownerCheck(reason: L("passkey.use_title", ["host": rpId])) { granted in
                // Re-read just before signing so the counter never goes backwards, and fail if it cannot be saved.
                guard granted, still(), var rec = PasskeyStore.forRP(rpId).first(where: { $0.id == chosen }),
                      let raw = PKB64.dec(rec.key), let idBytes = PKB64.dec(rec.id) else { reply(self.fail("NotAllowedError", "not confirmed"), nil); return }
                rec.signCount &+= 1
                let auth = PasskeyCrypto.authData(rpId: rpId, signCount: rec.signCount, credentialId: nil, cose: nil)
                let cd = PasskeyCrypto.clientData(type: "webauthn.get", challenge: challenge, origin: origin)
                guard let sig = PasskeyCrypto.sign(key: raw, authData: auth, clientDataJSON: cd) else { reply(self.fail("UnknownError", "could not sign"), nil); return }
                guard PasskeyStore.save(rec) else { reply(self.fail("UnknownError", "could not update the passkey counter"), nil); return }
                reply(["id": PKB64.enc(idBytes), "rawId": PKB64.enc(idBytes), "clientDataJSON": PKB64.enc(cd), "authenticatorData": PKB64.enc(auth),
                       "signature": PKB64.enc(sig), "userHandle": rec.userHandle], nil)
            }
        }
    }

    // MARK: prompts

    /// Asks the person, as a sheet on the window when there is one. `choices` adds a popup (which account); the index comes back.
    private func confirm(window: NSWindow?, title: String, detail: String, button: String, choices: [String]?, done: @escaping (Bool, Int) -> Void) {
        let a = NSAlert()
        a.messageText = title; a.informativeText = detail
        a.addButton(withTitle: button); a.addButton(withTitle: L("dlg.cancel"))
        var pop: NSPopUpButton?
        if let c = choices { let p = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 26), pullsDown: false); p.addItems(withTitles: c); a.accessoryView = p; pop = p }
        let finish: (NSApplication.ModalResponse) -> Void = { r in done(r == .alertFirstButtonReturn, pop?.indexOfSelectedItem ?? 0) }
        if let w = window { a.beginSheetModal(for: w, completionHandler: finish) } else { finish(a.runModal()) }
    }

    /// Touch ID or the login password. Fails closed: with neither available nothing is signed.
    private func ownerCheck(reason: String, done: @escaping (Bool) -> Void) {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { done(false); return }
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { ok, _ in DispatchQueue.main.async { done(ok) } }
    }
}
