import Foundation

// Reuse the validated display lookup. Keep output aggregate and read-only.
@main
struct Probe {
    static func main() {
        let panel = TouchBar.shared
        guard panel.connect() else {
            print("Touch Bar unavailable or unsupported.")
            exit(1)
        }
        defer { panel.disconnect() }
        print("Dimming step:", panel.dimmingStep())
        print("Backlight:", panel.backlightPowered().map { $0 ? "on" : "off" } ?? "unknown")
        print("Brightness (%):", panel.readBrightness().map { String(Int(($0 * 100).rounded())) } ?? "unknown")
        print("Brightness (nits):", panel.physicalNits().map { String($0) } ?? "unknown")
    }
}
