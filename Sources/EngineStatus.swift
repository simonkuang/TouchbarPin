struct EngineStatus {
    var connected = false
    var step = -1            // 1 normal, 2 dim, 4 off
    var brightness: Double? = nil
    var nits: Double? = nil
    var powered: Bool? = nil
    static func idleText(_ seconds: Double?) -> String {
        guard let seconds, seconds >= 0, seconds < Double(Int.max) else { return "空闲 —" }
        return "空闲 \(Int(seconds))s"
    }

    enum Phase { case off, turningOff, dimming, active, unavailable }

    var phase: Phase {
        if powered == false || (powered == nil && step == 4) { return .off }
        switch step {
        case 4: return .turningOff
        case 2: return .dimming
        // A lit panel can keep reporting 0 while brightness control works.
        case 0, 1: return brightness == nil ? .unavailable : .active
        default: return .unavailable
        }
    }
}
