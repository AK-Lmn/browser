import Cocoa
import WebKit

// File inputs (<input type=file>). WebKit asks its UI delegate for the files; we show an NSOpenPanel as a sheet
// on the web view's window, or run it modally when the view has no window. The system prompt text is localized
// by macOS, so no strings are added here.

enum UploadPanel {
    /// Calls `done` exactly once: the chosen URLs on OK, nil on cancel.
    static func present(_ p: WKOpenPanelParameters, on window: NSWindow?, done: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = p.allowsDirectories
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        let finish: (NSApplication.ModalResponse) -> Void = { r in done(r == .OK ? panel.urls : nil) }
        if let w = window { panel.beginSheetModal(for: w, completionHandler: finish) } else { finish(panel.runModal()) }
    }
}

extension App {
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        UploadPanel.present(p, on: w.window, done: completionHandler)
    }
}

extension ChatPane {
    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        UploadPanel.present(p, on: w.window, done: completionHandler)
    }
}
