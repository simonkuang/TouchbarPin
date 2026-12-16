import AppKit
import ServiceManagement

final class AdvancedTab: NSViewController {
    private let s = Settings.shared

    private var pollPopup: NSPopUpButton!
    private var tolPopup: NSPopUpButton!
    private var transPopup: NSPopUpButton!
    private var loginSwitch: NSSwitch!
    private var resetButton: NSButton!

    private let pollOptions: [(String, Double)] = [("0.1 秒（推荐）", 0.1), ("0.2 秒", 0.2), ("0.5 秒", 0.5), ("1.0 秒", 1.0)]
    private let tolOptions: [(String, Double)] = [("0.005（灵敏）", 0.005), ("0.01（推荐）", 0.01), ("0.02", 0.02), ("0.05（宽松）", 0.05)]
    private let transOptions: [(String, Double)] = [("瞬间（推荐）", 0.0), ("0.2 秒", 0.2), ("0.5 秒", 0.5)]

    override func loadView() {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = Theme.gap
        root.edgeInsets = NSEdgeInsets(top: Theme.pad, left: Theme.pad, bottom: Theme.pad, right: Theme.pad)
        root.translatesAutoresizingMaskIntoConstraints = false

        root.addArrangedSubview(buildTimingCard())
        root.addArrangedSubview(buildBehaviorCard())
        root.addArrangedSubview(buildResetRow())

        for v in root.arrangedSubviews { v.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * Theme.pad).isActive = true }
        self.view = root
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(syncLogin),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func syncLogin() {
        loginSwitch.state = loginEnabled() ? .on : .off
    }

    private func buildTimingCard() -> NSView {
        let (box, stack) = Theme.card()
        stack.addArrangedSubview(Theme.heading("响应参数"))

        pollPopup = Theme.popup(items: pollOptions.map { $0.0 },
                                selected: pollOptions.firstIndex { abs($0.1 - s.pollInterval) < 0.001 } ?? 0,
                                target: self, action: #selector(pollChanged))
        let r1 = Theme.row(title: "轮询间隔", subtitle: "越小响应越快、越能压制变暗；越大越省资源。", control: pollPopup)
        stack.addArrangedSubview(r1)
        r1.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true

        stack.addArrangedSubview(Theme.hSeparator())

        tolPopup = Theme.popup(items: tolOptions.map { $0.0 },
                               selected: tolOptions.firstIndex { abs($0.1 - s.tolerance) < 0.0001 } ?? 1,
                               target: self, action: #selector(tolChanged))
        let r2 = Theme.row(title: "亮度容差", subtitle: "仅最低亮度模式生效。低于下限超过容差才回调。", control: tolPopup)
        stack.addArrangedSubview(r2)
        r2.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true

        stack.addArrangedSubview(Theme.hSeparator())

        transPopup = Theme.popup(items: transOptions.map { $0.0 },
                                 selected: transOptions.firstIndex { abs($0.1 - s.offTransition) < 0.001 } ?? 0,
                                 target: self, action: #selector(transChanged))
        let r3 = Theme.row(title: "熄屏过渡", subtitle: "用于空闲定时熄屏和提前熄屏。", control: transPopup)
        stack.addArrangedSubview(r3)
        r3.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true

        return box
    }

    private func buildBehaviorCard() -> NSView {
        let (box, stack) = Theme.card()
        stack.addArrangedSubview(Theme.heading("行为"))

        let menuSwitch = Theme.switchControl(isOn: s.showInMenuBar, target: self, action: #selector(menuChanged(_:)))
        let menuRow = Theme.row(title: "在菜单栏显示", subtitle: "关闭窗口后继续守护。隐藏图标后可从「应用程序」重开设置。", control: menuSwitch)
        stack.addArrangedSubview(menuRow)
        menuRow.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true
        stack.addArrangedSubview(Theme.hSeparator())

        loginSwitch = Theme.switchControl(isOn: loginEnabled(), target: self, action: #selector(loginChanged))
        let r2 = Theme.row(title: "开机自启", subtitle: "登录后自动运行，持续守护 Touch Bar。", control: loginSwitch)
        stack.addArrangedSubview(r2)
        r2.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true

        return box
    }

    private func buildResetRow() -> NSView {
        let button = NSButton(title: "重置响应参数", target: self, action: #selector(resetAdvanced))
        resetButton = button
        button.bezelStyle = .rounded
        button.translatesAutoresizingMaskIntoConstraints = false
        let wrap = NSStackView()
        wrap.orientation = .horizontal
        wrap.translatesAutoresizingMaskIntoConstraints = false
        wrap.addArrangedSubview(NSView())
        wrap.addArrangedSubview(button)
        return wrap
    }

    // MARK: - Actions

    @objc private func pollChanged() { s.pollInterval = pollOptions[pollPopup.indexOfSelectedItem].1 }
    @objc private func tolChanged() { s.tolerance = tolOptions[tolPopup.indexOfSelectedItem].1 }
    @objc private func transChanged() { s.offTransition = transOptions[transPopup.indexOfSelectedItem].1 }

    @objc private func menuChanged(_ sender: NSSwitch) {
        s.showInMenuBar = sender.state == .on
    }

    @objc private func loginChanged() {
        let want = (loginSwitch.state == .on)
        do {
            if want { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginSwitch.state = loginEnabled() ? .on : .off
            if SMAppService.mainApp.status == .requiresApproval {
                let alert = NSAlert()
                alert.messageText = "请在系统设置的登录项中允许 TouchBar Pin"
                alert.runModal()
            }
        } catch {
            loginSwitch.state = loginEnabled() ? .on : .off
            let alert = NSAlert()
            alert.messageText = "无法设置开机自启"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func resetAdvanced() {
        s.resetAdvancedToDefaults()
        refresh()
    }

    private func loginEnabled() -> Bool { SMAppService.mainApp.status == .enabled }

    func updateAvailability() {
        resetButton.isEnabled = s.enabled
        pollPopup.isEnabled = s.enabled
        tolPopup.isEnabled = s.usesTolerance
        transPopup.isEnabled = s.usesTransition
    }

    func refresh() {
        updateAvailability()
        pollPopup.selectItem(at: pollOptions.firstIndex { abs($0.1 - s.pollInterval) < 0.001 } ?? 0)
        tolPopup.selectItem(at: tolOptions.firstIndex { abs($0.1 - s.tolerance) < 0.0001 } ?? 1)
        transPopup.selectItem(at: transOptions.firstIndex { abs($0.1 - s.offTransition) < 0.001 } ?? 0)
        loginSwitch.state = loginEnabled() ? .on : .off
    }
}
