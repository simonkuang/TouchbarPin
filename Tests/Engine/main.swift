// Exercise the production scheduler with a virtual clock and no hardware.
import AppKit

let TBPoweredOn: UInt32 = 1, TBPropertyChange: UInt32 = 2, TBTerminated: UInt32 = 3
final class BacklightMonitor {
    static let shared = BacklightMonitor()
    var send: ((UInt32) -> Void)?
    var registered: Bool { send != nil }
    func start(_ handler: @escaping (UInt32) -> Void) { send = handler }
    func stop() { send = nil }
}
final class ActivityMonitor {
    static var available = true
    static var resume: (() -> Void)?
    var registered: Bool { Self.resume != nil }
    static var delivers = true
    var idleConfirmed: Bool { registered && Self.delivers && IdleMonitor().idleSeconds >= 15 }
    func start(onReturn: @escaping () -> Void) {
        if Self.available { Self.resume = onReturn }
    }
    func stop() { Self.resume = nil }
}
final class IdleMonitor {
    static var last = 0.0
    var idleSeconds: Double { time - Self.last }
}
final class Settings: PanelSettings {
    static let shared = Settings()
    static let changedNotification = Notification.Name("test.changed")
    var enabled = true
    var brightness = 0.4
    var disableAuto = true
    var tolerance = 0.01
    var dimStrategy = DimStrategy.keepLit
    var idleTimeout = 30.0
    var offTransition = 0.0
    func change() { NotificationCenter.default.post(name: Self.changedNotification, object: nil) }
}
final class TouchBar: PanelDevice {
    static let shared = TouchBar()
    var isConnected = false, canConnect = true, power = true, failWrite = false
    var step = 1, connects = 0
    var actions: [String] = []
    var duringRead: (() -> Void)?
    func connect() -> Bool { connects += 1; isConnected = canConnect; return isConnected }
    func disconnect() { isConnected = false }
    func readBrightness() -> Double? { 0.1 }
    func writeBrightness(_ level: Double) -> Bool { actions.append("write"); return !failWrite }
    func dimmingStep() -> Int { step }
    func backlightPowered() -> Bool? { duringRead?(); return power }
    func physicalNits() -> Double? { nil }
    func dimToStep(_ value: Int, period: Float) -> Bool { actions.append("step"); step = value; return true }
    var canPower = true
    func turnOn() -> Bool { actions.append("on"); power = canPower; return true }
    func turnOff(period: Float) -> Bool { actions.append("off"); power = false; step = 4; return true }
}

var time = 0.0
var timers: [(at: Double, timer: Timer)] = []
let center = NotificationCenter()
let locks = NotificationCenter()
var snapshot: Bool? = false
let engine = Engine(center: center, lockCenter: locks, lockSnapshot: { snapshot }, clock: { time }, arm: { timers.append((time + $1, $0)) })
let device = TouchBar.shared, settings = Settings.shared, backlight = BacklightMonitor.shared
var count = 0
func check(_ value: Bool, _ reason: String) {
    count += 1
    if !value { fatalError("t=\(time) \(reason) \(device.actions)") }
}
func advance(_ to: Double) {
    precondition(to >= time)
    var budget = 100
    while let next = timers.filter({ $0.timer.isValid && $0.at <= to }).min(by: { $0.at < $1.at }) {
        budget -= 1
        precondition(budget >= 0, "unbounded timers")
        time = next.at
        next.timer.fire()
        timers.removeAll { !$0.timer.isValid }
    }
    time = to
}
func send(_ name: Notification.Name) { center.post(name: name, object: nil) }
func input() { IdleMonitor.last = time; ActivityMonitor.resume?() }

