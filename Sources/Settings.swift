import Foundation

extension DimStrategy {
    var label: String {
        switch self {
        case .keepLit: return "保持常亮"
        case .skipDim: return "提前熄屏"
        case .system:  return "跟随系统"
        }
    }

    var detail: String {
        switch self {
        case .keepLit:
            return "保持点亮，按下方的空闲时间和高级设置中的过渡时长熄屏。"
        case .skipDim:
            return "系统开始调暗时直接转入熄屏，过渡时长可在高级设置中调整。"
        case .system:
            return "仅在正常点亮时应用亮度设置，变暗与熄屏完全交给系统（可能仍会闪烁）。"
        }
    }
}

/// UserDefaults-backed settings. Every write persists immediately and is picked up
/// by the engine on its next tick, so changes take effect live with no restart.
final class Settings: PanelSettings {
    static let shared = Settings()
    static let menuBarChanged = Notification.Name("TouchBarPin.menuBarChanged")
    static let changedNotification = Notification.Name("TouchBarPin.settingsChanged")

    private let d = UserDefaults.standard

    private enum Key {
        static let enabled = "enabled"
        static let brightness = "brightness"
        static let disableAuto = "disableAuto"
        static let dimStrategy = "dimStrategy"
        static let idleTimeout = "idleTimeout"
        static let pollInterval = "pollInterval"
        static let tolerance = "tolerance"
        static let offTransition = "offTransition"
        static let showInMenuBar = "showInMenuBar"
        static let selectedTab = "selectedTab"
    }

    private init() {
        d.register(defaults: [
            Key.enabled: true,
            Key.brightness: 1.0,
            Key.disableAuto: true,
            Key.dimStrategy: DimStrategy.keepLit.rawValue,
            Key.idleTimeout: 45.0,
            Key.pollInterval: 0.1,
            Key.tolerance: 0.01,
            Key.offTransition: 0.0,
            Key.showInMenuBar: true,
            Key.selectedTab: 0,
        ])
    }

    private func notify() {
        NotificationCenter.default.post(name: Settings.changedNotification, object: nil)
    }

    // MARK: - General

    var enabled: Bool {
        get { d.bool(forKey: Key.enabled) }
        set { d.set(newValue, forKey: Key.enabled); notify() }
    }

    var brightness: Double {
        get { min(max(d.double(forKey: Key.brightness), 0.05), 1.0) }
        set { d.set(min(max(newValue, 0.05), 1.0), forKey: Key.brightness); notify() }
    }

    var disableAuto: Bool {
        get { d.bool(forKey: Key.disableAuto) }
        set { d.set(newValue, forKey: Key.disableAuto); notify() }
    }

    var dimStrategy: DimStrategy {
        get { DimStrategy(rawValue: d.string(forKey: Key.dimStrategy) ?? "") ?? .keepLit }
        set { d.set(newValue.rawValue, forKey: Key.dimStrategy); notify() }
    }

    /// Seconds of idle before turning the panel off. 0 means never.
    var idleTimeout: Double {
        get { d.double(forKey: Key.idleTimeout) }
        set { d.set(newValue, forKey: Key.idleTimeout); notify() }
    }

    // MARK: - Advanced

    var pollInterval: Double {
        get { min(max(d.double(forKey: Key.pollInterval), 0.05), 2.0) }
        set { d.set(min(max(newValue, 0.05), 2.0), forKey: Key.pollInterval); notify() }
    }

    var tolerance: Double {
        get { min(max(d.double(forKey: Key.tolerance), 0.001), 0.1) }
        set { d.set(min(max(newValue, 0.001), 0.1), forKey: Key.tolerance); notify() }
    }

    var offTransition: Double {
        get { min(max(d.double(forKey: Key.offTransition), 0.0), 1.0) }
        set { d.set(min(max(newValue, 0.0), 1.0), forKey: Key.offTransition); notify() }
    }

    var showInMenuBar: Bool {
        get { d.bool(forKey: Key.showInMenuBar) }
        set {
            d.set(newValue, forKey: Key.showInMenuBar)
            NotificationCenter.default.post(name: Settings.menuBarChanged, object: nil)
        }
    }

    var selectedTab: Int {
        get { d.integer(forKey: Key.selectedTab) == 1 ? 1 : 0 }
        set { d.set(newValue, forKey: Key.selectedTab) }
    }

    func resetAdvancedToDefaults() {
        pollInterval = 0.1
        tolerance = 0.01
        offTransition = 0.0
    }
}
