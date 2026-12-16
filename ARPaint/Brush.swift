import SwiftUI
import simd

enum Brush: String, CaseIterable, Identifiable {
    case brush
    case metallic
    case sumi
    case calligraphyBrush
    case airbrush
    case marker
    case pencil
    case crayon
    case watercolor
    case neon
    case ribbon
    case dots
    case dotsMetal
    case dotsHeart
    case dotsStar
    case voxelSimple
    case voxel
    case voxelMetal
    // デコレーションリボン（柄つきのリボン）
    case decoCheck
    case decoStripe
    case decoPaisley
    case decoCamo
    case decoLace
    case decoRaimon
    case decoBubble
    case decoZebra
    case decoTiger
    case decoLeopard
    case decoGiraffe
    case decoCow
    case decoSnake
    case decoPawCat
    case decoPawDog

    var id: String { rawValue }

    /// ふつうのブラシ（ブラシの一覧に出すもの）
    static var standard: [Brush] { allCases.filter { !$0.isDeco } }
    /// デコレーションリボン
    static var decoRibbons: [Brush] { allCases.filter { $0.isDeco } }

    var isDeco: Bool { decoPattern != nil }

    /// デコレーションリボンの柄
    var decoPattern: DecoPattern? {
        guard rawValue.hasPrefix("deco") else { return nil }
        let key = rawValue.dropFirst(4)
        return DecoPattern(rawValue: key.prefix(1).lowercased() + key.dropFirst())
    }

    var isVoxel: Bool { self == .voxelSimple || self == .voxel || self == .voxelMetal }

    var name: String {
        switch self {
        case .brush: return tr("ブラシ", "Brush")
        case .metallic: return tr("メタリック", "Metallic")
        case .sumi: return tr("毛筆", "Ink brush")
        case .calligraphyBrush: return tr("カリグラフィ ブラシ", "Calligraphy brush")
        case .airbrush: return tr("エアブラシ", "Airbrush")
        case .marker: return tr("マーカー", "Marker")
        case .pencil: return tr("鉛筆", "Pencil")
        case .crayon: return tr("クレヨン", "Crayon")
        case .watercolor: return tr("水彩ブラシ", "Watercolor")
        case .neon: return tr("ネオン", "Neon")
        case .ribbon: return tr("リボン", "Ribbon")
        case .dots: return tr("ドット（シンプル）", "Dots (simple)")
        case .dotsMetal: return tr("ドット（メタリック）", "Dots (metallic)")
        case .dotsHeart: return tr("ドット（ハート）", "Dots (heart)")
        case .dotsStar: return tr("ドット（スター）", "Dots (star)")
        case .voxelSimple: return tr("ブロック（シンプル）", "Blocks (simple)")
        case .voxel: return tr("ブロック（ランダム）", "Blocks (random)")
        case .voxelMetal: return tr("ブロック（メタリック）", "Blocks (metallic)")
        case .decoCheck, .decoStripe, .decoPaisley, .decoCamo, .decoLace, .decoRaimon, .decoBubble, .decoZebra, .decoTiger, .decoLeopard, .decoGiraffe, .decoCow, .decoSnake, .decoPawCat, .decoPawDog:
            return decoPattern?.name ?? ""
        }
    }
}

