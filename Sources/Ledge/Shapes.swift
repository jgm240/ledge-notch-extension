import SwiftUI

/// The shape of the open panel. `notch` is the original; the others crop it, and the content adapts to fit.
enum ShapeKind: String, CaseIterable {
    case notch, pill, triangle, square, drawn

    var title: String { rawValue.capitalized }
    static var current: ShapeKind { ShapeKind(rawValue: UserDefaults.standard.string(forKey: SettingsKey.shape) ?? "") ?? .notch }
}

/// Where the content goes inside a shape: the largest rectangle that fits, and how to lay the content out in it.
struct Placement {
    var rect: CGRect
    /// The size the content is laid out at, before it is scaled to fill `rect`.
    var layout: CGSize
    var scale: CGFloat
}

/// A shape's size and settings. The frame hangs from the top centre of the screen, so only its size matters.
struct Crop: Codable, Equatable {
    var width: Double
    var height: Double
    var up = false              // the triangle points up instead of down
    var rounding = 10.0         // softens the corners of the square, the triangle and a drawn shape
    var points: [Double] = []   // a drawn shape's outline, as x, y pairs in the unit square

    static let widthRange = 240.0...1400.0, heightRange = 80.0...560.0
    /// Rows of the layout never get smaller or larger than this before the whole content is scaled instead.
    static let smallest = CGSize(width: 540, height: 176), largest = CGSize(width: 780, height: 268)

    /// A starting size with room for the content; the triangle needs the most.
    static func standard(_ kind: ShapeKind, content: CGSize) -> Crop {
        let factor: (CGFloat, CGFloat) = switch kind {
        case .pill, .drawn: (1.1, 1.15)
        case .triangle: (1.35, 1.65)
        case .notch, .square: (1, 1)
        }
        return Crop(width: (content.width * factor.0).rounded(), height: (content.height * factor.1).rounded())
    }
    var size: CGSize { CGSize(width: width, height: height) }

    /// A chamfered rectangle, the start of a drawn shape.
    static let defaultPoints: [Double] = [0.04, 0, 0.96, 0, 1, 0.8, 0.9, 1, 0.1, 1, 0, 0.8]

    var outline: [CGPoint] {
        let raw = points.count >= 6 ? points : Crop.defaultPoints
        return stride(from: 0, to: raw.count - 1, by: 2).map { CGPoint(x: raw[$0], y: raw[$0 + 1]) }
    }

    func path(_ kind: ShapeKind, in rect: CGRect) -> Path {
        switch kind {
        case .notch, .square:
            RoundedRectangle(cornerRadius: min(kind == .square ? rounding : 0, min(rect.width, rect.height) / 2),
                             style: .circular).path(in: rect)
        case .pill:
            RoundedRectangle(cornerRadius: min(rect.width, rect.height) / 2, style: .circular).path(in: rect)
        case .triangle:
            PolygonShape(points: up ? [CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]
                                    : [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0.5, y: 1)],
                         rounding: rounding).path(in: rect)
        case .drawn:
            PolygonShape(points: outline, rounding: rounding).path(in: rect)
        }
    }

    private static var cache: [String: Placement] = [:]

    /// The largest rectangle inside the shape, found by search, since the shapes have no common formula.
    /// Results are kept, because this runs whenever the panel is drawn.
    func place(_ kind: ShapeKind, minTop: Double = 0) -> Placement {
        let key = "\(kind.rawValue)|\(Int(minTop))|\(Int(width))|\(Int(height))|\(up)|\(Int(rounding))|\(points.map { Int($0 * 100) })"
        if let hit = Crop.cache[key] { return hit }

        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let outline = path(kind, in: frame)
        func fits(_ r: CGRect) -> Bool {
            guard r.maxX <= width, r.minX >= 0, r.maxY <= height else { return false }
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY),
                    CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
                .allSatisfy { outline.contains($0) }
        }

        var best = CGRect(x: width / 2 - 60, y: height / 2 - 20, width: 120, height: 40), bestArea = 0.0
        for top in stride(from: minTop, through: max(height * 0.75, minTop), by: max(height / 28, 4)) {
            for aspect in stride(from: 2.0, through: 4.6, by: 0.2) {
                func rect(_ h: Double) -> CGRect { CGRect(x: width / 2 - aspect * h / 2, y: top, width: aspect * h, height: h) }
                var low = 30.0, high = height - top
                guard fits(rect(low)) else { continue }
                for _ in 0..<10 {
                    let mid = (low + high) / 2
                    if fits(rect(mid)) { low = mid } else { high = mid }
                }
                if aspect * low * low > bestArea { bestArea = aspect * low * low; best = rect(low) }
            }
        }
        // Breathing room, so content doesn't touch the outline.
        let inset = min(10.0, best.width / 20)
        let rect = best.insetBy(dx: inset, dy: inset * 0.7)
        let layout = CGSize(width: min(max(rect.width, Crop.smallest.width), Crop.largest.width),
                            height: min(max(rect.height, Crop.smallest.height), Crop.largest.height))
        let result = Placement(rect: rect, layout: layout, scale: min(rect.width / layout.width, rect.height / layout.height))
        if Crop.cache.count > 80 { Crop.cache.removeAll() }
        Crop.cache[key] = result
        return result
    }
}

