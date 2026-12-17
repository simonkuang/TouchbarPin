import AppKit

/// Observe on the workspace notification center. A machine wake alone cannot
/// override a sleeping display or a user switch.
final class WakeEvents: NSObject {
    var onSuspend: () -> Void = {}
    var onResume: (String) -> Void = { _ in }
    private var blocked = Set<Notification.Name>()
    var suspended: Bool { !blocked.isEmpty }
    private var lastWake: TimeInterval = -.infinity
    private let pairs: [(Notification.Name, Notification.Name, String)] = [
        (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification, "电脑唤醒"),
        (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification, "屏幕唤醒"),
        (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification, "会话恢复")
    ]

    init(center: NotificationCenter) {
        super.init()
        for (sleep, wake, _) in pairs {
            center.addObserver(self, selector: #selector(receive), name: sleep, object: nil)
            center.addObserver(self, selector: #selector(receive), name: wake, object: nil)
        }
    }

    @objc private func receive(_ note: Notification) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.receive(note) }
            return
        }
        if pairs.contains(where: { $0.0 == note.name }) {
            if blocked.insert(note.name).inserted { onSuspend() }
            return
        }
        guard let (sleep, _, reason) = pairs.first(where: { $0.1 == note.name }) else { return }
        let matched = blocked.remove(sleep) != nil
        let now = ProcessInfo.processInfo.systemUptime
        guard !suspended, matched || now - lastWake > 0.5 else { return }
        lastWake = now
        onResume(reason)
    }
}

/// Only arm the next relevant idle boundary. New input moves the deadline.
func nextIdleDelay(idle: Double, timeout: Double) -> Double? {
    guard idle.isFinite else { return nil }
    return [timeout, 30, 60, 60.5, 75].filter { $0 > idle && $0 > 0 }.min().map { $0 - idle }
}

struct ActivityTransition {
    private var previous: Bool?
    var idleConfirmed: Bool { previous == false }

    mutating func returned(flags: UInt64) -> Bool {
        let active = flags & 1 != 0 // kIOPMUserPresentActive
        defer { previous = active }
        return previous == false && active
    }
}
