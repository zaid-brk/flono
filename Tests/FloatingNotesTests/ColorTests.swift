import XCTest
import AppKit
@testable import FloatingNotes

/// The colors in a menu's grid, left to right and top to bottom.
@MainActor func swatches(in menu: NSMenu) -> [NSMenuItem] {
    menu.items.compactMap(\.submenu).filter { $0.presentationStyle == .palette }.flatMap(\.items)
}

final class ColorTests: XCTestCase {
    private typealias RGB = SIMD3<Double>

    /// The blur at its least helpful, with no tint: a dark note over a white page, a light note over a black one.
    /// Measured on screen in macOS 26, because the system does not publish it.
    private static let blur = (dark: RGB(repeating: 0.65), light: RGB(repeating: 0.46))

    private func resolve(_ color: NSColor, dark: Bool) -> (rgb: RGB, alpha: Double) {
        var found = NSColor.clear
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            found = color.usingColorSpace(.sRGB)!
        }
        return (RGB(found.redComponent, found.greenComponent, found.blueComponent), found.alphaComponent)
    }

    private func mix(_ top: RGB, _ amount: Double, over bottom: RGB) -> RGB { top * amount + bottom * (1 - amount) }

    private func contrast(_ a: RGB, _ b: RGB) -> Double {
        func luminance(_ color: RGB) -> Double {
            func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(color.x) + 0.7152 * linear(color.y) + 0.0722 * linear(color.z)
        }
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// What a note or list looks like over the worst page behind it.
    private func surface(_ tint: Tint, opacity: Double, dark: Bool) -> RGB {
        mix(resolve(tint.color, dark: dark).rgb, dark ? opacity : (1 + opacity) / 2,
            over: dark ? Self.blur.dark : Self.blur.light)
    }

    private func check(_ ink: NSColor, on tint: Tint, opacity: Double, atLeast limit: Double, _ name: String) {
        for dark in [true, false] {
            let back = surface(tint, opacity: opacity, dark: dark)
            let (rgb, alpha) = resolve(ink, dark: dark)
            let found = contrast(mix(rgb, alpha, over: back), back)
            XCTAssertGreaterThanOrEqual(found, limit, "\(name) on \(tint.rawValue), \(dark ? "dark" : "light"), \(opacity)")
        }
    }

    func testEveryColorStaysReadable() {
        for tint in Tint.allCases {
            check(.labelColor, on: tint, opacity: Tint.lowestOpacity, atLeast: 3, "Text")
            check(.labelColor, on: tint, opacity: Tint.defaultOpacity, atLeast: 3.9, "Text")
            // Dates are only in the notes list, which is never thinner than this.
            check(.secondaryLabelColor, on: tint, opacity: 0.8, atLeast: 3.5, "Dates")
            for accent in Accent.allCases {
                check(accent.color, on: tint, opacity: 1, atLeast: 3, accent.rawValue)
            }
        }
    }

    func testOldColorNamesStillOpen() throws {
        XCTAssertEqual(["Pine", "Purple", "Midnight", "Graphite"].compactMap(Tint.init), [.pine, .purple, .midnight, .graphite])
        XCTAssertEqual(["Lime", "Coral", "Sky", "Honey"].compactMap(Accent.init), [.lime, .coral, .sky, .honey])
    }

    @MainActor func testGridsOfferEveryColorAndKeepTheChoice() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let store = try Store(url: url)
        let panel = Panel(Note(text: "x"), store: store, frame: CGRect(x: 0, y: 0, width: 400, height: 440))
        func on(_ menu: NSMenu) -> [String] { swatches(in: menu).filter { $0.state == .on }.map(\.title) }

        XCTAssertEqual(swatches(in: panel.colorMenu()).map(\.title), Tint.allCases.map(\.rawValue))
        XCTAssertEqual(on(panel.colorMenu()), [])
        for item in swatches(in: panel.colorMenu()) {
            panel.chooseColor(item)
            XCTAssertEqual(on(panel.colorMenu()), [item.title])
            XCTAssertTrue(panel.flush())
            XCTAssertEqual(try Store(url: url).load().first?.tint?.rawValue, item.title)
        }
        XCTAssertEqual(swatches(in: panel.accentMenu()).map(\.title), Accent.allCases.map(\.rawValue))
        for item in swatches(in: panel.accentMenu()) {
            panel.chooseAccent(item)
            XCTAssertEqual(on(panel.accentMenu()), [item.title])
            XCTAssertEqual(panel.ribbon.accent.rawValue, item.title)
            XCTAssertTrue(panel.flush())
            XCTAssertEqual(try Store(url: url).load().first?.accent.rawValue, item.title)
        }
    }
}
