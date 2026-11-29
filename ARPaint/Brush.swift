import SwiftUI

enum Brush: String, CaseIterable, Identifiable {
    case brush
    case calligraphyBrush
    case calligraphyPen
    case airbrush
    case oil
    case crayon
    case marker
    case pencil
    case watercolor
    case neon
    case ribbon
    case dots

    var id: String { rawValue }

    var name: String {
        switch self {
        case .brush: return "ブラシ"
        case .calligraphyBrush: return "カリグラフィ ブラシ"
        case .calligraphyPen: return "カリグラフィ ペン"
        case .airbrush: return "エアブラシ"
        case .oil: return "油彩ブラシ"
        case .crayon: return "クレヨン"
        case .marker: return "マーカー"
        case .pencil: return "鉛筆"
        case .watercolor: return "水彩ブラシ"
        case .neon: return "ネオン"
        case .ribbon: return "リボン"
        case .dots: return "ドット"
        }
    }
}

/// ブラシ一覧に出す見本の線
struct BrushPreview: View {
    let brush: Brush
    let color: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let p0 = CGPoint(x: 6, y: h * 0.62)
            let c1 = CGPoint(x: w * 0.35, y: -h * 0.15)
            let c2 = CGPoint(x: w * 0.62, y: h * 1.15)
            let p3 = CGPoint(x: w - 6, y: h * 0.38)
            var path = Path()
            path.move(to: p0)
            path.addCurve(to: p3, control1: c1, control2: c2)

            func point(_ t: CGFloat) -> CGPoint {
                let u = 1 - t
                let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
                return CGPoint(x: a * p0.x + b * c1.x + c * c2.x + d * p3.x,
                               y: a * p0.y + b * c1.y + c * c2.y + d * p3.y)
            }
            func rnd(_ i: Int) -> CGFloat {
                let x = sin(Double(i) * 12.9898) * 43758.5453
                return CGFloat(x - floor(x))
            }

            switch brush {
            case .brush:
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            case .calligraphyBrush, .calligraphyPen:
                let n = brush == .calligraphyPen ? 6 : 4
                for d in -n...n {
                    let o = CGFloat(d) * 0.55
                    ctx.stroke(path.offsetBy(dx: o, dy: -o), with: .color(color), lineWidth: 1.3)
                }
            case .airbrush:
                for i in 0..<220 {
                    let c = point(rnd(i))
                    let a = rnd(i + 1000) * .pi * 2
                    let r = abs(rnd(i + 2000) + rnd(i + 3000) - 1) * 9
                    let rect = CGRect(x: c.x + cos(a) * r, y: c.y + sin(a) * r, width: 1.4, height: 1.4)
                    ctx.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.75)))
                }
            case .oil:
                for k in 0..<5 {
                    ctx.stroke(path.offsetBy(dx: 0, dy: CGFloat(k - 2) * 1.6),
                               with: .color(color.opacity(0.55 + 0.15 * Double(k % 3))),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            case .crayon:
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [2, 1.2]))
                ctx.stroke(path.offsetBy(dx: 0.8, dy: 0.8), with: .color(color.opacity(0.6)),
                           style: StrokeStyle(lineWidth: 4, dash: [1, 2]))
            case .marker:
                ctx.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 9, lineCap: .butt))
            case .pencil:
                ctx.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 0.8]))
            case .watercolor:
                ctx.stroke(path, with: .color(color.opacity(0.22)), style: StrokeStyle(lineWidth: 12, lineCap: .round))
                ctx.stroke(path, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            case .neon:
                ctx.stroke(path, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                ctx.stroke(path, with: .color(Color.white.opacity(0.9)), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            case .ribbon:
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 7, lineCap: .butt))
                ctx.stroke(path.offsetBy(dx: 0, dy: -1.5), with: .color(Color.white.opacity(0.35)), lineWidth: 1.5)
            case .dots:
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [0.1, 8]))
            }
        }
    }
}
