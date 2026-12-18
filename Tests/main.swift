// No AppKit, preferences, timers, private frameworks or physical panel.
import Darwin
import AppKit

final class Options: PanelSettings {
    var enabled = true
    var brightness = 0.4
    var disableAuto = true
    var tolerance = 0.01
    var dimStrategy = DimStrategy.keepLit
    var idleTimeout = 25.0
    var offTransition = 0.0
}

final class Device: PanelDevice {
    enum Action: Equatable {
        case write(Double), dim(Int, Float), power, disconnect
    }
    var actions: [Action] = []
    var level: Double? = 0.3
    var powered: Bool?
    func backlightPowered() -> Bool? { powered }
    var step = 1
    var succeeds = true
    var acceptPower = true
    var acceptStep = true
    func readBrightness() -> Double? { level }
    func writeBrightness(_ value: Double) -> Bool {
        actions.append(.write(value))
        return succeeds
    }
    func dimmingStep() -> Int { step }
    func dimToStep(_ step: Int, period: Float) -> Bool {
        actions.append(.dim(step, period))
        if !acceptStep { return false }
        if succeeds { self.step = step }
        return succeeds
    }
    func turnOn() -> Bool { actions.append(.power); return succeeds && acceptPower }
    func turnOff(period: Float) -> Bool { dimToStep(4, period: period) }
    func disconnect() { actions.append(.disconnect) }
}

var checks = 0
var failures = 0
var requested = Set(CommandLine.arguments.dropFirst())
func check(_ ok: Bool, _ message: String, line: Int = #line) {
    checks += 1
    if !ok { failures += 1; print("FAIL line \(line) — \(message)") }
}
func group(_ name: String, _ run: (Options, Device, PanelController) -> Void) {
    guard CommandLine.arguments.count == 1 || CommandLine.arguments.dropFirst().contains(name) else { return }
    requested.remove(name)
    let settings = Options(), device = Device()
    let before = checks
    run(settings, device, PanelController(device: device, settings: settings))
    print("\(name) — \(checks - before) checks")
}