/// Shapes are kept per tool, in one JSON value so that the panel redraws when any of them changes.
enum CropStore {
    static func decode(_ json: String) -> [String: Crop] {
        json.data(using: .utf8).flatMap { try? JSONDecoder().decode([String: Crop].self, from: $0) } ?? [:]
    }

    static func encode(_ crops: [String: Crop]) -> String {
        (try? JSONEncoder().encode(crops)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    static func crop(_ kind: ShapeKind, content: CGSize, json: String) -> Crop {
        decode(json)[kind.rawValue] ?? .standard(kind, content: content)
    }

    static var current: String { UserDefaults.standard.string(forKey: SettingsKey.crops) ?? "" }
}

/// The outline of the open panel, drawn in a view the size of the whole panel.
struct CropShape: Shape {
    let kind: ShapeKind
    let crop: Crop

    func path(in rect: CGRect) -> Path { crop.path(kind, in: rect) }
}

/// A polygon with softened corners. Points are in the unit square.
struct PolygonShape: Shape {
    var points: [CGPoint]
    var rounding: CGFloat

    func path(in rect: CGRect) -> Path {
        let corners = points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
        guard corners.count > 2 else { return Path() }
        func toward(_ from: CGPoint, _ to: CGPoint, _ distance: CGFloat) -> CGPoint {
            let length = max(hypot(to.x - from.x, to.y - from.y), 0.001)
            return CGPoint(x: from.x + (to.x - from.x) / length * distance, y: from.y + (to.y - from.y) / length * distance)
        }
        var path = Path()
        for (i, corner) in corners.enumerated() {
            let previous = corners[(i + corners.count - 1) % corners.count], next = corners[(i + 1) % corners.count]
            let d = min(rounding, hypot(previous.x - corner.x, previous.y - corner.y) / 2,
                        hypot(next.x - corner.x, next.y - corner.y) / 2)
            let start = toward(corner, previous, d), end = toward(corner, next, d)
            if i == 0 { path.move(to: start) } else { path.addLine(to: start) }
            path.addQuadCurve(to: end, control: corner)
        }
        path.closeSubpath()
        return path
    }
}

extension NotchModel {
    var shapeKind: ShapeKind { ShapeKind.current }
    var crop: Crop { CropStore.crop(shapeKind, content: openSize, json: CropStore.current) }
    /// The size of the whole open panel.
    var panelSize: CGSize { shapeKind == .notch ? openSize : crop.size }
}

/// Drag the frame's edges and corners to size the shape. The panel's content is laid out inside it automatically.
struct CropEditor: View {
    let kind: ShapeKind
    @AppStorage(SettingsKey.crops) private var json = ""
    @AppStorage(SettingsKey.detached) private var detached = false
    var onEditing: (Bool) -> Void = { _ in }
    var swipe: () -> Void = {}

    @State private var grab: Handle?
    private let scale: CGFloat = 0.27
    /// The part of the plane shown: the frame hangs from the top edge, centred on x = 0.
    private let region = CGRect(x: -700, y: -24, width: 1400, height: 600)

    private enum Handle { case left, right, bottom, bottomLeft, bottomRight }

    private var content: CGSize { CGSize(width: 640, height: detached ? 218 : 208) }
    private var crop: Crop { CropStore.crop(kind, content: content, json: json) }
    private var size: CGSize { CGSize(width: region.width * scale, height: region.height * scale) }

    private func point(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - region.minX) * scale, y: (p.y - region.minY) * scale) }
    private func plane(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / scale + region.minX, y: p.y / scale + region.minY) }

    private var editorFrame: CGRect {
        let c = crop, a = point(CGPoint(x: -c.width / 2, y: 0)), b = point(CGPoint(x: c.width / 2, y: c.height))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    var body: some View {
        let f = editorFrame
        let outline = crop.path(kind, in: f)
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Color(white: 0.2)
                Rectangle().fill(.white.opacity(0.25)).frame(height: 1).offset(y: point(.zero).y)     // the screen's top edge
                outline.fill(.black)
                mock(in: f)
                    .clipShape(outline)
                outline.stroke(Color.accentColor, lineWidth: 1.5)
                ForEach(Array(handles(f).enumerated()), id: \.offset) { _, h in
                    Circle().fill(.white).frame(width: 9, height: 9).position(h.point)
                }
            }
            .frame(width: size.width, height: size.height)
            .environment(\.colorScheme, .dark)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag($0) }
                .onEnded { _ in grab = nil; onEditing(false) })
            HStack {
                Button("Reset size") { save(Crop.standard(kind, content: content).with(up: crop.up, rounding: crop.rounding, points: crop.points)) }
                if kind == .triangle {
                    Toggle("Point up", isOn: Binding(get: { crop.up }, set: { up in var c = crop; c.up = up; save(c) }))
                }
                Spacer()
                Button("Swipe a shape…", action: swipe)
            }
            if kind != .pill {
                Slider(value: Binding(get: { crop.rounding }, set: { value in var c = crop; c.rounding = value; save(c) }),
                       in: 0...40) { Text("Corners \(Int(crop.rounding))") }
            }
            Text("Drag the edges or corners to resize. The content reflows and scales to fill the largest area that fits.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// A stand-in for the panel, stretched over the area the content will really get.
    private func mock(in frame: CGRect) -> some View {
        let p = crop.place(kind)
        let origin = CGPoint(x: frame.minX + p.rect.minX * scale, y: frame.minY + p.rect.minY * scale)
        let sx = p.rect.width * scale / 640, sy = p.rect.height * scale / 208
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ o: Double) -> some View {
            RoundedRectangle(cornerRadius: r * min(sx, sy)).fill(.white.opacity(o))
                .frame(width: w * sx, height: h * sy)
                .position(x: origin.x + (x + w / 2) * sx, y: origin.y + (y + h / 2) * sy)
        }
        return ZStack {
            box(0, 0, 640, 208, 24, 0.07)
            box(32, 5, 190, 22, 11, 0.2)
            box(418, 5, 190, 22, 11, 0.2)
            box(32, 62, 112, 112, 22, 0.4)
            box(164, 72, 220, 18, 6, 0.4)
            box(164, 100, 220, 10, 4, 0.25)
            box(164, 140, 220, 30, 15, 0.35)
            box(412, 50, 196, 142, 18, 0.2)
        }
        .frame(width: size.width, height: size.height)
    }

    private func handles(_ f: CGRect) -> [(handle: Handle, point: CGPoint)] {
        [(.left, CGPoint(x: f.minX, y: f.midY)), (.right, CGPoint(x: f.maxX, y: f.midY)), (.bottom, CGPoint(x: f.midX, y: f.maxY)),
         (.bottomLeft, CGPoint(x: f.minX, y: f.maxY)), (.bottomRight, CGPoint(x: f.maxX, y: f.maxY))]
    }

    private func drag(_ value: DragGesture.Value) {
        if grab == nil {
            let nearest = handles(editorFrame).map { ($0.handle, hypot($0.point.x - value.startLocation.x, $0.point.y - value.startLocation.y)) }
                .filter { $0.1 < 16 }.min { $0.1 < $1.1 }
            guard let nearest else { return }
            grab = nearest.0
            onEditing(true)
        }
        var c = crop
        let here = plane(value.location)
        switch grab {
        case .left, .right: c.width = 2 * abs(here.x)
        case .bottom: c.height = here.y
        case .bottomLeft, .bottomRight: c.width = 2 * abs(here.x); c.height = here.y
        case nil: return
        }
        c.width = min(max(c.width, Crop.widthRange.lowerBound), Crop.widthRange.upperBound)
        c.height = min(max(c.height, Crop.heightRange.lowerBound), Crop.heightRange.upperBound)
        save(c)
    }

    private func save(_ new: Crop) {
        var all = CropStore.decode(json)
        all[kind.rawValue] = new
        json = CropStore.encode(all)
    }
}

private extension Crop {
    func with(up: Bool, rounding: Double, points: [Double]) -> Crop {
        var c = self
        c.up = up; c.rounding = rounding; c.points = points
        return c
    }
}
