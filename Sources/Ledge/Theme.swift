import SwiftUI
import AppKit

enum Theme {
    static let pink = Color(red: 1.00, green: 0.42, blue: 0.78)
    static let cyan = Color(red: 0.31, green: 0.89, blue: 1.00)
    static let violet = Color(red: 0.58, green: 0.47, blue: 1.00)
    static let card = Color.white.opacity(0.07)
    static let stroke = Color.white.opacity(0.08)
    static let secondary = Color.white.opacity(0.55)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    /// A lively colour taken from album art: saturated pixels count for more, and the result is kept bright.
    static func accent(of image: NSImage) -> NSColor? {
        let side = 16
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let data = context.data?.bindMemory(to: UInt8.self, capacity: side * side * 4) else { return nil }
        var sum = (r: 0.0, g: 0.0, b: 0.0, weight: 0.0)
        for i in 0..<(side * side) {
            let r = Double(data[i * 4]) / 255, g = Double(data[i * 4 + 1]) / 255, b = Double(data[i * 4 + 2]) / 255
            let high = max(r, g, b), low = min(r, g, b)
            let weight = 0.02 + (high > 0 ? (high - low) / high : 0) * high
            sum = (sum.r + r * weight, sum.g + g * weight, sum.b + b * weight, sum.weight + weight)
        }
        let average = NSColor(srgbRed: sum.r / sum.weight, green: sum.g / sum.weight, blue: sum.b / sum.weight, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        // A grey cover should stay grey rather than turn into an arbitrary hue.
        let boosted = saturation < 0.12 ? saturation : min(max(saturation, 0.6), 0.85)
        return NSColor(hue: hue, saturation: boosted, brightness: max(brightness, 0.92), alpha: 1)
    }
}

/// The user's "Corner radius" setting: the panel's own radius, with inner shapes scaled to match.
enum Corner {
    static let standard = 32.0
    static let range = 8.0...100.0
    static let closedStandard = 10.0
    static let closedRange = 0.0...32.0
    /// Inner shapes stop growing here, or large settings would turn cards into blobs.
    static let largestInnerScale = 1.4
}

private struct CornerScaleKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }

extension EnvironmentValues {
    var cornerScale: CGFloat {
        get { self[CornerScaleKey.self] }
        set { self[CornerScaleKey.self] = newValue }
    }
}

/// A rounded rectangle whose radius follows the setting. `radius` is its size at the standard setting.
struct Rounded: View, InsettableShape {
    let radius: CGFloat
    var scale: CGFloat
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: max(radius * scale - inset, 0), style: .continuous)
            .path(in: rect.insetBy(dx: inset, dy: inset))
    }
    func inset(by amount: CGFloat) -> Rounded { Rounded(radius: radius, scale: scale, inset: inset + amount) }
}

/// A round button that lights up under the pointer and dips when pressed.
struct GlowButtonStyle: ButtonStyle {
    var size: CGFloat = 30
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, size: size, filled: filled)
    }

    private struct Face: View {
        let configuration: Configuration
        let size: CGFloat
        let filled: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(filled ? Color.black : .white)
                .frame(width: size, height: size)
                .background(Circle().fill(filled ? Color.white : .white.opacity(hovering ? 0.14 : 0)))
                .contentShape(Circle())
                .scaleEffect(configuration.isPressed ? 0.88 : hovering && filled ? 1.07 : 1)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
                .animation(.easeOut(duration: 0.15), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// Text pill used for secondary actions.
struct ChipButtonStyle: ButtonStyle {
    var tint = Color.white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.font(11, .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(Capsule().fill(tint.opacity(configuration.isPressed ? 0.26 : 0.14)))
            .contentShape(Capsule())
    }
}

/// Soft colour rising from the bottom of the panel. The top stays pure black so it merges with the notch.
struct Ambient: View {
    let primary: Color
    let secondary: Color

    var body: some View {
        ZStack {
            RadialGradient(colors: [primary.opacity(0.34), .clear], center: .init(x: 0.12, y: 0.95),
                           startRadius: 0, endRadius: 320)
            RadialGradient(colors: [secondary.opacity(0.22), .clear], center: .init(x: 0.95, y: 1.1),
                           startRadius: 0, endRadius: 300)
        }
        .mask(LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .init(x: 0.5, y: 0.55)))
        .allowsHitTesting(false)
    }
}
