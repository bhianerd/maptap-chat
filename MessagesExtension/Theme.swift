import SwiftUI

/// MapTap Chat's own look: a night-time nautical chart with a red pin. (Not MapTap's branding.)
enum Theme {
    static let night = Color(red: 0.06, green: 0.13, blue: 0.20)
    static let deep = Color(red: 0.03, green: 0.07, blue: 0.12)
    static let chart = Color(red: 0.96, green: 0.92, blue: 0.84)   // parchment
    static let ink = Color(red: 0.11, green: 0.17, blue: 0.24)
    static let pin = Color(red: 0.89, green: 0.34, blue: 0.24)
    static let sea = Color(red: 0.24, green: 0.71, blue: 0.67)
    static let gold = Color(red: 0.95, green: 0.72, blue: 0.22)
}

struct PinButtonStyle: ButtonStyle {
    var fill: Color
    var text: Color = .white
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.bold))
            .foregroundStyle(text)
            .padding(.vertical, 10)
            .padding(.horizontal, 14)
            .background(fill, in: Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Faint latitude/longitude lines, drawn behind the drawer and the bubble.
struct Graticule: View {
    var color: Color
    var body: some View {
        Canvas { ctx, size in
            var path = Path()
            let step: CGFloat = max(size.width, size.height) / 8
            var x: CGFloat = step / 2
            while x < size.width { path.move(to: .init(x: x, y: 0)); path.addLine(to: .init(x: x, y: size.height)); x += step }
            var y: CGFloat = step / 2
            while y < size.height { path.move(to: .init(x: 0, y: y)); path.addLine(to: .init(x: size.width, y: y)); y += step }
            ctx.stroke(path, with: .color(color), lineWidth: 1)
        }
    }
}
