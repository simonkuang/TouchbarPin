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
