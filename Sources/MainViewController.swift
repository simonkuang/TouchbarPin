import AppKit

final class MainViewController: NSViewController {
    private let s = Settings.shared
    private let generalTab = GeneralTab()
    private let advancedTab = AdvancedTab()

    private var masterSwitch: NSSwitch!
    private var segmented: NSSegmentedControl!
    private var container: NSView!
    private var activeView: NSView?

    private let runtime = Theme.label("", size: 11, weight: .regular, color: .secondaryLabelColor)
    private func refreshRuntime() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "开发版"
        let build = info?["TouchBarPinBuild"] as? String ?? "—"
        runtime.stringValue = "守护\(Engine.shared.serviceState)  ·  v\(version) (\(build))  ·  PID \(getpid())"
        runtime.toolTip = Bundle.main.bundlePath + "\n" + Engine.shared.wakeSummary
    }

    private var phaseDot: NSView!
    private var phaseLabel: NSTextField!
    private var targetLabel: NSTextField!
    private var brightLabel: NSTextField!
    private var idleLabel: NSTextField!
    private var idleTimer: Timer?

    override func viewDidAppear() {
        super.viewDidAppear()
        guard let window = view.window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(syncIdleClock),
            name: NSWindow.didChangeOcclusionStateNotification, object: window)
        syncIdleClock()
    }

    override func viewDidDisappear() {
        NotificationCenter.default.removeObserver(self,
            name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        idleTimer?.invalidate()
        idleTimer = nil
        super.viewDidDisappear()
    }

    deinit { idleTimer?.invalidate() }

    @objc private func syncIdleClock() {
        let seconds = Engine.shared.displayedIdle
        idleLabel.stringValue = EngineStatus.idleText(seconds)
        guard seconds != nil, view.window?.occlusionState.contains(.visible) == true else {
            idleTimer?.invalidate()
            idleTimer = nil
            return
        }
        guard idleTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.syncIdleClock()
        }
        timer.tolerance = 0.1
        idleTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func loadView() {
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .centerX
        root.spacing = 14
        root.edgeInsets = NSEdgeInsets(top: 30, left: Theme.pad, bottom: Theme.pad, right: Theme.pad)
        root.translatesAutoresizingMaskIntoConstraints = false

        root.addArrangedSubview(buildHeader())
        root.addArrangedSubview(buildSegmented())

        container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(container)
        container.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -2 * Theme.pad).isActive = true

        let statusBar = buildStatusBar()
        root.addArrangedSubview(statusBar)
        root.addArrangedSubview(runtime)
        refreshRuntime()
        statusBar.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true

        addChild(generalTab)
        addChild(advancedTab)
        // Force both views to load so their controls exist before applyEnabledState,
        // regardless of which tab is selected first.
        _ = generalTab.view
        _ = advancedTab.view

        let effect = NSVisualEffectView()
        effect.material = .underWindowBackground
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(root)
        NSLayoutConstraint.activate([
            effect.widthAnchor.constraint(equalToConstant: 420),
            root.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            root.topAnchor.constraint(equalTo: effect.topAnchor),
            root.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        self.view = effect
        segmented.selectedSegment = s.selectedTab
        showTab(s.selectedTab)

        settingsChanged()
        NotificationCenter.default.addObserver(self, selector: #selector(settingsChanged),
                                               name: Settings.changedNotification, object: nil)
        Engine.shared.onStatus = { [weak self] st in self?.updateStatus(st) }
    }

    private func buildHeader() -> NSView {
        let icon = NSImageView()
        icon.image = NSApp.applicationIconImage
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 46), icon.heightAnchor.constraint(equalToConstant: 46)])

        let textStack = NSStackView()
        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.addArrangedSubview(Theme.label("TouchBar Pin", size: 19, weight: .bold, color: .labelColor))
        textStack.addArrangedSubview(Theme.label("Touch Bar 防闪烁守护", size: 12, weight: .regular, color: .secondaryLabelColor))

        masterSwitch = Theme.switchControl(isOn: s.enabled, target: self, action: #selector(masterChanged))
        let masterStack = NSStackView()
        masterStack.orientation = .vertical
        masterStack.alignment = .trailing
        masterStack.spacing = 3
        masterStack.translatesAutoresizingMaskIntoConstraints = false
        masterStack.addArrangedSubview(Theme.label("启用守护", size: 11, weight: .medium, color: .secondaryLabelColor))
        masterStack.addArrangedSubview(masterSwitch)

        let header = NSStackView()
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12
        header.translatesAutoresizingMaskIntoConstraints = false
        header.addArrangedSubview(icon)
        header.addArrangedSubview(textStack)
        header.addArrangedSubview(NSView())
        header.addArrangedSubview(masterStack)
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return header
    }

    private func buildSegmented() -> NSView {
        segmented = NSSegmentedControl(labels: ["常用", "高级设置"], trackingMode: .selectOne, target: self, action: #selector(tabChanged))
        segmented.segmentStyle = .roundRect
        segmented.selectedSegment = 0
        segmented.translatesAutoresizingMaskIntoConstraints = false
        segmented.setWidth(110, forSegment: 0)
        segmented.setWidth(110, forSegment: 1)
        return segmented
    }

    private func buildStatusBar() -> NSView {
        let (box, stack) = Theme.card()
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)

        phaseDot = NSView()
        phaseDot.wantsLayer = true
        phaseDot.layer?.cornerRadius = 4
        phaseDot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([phaseDot.widthAnchor.constraint(equalToConstant: 8), phaseDot.heightAnchor.constraint(equalToConstant: 8)])
        phaseLabel = Theme.label("—", size: 12, weight: .medium, color: .labelColor)

        let phaseStack = NSStackView()
        phaseStack.orientation = .horizontal
        phaseStack.alignment = .centerY
        phaseStack.spacing = 6
        phaseStack.translatesAutoresizingMaskIntoConstraints = false
        phaseStack.addArrangedSubview(phaseDot)
        phaseStack.addArrangedSubview(phaseLabel)

        targetLabel = Theme.label("", size: 12, weight: .medium, color: .labelColor)
        brightLabel = Theme.label("采样亮度 —", size: 11, weight: .regular, color: .secondaryLabelColor)
        brightLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        idleLabel = Theme.label("空闲 —", size: 11, weight: .regular, color: .secondaryLabelColor)
        idleLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        idleLabel.alignment = .right
        idleLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true

        let row = NSStackView()
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        row.addArrangedSubview(phaseStack)
        row.addArrangedSubview(NSView())
        row.addArrangedSubview(idleLabel)
        stack.addArrangedSubview(row)
        let readings = NSStackView(views: [targetLabel, NSView(), brightLabel])
        readings.orientation = .horizontal
        readings.alignment = .centerY
        stack.addArrangedSubview(readings)
        readings.widthAnchor.constraint(equalTo: row.widthAnchor).isActive = true
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true
        return box
    }

    private func showTab(_ index: Int) {
        activeView?.removeFromSuperview()
        let vc = index == 0 ? generalTab : advancedTab
        let v = vc.view
        v.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            v.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            v.topAnchor.constraint(equalTo: container.topAnchor),
            v.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        activeView = v
    }

    // MARK: - Actions

    @objc private func masterChanged() {
        s.enabled = (masterSwitch.state == .on)
    }

    @objc private func tabChanged() {
        s.selectedTab = segmented.selectedSegment
        showTab(segmented.selectedSegment)
    }

    private func applyEnabledState() {
        let on = s.enabled
        masterSwitch.state = on ? .on : .off
        generalTab.setControlsEnabled(on)
        segmented.isEnabled = true
        advancedTab.updateAvailability()
    }

    // MARK: - Status

    @objc private func settingsChanged() {
        applyEnabledState()
        let mode = s.disableAuto ? "固定亮度" : "最低亮度"
        targetLabel.stringValue = "\(mode) \(Int(round(s.brightness * 100)))%"
        if !s.enabled { updateStatus(EngineStatus()) }
    }

    private func updateStatus(_ st: EngineStatus) {
        refreshRuntime()
        syncIdleClock()
        if !s.enabled {
            phaseDot.layer?.backgroundColor = NSColor.systemGray.cgColor
            phaseLabel.stringValue = "已停用"
            brightLabel.stringValue = "采样亮度 —"
            idleLabel.stringValue = "空闲 —"
            return
        }
        if Engine.shared.waitingForPower {
            phaseDot.layer?.backgroundColor = NSColor.systemOrange.cgColor
            phaseLabel.stringValue = "请手动息屏几秒，再按键唤醒"
            brightLabel.stringValue = "背光未上电"
            return
        }
        if !st.connected {
            phaseDot.layer?.backgroundColor = NSColor.systemRed.cgColor
            phaseLabel.stringValue = "未连接 Touch Bar"
            brightLabel.stringValue = "采样亮度 —"
            idleLabel.stringValue = "空闲 —"
            return
        }
        let phase: String
        let color: NSColor
        switch st.phase {
        case .off: phase = "已熄屏"; color = .systemGray
        case .turningOff: phase = "熄屏中"; color = .systemOrange
        case .dimming: phase = "变暗中"; color = .systemOrange
        case .unavailable: phase = "读数异常"; color = .systemRed
        case .active: phase = "正常守护"; color = .systemGreen
        }
        phaseDot.layer?.backgroundColor = color.cgColor
        phaseLabel.stringValue = phase

        if st.phase == .off {
            brightLabel.stringValue = "采样亮度 —"
        } else if st.phase == .dimming || st.phase == .turningOff {
            brightLabel.stringValue = st.nits.map { "采样亮度 \(Int($0)) nits" } ?? "采样亮度 —"
        } else if let b = st.brightness {
            let pct = Int(round(b * 100))
            if let n = st.nits { brightLabel.stringValue = "采样亮度 \(pct)% · \(Int(n)) nits" }
            else { brightLabel.stringValue = "采样亮度 \(pct)%" }
        } else { brightLabel.stringValue = "采样亮度 —" }
    }
}
