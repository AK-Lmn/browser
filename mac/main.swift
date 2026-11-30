import Cocoa

Localizer.shared.load()   // before any UI is built, so every L() call resolves
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
