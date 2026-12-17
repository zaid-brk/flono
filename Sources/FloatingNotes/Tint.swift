import AppKit

extension NSColor {
    static func srgb(_ rgb: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
    }

    static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}

enum Tint: String, CaseIterable, Codable {
    case pine = "Pine"
    case purple = "Purple"
    case midnight = "Midnight"
    case graphite = "Graphite"

    static let defaultOpacity = 0.45

    private var dark: NSColor {
        switch self {
        case .pine: .srgb((0.055, 0.16, 0.13))
        case .purple: .srgb((0.23, 0.11, 0.33))
        case .midnight: .srgb((0.06, 0.12, 0.24))
        case .graphite: .srgb((0.13, 0.13, 0.14))
        }
    }

    var color: NSColor {
        let light: NSColor = switch self {
        case .pine: .srgb((0.91, 0.95, 0.92))
        case .purple: .srgb((0.95, 0.92, 0.98))
        case .midnight: .srgb((0.91, 0.94, 0.98))
        case .graphite: .srgb((0.95, 0.95, 0.95))
        }
        return .adaptive(light: light, dark: dark)
    }

    /// Brighter than the real surface. The true shades are hard to tell apart in a menu.
    var swatch: NSImage {
        let color: NSColor = switch self {
        case .pine: .srgb((0.20, 0.55, 0.43))
        case .purple: .srgb((0.56, 0.34, 0.78))
        case .midnight: .srgb((0.24, 0.44, 0.82))
        case .graphite: .srgb((0.52, 0.52, 0.55))
        }
        return NSImage(size: NSSize(width: 14, height: 14), flipped: false) { _ in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 1, y: 1, width: 12, height: 12)).fill()
            return true
        }
    }
}

/// One color per note, shared by its ribbon and insertion point. Light mode uses deeper shades to stay visible.
enum Accent: String, CaseIterable, Codable {
    case lime = "Lime", coral = "Coral", sky = "Sky", honey = "Honey"

    var next: Accent {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var color: NSColor {
        switch self {
        case .lime: .adaptive(light: .srgb((0.40, 0.60, 0.05)), dark: .srgb((0.79, 0.96, 0.39)))
        case .coral: .adaptive(light: .srgb((0.84, 0.30, 0.24)), dark: .srgb((0.96, 0.52, 0.45)))
        case .sky: .adaptive(light: .srgb((0.16, 0.50, 0.78)), dark: .srgb((0.60, 0.81, 0.96)))
        case .honey: .adaptive(light: .srgb((0.72, 0.47, 0.02)), dark: .srgb((0.98, 0.79, 0.37)))
        }
    }
}
