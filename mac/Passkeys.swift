import Cocoa
import WebKit
import Security

// Passkeys (WebAuthn) in WKWebView.
// WKWebView can only do WebAuthn for every site when the app is signed with the restricted entitlement
// com.apple.developer.web-browser.public-key-credential (Apple grants it on request; build.sh adds it when PROFILE is set).
// Without it navigator.credentials.create/get for a public key fails, often at once, while PublicKeyCredential still exists,
// so sites offer passkeys and then fail (or show "partial passkey support"). Nothing in WKWebViewConfiguration switches this on.
// This file does what an unsigned build can do: detect the entitlement and, when a passkey call fails, offer the system browser.

final class Passkeys: NSObject, WKScriptMessageHandler {
    static let name = "passkey"
    static let entitlement = "com.apple.developer.web-browser.public-key-credential"
    private var told = Set<String>()   // hosts already offered the fallback this run

    /// True when this build carries the browser passkey entitlement (and so the OS lets every site use passkeys).
    static var entitled: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let v = SecTaskCopyValueForEntitlement(task, entitlement as CFString, nil) else { return false }
        return (v as? Bool) == true
    }

    /// Wraps navigator.credentials.create/get. A failure that means "this browser cannot do it" is reported once per host;
    /// a user cancel (AbortError, or a late NotAllowedError when the entitlement is present) never is.
    static func script() -> WKUserScript {
        let js = """
        (function(){if(!navigator.credentials||window.__fliskPk)return;window.__fliskPk=1;var E=\(entitled ? "true" : "false");
        function wrap(n){var o=navigator.credentials[n];if(!o)return;
        navigator.credentials[n]=function(opt){var t=Date.now(),p=o.apply(this,arguments);
        if(!opt||!opt.publicKey||opt.mediation==='conditional')return p;
        return p.catch(function(e){var nm=e&&e.name,d=Date.now()-t;if(/focus/i.test(String(e&&e.message)))throw e;
        var bad=nm!=='AbortError'&&(!E||nm==='SecurityError'||nm==='NotSupportedError'||(nm==='NotAllowedError'&&d<300));
        if(bad){try{webkit.messageHandlers.\(name).postMessage({host:location.host,op:n,err:String(nm)})}catch(_){}}
        throw e})}}
        wrap('create');wrap('get')})();
        """
        return WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    func install(in u: WKUserContentController) {
        u.add(self, name: Passkeys.name)
        u.addUserScript(Passkeys.script())
    }

    func userContentController(_ u: WKUserContentController, didReceive m: WKScriptMessage) {
        // The host comes from WebKit's frame origin, not from the page-supplied message body.
        guard (m.body as? [String: Any]) != nil, !m.frameInfo.securityOrigin.host.isEmpty else { return }
        let host = m.frameInfo.securityOrigin.host
        guard told.insert(host).inserted else { return }
        let page = m.webView?.url
        ToastCenter.show(ToastSpec(body: L("passkey.fail_body", ["host": host]), actionTitle: L("passkey.fail_action"),
                                   action: { if let p = page { Passkeys.openInSystemBrowser(p) } }, id: "passkey"))
    }

    /// Opens the page in another browser. If this app is the default browser, Safari is used so the link cannot loop back here.
    static func openInSystemBrowser(_ u: URL) {
        let ws = NSWorkspace.shared
        var app = ws.urlForApplication(toOpen: u)
        if let a = app, Bundle(url: a)?.bundleIdentifier == Bundle.main.bundleIdentifier { app = ws.urlForApplication(withBundleIdentifier: "com.apple.Safari") }
        if let a = app { ws.open([u], withApplicationAt: a, configuration: NSWorkspace.OpenConfiguration()) } else { ws.open(u) }
    }
}
