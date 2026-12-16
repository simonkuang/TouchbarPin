import AppKit

final class GeneralTab: NSViewController {
    private let s = Settings.shared

    private var brightnessSlider: NoScrollSlider!
    private var brightnessValue: NSTextField!
    private var modeControl: NSSegmentedControl!
    private var modeHint: NSTextField!
    private var strategyRadios: [NSButton] = []
    private var strategyDetail: NSTextField!
    private var timeoutPopup: NSPopUpButton!
    private var contentCards: [NSView] = []

    private let timeoutOptions: [(String, Double)] = [
        ("20 秒", 20), ("25 秒", 25), ("30 秒", 30), ("45 秒", 45), ("60 秒", 60), ("120 秒", 120), ("永不熄屏", 0),
    ]

    override func loadView() {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = Theme.gap
        root.edgeInsets = NSEdgeInsets(top: Theme.pad, left: Theme.pad, bottom: Theme.pad, right: Theme.pad)
        root.translatesAutoresizingMaskIntoConstraints = false

        root.addArrangedSubview(buildBrightnessCard())
        root.addArrangedSubview(buildStrategyCard())
        root.addArrangedSubview(buildTimeoutCard())

        for v in root.arrangedSubviews { v.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * Theme.pad).isActive = true }
        self.view = root
        refresh()
    }

    private func buildBrightnessCard() -> NSView {
        let (box, stack) = Theme.card()
        brightnessValue = Theme.label("100%", size: 13, weight: .semibold, color: .labelColor)
        let header = NSStackView()
        header.orientation = .horizontal
        header.translatesAutoresizingMaskIntoConstraints = false
        modeControl = NSSegmentedControl(labels: ["最低亮度", "固定亮度"], trackingMode: .selectOne,
                                         target: self, action: #selector(modeChanged))
        header.addArrangedSubview(modeControl)
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(brightnessValue)
        stack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true

        brightnessSlider = NoScrollSlider(value: s.brightness, minValue: 0.05, maxValue: 1.0, target: self, action: #selector(brightnessChanged))
        brightnessSlider.translatesAutoresizingMaskIntoConstraints = false
        brightnessSlider.isContinuous = true
        stack.addArrangedSubview(brightnessSlider)
        brightnessSlider.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true

        modeHint = Theme.hint("")
        stack.addArrangedSubview(modeHint)
        contentCards.append(box)
        return box
    }

    private func buildStrategyCard() -> NSView {
        let (box, stack) = Theme.card()
        stack.addArrangedSubview(Theme.title("防闪烁策略"))
        for (i, strategy) in DimStrategy.allCases.enumerated() {
            let radio = NSButton(radioButtonWithTitle: strategy.label, target: self, action: #selector(strategyChanged))
            radio.tag = i
            radio.font = .systemFont(ofSize: 13)
            radio.translatesAutoresizingMaskIntoConstraints = false
            strategyRadios.append(radio)
            stack.addArrangedSubview(radio)
        }
        strategyDetail = Theme.hint("")
        stack.addArrangedSubview(strategyDetail)
        contentCards.append(box)
        return box
    }

    private func buildTimeoutCard() -> NSView {
        let (box, stack) = Theme.card()
        let idx = timeoutOptions.firstIndex { abs($0.1 - s.idleTimeout) < 0.5 } ?? 3
        timeoutPopup = Theme.popup(items: timeoutOptions.map { $0.0 }, selected: idx, target: self, action: #selector(timeoutChanged))
        let r = Theme.row(title: "空闲熄屏",
                          subtitle: "仅「保持常亮」使用此计时，其他策略由系统计时。",
                          control: timeoutPopup)
        stack.addArrangedSubview(r)
        r.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -2 * Theme.pad).isActive = true
        contentCards.append(box)
        return box
    }

    // MARK: - Actions

    @objc private func brightnessChanged() {
        guard brightnessSlider.isUserInteracting else {
            brightnessSlider.doubleValue = s.brightness
            return
        }
        s.brightness = brightnessSlider.doubleValue
        brightnessValue.stringValue = "\(Int(round(brightnessSlider.doubleValue * 100)))%"
    }

    @objc private func modeChanged() {
        s.disableAuto = modeControl.selectedSegment == 1
        refreshMode()
    }

    private func refreshMode() {
        modeControl.selectedSegment = s.disableAuto ? 1 : 0
        modeHint.stringValue = s.disableAuto
            ? "点亮时保持设定亮度，不随环境光变化。"
            : "点亮时以设定值为下限，系统仍可自动调高亮度。"
    }

    @objc private func strategyChanged(_ sender: NSButton) {
        let strategy = DimStrategy.allCases[sender.tag]
        s.dimStrategy = strategy
        strategyDetail.stringValue = strategy.detail
    }

    @objc private func timeoutChanged() {
        s.idleTimeout = timeoutOptions[timeoutPopup.indexOfSelectedItem].1
    }

    // MARK: - State

    func refresh() {
        brightnessSlider.doubleValue = s.brightness
        brightnessValue.stringValue = "\(Int(round(s.brightness * 100)))%"
        refreshMode()
        let idx = DimStrategy.allCases.firstIndex(of: s.dimStrategy) ?? 0
        for (i, r) in strategyRadios.enumerated() { r.state = (i == idx) ? .on : .off }
        strategyDetail.stringValue = s.dimStrategy.detail
        let tIdx = timeoutOptions.firstIndex { abs($0.1 - s.idleTimeout) < 0.5 } ?? 3
        timeoutPopup.selectItem(at: tIdx)
    }

    func setControlsEnabled(_ enabled: Bool) {
        brightnessSlider.isEnabled = enabled
        modeControl.isEnabled = enabled
        strategyRadios.forEach { $0.isEnabled = enabled }
        timeoutPopup.isEnabled = s.usesTimeout
        contentCards.forEach { $0.alphaValue = enabled ? 1.0 : 0.45 }
    }
}
