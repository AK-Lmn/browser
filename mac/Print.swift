import Cocoa
import WebKit

// Print and Save as PDF for the current tab. Print opens the system print panel, which already offers Save as PDF.
// Save Page as PDF skips the panel: WebKit renders the page to PDF data, written to a file the user picks.

extension App {
    /// Cmd+P: the system print panel for the current page.
    @objc func printPage() {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        info.isHorizontallyCentered = false
        info.topMargin = 36; info.bottomMargin = 36; info.leftMargin = 36; info.rightMargin = 36
        let op = tab.web.printOperation(with: info)
        op.showsPrintPanel = true
        op.showsProgressPanel = true
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// File > Save Page as PDF: asks for a destination first, then renders the page and writes it there.
    @objc func savePageAsPDF() {
        let web = tab.web
        let panel = NSSavePanel()
        panel.allowedFileTypes = ["pdf"]
        panel.nameFieldStringValue = Self.pdfFileName(web.title)
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            web.createPDF(configuration: WKPDFConfiguration()) { result in
                switch result {
                case .success(let data):
                    do {
                        try data.write(to: url, options: .atomic)
                        ToastCenter.show(ToastSpec(body: L("pdf.saved", ["name": url.lastPathComponent]), actionTitle: L("pdf.show"),
                                                   action: { NSWorkspace.shared.activateFileViewerSelecting([url]) }, id: "pdf"))
                    } catch {
                        ToastCenter.show(ToastSpec(body: L("pdf.failed", ["error": error.localizedDescription]), id: "pdf"))
                    }
                case .failure(let error):
                    ToastCenter.show(ToastSpec(body: L("pdf.failed", ["error": error.localizedDescription]), id: "pdf"))
                }
            }
        }
    }

    /// Page title as a file name: path separators and colons removed, length capped, "Page.pdf" when there is no title.
    static func pdfFileName(_ title: String?) -> String {
        let cleaned = (title ?? "")
            .components(separatedBy: CharacterSet(charactersIn: "/\\:\n\r\t"))
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = String(cleaned.prefix(120))
        return (base.isEmpty ? L("pdf.default_name") : base) + ".pdf"
    }
}
