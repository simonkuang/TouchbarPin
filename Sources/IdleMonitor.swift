import Foundation
import IOKit
import CoreGraphics

/// Reports how long since the last user input. Combines CGEventSource (keyboard /
/// mouse / trackpad) with IOHIDSystem's HIDIdleTime, which also records taps on a
/// Touch Bar whose panel is powered off (those produce no CGEvent).
final class IdleMonitor {
    private let hidService: io_service_t

    private let eventTypes: [CGEventType] = [
        .keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved,
        .leftMouseDragged, .rightMouseDragged, .scrollWheel,
        .otherMouseDown, .otherMouseDragged,
    ]

    init() {
        if let match = IOServiceMatching("IOHIDSystem") {
            hidService = IOServiceGetMatchingService(kIOMainPortDefault, match)
        } else {
            hidService = 0
        }
    }

    deinit {
        if hidService != 0 { IOObjectRelease(hidService) }
    }

    private var hidIdleSeconds: TimeInterval {
        guard hidService != 0,
              let p = IORegistryEntryCreateCFProperty(hidService, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
        else { return .infinity }
        return p.doubleValue / 1_000_000_000.0
    }

    var idleSeconds: TimeInterval {
        var seconds = hidIdleSeconds
        for type in eventTypes {
            seconds = min(seconds, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type))
        }
        return seconds
    }
}

/// IOPMLibPrivate.h: the callback reports activity flags, never input events.
/// Keep one subscription while running. Resolve both symbols before registering.
final class ActivityMonitor {
    private typealias Callback = @convention(block) (UInt64, UInt64) -> Void
    private typealias Register = @convention(c) (DispatchQueue, UInt32, @escaping Callback) -> UInt
    private typealias Cancel = @convention(c) (UInt) -> Void
    private var handle: UInt = 0
    private var cancel: Cancel?
    private var generation = 0
    private var transition = ActivityTransition()
    var registered: Bool { handle != 0 }
    var idleConfirmed: Bool { registered && transition.idleConfirmed }

    func start(onReturn: @escaping () -> Void) {
        guard !registered,
              let add = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPMScheduleUserActivityLevelNotificationWithTimeout"),
              let remove = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "IOPMUnregisterNotification") else { return }
        cancel = unsafeBitCast(remove, to: Cancel.self)
        let register = unsafeBitCast(add, to: Register.self)
        let current = generation
        // 15 s precedes the shortest configurable off deadline (20 s).
        handle = register(.main, 15) { [weak self] flags, _ in
            guard let self, self.generation == current, self.registered,
                  self.transition.returned(flags: flags) else { return }
            onReturn()
        }
    }

    func stop() {
        generation += 1
        if registered { cancel?(handle) }
        handle = 0
        transition = ActivityTransition()
    }

    deinit { stop() }
}
