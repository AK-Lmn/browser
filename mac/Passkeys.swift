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
    static func script(provider: Bool = true) -> WKUserScript {
        if provider && !entitled { return WKUserScript(source: providerJS(), injectionTime: .atDocumentStart, forMainFrameOnly: false) }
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


    /// Without the OS entitlement, create/get for a public key goes to PasskeyProvider (a local software authenticator).
    /// Conditional (autofill) requests are left to the browser, which cannot serve them without the entitlement. A create the provider cannot do still offers the system browser.
    static func providerJS() -> String {
        """
        (function(){if(!navigator.credentials||window.__fliskPk||!window.PublicKeyCredential)return;window.__fliskPk=1;
        var H=webkit.messageHandlers.\(PasskeyProvider.name),N=webkit.messageHandlers.\(name);
        function b2s(b){var u=ArrayBuffer.isView(b)?new Uint8Array(b.buffer,b.byteOffset,b.byteLength):new Uint8Array(b),s='';for(var i=0;i<u.length;i++)s+=String.fromCharCode(u[i]);return btoa(s).replace(/\\+/g,'-').replace(/\\//g,'_').replace(/=+$/,'')}
        function s2b(t){t=t.replace(/-/g,'+').replace(/_/g,'/');while(t.length%4)t+='=';var s=atob(t),u=new Uint8Array(s.length);for(var i=0;i<s.length;i++)u[i]=s.charCodeAt(i);return u.buffer}
        function desc(l){return (l||[]).map(function(d){return {id:b2s(d.id),type:d.type}})}
        function err(r){if(r.error==='TypeError')return new TypeError(r.message);return new DOMException(r.message||r.error,r.error||'NotAllowedError')}
        function isBuf(x){return x instanceof ArrayBuffer||ArrayBuffer.isView(x)}
        function mk(r,att){var o={type:'public-key',id:r.id,rawId:s2b(r.rawId),authenticatorAttachment:'platform',
        getClientExtensionResults:function(){return {}}};
        var resp=att?{clientDataJSON:s2b(r.clientDataJSON),attestationObject:s2b(r.attestationObject),getTransports:function(){return ['internal']},
        getPublicKey:function(){return s2b(r.publicKey)},getPublicKeyAlgorithm:function(){return r.publicKeyAlg},getAuthenticatorData:function(){return s2b(r.authData)}}
        :{clientDataJSON:s2b(r.clientDataJSON),authenticatorData:s2b(r.authenticatorData),signature:s2b(r.signature),userHandle:r.userHandle?s2b(r.userHandle):null};
        o.response=resp;o.toJSON=function(){var j={id:r.id,rawId:r.rawId,type:'public-key',authenticatorAttachment:'platform',clientExtensionResults:{}};
        j.response=att?{clientDataJSON:r.clientDataJSON,attestationObject:r.attestationObject,transports:['internal'],publicKey:r.publicKey,publicKeyAlgorithm:r.publicKeyAlg,authenticatorData:r.authData}
        :{clientDataJSON:r.clientDataJSON,authenticatorData:r.authenticatorData,signature:r.signature,userHandle:r.userHandle};return j};
        try{Object.setPrototypeOf(o,PublicKeyCredential.prototype);Object.setPrototypeOf(resp,(att?AuthenticatorAttestationResponse:AuthenticatorAssertionResponse).prototype)}catch(_){}
        return o}
        var oc=navigator.credentials.create.bind(navigator.credentials),og=navigator.credentials.get.bind(navigator.credentials);
        navigator.credentials.create=function(opt){if(!opt||!opt.publicKey)return oc(opt);var p=opt.publicKey;
        if(!isBuf(p.challenge)||!p.user||!isBuf(p.user.id)||!p.rp)return Promise.reject(new TypeError('invalid publicKey options'));
        try{return H.postMessage({op:'create',pk:{challenge:b2s(p.challenge),rp:p.rp,user:{id:b2s(p.user.id),name:p.user.name,displayName:p.user.displayName},
        pubKeyCredParams:p.pubKeyCredParams,excludeCredentials:desc(p.excludeCredentials)}}).then(function(r){if(r&&r.error){if(r.error==='NotSupportedError'||r.error==='UnknownError'){try{N.postMessage({host:location.host,op:'create',err:r.error})}catch(_){}}throw err(r)}return mk(r,true)})}catch(e){return Promise.reject(e)}};
        navigator.credentials.get=function(opt){if(!opt||!opt.publicKey||opt.mediation==='conditional')return og(opt);var p=opt.publicKey;
        if(!isBuf(p.challenge))return Promise.reject(new TypeError('invalid publicKey options'));
        try{return H.postMessage({op:'get',pk:{challenge:b2s(p.challenge),rpId:p.rpId,allowCredentials:desc(p.allowCredentials)}}).then(function(r){if(r&&r.error)throw err(r);return mk(r,false)})}catch(e){return Promise.reject(e)}};
        try{PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable=function(){return Promise.resolve(true)};
        PublicKeyCredential.isConditionalMediationAvailable=function(){return Promise.resolve(false)}}catch(_){}})();
        """
    }

    func install(in u: WKUserContentController, provider: Bool = true) {
        u.add(self, name: Passkeys.name)
        if provider && !Passkeys.entitled { u.addScriptMessageHandler(PasskeyProvider.shared, contentWorld: .page, name: PasskeyProvider.name) }
        u.addUserScript(Passkeys.script(provider: provider))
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
