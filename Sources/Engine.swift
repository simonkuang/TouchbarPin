import AppKit

/// Workspace events and backlight power transitions drive the guard. No
/// periodic brightness writes. All callbacks run on the main thread.
final class Engine {
    static let shared = Engine()
    private let tb = TouchBar.shared
    private let idle = IdleMonitor()
    private let activity = ActivityMonitor()
    private var recovery: Timer?
    private let s = Settings.shared
    private lazy var panel = PanelController(device: tb, settings: s)
    private let events: WakeEvents
    private let lock: ScreenLock
    private let backlight = BacklightMonitor.shared
    private let arm: (Timer, Double) -> Void
    private let clock: () -> Double
    private var generation = 0
    private var deadline: Timer?
    private var checks: [Timer] = []
    private var resumeUntil = -Double.infinity
    private var graceStart: Double?
    private var started = false
    private var active: Bool { started && s.enabled && !events.suspended }
    private var now: Double { clock() }
    private var lastPropertyEvent: Double = -.infinity
    private var lastPowerEvent: Double = -.infinity
    private var lastWake = ""
    var wakeSummary: String {
        let listener = backlight.registered ? "背光事件已注册" : "背光事件未注册"
        let input = activity.registered ? "活动事件已注册" : "活动事件未注册，定时熄屏暂停"
        return lastWake + "\n" + listener + " · " + input
    }

    private var receipt = ProcessInfo.processInfo.environment["TOUCHBARPIN_RECEIPT"].flatMap(UUID.init(uuidString:))
    var waitingForPower: Bool { panel.waitingForPower }
    var serviceState: String {
        if !s.enabled { return "已停用" }
        if events.suspended { return "已暂停" }
        if panel.waitingForPower { return "等待系统上电" }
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

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter,
         lockCenter: NotificationCenter = DistributedNotificationCenter.default(),
         lockSnapshot: @escaping () -> Bool? = ScreenLock.current,
         clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         arm: @escaping (Timer, Double) -> Void = { timer, _ in RunLoop.main.add(timer, forMode: .common) }) {
        self.clock = clock
        self.arm = arm
        events = WakeEvents(center: center)
        lock = ScreenLock(center: lockCenter, snapshot: lockSnapshot)
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged),
            name: Settings.changedNotification, object: nil)
        lock.changed = { [weak self] locked in
            guard let self, self.active else { return }
            if !locked { self.resumeUntil = self.now + PanelController.settle }
            self.graceStart = locked ? nil : self.now
            self.handle(locked ? "进入锁屏" : "屏幕解锁")
        }
        events.onSuspend = { [weak self] in self?.pause() }
        events.onResume = { [weak self] reason in
            guard let self, self.active else { return }
            self.resumeUntil = self.now + PanelController.settle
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
        generation += 1
        activity.stop()
        cancelRecovery()
        cancelChecks()
        deadline?.invalidate()
        deadline = nil
        resumeUntil = -.infinity
        graceStart = nil
        lastPowerEvent = -.infinity
        lastPropertyEvent = -.infinity
        panel.resetIdle()
        backlight.stop()
        tb.disconnect()
    }

    @objc private func settingsChanged() {
        guard active else { pause(); return }
        handle(nil)
    }

    private func cancelRecovery() {
        recovery?.invalidate()
        recovery = nil
    }

    // Input and backlight notifications can arrive in either order. Give the
    // system one short opportunity to light the panel before reading power.
    private func reconcile(_ reason: String) {
        guard active, recovery == nil else { return }
        cancelChecks()
        deadline?.invalidate()
        deadline = nil
        recovery = once(0.15) { engine in
            engine.recovery = nil
            engine.handle(reason)
        }
    }

    private func observePower() {
        guard !backlight.registered else { return }
        let current = generation
        backlight.start { [weak self] message in
            guard let engine = self, engine.active, engine.generation == current else { return }
            switch message {
            case TBPoweredOn:
                engine.panel.powerDidRise(now: engine.now)
                guard engine.now - engine.lastPowerEvent >= 0.25 else { return }
                engine.lastPowerEvent = engine.now
                if engine.panel.wasOffForIdle {
                    engine.reconcile("背光上电")
                } else {
                    engine.handle("背光上电")
                }
            case TBPropertyChange:
                // An echoed write must not generate another unconditional write.
                guard engine.now - engine.lastPropertyEvent >= 0.25 else { return }
                engine.lastPropertyEvent = engine.now
                if engine.lock.isLocked || engine.now < engine.resumeUntil {
                    if engine.tb.isConnected {
                        engine.panel.protectLockedPanel()
                        if !engine.tb.isConnected { engine.scheduleChecks() }
                    }
                    return
                }
                let idle = engine.elapsedIdle()
                if engine.panel.wasOffForIdle && idle < engine.s.idleTimeout {
                    engine.reconcile("空闲恢复")
                } else if engine.tb.isConnected {
                    _ = engine.panel.checkWakeBrightness(idle: idle)
                    if !engine.tb.isConnected {
                        engine.scheduleChecks()
                        engine.publishStatus()
                    }
                }
            case TBTerminated:
                // Destroy the port only after the IOKit callback has returned.
                DispatchQueue.main.async {
                    guard engine.active, engine.generation == current else { return }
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
        arm(timer, delay)
        return timer
    }

    private func handle(_ reason: String?) {
        guard active else { return }
        cancelRecovery()
        cancelChecks()
        let current = generation
        activity.start { [weak self] in
            guard let self, self.generation == current else { return }
            self.reconcile("用户恢复操作")
        }
        let start = now
        tick()
        if let reason {
            let result = tb.isConnected ? "首轮处理完成" : "等待重连"
            lastWake = "\(reason) · \(result) · 回调内耗时 \(Int((now - start) * 1000)) ms"
        }
        observePower()
        publishStatus()
        // Fixed budget per event. A verification never starts a new retry chain.
        if reason != nil || panel.needsVerification || !tb.isConnected {
            scheduleChecks()
        }
    }

    private func scheduleChecks() {
        cancelChecks()
        for delay in [0.56, 1.13, 1.70] {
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
        let connected = tb.isConnected || tb.connect()
        let locked = lock.isLocked
        if locked || now < resumeUntil {
            // Let macOS finish restoring power. Only lift a confirmed lit panel.
            if !locked {
                deadline = once(max(0.1, resumeUntil - now)) { $0.handle("系统唤醒复查") }
            }
            if connected {
                panel.protectLockedPanel()
                if tb.isConnected { reportReady() }
            }
            return
        }
        // Connection setup can overlap the first input after idle.
        let seconds = elapsedIdle()
        if connected {
            panel.tick(idle: seconds, now: now, confirmOff: {
                guard self.activity.idleConfirmed, !self.lock.isLocked else { return false }
                let fresh = self.elapsedIdle()
                let limit = self.s.dimStrategy == .skipDim ? 15.0 : self.s.idleTimeout
                return fresh.isFinite && fresh >= limit
            })
            if tb.isConnected { reportReady() }
        }
        // A delayed decision is only a new sample, never a queued power command.
        let boundary = nextIdleDelay(idle: seconds, timeout: s.usesTimeout ? s.idleTimeout : 0)
        let settle = connected ? panel.deferredOff.map { $0 - now } : nil
        if let delay = [boundary, settle].compactMap({ $0 }).min() {
            deadline = once(max(delay, 0.1)) { engine in
                engine.tick()
                engine.observePower()
                if engine.panel.needsVerification || !engine.tb.isConnected {
                    engine.scheduleChecks()
                }
                engine.publishStatus()
            }
        }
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
