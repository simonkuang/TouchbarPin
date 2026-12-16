import Foundation
import AppKit

/// The anti-flicker state machine. Integrates the proven techniques from
/// TouchBarFloor (floor clamp + transient writes + reconnect), tbkeep (dim-step
/// detection, display-type guard) and touchbar-flicker-fix (10Hz pin, dual-channel
/// idle, zero-transition power, wake retries).
///
/// IMPORTANT: we never write `DisplayBrightnessAuto = NO`. On macOS 27.x that
/// puts the Touch Bar panel into a stuck off state (dimming step 0). Instead,
/// "disable auto" is achieved by continuously pinning the brightness, which
/// overrides the ambient-light auto-dimming functionally and safely.
final class Engine {
    static let shared = Engine()

    private let tb = TouchBar.shared
    private let idle = IdleMonitor()
    private let s = Settings.shared

    private var timer: Timer?
    private var offCheck: Timer?
    private var currentInterval: Double = 0
    private var lastConnectAttempt = Date.distantPast
    private lazy var panel = PanelController(device: tb, settings: s)
    private var graceStart: Date?
    private var suspendedFor: Set<Notification.Name> = []
    private var suspended: Bool { !suspendedFor.isEmpty }
    private var wakeGeneration = 0
    private var statusCounter = 0

    var onStatus: ((EngineStatus) -> Void)?

    private init() {
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged),
            name: Settings.changedNotification, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(self, selector: #selector(suspend(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification,
                     NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            ws.addObserver(self, selector: #selector(systemWake(_:)), name: name, object: nil)
        }
    }

    // MARK: - Lifecycle

    func start() {
        rebuildTimer()
        if s.enabled {
            _ = tb.connect()
            publishStatus(force: true)
        }
    }

    func stop() {
        wakeGeneration += 1
        timer?.invalidate(); timer = nil
        offCheck?.invalidate(); offCheck = nil
        // Brightness writes are transient (Commit:NO); stopping lets macOS resume
        // its own control. We never changed DisplayBrightnessAuto, so nothing to restore.
        panel.resetIdle()
    }

    private func rebuildTimer() {
        guard s.enabled && !suspended else {
            timer?.invalidate()
            timer = nil
            offCheck?.invalidate(); offCheck = nil
            return
        }
        let interval = s.pollInterval
        if timer != nil, abs(interval - currentInterval) < 0.001 { return }
        timer?.invalidate()
        currentInterval = interval
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    @objc private func settingsChanged() {
        rebuildTimer()
        guard s.enabled && !suspended else {
            wakeGeneration += 1
            panel.resetIdle()
            graceStart = nil
            return
        }
        if !tb.isConnected { _ = tb.connect() }
        tick()
    }

    // MARK: - Wake handling

    @objc private func suspend(_ note: Notification) {
        suspendedFor.insert(note.name)
        stop()
        tb.disconnect()
    }

    @objc private func systemWake(_ note: Notification) {
        // A machine wake must not override an inactive session or sleeping screen.
        switch note.name {
        case NSWorkspace.didWakeNotification: suspendedFor.remove(NSWorkspace.willSleepNotification)
        case NSWorkspace.screensDidWakeNotification: suspendedFor.remove(NSWorkspace.screensDidSleepNotification)
        case NSWorkspace.sessionDidBecomeActiveNotification: suspendedFor.remove(NSWorkspace.sessionDidResignActiveNotification)
        default: return
        }
        guard s.enabled && !suspended else { return }
        stop()
        graceStart = Date()
        tb.disconnect()
        rebuildTimer()
        let generation = wakeGeneration
        for delay in [0.25, 0.75, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.wakeGeneration == generation, self.s.enabled,
                      !self.suspended else { return }
                // Use current idle time and strategy, never replay a stale wake.
                if !self.tb.isConnected { _ = self.tb.connect() }
                self.tick()
            }
        }
    }

    // MARK: - Main tick

    private func tick() {
        guard s.enabled && !suspended else { return }

        if !tb.isConnected {
            if Date().timeIntervalSince(lastConnectAttempt) >= 5.0 {
                lastConnectAttempt = Date()
                _ = tb.connect()
            }
            if !tb.isConnected { publishStatus(); return }
        }

        var idleSeconds = s.usesTimeout && s.idleTimeout > 0 ? idle.idleSeconds : 0
        if let g = graceStart {
            let since = Date().timeIntervalSince(g)
            idleSeconds = min(idleSeconds, since)
            if s.idleTimeout > 0, since >= s.idleTimeout { graceStart = nil }
        }

        let wasOff = panel.wasOffForIdle
        panel.tick(idle: idleSeconds)
        if !wasOff && panel.wasOffForIdle {
            verifyIdlePower()
        } else if !panel.wasOffForIdle {
            offCheck?.invalidate()
            offCheck = nil
        }

        publishStatus()
    }

    // A concurrent system dim can restore power just after a successful off.
    // Sample briefly at 50 Hz, then leave monitoring to the normal timer.
    private func verifyIdlePower() {
        offCheck?.invalidate()
        let end = ProcessInfo.processInfo.systemUptime + 0.8
        let check = Timer(timeInterval: 0.02, repeats: true) { [weak self] timer in
            guard let self, self.s.usesTimeout, self.s.idleTimeout > 0,
                  self.tb.isConnected, self.panel.wasOffForIdle,
                  ProcessInfo.processInfo.systemUptime < end else {
                timer.invalidate()
                return
            }
            // Read fresh input every time so a delayed callback cannot blank
            // the panel after the user has already resumed work.
            self.panel.tick(idle: self.idle.idleSeconds)
        }
        offCheck = check
        RunLoop.main.add(check, forMode: .common)
    }

    func refreshStatus() {
        guard s.enabled, timer != nil else { return }
        publishStatus(force: true)
    }

    private func publishStatus(force: Bool = false) {
        guard let onStatus else { return }
        statusCounter += 1
        let every = max(1, Int(0.25 / currentInterval))
        guard force || statusCounter % every == 0 else { return }
        var st = EngineStatus()
        st.connected = tb.isConnected
        st.step = tb.dimmingStep()
        st.brightness = tb.readBrightness()
        st.nits = tb.physicalNits()
        st.powered = tb.backlightPowered()
        st.idle = idle.idleSeconds
        onStatus(st)
    }
}
