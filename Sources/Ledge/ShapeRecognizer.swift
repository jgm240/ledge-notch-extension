import Foundation
import CoreGraphics

/// Turns a stroke, drawn by swiping, into one of the shapes. Points are in a y-down coordinate system.
enum Recognized: Equatable {
    case pill
    case triangle(up: Bool)
    case square
    /// Anything else: the simplified outline, as x, y pairs in the unit square.
    case drawn(points: [Double])
}

enum ShapeRecognizer {
    struct Result { var shape: Recognized; var size: CGSize }

    static func recognize(_ stroke: [CGPoint]) -> Result? {
        guard stroke.count >= 8 else { return nil }
        let minX = stroke.map(\.x).min()!, maxX = stroke.map(\.x).max()!
        let minY = stroke.map(\.y).min()!, maxY = stroke.map(\.y).max()!
        let width = maxX - minX, height = maxY - minY
        guard width >= 60, height >= 40 else { return nil }
        let diagonal = hypot(width, height)

        // The stroke has to come back close to where it started.
        guard distance(stroke.first!, stroke.last!) <= 0.45 * diagonal else { return nil }

        var closed = stroke
        closed.append(stroke[0])
        let simplified = merge(simplify(closed, tolerance: 0.07 * diagonal).dropLast(), within: 0.12 * diagonal)
        let size = CGSize(width: width, height: height)

        switch simplified.count {
        case ..<3:
            return nil
        case 3:
            // The two corners joined by the flattest edge form the base; the third is the apex.
            var apexUp = false
            var flattest = CGFloat.infinity
            for i in 0..<3 {
                let a: CGPoint = simplified[i], b: CGPoint = simplified[(i + 1) % 3], apex: CGPoint = simplified[(i + 2) % 3]
                let flatness: CGFloat = slope(a, b)
                if flatness < flattest {
                    flattest = flatness
                    apexUp = apex.y < (a.y + b.y) / 2
                }
            }
            return Result(shape: .triangle(up: apexUp), size: size)
        case 4 where looksRectangular(simplified):
            return Result(shape: .square, size: size)
        default:
            if looksElliptical(stroke, in: CGRect(x: minX, y: minY, width: width, height: height)) {
                return Result(shape: .pill, size: size)
            }
            var points: [Double] = []
            for corner in simplified.prefix(14) {
                points.append(Double((corner.x - minX) / width))
                points.append(Double((corner.y - minY) / height))
            }
            return Result(shape: .drawn(points: points), size: size)
        }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    /// How flat an edge is: 0 is horizontal.
    private static func slope(_ a: CGPoint, _ b: CGPoint) -> CGFloat { abs(a.y - b.y) / max(distance(a, b), 0.001) }

    /// Ramer–Douglas–Peucker: keeps only the points that matter to the outline.
    private static func simplify(_ points: [CGPoint], tolerance: CGFloat) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var farthest = (index: 0, distance: CGFloat(0))
        for i in 1..<(points.count - 1) {
            let d = distanceToLine(points[i], first, last)
            if d > farthest.distance { farthest = (i, d) }
        }
        guard farthest.distance > tolerance else { return [first, last] }
        let left = simplify(Array(points[...farthest.index]), tolerance: tolerance)
        let right = simplify(Array(points[farthest.index...]), tolerance: tolerance)
        return left.dropLast() + right
    }

    private static func distanceToLine(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let length = distance(a, b)
        guard length > 0.001 else { return distance(p, a) }
        return abs((b.x - a.x) * (a.y - p.y) - (a.x - p.x) * (b.y - a.y)) / length
    }

    /// Joins corners that ended up almost on top of each other, including across the start of the loop.
    private static func merge(_ points: ArraySlice<CGPoint>, within gap: CGFloat) -> [CGPoint] {
        var result: [CGPoint] = []
        for p in points where result.last.map({ distance($0, p) > gap }) ?? true { result.append(p) }
        while result.count > 1, distance(result[0], result[result.count - 1]) <= gap { result.removeLast() }
        return result
    }

    private static func looksRectangular(_ p: [CGPoint]) -> Bool {
        (0..<4).allSatisfy { i in
            let a = p[(i + 3) % 4], b = p[i], c = p[(i + 1) % 4]
            let u = CGPoint(x: a.x - b.x, y: a.y - b.y), v = CGPoint(x: c.x - b.x, y: c.y - b.y)
            let cosine = (u.x * v.x + u.y * v.y) / max(hypot(u.x, u.y) * hypot(v.x, v.y), 0.001)
            return abs(cosine) < 0.42       // within about 25 degrees of a right angle
        }
    }

    /// Whether the stroke follows the ellipse that fills its bounding box, as a circle or an oval would.
    private static func looksElliptical(_ stroke: [CGPoint], in box: CGRect) -> Bool {
        let rx = box.width / 2, ry = box.height / 2
        var near = 0
        for p in stroke {
            let dx = (p.x - box.midX) / rx, dy = (p.y - box.midY) / ry
            let r = dx * dx + dy * dy       // 1 on the ellipse itself
            if r > 0.72 && r < 1.3 { near += 1 }
        }
        return Double(near) / Double(stroke.count) >= 0.9
    }
}
