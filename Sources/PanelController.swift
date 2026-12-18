import Foundation

enum DimStrategy: String, CaseIterable {
    case keepLit   // pin brightness through the idle window; turn off at timeout
    case skipDim   // jump straight to off when the system starts to dim
    case system    // apply the chosen mode while lit; leave dim/off to macOS
}

protocol PanelSettings {
    var enabled: Bool { get }
    var brightness: Double { get }
    var disableAuto: Bool { get }
    var tolerance: Double { get }
    var dimStrategy: DimStrategy { get }
    var idleTimeout: Double { get }
    var offTransition: Double { get }
}

extension PanelSettings {
    var usesTimeout: Bool { enabled && dimStrategy == .keepLit }
    var usesTolerance: Bool { enabled && !disableAuto }
    var usesTransition: Bool {
        enabled && (dimStrategy == .skipDim || (usesTimeout && idleTimeout > 0))
    }
}

protocol PanelDevice: AnyObject {
    func readBrightness() -> Double?
    func writeBrightness(_ level: Double) -> Bool
    func dimmingStep() -> Int
    func backlightPowered() -> Bool?
    func dimToStep(_ step: Int, period: Float) -> Bool
    func turnOn() -> Bool
    func turnOff(period: Float) -> Bool
    func disconnect()
}

/// One event or deadline. The caller supplies elapsed idle time and schedules ticks.
final class PanelController {
    private let tb: PanelDevice
    private let s: PanelSettings
    private(set) var wasOffForIdle = false
    private var offRequested = false
    private var fadeUntilIdle = 0.0
    var needsVerification: Bool { wakeAttempts > 0 || offRequested || wasOffForIdle }
    // Shared by notifications, deadlines, settings and verification callbacks.
    // The system can start a 0.5 s transition while we still see the old step.
    private static let settle = 0.6
    private var lastPower: Bool?
    private var offAllowedAt = -Double.infinity
    private(set) var deferredOff: Double?
    private(set) var waitingForPower = false

    func powerDidRise(now: Double) {
        offAllowedAt = now + Self.settle
    }

    private func mayTurnOff(now: Double) -> Bool {
        guard now < offAllowedAt else { return true }
        deferredOff = offAllowedAt
        return false
    }

    private var wakeAttempts = 0
    private var wakeAccepted = false
    private var retryAfter = 0.0
    private let maxWakeAttempts = 3

    init(device: PanelDevice, settings: PanelSettings) {
        tb = device
        s = settings
    }

    func resetIdle() {
        deferredOff = nil
        wakeAttempts = 0
        wakeAccepted = false
        wasOffForIdle = false
        offRequested = false
        fadeUntilIdle = 0
    }

