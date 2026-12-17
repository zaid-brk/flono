import AppKit

extension NSColor {
    static func srgb(_ rgb: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
    }

    static func adaptive(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}

/// Names are stored in notes and settings, so renaming one would lose the color. The order is the order shown.
enum Tint: String, CaseIterable, Codable {
    case pine = "Pine"
    case fern = "Fern"
    case moss = "Moss"
    case amber = "Amber"
    case cocoa = "Cocoa"
    case rust = "Rust"
    case wine = "Wine"
    case rose = "Rose"
    case plum = "Plum"
    case purple = "Purple"
    case indigo = "Indigo"
    case cobalt = "Cobalt"
    case midnight = "Midnight"
    case ocean = "Ocean"
    case slate = "Slate"
    case graphite = "Graphite"
    case mono = "Mono"

    static let defaultOpacity = 0.45
    /// Any thinner and light text over a white page is too faint to read.
    static let lowestOpacity = 0.3

    typealias RGB = (CGFloat, CGFloat, CGFloat)

    /// The swatch is brighter than the real surface. The true shades are hard to tell apart in a menu.
    private var shades: (dark: RGB, light: RGB, swatch: RGB) {
        switch self {
        case .pine: ((0.055, 0.16, 0.13), (0.91, 0.95, 0.92), (0.20, 0.55, 0.43))
        case .fern: ((0.05, 0.25, 0.08), (0.87, 0.97, 0.87), (0.26, 0.66, 0.30))
        case .moss: ((0.17, 0.20, 0.05), (0.94, 0.96, 0.83), (0.56, 0.62, 0.18))
        case .amber: ((0.30, 0.20, 0.02), (1, 0.95, 0.80), (0.88, 0.64, 0.12))
        case .cocoa: ((0.27, 0.17, 0.11), (0.95, 0.91, 0.87), (0.58, 0.40, 0.28))
        case .rust: ((0.34, 0.13, 0.04), (1, 0.90, 0.84), (0.84, 0.40, 0.16))
        case .wine: ((0.28, 0.04, 0.07), (0.97, 0.87, 0.87), (0.64, 0.14, 0.20))
        case .rose: ((0.36, 0.08, 0.18), (1, 0.90, 0.92), (0.90, 0.36, 0.52))
        case .plum: ((0.31, 0.07, 0.28), (0.98, 0.89, 0.96), (0.74, 0.28, 0.66))
        case .purple: ((0.23, 0.11, 0.33), (0.95, 0.92, 0.98), (0.56, 0.34, 0.78))
        case .indigo: ((0.16, 0.12, 0.40), (0.91, 0.90, 1), (0.42, 0.36, 0.88))
        case .cobalt: ((0.07, 0.13, 0.42), (0.87, 0.91, 1), (0.14, 0.32, 0.92))
        case .midnight: ((0.06, 0.12, 0.24), (0.91, 0.94, 0.98), (0.20, 0.34, 0.62))
        case .ocean: ((0.01, 0.20, 0.25), (0.86, 0.95, 0.97), (0.10, 0.62, 0.74))
        case .slate: ((0.13, 0.18, 0.23), (0.90, 0.93, 0.95), (0.42, 0.52, 0.62))
        case .graphite: ((0.13, 0.13, 0.14), (0.95, 0.95, 0.95), (0.52, 0.52, 0.55))
        case .mono: ((0.01, 0.01, 0.01), (1, 1, 1), (0.5, 0.5, 0.5))
        }
    }

    var color: NSColor { .adaptive(light: .srgb(shades.light), dark: .srgb(shades.dark)) }

    var swatch: NSImage {
        // Black in dark mode and white in light mode, so its swatch is half of each.
        self == .mono ? .swatch(.black, .white) : .swatch(.srgb(shades.swatch))
    }
}

/// One color per note, shared by its ribbon and insertion point. Light mode uses deeper shades to stay visible.
/// New notes take these in turn, so neighbors are far apart.
enum Accent: String, CaseIterable, Codable {
    case lime = "Lime", coral = "Coral", sky = "Sky", honey = "Honey", violet = "Violet"
    case mint = "Mint", pink = "Pink", aqua = "Aqua", orange = "Orange", silver = "Silver"

    var next: Accent {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var color: NSColor {
        switch self {
        case .lime: .adaptive(light: .srgb((0.36, 0.55, 0.04)), dark: .srgb((0.79, 0.96, 0.39)))
        case .coral: .adaptive(light: .srgb((0.84, 0.30, 0.24)), dark: .srgb((0.96, 0.52, 0.45)))
        case .sky: .adaptive(light: .srgb((0.16, 0.50, 0.78)), dark: .srgb((0.60, 0.81, 0.96)))
        case .honey: .adaptive(light: .srgb((0.69, 0.45, 0.02)), dark: .srgb((0.98, 0.79, 0.37)))
        case .violet: .adaptive(light: .srgb((0.46, 0.32, 0.82)), dark: .srgb((0.73, 0.62, 1)))
        case .mint: .adaptive(light: .srgb((0.02, 0.56, 0.38)), dark: .srgb((0.45, 0.92, 0.69)))
        case .pink: .adaptive(light: .srgb((0.82, 0.22, 0.54)), dark: .srgb((1, 0.59, 0.82)))
        case .aqua: .adaptive(light: .srgb((0, 0.53, 0.60)), dark: .srgb((0.31, 0.85, 0.90)))
        case .orange: .adaptive(light: .srgb((0.81, 0.37, 0.02)), dark: .srgb((1, 0.61, 0.24)))
        case .silver: .adaptive(light: .srgb((0.42, 0.44, 0.48)), dark: .srgb((0.86, 0.87, 0.90)))
        }
    }
}

extension NSImage {
    /// A circle for a color grid, split down the middle when there are two colors.
    static func swatch(_ color: NSColor, _ right: NSColor? = nil) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { area in
            let circle = NSBezierPath(ovalIn: area.insetBy(dx: 1, dy: 1))
            color.setFill()
            circle.fill()
            guard let right else { return true }
            circle.addClip()
            right.setFill()
            NSRect(x: area.midX, y: 0, width: area.width / 2, height: area.height).fill()
            NSColor.gray.setStroke()
            circle.stroke()
            return true
        }
    }
}

extension NSMenu {
    /// Adds a grid of swatches. Each row is one of the system's palette menus, which brings
    /// arrow keys and spoken names with it.
    func addGrid<Choice: RawRepresentable<String>>(_ choices: [Choice], columns: Int, chosen: Choice?,
                                                   target: AnyObject, action: Selector, swatch: (Choice) -> NSImage) {
        for start in stride(from: 0, to: choices.count, by: columns) {
            let row = NSMenu()
            row.presentationStyle = .palette
            for choice in choices[start..<min(start + columns, choices.count)] {
                let item = row.addItem(withTitle: choice.rawValue, action: action, keyEquivalent: "")
                item.target = target
                item.representedObject = choice
                item.image = swatch(choice)
                item.toolTip = choice.rawValue
                item.state = choice.rawValue == chosen?.rawValue ? .on : .off
            }
            addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = row
        }
    }
}