group("wake") { _, _, _ in
    let center = NotificationCenter()
    var state: Bool?
    let lock = ScreenLock(center: center, snapshot: { state })
    check(lock.isLocked, "unavailable startup session defers power")
    state = false
    check(!lock.isLocked, "desktop snapshot")
    center.post(name: ScreenLock.locked, object: nil)
    check(lock.isLocked, "lock notification beats stale desktop snapshot")
    state = nil
    check(lock.isLocked, "unavailable snapshot retains lock")
    center.post(name: ScreenLock.unlocked, object: nil)
    check(!lock.isLocked, "unlock works without snapshot")
    state = true
    check(lock.isLocked, "detect missed lock from session")
    state = false
    check(!lock.isLocked, "detect missed unlock from session")
}
group("wake") { s, d, panel in
    for mode in DimStrategy.allCases {
        s.dimStrategy = mode
        for fixed in [true, false] {
            s.disableAuto = fixed
            for power: Bool? in [true, false, nil] {
                d.powered = power
                for step in [0, 1, 2, 4, -1] {
                    d.step = step
                    for level: Double? in [nil, 0.1, 0.4, 0.8] {
                        d.level = level
                        d.actions = []
                        panel.protectLockedPanel()
                        let lift = power == true && [0, 1].contains(step) && level == 0.1
                        check(d.actions == (lift ? [.write(0.4)] : []), "lock preserves power, step and brighter levels")
                    }
                }
            }
        }
    }
}
group("wake") { s, d, panel in
    s.idleTimeout = 30
    var input = ActivityTransition()
    check(!input.idleConfirmed, "no idle before first callback")
    check(!input.returned(flags: 1), "initial active snapshot is not a wake")
    for duration in [32.0, 59, 76.51, 600] {
        for nativeOn in [false, true] {
            check(!input.returned(flags: 2), "passive activity must not wake")
            check(input.idleConfirmed, "idle callback enables timeout")
            d.powered = true
            d.step = 1
            panel.tick(idle: 30)
            d.powered = false
            panel.tick(idle: duration)
            d.actions = []
            check(input.returned(flags: 3), "HID return independent of power and idle deadlines")
            check(!input.idleConfirmed, "input cancels idle immediately")
            if nativeOn { d.powered = true; d.step = 0 }
            panel.tick(idle: 0.15, now: duration + 0.15)
            let expected: [Device.Action] = nativeOn ? [.write(0.4)] : [.dim(1, 0), .power, .write(0.4)]
            check(d.actions == expected, "respect native wake or restore after missing power event")
            check(!input.idleConfirmed, "no idle before first callback")
    check(!input.returned(flags: 1), "continuous typing does not retrigger")
            d.powered = true
            d.actions = []
            for t in [0.56, 1.13, 1.70] { panel.tick(idle: 0.1, now: duration + t) }
            check(d.actions == Array(repeating: .write(0.4), count: 3), "no blanking after new input")
        }
    }
}
group("brightness") { s, d, panel in
    for mode in DimStrategy.allCases {
        s.dimStrategy = mode
        for step in [0, 1] {
            d.step = step
            d.actions = []
            panel.tick(idle: 0)
            let expected: [Device.Action] = step == 0 && mode == .keepLit
                ? [.dim(1, 0), .power, .write(0.4)] : [.write(0.4)]
            check(d.actions == expected, "fixed \(mode) step \(step) must write exactly once")
        }
    }
    s.disableAuto = false
    for tolerance in [0.005, 0.01, 0.02, 0.05] {
        s.tolerance = tolerance
        for step in [0, 1] {
            for level in [0.8, s.brightness, s.brightness - tolerance, s.brightness - tolerance - 0.001] {
                d.step = step
                d.level = level
                d.actions = []
                panel.tick(idle: 0)
                check(d.actions == (level < s.brightness - tolerance ? [.write(0.4)] : []), "floor \(level), tolerance \(tolerance)")
            }
        }
    }
}
group("idle") { s, d, panel in
    var clock = 0.0
    for timeout in [20.0, 25, 30, 45, 60, 120] {
        s.idleTimeout = timeout
        for duration in [0.0, 0.2, 0.5] {
            s.offTransition = duration
            d.actions = []
            clock += timeout
            panel.tick(idle: timeout - 0.01, now: clock - 0.01)
            check(d.actions == [.write(0.4)], "early off")
            d.actions = []
            panel.tick(idle: timeout, now: clock)
            panel.tick(idle: timeout + 1, now: clock + 1)
            check(d.actions == [.dim(4, Float(duration))] && panel.wasOffForIdle, "off once at \(timeout)")
            d.actions = []
            clock += 3
            panel.tick(idle: 1.2, now: clock)
            check(d.actions == [.dim(1, 0), .power, .write(0.4)] && !panel.wasOffForIdle, "late input detection")
        }
    }
    s.idleTimeout = 0
    d.actions = []
    panel.tick(idle: 10000)
    check(d.actions == [.write(0.4)], "never")
}
group("override") { s, d, panel in
    s.idleTimeout = 60
    s.offTransition = 0.5
    panel.tick(idle: 59.9)
    check(d.actions == [.write(0.4)], "keep lit before deadline")
    d.actions = []
    panel.tick(idle: 60, now: 60)
    check(d.actions == [.dim(4, 0.5)], "honor initial fade")
    for tick in 601...750 {
        // Simulate a late OS dim, an ambiguous transition, then a relight.
        let override = [601: 2, 602: 0, 680: 1][tick]
        if let step = override { d.step = step }
        d.actions = []
        panel.tick(idle: Double(tick) / 10, now: Double(tick) / 10)
        check(d.actions.isEmpty, "override at tick \(tick)")
    }
    d.actions = []
    panel.tick(idle: 0.2, now: 0.2)
    check(d.actions == [.dim(1, 0), .power, .write(0.4)], "wake on input")
    d.actions = []
    d.succeeds = false
    panel.tick(idle: 60)
    d.succeeds = true
    panel.tick(idle: 60.1)
    check(d.actions == [.dim(4, 0.5)], "do not repeat a rejected off request")
    panel.resetIdle()
    d.step = 2
    d.actions = []
    panel.tick(idle: 60)
    check(d.actions == [.dim(4, 0)], "skip fade if already dim at deadline")
}
group("power") { s, d, panel in
    s.idleTimeout = 60
    d.powered = true
    panel.tick(idle: 60)
    d.powered = false
    panel.tick(idle: 60.1)
    check(d.actions == [.dim(4, 0)], "confirmed power off")
    d.powered = true // The OS restored power but the cached step still reads 4.
    for t in [60.2, 60.204, 60.79, 62.19] { panel.tick(idle: t, now: t) }
    check(d.actions == [.dim(4, 0)] && panel.deferredOff != nil, "hold through power transition")
    panel.tick(idle: 62.21, now: 62.21)
    check(d.actions == [.dim(4, 0), .dim(4, 0)], "retry when power returns at step 4")
    d.powered = false
    d.step = 0
    d.actions = []
    panel.tick(idle: 75)
    check(d.actions.isEmpty, "do not disturb confirmed off panel at unknown step")
    panel.tick(idle: 0)
    d.actions = []
    d.powered = true
    panel.tick(idle: 0.1, now: 76)
    d.actions = []
    s.offTransition = 0.5
    panel.tick(idle: 60)
    panel.tick(idle: 60.25)
    check(d.actions == [.dim(4, 0.5)], "preserve configured fade")
    panel.tick(idle: 60.6)
    check(d.actions == [.dim(4, 0.5)], "stale on sample after fade must not retrigger off")
}
group("power") { s, d, panel in
    s.dimStrategy = .skipDim
    d.step = 2
    panel.powerDidRise(now: 60)
    panel.tick(idle: 60, now: 60.004)
    check(d.actions.isEmpty && panel.deferredOff != nil, "skipDim respects power event without telemetry")
    panel.tick(idle: 62.01, now: 62.01, confirmOff: { false })
    check(d.actions.isEmpty && panel.deferredOff == nil, "input vetoes deferred off")
}
group("power") { s, d, panel in
    s.idleTimeout = 30
    d.powered = true
    panel.tick(idle: 30, now: 30)
    for t in [60.0, 72.0] {
        panel.powerDidRise(now: t)
        d.step = 2
        panel.tick(idle: t, now: t)
        panel.tick(idle: t + 2.1, now: t + 2.1)
    }
    check(d.actions == [.dim(4, 0), .dim(4, 0)], "bound repeated system relights")
}
group("power") { s, d, panel in
    s.dimStrategy = .skipDim
    d.powered = true
    for t in [60.0, 60.5, 61, 75] {
        d.step = 2
        panel.tick(idle: t, now: t)
    }
    check(d.actions.count == 1, "skipDim does not repeat on stale step")
}
group("power") { s, d, panel in
    s.idleTimeout = 30
    panel.tick(idle: 30, now: 30)
    panel.tick(idle: 31, now: 31)
    d.step = 2
    panel.tick(idle: 60, now: 60)
    check(d.actions.count == 1 && panel.deferredOff == 62, "missing power requires settle after leaving step 4")
    panel.tick(idle: 62, now: 62)
    check(d.actions.count == 2, "one corrective off after observed override")
}
group("strategy") { s, d, panel in
    for mode in [DimStrategy.system, .skipDim] {
        s.dimStrategy = mode
        for duration in [0.0, 0.2, 0.5] {
            s.offTransition = duration
            for step in [1, 2, 4] {
                d.step = step
                d.actions = []
                panel.tick(idle: 200)
                let expected: [Device.Action] = step == 1 ? [.write(0.4)] :
                    (mode == .skipDim && step == 2 ? [.dim(4, Float(duration))] : [])
                check(d.actions == expected, "\(mode), step \(step), duration \(duration)")
            }
        }
    }
}
group("controls") { s, d, panel in
    for mode in DimStrategy.allCases {
        s.dimStrategy = mode
        for timeout in [0.0, 25] {
            s.idleTimeout = timeout
            check(s.usesTimeout == (mode == .keepLit), "timeout availability")
            check(s.usesTransition == (mode == .skipDim || (mode == .keepLit && timeout > 0)), "fade availability")
        }
    }
    check(!s.usesTolerance, "fixed mode")
    s.disableAuto = false
    check(s.usesTolerance, "floor mode")
    s.enabled = false
    panel.tick(idle: 200)
    panel.tick(idle: 0)
    check(!s.usesTolerance && !s.usesTimeout && !s.usesTransition && d.actions.isEmpty, "disabled")
}
group("failure") { s, d, panel in
    for invalid in [Double.infinity, -1, Double.nan] {
        panel.tick(idle: invalid)
        check(d.actions.isEmpty, "invalid idle must not control power")
    }
    d.succeeds = false
    panel.tick(idle: 30)
    check(!panel.wasOffForIdle, "failed off should be retried")
    d.actions = []
    panel.tick(idle: 0)
    check(d.actions == [.write(0.4), .disconnect], "write failure")
    d.actions = []
    d.level = nil
    s.disableAuto = false
    panel.tick(idle: 0)
    check(d.actions == [.disconnect], "read failure")
    d.actions = []
    d.step = -1
    panel.tick(idle: 0)
    check(d.actions == [.disconnect], "missing step")
}
group("wake") { _, _, _ in
    let center = NotificationCenter()
    let events = WakeEvents(center: center)
    var resumes = 0
    var pauses = 0
    events.onResume = { _ in resumes += 1 }
    events.onSuspend = { pauses += 1 }
    func post(_ name: Notification.Name) { center.post(name: name, object: nil) }
    post(NSWorkspace.screensDidWakeNotification)
    check(resumes == 1, "screen wake without prior sleep handled synchronously")
    post(NSWorkspace.screensDidWakeNotification)
    check(resumes == 1, "coalesce duplicate")
    for screenFirst in [false, true] {
        let before = resumes
        post(NSWorkspace.willSleepNotification)
        post(NSWorkspace.screensDidSleepNotification)
        post(screenFirst ? NSWorkspace.screensDidWakeNotification : NSWorkspace.didWakeNotification)
        check(resumes == before && events.suspended, "both sleep gates required")
        post(screenFirst ? NSWorkspace.didWakeNotification : NSWorkspace.screensDidWakeNotification)
        check(resumes == before + 1 && !events.suspended, "resume on last event")
    }
    post(NSWorkspace.sessionDidResignActiveNotification)
    post(NSWorkspace.screensDidSleepNotification)
    post(NSWorkspace.screensDidWakeNotification)
    check(resumes == 3 && events.suspended, "inactive user stays suspended")
    post(NSWorkspace.sessionDidBecomeActiveNotification)
    check(resumes == 4 && pauses == 6, "resume active user")
    check(nextIdleDelay(idle: 5, timeout: 25) == 20, "schedule idle deadline")
    check(nextIdleDelay(idle: 30, timeout: 30) == 30, "check for concurrent system dim at 60")
    check(nextIdleDelay(idle: 60, timeout: 30) == 0.5, "recheck power after system dim")
    check(nextIdleDelay(idle: 75, timeout: 30) == nil, "no periodic idle checks")
    check(nextIdleDelay(idle: 75, timeout: 120) == 45, "long timeout retained")
}
group("wake") { s, d, panel in
    d.powered = true
    d.step = 0
    d.level = 0.85
    let sample = panel.checkWakeBrightness(idle: 0)
    check(sample?.level == 0.85 && d.actions == [.write(0.4)], "correct early system override without power commands")
    d.actions = []
    d.level = 0.401
    _ = panel.checkWakeBrightness(idle: 0)
    check(d.actions.isEmpty, "ignore quantization")
    d.level = 0.9
    for power: Bool? in [false, nil] {
        d.powered = power
        _ = panel.checkWakeBrightness(idle: 0)
    }
    d.powered = true
    for step in [2, 4, -1] {
        d.step = step
        _ = panel.checkWakeBrightness(idle: 0)
    }
    d.step = 1
    _ = panel.checkWakeBrightness(idle: s.idleTimeout)
    s.disableAuto = false
    _ = panel.checkWakeBrightness(idle: 0)
    s.disableAuto = true
    s.dimStrategy = .system
    _ = panel.checkWakeBrightness(idle: 0)
    s.dimStrategy = .keepLit
    s.enabled = false
    _ = panel.checkWakeBrightness(idle: 0)
    check(d.actions.isEmpty, "extra samples respect power, timeout, mode and disable")
}
group("wake") { s, d, panel in
    let wake: [Device.Action] = [.dim(1, 0), .power, .write(0.4)]
    d.powered = false
    panel.tick(idle: 30)
    d.actions = []
    d.powered = true
    panel.tick(idle: 0)
    check(d.actions == [.write(0.4)], "system already restored power on input")
    d.powered = false
    for attempt in 0..<3 {
        let time = Double(attempt) * 0.56
        d.actions = []
        panel.tick(idle: 0, now: time)
        check(d.actions == wake, "step 1 cannot prove power is on")
        d.actions = []
        panel.tick(idle: 0, now: time + 0.1)
        panel.tick(idle: 0, now: time + 0.5)
        check(d.actions.isEmpty, "allow accepted wake to settle")
    }
    panel.tick(idle: 0, now: 1.70)
    check(d.actions == [.disconnect], "rebuild connection after three unconfirmed wakes")
    d.actions = []
    panel.resetIdle()
    panel.tick(idle: 0, now: 31)
    check(panel.waitingForPower && d.actions.isEmpty, "reconnect cannot restart failed wake")
    d.powered = true
    d.step = 0
    panel.tick(idle: 0)
    check(!panel.waitingForPower && d.actions == [.write(0.4)], "lit step 0 needs no power cycling")

    d.powered = nil
    d.step = 4
    d.actions = []
    d.acceptStep = false
    panel.tick(idle: 0)
    check(d.actions == wake, "step refusal must not skip independent power request")
    d.actions = []
    d.acceptStep = true
    d.acceptPower = false
    panel.tick(idle: 0)
    check(d.actions == wake, "retry rejected step")
    d.actions = []
    d.acceptPower = true
    panel.tick(idle: 0)
    check(d.actions == wake, "retry rejected power even if step 1")
    d.actions = []
    panel.tick(idle: 0)
    check(d.actions == [.write(0.4)], "missing telemetry with acknowledged wake and step 1")

    d.powered = false
    d.actions = []
    s.disableAuto = false
    d.level = 0.75
    panel.tick(idle: 0)
    check(d.actions == [.dim(1, 0), .power], "wake without lowering a brighter panel")
    d.powered = true
    d.actions = []
    panel.tick(idle: 0)
    check(d.actions.isEmpty, "late power confirmation cancels retries")
    d.powered = false
    panel.tick(idle: 0)
    d.actions = []
    panel.tick(idle: 30)
    check(d.actions.isEmpty, "idle timeout cancels pending wake")
    for strategy in [DimStrategy.system, .skipDim] {
        s.dimStrategy = strategy
        d.step = 4
        panel.tick(idle: 0)
        check(d.actions.isEmpty, "leave power to system")
    }
    s.dimStrategy = .keepLit
    panel.tick(idle: 0)
    d.actions = []
    s.enabled = false
    panel.tick(idle: 0)
    check(d.actions.isEmpty, "disable cancels pending wake")
}

