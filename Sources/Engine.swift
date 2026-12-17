import AppKit
import IOKit

/// Workspace events and backlight power transitions drive the guard. No
/// periodic brightness writes. All callbacks run on the main thread.
final class Engine {
    static let shared = Engine()
    private let tb = TouchBar.shared
    private let idle = IdleMonitor()
    private let s = Settings.shared
    private lazy var panel = PanelController(device: tb, settings: s)
    private let events = WakeEvents(center: NSWorkspace.shared.notificationCenter)
    private var port: IONotificationPortRef?
    private var token: io_object_t = 0
    private var deadline: Timer?
    private var checks: [Timer] = []
    private var graceStart: Double?
    private var started = false
    private var active: Bool { started && s.enabled && !events.suspended }
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    private var lastPropertyEvent: Double = -.infinity
    private var lastPowerEvent: Double = -.infinity
    private var lastWake = ""
    var wakeSummary: String {
        let listener = token == 0 ? "背光事件未注册" : "背光事件已注册"
        return lastWake + "\n" + listener
    }

    private var receipt = ProcessInfo.processInfo.environment["TOUCHBARPIN_RECEIPT"].flatMap(UUID.init(uuidString:))
    var serviceState: String {
        if !s.enabled { return "已停用" }
        if events.suspended { return "已暂停" }
        guard started else { return "已停止" }
        return tb.isConnected ? "运行中" : "等待连接"
    }

    private func reportReady() {
        guard let token = receipt else { return }
        receipt = nil
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(token.uuidString)
        let build = Bundle.main.infoDictionary?["TouchBarPinBuild"] as? String ?? ""
        try? Data("\(getpid()) \(build)".utf8).write(to: url, options: .withoutOverwriting)
    }

    var onStatus: ((EngineStatus) -> Void)?

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged),
            name: Settings.changedNotification, object: nil)
        events.onSuspend = { [weak self] in self?.pause() }
        events.onResume = { [weak self] reason in
            guard let self, self.active else { return }
            self.graceStart = self.now
            self.handle(reason)
        }
    }

    func start() {
        started = true
        if active { handle("应用启动") }
        else if !s.enabled { reportReady() }
    }

    func stop() {
        started = false
        pause()
    }

    private func pause() {
        cancelChecks()
        deadline?.invalidate()
        deadline = nil
        graceStart = nil
        lastPowerEvent = -.infinity
        lastPropertyEvent = -.infinity
        panel.resetIdle()
        if token != 0 { IOObjectRelease(token); token = 0 }
        if let port { IONotificationPortDestroy(port); self.port = nil }
        tb.disconnect()
    }

    @objc private func settingsChanged() {
        guard active else { pause(); return }
        handle(nil)
    }

    private func observePower() {
        guard token == 0 else { return }
        if port == nil {
            port = IONotificationPortCreate(kIOMainPortDefault)
            if let port { IONotificationPortSetDispatchQueue(port, .main) }
        }
        guard let port else { return }
        token = tb.observeBacklight(port: port) { _, _, message, _ in
            let engine = Engine.shared
            guard engine.active else { return }
            switch message {
            case TBPoweredOn:
                guard engine.now - engine.lastPowerEvent >= 0.25 else { return }
                engine.lastPowerEvent = engine.now
                engine.handle("背光上电")
            case TBPropertyChange:
                // An echoed write must not generate another unconditional write.
                guard engine.now - engine.lastPropertyEvent >= 0.25 else { return }
                engine.lastPropertyEvent = engine.now
                let idle = engine.elapsedIdle()
                if engine.panel.wasOffForIdle && idle < engine.s.idleTimeout {
                    engine.handle("空闲恢复")
                } else if engine.tb.isConnected {
                    _ = engine.panel.checkWakeBrightness(idle: idle)
                }
            case TBTerminated:
                // Destroy the port only after the IOKit callback has returned.
                let old = engine.token
                DispatchQueue.main.async {
                    guard engine.active, engine.token == old else { return }
                    engine.pause()
                    engine.handle("背光重连")
                }
            default: break
            }
        }
    }

    // UI reads never advance the guard or change its wake grace period.
    var displayedIdle: Double? {
        guard active, tb.isConnected else { return nil }
        let elapsed = idle.idleSeconds
        guard let start = graceStart else { return elapsed }
        return min(elapsed, now - start)
    }

    private func elapsedIdle() -> Double {
        let elapsed = idle.idleSeconds
        guard let start = graceStart else { return elapsed }
        let since = now - start
        if elapsed <= since || since >= max(75, s.idleTimeout) { graceStart = nil }
        return min(elapsed, since)
    }

    private func cancelChecks() {
        checks.forEach { $0.invalidate() }
        checks.removeAll()
    }

    private func once(_ delay: Double, _ body: @escaping (Engine) -> Void) -> Timer {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self, self.active else { return }
            body(self)
        }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func handle(_ reason: String?) {
        guard active else { return }
        cancelChecks()
        let start = now
        tick()
        if let reason {
            let result = tb.isConnected ? "首轮处理完成" : "等待重连"
            lastWake = "\(reason) · \(result) · 回调内耗时 \(Int((now - start) * 1000)) ms"
        }
        observePower()
        publishStatus()
        // Fixed budget per event. A verification never starts a new retry chain.
        if reason != nil || panel.wasOffForIdle || panel.awaitingWake || !tb.isConnected {
            scheduleChecks()
        }
    }

    private func scheduleChecks() {
        cancelChecks()
        for delay in [0.26, 0.76, 1.51] {
            checks.append(once(delay) { engine in
                engine.tick()
                engine.observePower()
                engine.publishStatus()
            })
        }
    }

    private func tick() {
        deadline?.invalidate()
        deadline = nil
        let seconds = elapsedIdle()
        if let delay = nextIdleDelay(idle: seconds, timeout: s.usesTimeout ? s.idleTimeout : 0) {
            deadline = once(max(delay, 0.1)) { engine in
                engine.tick()
                engine.scheduleChecks()
                engine.publishStatus()
            }
        }
        guard tb.isConnected || tb.connect() else { return }
        panel.tick(idle: seconds)
        if tb.isConnected { reportReady() }
    }

    func refreshStatus() {
        guard active else { return }
        publishStatus()
    }

    private func publishStatus() {
        guard let onStatus else { return }
        var st = EngineStatus()
        st.connected = tb.isConnected
        st.step = tb.dimmingStep()
        st.brightness = tb.readBrightness()
        st.nits = tb.physicalNits()
        st.powered = tb.backlightPowered()
        onStatus(st)
    }
}