/// ブラシ一覧に出す見本の線
struct BrushPreview: View {
    let brush: Brush
    let color: Color
    /// レインボー・マーブルの色（デコレーションリボンは柄を残したまま色を重ねる）
    var multi: [Color]? = nil
    /// デコレーションの形（リボン・メタリック・ブロック）
    var base: DecoBase = .ribbon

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
            case .sumi:
                // 太く入って細く抜け、終わりがかすれる
                let steps = 70
                for i in 0...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    guard t < 0.72 else { break }
                    let c = point(t)
                    let w = 6.5 * min(1, sqrt(t / 0.06)) * (1 - 0.55 * t)
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - w, width: w * 2, height: w * 2)),
                             with: .color(color))
                }
                for k in 0..<5 {
                    let off = CGFloat(k - 2) * 1.3
                    let endT = 0.82 + 0.035 * CGFloat((k * 7) % 5)
                    var tail = Path()
                    tail.move(to: point(0.62))
                    for i in 1...20 {
                        let t = 0.62 + (endT - 0.62) * CGFloat(i) / 20
                        let c = point(t)
                        tail.addLine(to: CGPoint(x: c.x, y: c.y + off))
                    }
                    ctx.stroke(tail, with: .color(color),
                               style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: k % 2 == 0 ? [] : [6, 2]))
                }
            case .metallic:
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                ctx.stroke(path.offsetBy(dx: 0, dy: 1.6), with: .color(Color.black.opacity(0.35)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                ctx.stroke(path.offsetBy(dx: 0, dy: -1.4), with: .color(Color.white.opacity(0.85)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
            case .calligraphyBrush:
                for d in -4...4 {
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
            case .marker:
                ctx.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 9, lineCap: .butt))
            case .pencil:
                ctx.stroke(path, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, dash: [4, 0.8]))
            case .crayon:
                // ざらざらした平らなクレヨン：点をたくさん散らして、すき間と荒いふちを出す
                for i in 0..<420 {
                    let t = rnd(i)
                    let c = point(t)
                    let off = (rnd(i + 500) - 0.5) * 9
                    let size = 1.2 + rnd(i + 900) * 1.6
                    let edge = 1 - abs(off) / 4.5
                    let rect = CGRect(x: c.x + (rnd(i + 1300) - 0.5) * 2, y: c.y + off, width: size, height: size)
                    ctx.fill(Path(rect), with: .color(color.opacity(0.35 + 0.6 * Double(edge))))
                }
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
            case .dotsMetal:
                // 金属の玉：色の玉に、光の当たった白い点を重ねる
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 7, lineCap: .round, dash: [0.1, 9]))
                ctx.stroke(path.offsetBy(dx: -1.2, dy: -1.4), with: .color(Color.white.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [0.1, 9]))
            case .dotsHeart, .dotsStar:
                // 金属のハート・星を間をあけて並べる（白い光を重ねる）
                let outline = brush == .dotsHeart ? DotShapes.heart : DotShapes.star
                for k in 0..<6 {
                    let c = point(0.06 + CGFloat(k) * 0.176)
                    let s: CGFloat = 5.2
                    var p = Path()
                    for (j, q) in outline.enumerated() {
                        let pt = CGPoint(x: c.x + CGFloat(q.x) * s, y: c.y - CGFloat(q.y) * s)
                        if j == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                    }
                    p.closeSubpath()
                    ctx.fill(p, with: .color(color))
                    ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.6, y: c.y - 2.8, width: 2.2, height: 2.2)),
                             with: .color(.white.opacity(0.85)))
                }
            case .decoCheck, .decoStripe, .decoPaisley, .decoCamo, .decoLace, .decoRaimon, .decoBubble, .decoZebra, .decoTiger, .decoLeopard, .decoGiraffe, .decoCow, .decoSnake, .decoPawCat, .decoPawDog:
                // 柄の帯（模様を並べて貼る）
                if let pat = brush.decoPattern {
                    // 形に柄を塗る（レインボー・マーブルは白で塗った柄に色を掛け、白のままの部分は白に戻す）
                    func paintShape(_ shape: Path) {
                        if let multi {
                            ctx.fill(shape, with: .tiledImage(Image(uiImage: pat.previewImage(.white, rainbow: true, block: base == .block)), scale: 0.18))
                            var g = ctx
                            g.blendMode = .multiply
                            g.fill(shape, with: .linearGradient(Gradient(colors: multi), startPoint: CGPoint(x: 0, y: h / 2), endPoint: CGPoint(x: w, y: h / 2)))
                            if let mask = pat.whiteMask(block: base == .block) {
                                var s = ctx
                                s.blendMode = .screen
                                s.fill(shape, with: .tiledImage(Image(uiImage: mask), scale: 0.045))
                            }
                        } else {
                            ctx.fill(shape, with: .tiledImage(Image(uiImage: pat.previewImage(UIColor(color), block: base == .block)), scale: 0.18))
                        }
                    }
                    switch base {
                    case .ribbon:
                        paintShape(path.strokedPath(StrokeStyle(lineWidth: 11, lineCap: .butt, lineJoin: .round)))
                    case .metallic:
                        // 丸い筒：柄の上に上側の光と下側の影を重ねる
                        let tube = path.strokedPath(StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
                        paintShape(tube)
                        var g = ctx
                        g.clip(to: tube)
                        g.stroke(path.offsetBy(dx: 0, dy: 4), with: .color(.black.opacity(0.35)),
                                 style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        g.stroke(path.offsetBy(dx: 0, dy: -2.5), with: .color(.white.opacity(0.75)),
                                 style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    case .block:
                        // 曲線をマス目にそろえて四角を並べ、1つずつ柄を貼る
                        let cell: CGFloat = 8
                        var seen = Set<[Int]>()
                        for i in 0...80 {
                            let c = point(CGFloat(i) / 80)
                            let key = [Int((c.x / cell).rounded(.down)), Int((c.y / cell).rounded(.down))]
                            guard seen.insert(key).inserted else { continue }
                            let rect = CGRect(x: CGFloat(key[0]) * cell, y: CGFloat(key[1]) * cell, width: cell, height: cell)
                            paintShape(Path(rect.insetBy(dx: 0.3, dy: 0.3)))
                            ctx.stroke(Path(rect.insetBy(dx: 0.3, dy: 0.3)), with: .color(.black.opacity(0.35)), lineWidth: 0.6)
                        }
                    }
                }
            case .voxelSimple, .voxel, .voxelMetal:
                // 曲線をマス目にそろえて四角を並べる
                let cell: CGFloat = 6
                var seen = Set<[Int]>()
                for i in 0...80 {
                    let c = point(CGFloat(i) / 80)
                    let key = [Int((c.x / cell).rounded(.down)), Int((c.y / cell).rounded(.down))]
                    guard seen.insert(key).inserted else { continue }
                    let rect = CGRect(x: CGFloat(key[0]) * cell, y: CGFloat(key[1]) * cell, width: cell, height: cell)
                    let shade = brush == .voxel ? 0.75 + 0.25 * Double(rnd(key[0] &* 31 &+ key[1])) : 1
                    ctx.fill(Path(rect), with: .color(color.opacity(shade)))
                    if brush == .voxelMetal {
                        let hl = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: cell * 0.45, height: cell * 0.3)
                        ctx.fill(Path(hl), with: .color(Color.white.opacity(0.8)))
                    }
                    ctx.stroke(Path(rect), with: .color(Color.black.opacity(0.35)), lineWidth: 0.8)
                }
            }
        }
    }
}