group("status") { _, _, _ in
    check([0.1, 1.1, 2.9, 0.01, 120.3].map { EngineStatus.idleText($0) }
          == ["空闲 0s", "空闲 1s", "空闲 2s", "空闲 0s", "空闲 120s"], "elapsed time and input reset")
    for value: Double? in [nil, -.infinity, .infinity, .nan, -1, Double.greatestFiniteMagnitude] {
        check(EngineStatus.idleText(value) == "空闲 —", "invalid idle time")
    }
    var st = EngineStatus(connected: true, step: 0, brightness: 0.33, powered: true)
    check(st.phase == .active, "lit step zero")
    st.powered = false
    check(st.phase == .off, "power overrides step zero")
    st.powered = true
    st.brightness = nil
    check(st.phase == .unavailable, "missing reading")
    st.brightness = 0.33
    for (step, expected) in [(1, EngineStatus.Phase.active), (2, .dimming), (4, .turningOff), (-1, .unavailable)] {
        st.step = step
        check(st.phase == expected, "status step \(step)")
    }
    st.step = 4
    st.powered = nil
    check(st.phase == .off, "fall back to step when power is unavailable")
}
print("\(checks) checks, \(failures) failures")
if !requested.isEmpty { print("Unknown test group:", requested.sorted()); exit(2) }
if checks == 0 || failures > 0 { exit(1) }