engine.start()
advance(30.01)
check(device.actions.last == "off", "idle timeout")
advance(60)
device.power = true
device.step = 2
backlight.send?(TBPoweredOn)
advance(60.51)
check(device.power, "60.5 deadline respects power transition")
advance(61.99)
check(device.power, "system has two seconds to settle")
advance(62.3)
check(!device.power, "system dim may restore power at 60")
advance(100)
check(!timers.contains { $0.timer.isValid }, "no timers after idle checks")
device.actions = []
input()
advance(100.14)
check(device.actions.isEmpty, "leave time for native wake")
advance(100.16)
check(device.actions == ["step","on","write"], "input alone recovers after last deadline")
advance(130.1)
check(!device.power, "next idle cycle")
device.actions = []
device.power = true
device.step = 0
backlight.send?(TBPoweredOn)
advance(130.15)
input()
advance(130.29)
check(device.actions == ["write"], "power and activity coalesce without blanking")
advance(160.16)
device.actions = []
input()
let oldInput = ActivityMonitor.resume, oldPower = backlight.send
send(NSWorkspace.screensDidSleepNotification)
send(NSWorkspace.sessionDidResignActiveNotification)
send(NSWorkspace.screensDidWakeNotification)
advance(163)
check(device.actions.isEmpty, "user switch cancels recovery")
send(NSWorkspace.sessionDidBecomeActiveNotification)
advance(166.8)
device.actions = []
oldInput?()
oldPower?(TBPoweredOn)
advance(167)
check(device.actions.isEmpty, "callbacks from prior session ignored")
device.failWrite = true
backlight.send?(TBPropertyChange)
check(!device.isConnected, "property write failure invalidates")
device.canConnect = false
let before = device.connects
advance(169.5)
check(device.connects == before + 3, "bounded reconnect")
device.canConnect = true
device.failWrite = false
settings.change()
check(device.isConnected, "reconnect on new event")
device.actions = []
device.duringRead = { IdleMonitor.last = time; device.duringRead = nil }
advance(190.16)
check(!device.actions.contains("off"), "input during power read vetoes off")
input()
settings.enabled = false
settings.change()
advance(300)
check(device.actions.isEmpty && !backlight.registered && ActivityMonitor.resume == nil, "disable cancels everything")
ActivityMonitor.delivers = false
settings.enabled = true
settings.change()
advance(302)
check(!device.actions.contains("off"), "registration alone does not prove delivery")
settings.enabled = false
settings.change()
ActivityMonitor.available = false
settings.enabled = true
settings.change()
advance(305)
check(!device.actions.contains("off"), "no forced timeout if user activity API missing")
ActivityMonitor.available = true
settings.enabled = false
settings.change()
settings.enabled = true
device.actions = []
snapshot = true
device.power = false
device.step = 0
settings.change()
advance(310)
check(device.actions.isEmpty, "lock snapshot protects cold launch without notification")
snapshot = nil
send(NSWorkspace.screensDidSleepNotification)
locks.post(name: ScreenLock.locked, object: nil)
send(NSWorkspace.screensDidWakeNotification)
input()
advance(350)
check(device.actions.isEmpty, "locked wake and HID return never force power")
device.power = true
backlight.send?(TBPropertyChange)
check(device.actions == ["write"], "dim but powered lock screen gets brightness only")
device.actions = []
device.power = false
send(NSWorkspace.sessionDidResignActiveNotification)
locks.post(name: ScreenLock.unlocked, object: nil)
advance(355)
check(device.actions.isEmpty, "unlock never bypasses user switch")
send(NSWorkspace.sessionDidBecomeActiveNotification)
check(device.actions.isEmpty, "session resume leaves power to macOS")
advance(357.01)
check(device.actions == ["step","on","write"], "resume after native grace")
device.power = false
device.actions = []
locks.post(name: ScreenLock.locked, object: nil)
advance(360)
check(device.actions.isEmpty, "lock cancels pending power retries")
locks.post(name: ScreenLock.unlocked, object: nil)
advance(361.99)
check(device.actions.isEmpty, "unlock leaves power to macOS")
advance(362)
check(device.actions == ["step","on","write"], "unlock fallback after two seconds")
advance(364)
device.actions = []
device.power = false
device.canPower = false
input()
advance(367)
check(engine.waitingForPower && device.actions.filter { $0 == "on" }.count == 3, "stop after failed wake")
device.actions = []
input()
advance(369)
check(device.actions.isEmpty, "input cannot restart stalled power requests")
device.power = true
device.step = 1
backlight.send?(TBPoweredOn)
advance(370)
check(!engine.waitingForPower && device.power, "native power restores policy")
advance(401)
device.power = true
device.step = 2
device.actions = []
backlight.send?(TBPoweredOn)
advance(401.2)
device.step = 1
input()
advance(404)
check(device.power && !device.actions.contains("off"), "new input cancels deferred idle off")
send(NSWorkspace.screensDidSleepNotification)
device.actions = []
device.power = false
send(NSWorkspace.screensDidWakeNotification)
advance(405)
send(NSWorkspace.screensDidSleepNotification)
advance(409)
check(device.actions.isEmpty, "sleep cancels delayed resume")
send(NSWorkspace.screensDidWakeNotification)
advance(410)
device.power = true
device.step = 0
backlight.send?(TBPoweredOn)
advance(414)
check(!device.actions.contains("on") && !device.actions.contains("off") && device.actions.contains("write"), "native resume uses brightness only")
engine.stop()
print("engine — \(count) checks")