/// ハート・星のドットの形（中心が原点、大きさはおよそ半径 1）
enum DotShapes {
    static let heart: [SIMD2<Float>] = {
        var p: [SIMD2<Float>] = []
        for i in 0..<48 {
            let t = Float(i) / 48 * 2 * .pi
            let x = 16 * pow(sin(t), 3)
            let y = 13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t)
            p.append(SIMD2(x, y))
        }
        // 中心をそろえて、いちばん遠い点が 1 になるように
        let lo = p.reduce(SIMD2<Float>(repeating: .infinity)) { simd_min($0, $1) }
        let hi = p.reduce(SIMD2<Float>(repeating: -.infinity)) { simd_max($0, $1) }
        let mid = (lo + hi) / 2
        let s = max(hi.x - lo.x, hi.y - lo.y) / 2
        let q = p.map { ($0 - mid) / s }
        return ccw(q)
    }()
    /// 輪郭を反時計回りにそろえる（面の表裏をそろえるため）
    static func ccw(_ p: [SIMD2<Float>]) -> [SIMD2<Float>] {
        var area: Float = 0
        for i in 0..<p.count { let a = p[i], b = p[(i + 1) % p.count]; area += a.x * b.y - b.x * a.y }
        return area < 0 ? p.reversed() : p
    }
    static let star: [SIMD2<Float>] = (0..<10).map { i in
        let a = Float.pi / 2 + Float(i) * .pi / 5
        let r: Float = i % 2 == 0 ? 1 : 0.46
        return SIMD2(cos(a) * r, sin(a) * r)
    }
}
