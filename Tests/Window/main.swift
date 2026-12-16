// Opt-in AppKit integration test. Run as a separate executable, never inside
// the production bundle. The default test leaves the guard disabled.
import AppKit

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
let settings = Settings.shared
settings.selectedTab = 1
settings.showInMenuBar = true
let live = CommandLine.arguments.contains("--live")
settings.enabled = live
if live {
    settings.disableAuto = true
    settings.brightness = 0.2
    settings.idleTimeout = 30
}
func fail(_ reason: String) -> Never {
    print("FAIL", reason)
    exit(1)
}
func window() -> NSWindow? {
    app.windows.first { $0.title == "TouchBar Pin" && $0.isVisible }
}
func tree(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(tree) }
func menuSwitch() -> NSSwitch {
    guard let root = window()?.contentView,
          let control = tree(root).compactMap({ $0 as? NSSwitch }).first(where: {
              $0.action == NSSelectorFromString("menuChanged:")
          }) else { fail("menu switch missing") }
    return control
}
func changeMenu(_ visible: Bool) {
    let control = menuSwitch()
    control.state = visible ? .on : .off
    control.sendAction(control.action, to: control.target)
    if (delegate.statusItem != nil) != visible || settings.showInMenuBar != visible { fail("menu visibility") }
}
func foreground() {
    guard window() != nil, app.activationPolicy() == .regular, Engine.shared.onStatus != nil else { fail("foreground") }
}
func background() {
    guard window() == nil, app.activationPolicy() == .accessory, Engine.shared.onStatus == nil else { fail("background") }
}
var stage = 0
var passes = 0
Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
    passes += 1
    if passes > 40 { fail("launch timeout") }
    switch stage {
    case 0:
        guard window() != nil else { return }
        foreground()
        guard delegate.statusItem?.button?.image?.isTemplate == true else { fail("icon") }
        changeMenu(false)
        window()?.performClose(nil)
    case 1:
        background()
        _ = delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false)
    case 2:
        foreground()
        guard menuSwitch().state == .off else { fail("preference") }
        changeMenu(true)
        window()?.performClose(nil)
        print("BACKGROUND", ProcessInfo.processInfo.processIdentifier)
        fflush(stdout)
    case 3...12:
        background()
        if live && !TouchBar.shared.isConnected { fail("disconnected") }
    case 13:
        if live { print("Background nits", TouchBar.shared.physicalNits() as Any) }
        delegate.statusItem?.menu?.performActionForItem(at: 0)
    default:
        foreground()
        print("PASS close, Dock policy, menu visibility, reopen, background")
        app.terminate(nil)
    }
    stage += 1
}
app.run()
