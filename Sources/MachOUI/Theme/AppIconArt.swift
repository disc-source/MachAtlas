import SwiftUI

/// The MachAtlas icon: a folded map whose four panels take the colours of a binary's regions
/// (load commands, text, data, signature), with grid lines, a dashed route and a pin: finding your
/// way to any byte. One drawing serves the welcome window, the Dock icon of an unbundled build and
/// the exported `AppIcon.icns` (`MachAtlas --export-icon`).
public struct AppIconArt: View {
    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let tile = RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
            ZStack {
                tile.fill(LinearGradient(colors: [Color(rgb: 0x24365E), Color(rgb: 0x0F1526)],
                                         startPoint: .top, endPoint: .bottom))
                RadialGradient(colors: [Color.white.opacity(0.10), .clear], center: UnitPoint(x: 0.5, y: 0.3),
                               startRadius: 0, endRadius: side * 0.6)
                FoldedMap()
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.35), radius: side * 0.025, y: side * 0.02)
                tile.strokeBorder(Color.white.opacity(0.10), lineWidth: max(0.5, side * 0.008))
            }
            .frame(width: side, height: side)
            .clipShape(tile)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// `AppIconArt` laid out on macOS's icon grid: an 824-point tile with a soft shadow, centred on a
/// 1024-point canvas. Used for the Dock and the exported icon set.
public struct AppIconCanvas: View {
    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let s = geo.size.width / 1024
            AppIconArt()
                .frame(width: 824 * s, height: 824 * s)
                .shadow(color: .black.opacity(0.28), radius: 14 * s, y: 10 * s)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Four map panels folded like a paper map, drawn in a unit square scaled to the frame.
private struct FoldedMap: View {
    /// Panel edges across, and the top of each fold line (folds alternate up and down).
    static let xs: [CGFloat] = [0.17, 0.335, 0.5, 0.665, 0.83]
    static let tops: [CGFloat] = [0.27, 0.21, 0.27, 0.21, 0.27]
    static let height: CGFloat = 0.48
    /// Load commands, __TEXT, __DATA, code signature.
    static let colors: [UInt32] = [0xFF9F43, 0x4DA3FF, 0x34C77B, 0xFF5E8A]

    /// A point at `t` along the map (0…4, one unit per panel) and `v` down it (0…1).
    static func point(_ t: CGFloat, _ v: CGFloat) -> CGPoint {
        let i = min(3, max(0, Int(t)))
        let u = t - CGFloat(i)
        let x = xs[i] + (xs[i + 1] - xs[i]) * u
        let top = tops[i] + (tops[i + 1] - tops[i]) * u
        return CGPoint(x: x, y: top + height * v)
    }

    /// The route: a gentle wave from lower left up to the pin.
    static func route(_ t: CGFloat) -> CGPoint {
        point(t, 0.74 - 0.12 * t + 0.07 * sin(t * 2.4))
    }

    static let routeStart: CGFloat = 0.25
    static let routeEnd: CGFloat = 3.45

    var body: some View {
        Canvas { ctx, size in
            let s = size.width
            func sc(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * s, y: p.y * s) }

            for i in 0..<4 {
                let a = CGFloat(i), b = CGFloat(i) + 0.9999
                var panel = Path()
                panel.addLines([sc(Self.point(a, 0)), sc(Self.point(b, 0)), sc(Self.point(b, 1)), sc(Self.point(a, 1))])
                panel.closeSubpath()
                ctx.fill(panel, with: .color(Color(rgb: Self.colors[i])))
                // Panels facing away from the light are darker, which reads as a fold.
                if !i.isMultiple(of: 2) { ctx.fill(panel, with: .color(.black.opacity(0.22))) }
                ctx.fill(panel, with: .linearGradient(Gradient(colors: [.white.opacity(0.18), .clear]),
                                                      startPoint: sc(Self.point(a, 0)), endPoint: sc(Self.point(a, 1))))
                // Grid: three parallels and a meridian.
                var grid = Path()
                for v in [0.25, 0.5, 0.75] as [CGFloat] {
                    grid.move(to: sc(Self.point(a, v)))
                    grid.addLine(to: sc(Self.point(b, v)))
                }
                grid.move(to: sc(Self.point(a + 0.5, 0)))
                grid.addLine(to: sc(Self.point(a + 0.5, 1)))
                ctx.stroke(grid, with: .color(.white.opacity(0.28)), lineWidth: max(0.5, s * 0.006))
            }

            var route = Path()
            route.move(to: sc(Self.route(Self.routeStart)))
            for k in 1...80 {
                route.addLine(to: sc(Self.route(Self.routeStart + (Self.routeEnd - Self.routeStart) * CGFloat(k) / 80)))
            }
            ctx.stroke(route, with: .color(.white),
                       style: StrokeStyle(lineWidth: s * 0.022, lineCap: .round, lineJoin: .round,
                                          dash: [s * 0.001, s * 0.042]))

            // The pin, standing on the end of the route.
            let tip = sc(Self.route(Self.routeEnd))
            let r = s * 0.075
            let head = CGPoint(x: tip.x, y: tip.y - r * 2.1)
            var pin = Path()
            pin.addArc(center: head, radius: r, startAngle: .degrees(150), endAngle: .degrees(30), clockwise: false)
            pin.addLine(to: tip)
            pin.closeSubpath()
            var lifted = ctx
            lifted.addFilter(.shadow(color: .black.opacity(0.35), radius: s * 0.012, y: s * 0.008))
            lifted.fill(pin, with: .color(.white))
            ctx.fill(Path(ellipseIn: CGRect(x: head.x - r * 0.42, y: head.y - r * 0.42, width: r * 0.84, height: r * 0.84)),
                     with: .color(Color(rgb: 0xFF5E8A)))
        }
    }
}

extension Color {
    /// A fixed sRGB colour from `0xRRGGBB` (the icon does not change with appearance).
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
                  blue: Double(rgb & 0xFF) / 255)
    }
}
