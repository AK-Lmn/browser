import Cocoa

Localizer.shared.load()   // before any UI is built, so every L() call resolves
let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
SelfTest.armIfRequested(delegate)   // BROWSER_SELFTEST=1 only: runs the in-app checks, writes selftest.log, quits
app.setActivationPolicy(.regular)
app.run()
