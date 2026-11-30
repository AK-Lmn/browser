import Cocoa

// Tools popover (toolbar button and Tools menu): show or hide each pane, plus the layout chooser.
// Rows reuse ListRow from Plus.swift. Everything here is local.

final class ToolsPopover: NSPopover {
    unowned let app: App
    private let stack = NSStackView()

    init(app: App) {
        self.app = app
        super.init()
        behavior = .transient; animates = !reduceMotion
        let host = NSVisualEffectView()
        host.material = .popover; host.blendingMode = .behindWindow; host.state = .active
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(stack)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: 320),
            stack.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 8), stack.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: host.topAnchor, constant: 8), stack.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -8),
        ])
        let vc = NSViewController(); vc.view = host; contentViewController = vc
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    func reload() { rebuild() }
    private func keys(_ s: String) -> NSTextField { label(s, size: 12, color: Theme.text3) }
    private func row(_ symbol: String, _ title: String, _ sub: String, _ shortcut: String, enabled: Bool = true, _ f: @escaping () -> Void) {
        let r = ListRow(symbol: symbol, title: title, subtitle: sub, trailing: keys(shortcut)) { [weak self] in self?.performClose(nil); f() }
        if !enabled { r.alphaValue = 0.4; r.onClick = nil }
        stack.addArrangedSubview(r); r.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    private func rebuild() {
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        let a = app
        row("globe", "Browser", "Focus the page", "\u{21E7}\u{2318}B") { a.focusBrowser() }
        row("folder", "Files", "Show the data folder in Finder", "\u{21E7}\u{2318}F") { a.revealFiles() }
        row("terminal", "Terminal", a.visibleTerminal ? "Shown" : "Hidden", "\u{2318}J") { a.toggleTerminal() }
        row("bubble.left.and.magnifyingglass", "Side chat", a.visibleChat ? "Shown" : "Hidden", "\u{2318};") { a.toggleChat() }
        row("square.stack.3d.up", "Background tasks", "Speed stats and benchmark", "\u{2318}Y") { a.showStats() }
        row("iphone.and.ipad", "Device preview", a.tab.device.on ? "On: \(a.tab.device.preset?.name ?? "")" : "Resize like a phone or tablet", "\u{2325}\u{2318}M") { a.toggleDevice() }
        let simOK = Simulator.webURL(for: a.tabURL(a.tab)) != nil
        row("iphone.gen3", "iOS Simulator", simOK ? "Open this page in Mobile Safari" : "Only web pages (http/https)", "\u{21E7}\u{2318}I", enabled: simOK) { a.openInSimulator() }
        let line = Surface(); line.fill = Theme.hairline
        stack.addArrangedSubview(line)
        NSLayoutConstraint.activate([line.heightAnchor.constraint(equalToConstant: 1), line.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        row("rectangle.split.3x1", "Choose layout...", "Layout \(a.curLayout.rawValue): \(a.curLayout.spec.title)", "\u{21E7}\u{2318}L") { a.showChooser() }
    }
}
