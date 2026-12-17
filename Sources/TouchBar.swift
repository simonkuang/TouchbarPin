import Foundation
import IOKit

// Function-pointer signatures for the private Objective-C methods we call.
private typealias FnGetID = @convention(c) (AnyObject, Selector) -> Int32
private typealias FnInitHID = @convention(c) (AnyObject, Selector) -> Bool
private typealias FnAddService = @convention(c) (AnyObject, Selector, IOHIDServiceClient) -> Bool
private typealias FnGetPropDisplay = @convention(c) (AnyObject, Selector, NSString, UInt64) -> Unmanaged<AnyObject>?
private typealias FnSetPropDisplay = @convention(c) (AnyObject, Selector, AnyObject, NSString, UInt64) -> Bool
private typealias FnGetStep = @convention(c) (AnyObject, Selector) -> Int64
private typealias FnDimToStep = @convention(c) (AnyObject, Selector, Int64, Float) -> Bool
private typealias FnTurn = @convention(c) (AnyObject, Selector) -> Bool

/// Bridge to the private DFRBrightness / CoreBrightness frameworks, dlopen'd at
/// runtime (nothing is linked at build time). Only ever targets the Touch Bar
/// display (CBDisplayType == 3); the main screen is never touched.
final class TouchBar: PanelDevice {
    static let shared = TouchBar()

    private(set) var displayID: UInt64 = 0
    private(set) var isConnected = false

    private var dfr: NSObject?
    private var core: NSObject?

    // Cached IMPs (rebound on each connect).
    private var fnGetStep: FnGetStep?
    private var fnDimToStep: FnDimToStep?
    private var fnTurnOn: FnTurn?
    private var fnGetPropDisplay: FnGetPropDisplay?
    private var fnSetPropDisplay: FnSetPropDisplay?

    private let selGetStep = NSSelectorFromString("getDimmingStep")
    private let selDimToStep = NSSelectorFromString("dimToStep:withPeriod:")
    private let selTurnOn = NSSelectorFromString("turnOn")
    private let selGetPropDisplay = NSSelectorFromString("copyPropertyForKey:andDisplay:")
    private let selSetPropDisplay = NSSelectorFromString("setProperty:withKey:andDisplay:")

