import AppKit
import Carbon

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var window: NSWindow?
    private(set) var statusItem: NSStatusItem?
    private let settings = Settings.shared
    private let toggle = NSMenuItem(title: "启用守护", action: #selector(toggleGuard), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == keyAELaunchedAsLogInItem
            || event?.paramDescriptor(forKeyword: AEKeyword(keyAELaunchedAsLogInItem)) != nil
        NSApp.disableRelaunchOnLogin()
        installMainMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(syncMenuBar),
                                               name: Settings.menuBarChanged, object: nil)
        syncMenuBar()
        Engine.shared.start()
        if !login { showSettings() }
    }

    private func installMainMenu() {
        let main = NSMenu()
        let menu = NSMenu(title: "TouchBar Pin")
        menu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 TouchBar Pin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let root = NSMenuItem()
        main.addItem(root)
        root.submenu = menu
        NSApp.mainMenu = main
    }

    @objc private func syncMenuBar() {
        guard settings.showInMenuBar else {
            if let item = statusItem {
                item.menu?.removeItem(toggle)
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
            return
        }
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // A single outlined Touch Bar with a short filled brightness segment.
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let bar = NSBezierPath(roundedRect: NSRect(x: 0.75, y: 5.25, width: 16.5, height: 7.5),
                                   xRadius: 2.5, yRadius: 2.5)
            bar.lineWidth = 1.5
            bar.stroke()
            NSBezierPath(roundedRect: NSRect(x: 3, y: 7.5, width: 7, height: 3),
                         xRadius: 1.5, yRadius: 1.5).fill()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "TouchBar Pin"
        item.button?.image = icon
        item.button?.toolTip = "TouchBar Pin"
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "打开设置…", action: #selector(showSettings), keyEquivalent: ",").target = self
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 TouchBar Pin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        toggle.state = settings.enabled ? .on : .off
    }

    @objc private func toggleGuard() {
        settings.enabled.toggle()
    }

    @objc private func showSettings() {
        NSApp.setActivationPolicy(.regular)
        let target = window ?? makeWindow()
        window = target
        if target.isMiniaturized { target.deminiaturize(nil) }
        target.makeKeyAndOrderFront(nil)
        target.makeFirstResponder(nil)
        NSApp.activate(ignoringOtherApps: true)
        Engine.shared.refreshStatus()
    }

    private func makeWindow() -> NSWindow {
        let vc = MainViewController()
        let window = NSWindow(contentViewController: vc)
        window.delegate = self
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.title = "TouchBar Pin"
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.standardWindowButton(.zoomButton)?.isHidden = true
        vc.view.layoutSubtreeIfNeeded()
        var size = vc.view.fittingSize
        size.width = 420
        size.height = max(size.height, 480)
        window.setContentSize(size)
        window.center()
        window.initialFirstResponder = nil
        return window
    }

    func windowWillClose(_ notification: Notification) {
        Engine.shared.onStatus = nil
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        Engine.shared.stop()
    }
}
