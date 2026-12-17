import Foundation

struct Placement {
    let screens: [CGRect]
    let fallback: CGRect

    func fit(_ rect: CGRect) -> CGRect {
        func overlap(_ area: CGRect) -> CGFloat {
            let part = area.intersection(rect)
            return part.isNull ? 0 : part.width * part.height
        }
        let best = screens.max { overlap($0) < overlap($1) }
        let area = best.flatMap { overlap($0) > 0 ? $0 : nil } ?? fallback
        let width = min(rect.width, area.width)
        let height = min(rect.height, area.height)
        return CGRect(x: max(area.minX, min(rect.minX, area.maxX - width)),
                      y: max(area.minY, min(rect.minY, area.maxY - height)),
                      width: width, height: height)
    }

    func place(_ frame: CGRect, avoiding occupied: [CGRect]) -> CGRect {
        let base = fit(frame)
        func free(_ rect: CGRect) -> Bool {
            !occupied.contains { abs($0.minX - rect.minX) < 16 && abs($0.maxY - rect.maxY) < 16 }
        }
        if free(base) { return base }
        // At a screen edge the usual down-right offset can clamp back to the same point.
        for step in 1...max(1, occupied.count) {
            let offset = CGFloat(step) * 24
            for (x, y) in [(offset, -offset), (-offset, offset), (-offset, -offset), (offset, offset)] {
                let candidate = fit(base.offsetBy(dx: x, dy: y))
                if free(candidate) { return candidate }
            }
        }
        return base
    }
}
