import AppKit

enum Tint: String, CaseIterable {
    case pine = "Pine"
    case purple = "Purple"
    case midnight = "Midnight"
    case graphite = "Graphite"

    var color: NSColor {
        let rgb: (CGFloat, CGFloat, CGFloat)
        switch self {
        case .pine: rgb = (0.055, 0.16, 0.13)
        case .purple: rgb = (0.23, 0.11, 0.33)
        case .midnight: rgb = (0.06, 0.12, 0.24)
        case .graphite: rgb = (0.13, 0.13, 0.14)
        }
        return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
    }
}