    private init() {
        _ = dlopen("/System/Library/PrivateFrameworks/DFRBrightness.framework/DFRBrightness", RTLD_NOW)
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW)
    }

    private func imp(_ obj: NSObject, _ sel: Selector) -> IMP? {
        obj.responds(to: sel) ? obj.method(for: sel) : nil
    }

    /// Establish (or re-establish) the connection and resolve the Touch Bar display id.
    /// Safe to call repeatedly; cheap when already connected.
    @discardableResult
    func connect() -> Bool {
        if isConnected, displayID > 0, verifyDisplayType() { return true }
        disconnect()

        guard let dfrCls = NSClassFromString("DFRBrightnessClient") as? NSObject.Type,
              let coreCls = NSClassFromString("BrightnessSystemClient") as? NSObject.Type else { return false }
        let dfrClient = dfrCls.init()
        let coreClient = coreCls.init()

        var id: Int64 = -1
        // Simple path first (works on Apple Silicon).
        if let m = imp(dfrClient, NSSelectorFromString("getDFRDisplayID")) {
            id = Int64(unsafeBitCast(m, to: FnGetID.self)(dfrClient, NSSelectorFromString("getDFRDisplayID")))
        }
        // Robust HID fallback (TouchBarFloor): enumerate HID services for TouchBarUserDevice.
        if id <= 0 {
            let sys = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
            guard let services = IOHIDEventSystemClientCopyServices(sys) else { return false }
            for i in 0..<CFArrayGetCount(services) {
                let svc = unsafeBitCast(CFArrayGetValueAtIndex(services, i), to: IOHIDServiceClient.self)
                guard let product = IOHIDServiceClientCopyProperty(svc, "Product" as CFString) as? String,
                      product == "TouchBarUserDevice" else { continue }
                if let mInit = imp(dfrClient, NSSelectorFromString("initializeHID")),
                   let mAdd = imp(dfrClient, NSSelectorFromString("addDFRService:")),
                   let mID = imp(dfrClient, NSSelectorFromString("getDFRDisplayID")) {
                    _ = unsafeBitCast(mInit, to: FnInitHID.self)(dfrClient, NSSelectorFromString("initializeHID"))
                    _ = unsafeBitCast(mAdd, to: FnAddService.self)(dfrClient, NSSelectorFromString("addDFRService:"), svc)
                    id = Int64(unsafeBitCast(mID, to: FnGetID.self)(dfrClient, NSSelectorFromString("getDFRDisplayID")))
                }
                break
            }
        }
        guard id > 0 else { return false }

        dfr = dfrClient
        core = coreClient
        displayID = UInt64(id)

        if let m = imp(dfrClient, selGetStep) { fnGetStep = unsafeBitCast(m, to: FnGetStep.self) }
        if let m = imp(dfrClient, selDimToStep) { fnDimToStep = unsafeBitCast(m, to: FnDimToStep.self) }
        if let m = imp(dfrClient, selTurnOn) { fnTurnOn = unsafeBitCast(m, to: FnTurn.self) }
        if let m = imp(coreClient, selGetPropDisplay) { fnGetPropDisplay = unsafeBitCast(m, to: FnGetPropDisplay.self) }
        if let m = imp(coreClient, selSetPropDisplay) { fnSetPropDisplay = unsafeBitCast(m, to: FnSetPropDisplay.self) }

        guard fnGetStep != nil, fnDimToStep != nil, fnTurnOn != nil,
              fnGetPropDisplay != nil, fnSetPropDisplay != nil else { disconnect(); return false }
        guard verifyDisplayType() else { disconnect(); return false }
        isConnected = true
        return true
    }

    private var backlight: io_service_t = 0

    private func releaseBacklight() {
        if backlight != 0 { IOObjectRelease(backlight); backlight = 0 }
    }

    deinit { releaseBacklight() }

    func disconnect() {
        releaseBacklight()
        isConnected = false
        displayID = 0
        dfr = nil
        core = nil
        fnGetStep = nil; fnDimToStep = nil; fnTurnOn = nil
        fnGetPropDisplay = nil; fnSetPropDisplay = nil
    }

    private func verifyDisplayType() -> Bool {
        guard displayID > 0, let v = copyProperty("CBDisplayType") as? NSNumber else { return false }
        return v.intValue == 3
    }

    // MARK: - Brightness

    private func copyProperty(_ key: String) -> Any? {
        guard let fn = fnGetPropDisplay, let c = core else { return nil }
        return fn(c, selGetPropDisplay, key as NSString, displayID)?.takeRetainedValue()
    }

    /// Current normalized brightness (0...1), or nil on failure.
    func readBrightness() -> Double? {
        guard let dict = copyProperty("DisplayBrightness") as? [String: Any],
              let n = dict["Brightness"] as? NSNumber else { return nil }
        let b = n.doubleValue
        return (b.isFinite && b >= 0 && b <= 1) ? b : nil
    }

    /// Transient brightness write (Commit:NO) — does not persist a system preference,
    /// so macOS resumes its own control when the app stops writing.
    @discardableResult
    func writeBrightness(_ level: Double) -> Bool {
        guard isConnected, level.isFinite, (0...1).contains(level),
              let fn = fnSetPropDisplay, let c = core, displayID > 0 else { return false }
        let props: NSDictionary = ["Brightness": level, "Commit": false, "CommitType": 0]
        return fn(c, selSetPropDisplay, props, "DisplayBrightness", displayID)
    }

    // MARK: - Dimming / power

    /// Dimming step: 1 = normal, 2 = dim (~15%), 4 = off (0 = transitioning). -1 if unavailable.
    func dimmingStep() -> Int {
        guard let fn = fnGetStep, let d = dfr else { return -1 }
        return Int(fn(d, selGetStep))
    }

    @discardableResult
    func dimToStep(_ step: Int, period: Float) -> Bool {
        guard let fn = fnDimToStep, let d = dfr else { return false }
        return fn(d, selDimToStep, Int64(step), period)
    }

    /// Power the backlight on. The no-arg `turnOn` re-powers the backlight hardware
    /// (IOPowerManagement state 0 -> 1); dimToStep alone cannot wake a powered-off panel.
    @discardableResult
    func turnOn() -> Bool {
        guard let fn = fnTurnOn, let d = dfr else { return false }
        return fn(d, selTurnOn)
    }

    /// Dim to the off step (4) — instant, flicker-free panel off.
    @discardableResult
    func turnOff(period: Float = 0.0) -> Bool {
        dimToStep(4, period: period)
    }

    // CurrentNits can remain at the minimum both before and after power-off.
    func backlightPowered() -> Bool? {
        guard let power = backlightProperty("IOPowerManagement") as? [String: Any],
              let state = power["CurrentPowerState"] as? NSNumber else { return nil }
        return state.intValue != 0
    }

    func physicalNits() -> Double? {
        (backlightProperty("CurrentNits") as? NSNumber)?.doubleValue
    }

    private func backlightProperty(_ key: String) -> Any? {
        // Cache the matched service, never a reading. Refresh after sleep
        // or if IOKit invalidates the service while the app is in the background.
        if backlight == 0 { backlight = findBacklight() }
        guard backlight != 0 else { return nil }
        let result = IORegistryEntryCreateCFProperty(backlight, key as CFString, kCFAllocatorDefault, 0)
        if result == nil { releaseBacklight() }
        return result?.takeRetainedValue()
    }

    // Separate from the cached reading service. The caller owns the notification.
    func observeBacklight(port: IONotificationPortRef, context: UnsafeMutableRawPointer? = nil, callback: IOServiceInterestCallback) -> io_object_t {
        let service = findBacklight()
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        var token: io_object_t = 0
        guard IOServiceAddInterestNotification(port, service, kIOGeneralInterest,
                                               callback, context, &token) == KERN_SUCCESS else { return 0 }
        return token
    }

    private func findBacklight() -> io_service_t {
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMBacklight"), &iter) == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iter) }
        var svc = IOIteratorNext(iter)
        while svc != 0 {
            var parent: io_service_t = 0
            IORegistryEntryGetParentEntry(svc, kIOServicePlane, &parent)
            if parent != 0 {
                var buf = [CChar](repeating: 0, count: 128)
                IORegistryEntryGetName(parent, &buf)
                let pname = String(cString: buf)
                IOObjectRelease(parent)
                // Transfer the iterator's retain to the cache.
                if pname == "backlight-dfr" { return svc }
            }
            IOObjectRelease(svc)
            svc = IOIteratorNext(iter)
        }
        return 0
    }
}

// A queued callback can outlive its service. Pass an opaque subscription number,
// never a pointer to an object whose lifetime ends at disconnect.
final class BacklightMonitor {
    static let shared = BacklightMonitor()
    private var port: IONotificationPortRef?
    private var token: io_object_t = 0
    private var generation = 0
    private var handler: ((UInt32) -> Void)?
    var registered: Bool { token != 0 }

    func start(_ handler: @escaping (UInt32) -> Void) {
        guard !registered else { return }
        if port == nil {
            port = IONotificationPortCreate(kIOMainPortDefault)
            if let port { IONotificationPortSetDispatchQueue(port, .main) }
        }
        guard let port else { return }
        generation += 1
        self.handler = handler
        token = TouchBar.shared.observeBacklight(port: port, context: UnsafeMutableRawPointer(bitPattern: generation)) {
            context, _, message, _ in
            let monitor = BacklightMonitor.shared
            guard monitor.registered, Int(bitPattern: context) == monitor.generation else { return }
            monitor.handler?(message)
        }
    }

    func stop() {
        generation += 1
        handler = nil
        if token != 0 { IOObjectRelease(token); token = 0 }
        if let port { IONotificationPortDestroy(port); self.port = nil }
    }
}