    func tick(idle: Double, now: Double = ProcessInfo.processInfo.systemUptime,
              confirmOff: () -> Bool = { true }) {
        deferredOff = nil
        guard s.enabled else { resetIdle(); return }
        let powered = tb.backlightPowered()
        if let powered {
            if powered && lastPower == false { powerDidRise(now: now) }
            lastPower = powered
        }
        // A fresh connection, activity edge or stale step is not proof of power.
        if waitingForPower {
            guard powered == true else { return }
            waitingForPower = false
        }
        if s.usesTimeout && s.idleTimeout > 0 && (!idle.isFinite || idle < 0) { return }
        let step = tb.dimmingStep()
        if s.usesTimeout && s.idleTimeout > 0 && idle >= s.idleTimeout {
            wakeAttempts = 0
            // A successful request is not proof of darkness. macOS may
            // replace it with a dim transition during the same idle cycle.
            if powered == false || (step == 4 && (powered == nil || idle < fadeUntilIdle)) {
                wasOffForIdle = true
            } else {
                // A power read can race the first keystroke. Check again at the write.
                guard mayTurnOff(now: now), confirmOff() else { return }
                // Never restart a fade after the deadline or after losing step 4.
                let period = offRequested || wasOffForIdle || step == 2 ? 0 : s.offTransition
                offRequested = true
                let accepted = tb.turnOff(period: Float(period))
                fadeUntilIdle = accepted ? idle + period : 0
                wasOffForIdle = wasOffForIdle || accepted
            }
            return
        }
        if s.dimStrategy != .keepLit {
            resetIdle()
            // System-managed strategies never force power on.
            if step == 2 && s.dimStrategy == .skipDim {
                guard powered != false, mayTurnOff(now: now), confirmOff() else { return }
                _ = tb.turnOff(period: Float(s.offTransition))
            } else if step == 0 || step == 1 {
                enforceBrightness()
            } else if step != 2 && step != 4 {
                invalidateConnection()
            }
            return
        }

        let leavingIdle = wasOffForIdle
        wasOffForIdle = false
        offRequested = false
        fadeUntilIdle = 0
        let normalStep = step == 0 || step == 1

        if wakeAttempts > 0 {
            // Read back on the next poll. The driver can accept both calls
            // before power actually changes. Missing telemetry is not "off".
            let awake = normalStep && (powered ?? (wakeAccepted && step == 1))
            if !awake {
                // Allow an accepted transition to settle across overlapping
                // timer and workspace polls. Still check power on every poll.
                if wakeAccepted && now < retryAfter { return }
                if wakeAttempts >= maxWakeAttempts {
                    waitingForPower = powered == false
                    resetIdle()
                    tb.disconnect()
                    return
                }
                requestWake(now: now)
                return
            }
            wakeAttempts = 0
        } else if (leavingIdle && powered != true) || powered == false || step == 2 || step == 4
                    || (step == 0 && powered == nil) {
            requestWake(now: now)
            return
        } else if !normalStep {
            invalidateConnection()
            return
        }
        enforceBrightness()
    }

    // At the lock screen macOS owns power and dimming. Only lift an already
    // lit normal panel, never lower a brighter system setting.
    func protectLockedPanel() {
        resetIdle()
        guard s.enabled, tb.backlightPowered() == true,
              [0, 1].contains(tb.dimmingStep()), let current = tb.readBrightness(),
              current < s.brightness - (s.disableAuto ? 0.005 : s.tolerance) else { return }
        if !tb.writeBrightness(s.brightness) { invalidateConnection() }
    }

    // Backlight property notifications must never issue power commands or advance retries.
    func checkWakeBrightness(idle: Double) -> (powered: Bool?, level: Double?)? {
        guard s.enabled, s.dimStrategy == .keepLit, !wasOffForIdle,
              s.idleTimeout <= 0 || idle < s.idleTimeout else { return nil }
        let powered = tb.backlightPowered()
        let level = tb.readBrightness()
        if powered == true, let level, [0, 1].contains(tb.dimmingStep()) {
            let needsChange = s.disableAuto ? abs(level - s.brightness) > 0.005
                : level < s.brightness - s.tolerance
            if needsChange { enforceBrightness() }
        }
        return (powered, level)
    }

    private func requestWake(now: Double) {
        powerDidRise(now: now)
        wakeAttempts += 1
        let stepOK = tb.dimToStep(1, period: 0)
        // Do not short-circuit: power and dimming are independent.
        let powerOK = tb.turnOn()
        wakeAccepted = stepOK && powerOK
        retryAfter = now + 0.55
        enforceBrightness()
    }

    private func invalidateConnection() {
        // A failed brightness write must not renew the power request budget.
        if wakeAttempts == 0 || waitingForPower { resetIdle() }
        tb.disconnect()
    }

    /// disableAuto ON  -> pin to target every tick (overrides ambient auto-dimming).
    /// disableAuto OFF -> floor clamp: raise only when below target (auto may go higher).
    private func enforceBrightness() {
        if s.disableAuto {
            if !tb.writeBrightness(s.brightness) { invalidateConnection() }
        } else {
            guard let current = tb.readBrightness() else { invalidateConnection(); return }
            if current < s.brightness - s.tolerance {
                if !tb.writeBrightness(s.brightness) { invalidateConnection() }
            }
        }
    }
}
