import SceneKit
import UIKit
import simd

typealias V3 = SIMD3<Float>

// MARK: - Helpers

extension SIMD3 where Scalar == Float {
    var scn: SCNVector3 { SCNVector3(x, y, z) }
}

@inline(__always) func v3(_ v: SCNVector3) -> V3 { V3(Float(v.x), Float(v.y), Float(v.z)) }

@inline(__always) func safeNormalize(_ v: V3, _ fallback: V3) -> V3 {
    let l = simd_length(v)
    return l > 1e-6 ? v / l : fallback
}

@inline(__always) func perpendicular(to v: V3) -> V3 {
    let axis: V3 = abs(v.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
    return simd_normalize(simd_cross(v, axis))
}

/// 決まった値を返す疑似乱数（0...1）
@inline(__always) func hash01(_ a: Int, _ b: Int) -> Float {
    var h = (UInt64(bitPattern: Int64(a)) &* 0x9E37_79B9_7F4A_7C15) ^ (UInt64(bitPattern: Int64(b)) &* 0xC2B2_AE3D_27D4_EB4F)
    h ^= h >> 29
    h = h &* 0xBF58_476D_1CE4_E5B9
    h ^= h >> 32
    return Float(h & 0xFFFFFF) / Float(0xFFFFFF)
}

/// なめらかなノイズ（0...1）
func valueNoise(_ x: Float, _ seed: Int) -> Float {
    let fl = floor(x)
    let i = Int(fl)
    let f = x - fl
    let u = f * f * (3 - 2 * f)
    let a = hash01(i, seed), b = hash01(i + 1, seed)
    return a + (b - a) * u
}

extension UIColor {
    func blended(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, amount))
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }
}

// MARK: - グラデーション

/// 2〜3色のグラデーション（ユーザーが選んだ色）
struct ColorRamp: Codable, Equatable {
    /// sRGB（0...1）の色。2〜3個
    var colors: [[Float]]
    /// true: 一定の長さごとにくり返す / false: 線全体で1回
    var repeating: Bool

    static let `default` = ColorRamp(colors: [[1.0, 0.18, 0.53], [0.61, 0.36, 1.0], [0.09, 0.78, 0.94]],
                                     repeating: false)

    private var srgb: [V3] { colors.filter { $0.count >= 3 }.map { V3($0[0], $0[1], $0[2]) } }

    /// t(0...1) の色（sRGB）
    func srgbColor(_ t: Float) -> V3 {
        let cs = srgb
        guard let first = cs.first else { return V3(repeating: 1) }
        guard cs.count > 1 else { return first }
        let x = max(0, min(1, t)) * Float(cs.count - 1)
        let i = min(cs.count - 2, Int(x))
        return cs[i] + (cs[i + 1] - cs[i]) * (x - Float(i))
    }

    /// t(0...1) の色（頂点カラー用のリニア空間）
    func color(_ t: Float) -> V3 {
        let s = srgbColor(t)
        return V3(pow(s.x, 2.2), pow(s.y, 2.2), pow(s.z, 2.2))
    }

    func uiColor(_ t: Float) -> UIColor {
        let s = srgbColor(t)
        return UIColor(red: CGFloat(s.x), green: CGFloat(s.y), blue: CGFloat(s.z), alpha: 1)
    }

    /// 点の位置（線に沿った長さ hue）→ t(0...1)
    func t(hue: Float, span: SIMD2<Float>) -> Float {
        if repeating {
            // 1色目→最後の色→1色目… と行き来する（つなぎ目で色が飛ばない）
            let p = hue - floor(hue)
            return p < 0.5 ? p * 2 : 2 - p * 2
        }
        let len = span.y - span.x
        return len > 1e-5 ? (hue - span.x) / len : 0
    }
}

// MARK: - レインボー

enum Rainbow {
    /// 色が一周する長さ（メートル）
    static let period: Float = 0.4

    /// 色相(0...1が一周) → 頂点カラー（リニア空間）
    static func color(_ hue: Float) -> V3 {
        let h = (hue - floor(hue)) * 6
        func ch(_ n: Float) -> Float {
            let k = (n + h).truncatingRemainder(dividingBy: 6)
            return 1 - max(0, min(1, min(k, 4 - k)))
        }
        let srgb = V3(ch(5), ch(3), ch(1))
        // 頂点カラーはリニアとして扱われるので sRGB から変換
        return V3(pow(srgb.x, 2.2), pow(srgb.y, 2.2), pow(srgb.z, 2.2))
    }

    static func colorSource(_ cols: [V3]) -> SCNGeometrySource {
        var flat: [Float] = []
        flat.reserveCapacity(cols.count * 3)
        for c in cols { flat += [c.x, c.y, c.z] }
        let data = flat.withUnsafeBufferPointer { Data(buffer: $0) }
        return SCNGeometrySource(data: data, semantic: .color, vectorCount: cols.count,
                                 usesFloatComponents: true, componentsPerVector: 3,
                                 bytesPerComponent: 4, dataOffset: 0, dataStride: 12)
    }
}

// MARK: - Frames（線に沿った向き）

struct Frames {
    var t: [V3] = []
    var n: [V3] = []
    var b: [V3] = []

    init() {}

    init(points: [V3], firstView: V3?) {
        update(points: points, firstView: firstView, from: 0)
    }

    /// start 以降だけ計算し直す（それより前の向きはそのまま使う）
    mutating func update(points: [V3], firstView: V3?, from start: Int) {
        let c = points.count
        var s = max(0, min(start, t.count))
        if s <= 1 { s = 0 }
        t.removeSubrange(s...); n.removeSubrange(s...); b.removeSubrange(s...)
        guard c > s else { return }

        var prevT = V3(0, 0, 1)
        var nrm: V3
        if s == 0 {
            if c >= 2 { prevT = safeNormalize(points[1] - points[0], prevT) }
            nrm = perpendicular(to: prevT)
            if let v = firstView {
                // 最初は画面に向くように
                let c0 = simd_cross(prevT, v)
                if simd_length(c0) > 1e-4 { nrm = simd_normalize(c0) }
            }
        } else {
            prevT = t[s - 1]
            nrm = n[s - 1]
        }

        for i in s..<c {
            let raw: V3
            if c == 1 { raw = prevT }
            else if i == 0 { raw = points[1] - points[0] }
            else if i == c - 1 { raw = points[i] - points[i - 1] }
            else { raw = points[i + 1] - points[i - 1] }
            let tan = safeNormalize(raw, prevT)
            var nn = nrm - simd_dot(nrm, tan) * tan
            if simd_length(nn) < 1e-4 { nn = perpendicular(to: tan) }
            nn = simd_normalize(nn)
            t.append(tan); n.append(nn); b.append(simd_cross(tan, nn))
            nrm = nn; prevT = tan
        }
    }
}

// MARK: - Mesh

struct Mesh {
    var pos: [V3] = []
    var nor: [V3] = []
    var idx: [UInt32] = []
    /// 頂点カラー（レインボーのときだけ使う）
    var col: [V3] = []
    /// テクスチャ座標（クレヨンのざらざら模様に使う）
    var uv: [SIMD2<Float>] = []
    /// 点ごとの色。設定されていれば addTube / addRibbon で頂点カラーを付ける
    var pointColors: [V3]?

    func geometry(_ material: SCNMaterial) -> SCNGeometry? {
        guard !idx.isEmpty else { return nil }
        var sources = [SCNGeometrySource(vertices: pos.map { $0.scn }),
                       SCNGeometrySource(normals: nor.map { $0.scn })]
        if !col.isEmpty && col.count == pos.count {
            sources.append(Rainbow.colorSource(col))
        }
        if !uv.isEmpty && uv.count == pos.count {
            sources.append(SCNGeometrySource(textureCoordinates: uv.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }))
        }
        let g = SCNGeometry(
            sources: sources,
            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)]
        )
        g.materials = [material]
        return g
    }

    mutating func addTube(_ pts: [V3], _ f: Frames, _ range: Range<Int>, sides: Int,
                          noise: Float = 0, seed: Int = 0,
                          radius: (Int) -> Float, offset: ((Int) -> V3)? = nil) {
        guard range.count >= 2 else { return }
        let base = UInt32(pos.count)
        for i in range {
            let c = pts[i] + (offset?(i) ?? V3(repeating: 0))
            let r = radius(i)
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                let d = cos(a) * f.n[i] + sin(a) * f.b[i]
                var rr = r
                if noise > 0 { rr *= 1 + noise * (hash01(i &* 131 &+ k, seed) * 2 - 1) }
                pos.append(c + d * rr)
                nor.append(d)
                if let pc = pointColors { col.append(pc[i]) }
            }
        }
        let s = UInt32(sides)
        for j in 0..<UInt32(range.count - 1) {
            for k in 0..<s {
                let k2 = (k + 1) % s
                let a = base + j * s + k
                let b = base + j * s + k2
                let c = base + (j + 1) * s + k
                let d = base + (j + 1) * s + k2
                idx += [a, c, b, b, c, d]
            }
        }
    }

    /// 筒の端を閉じる丸いフタ（半球）。点 i の輪と同じ向き・同じ数の辺でつなぐ
    mutating func addDome(_ pts: [V3], _ f: Frames, at i: Int, outward: Float, radius r: Float,
                          sides: Int, rings: Int = 5, noise: Float = 0, seed: Int = 0) {
        guard i < pts.count, i < f.t.count, r > 0 else { return }
        let axis = f.t[i] * outward
        let base = UInt32(pos.count)
        for k in 0...rings {
            let phi = Float(k) / Float(rings) * (.pi / 2)   // 0: 筒とのつなぎ目、π/2: 先端
            let ringR = cos(phi) * r
            let off = sin(phi) * r
            for s in 0..<sides {
                let a = Float(s) / Float(sides) * 2 * .pi
                let d = cos(a) * f.n[i] + sin(a) * f.b[i]
                // 筒の太さの揺れ（ざらつき）と同じ揺れでつなぎ、先に向かってなめらかに丸くする
                var wob: Float = 1
                if noise > 0 { wob = 1 + noise * (hash01(i &* 131 &+ s, seed) * 2 - 1) * cos(phi) }
                pos.append(pts[i] + d * ringR * wob + axis * off)
                nor.append(safeNormalize(d * cos(phi) + axis * sin(phi), axis))
                if let pc = pointColors { col.append(pc[i]) }
            }
        }
        let sc = UInt32(sides)
        for k in 0..<UInt32(rings) {
            for s in 0..<sc {
                let s2 = (s + 1) % sc
                let a = base + k * sc + s, b = base + k * sc + s2
                let c = base + (k + 1) * sc + s, d = base + (k + 1) * sc + s2
                idx += [a, c, b, b, c, d]
            }
        }
    }

    mutating func addRibbon(_ pts: [V3], _ f: Frames, _ range: Range<Int>,
                            cross: (Int) -> V3, halfWidth: (Int) -> Float,
                            offset: ((Int) -> V3)? = nil) {
        guard range.count >= 2 else { return }
        let base = UInt32(pos.count)
        for i in range {
            let c = cross(i)
            let hw = halfWidth(i)
            let center = pts[i] + (offset?(i) ?? V3(repeating: 0))
            pos.append(center - c * hw)
            pos.append(center + c * hw)
            let nn = safeNormalize(simd_cross(f.t[i], c), f.n[i])
            nor.append(nn); nor.append(nn)
            if let pc = pointColors { col.append(pc[i]); col.append(pc[i]) }
        }
        for j in 0..<UInt32(range.count - 1) {
            let a = base + 2 * j, b = a + 1, c = a + 2, d = a + 3
            idx += [a, c, b, b, c, d]
        }
    }

    /// open: 面ごとに描くかどうか（+x, −x, +y, −y, +z, −z の順）。隣にブロックがある面は見えないので描かない
    mutating func addCube(_ center: V3, _ half: Float, color: V3? = nil, open: [Bool]? = nil) {
        let faces: [(V3, V3, V3)] = [
            (V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)),
            (V3(-1, 0, 0), V3(0, 1, 0), V3(0, 0, -1)),
            (V3(0, 1, 0), V3(0, 0, 1), V3(1, 0, 0)),
            (V3(0, -1, 0), V3(0, 0, -1), V3(1, 0, 0)),
            (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0)),
            (V3(0, 0, -1), V3(-1, 0, 0), V3(0, 1, 0)),
        ]
        for (fi, (nrm, u, v)) in faces.enumerated() {
            if let open, !open[fi] { continue }
            let base = UInt32(pos.count)
            let c = center + nrm * half
            for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                pos.append(c + u * (a * half) + v * (b * half))
                nor.append(nrm)
                if let color { col.append(color) }
            }
            idx += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
    }

    /// 柄を貼る筒（メタリックのデコレーション用）。まわりに sides+1 個（継ぎ目で柄がつながるよう同じ位置に2個）、
    /// u は線の長さに沿って（arc / tileLen）、v は周りに沿って 0〜1
    mutating func addTubeUV(_ pts: [V3], _ f: Frames, _ range: Range<Int>, sides: Int, arc: [Float], tileLen: Float,
                            radius: (Int) -> Float) {
        guard range.count >= 2 else { return }
        let base = UInt32(pos.count)
        for i in range {
            let r = radius(i)
            for k in 0...sides {
                // 柄の縦を周りに2回（折り返して）巻く。縦の真ん中（v = 0.5）が画面の方（b の向き）と裏に来る
                let a = Float(k) / Float(sides) * 2 * .pi
                let d = cos(a) * f.n[i] + sin(a) * f.b[i]
                pos.append(pts[i] + d * r)
                nor.append(d)
                uv.append(SIMD2<Float>(arc[i] / tileLen, Float(k) / Float(sides) * 2))
                if let pc = pointColors { col.append(pc[i]) }
            }
        }
        let s = UInt32(sides + 1)
        for j in 0..<UInt32(range.count - 1) {
            for k in 0..<UInt32(sides) {
                let a = base + j * s + k
                let b = a + 1
                let c = a + s
                let d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
    }

    /// 柄を貼る立方体（ブロックのデコレーション用）。各面に柄の画像の一部（正方形）を貼る
    mutating func addCubeUV(_ center: V3, _ half: Float, cell: SIMD3<Int32>, color: V3? = nil, seamless: Bool = true,
                            open: [Bool]? = nil) {
        let faces: [(V3, V3, V3)] = [
            (V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)),
            (V3(-1, 0, 0), V3(0, 1, 0), V3(0, 0, -1)),
            (V3(0, 1, 0), V3(0, 0, 1), V3(1, 0, 0)),
            (V3(0, -1, 0), V3(0, 0, -1), V3(1, 0, 0)),
            (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0)),
            (V3(0, 0, -1), V3(-1, 0, 0), V3(0, 1, 0)),
        ]
        // 柄の画像（横:縦 = 2:1）を 4×2 マス分の大きさで貼る
        func m(_ v: Int32, _ n: Int32) -> Float { Float(((v % n) + n) % n) }
        let u0 = m(cell.x &+ cell.z, 4) * 0.25
        let v0 = m(cell.y, 2) * 0.5
        let cf = V3(Float(cell.x), Float(cell.y), Float(cell.z))
        for (fi, (nrm, u, v)) in faces.enumerated() {
            if let open, !open[fi] { continue }
            let base = UInt32(pos.count)
            let c = center + nrm * half
            for (a, b) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                pos.append(c + u * (a * half) + v * (b * half))
                nor.append(nrm)
                if seamless {
                    // マス目の位置そのもので柄の位置を決める → 上下左右のブロックで柄がつながる
                    let p = cf + nrm * 0.5 + u * (a * 0.5) + v * (b * 0.5)
                    let q: SIMD2<Float> = abs(nrm.x) > 0.5 ? SIMD2(p.z, p.y) : (abs(nrm.y) > 0.5 ? SIMD2(p.x, p.z) : SIMD2(p.x, p.y))
                    uv.append(SIMD2<Float>(q.x / 4, -q.y / 2))
                } else {
                    uv.append(SIMD2<Float>(u0 + (a + 1) * 0.125, v0 + (1 - b) * 0.25))
                }
                if let color { col.append(color) }
            }
            idx += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
    }

    /// ふっくらした平たい形（ハート・星）。輪郭を中心へ縮めながら前後にふくらませる
    mutating func addPuffy(_ center: V3, ax: V3, ay: V3, az: V3, outline: [SIMD2<Float>], size: Float, thick: Float,
                           rings: Int = 5, color: V3? = nil) {
        let m = outline.count
        for side in [Float(1), -1] {
            let base = UInt32(pos.count)
            for k in 0...rings {
                let th = Float(k) / Float(rings) * .pi / 2
                let s = cos(th), z = sin(th) * thick * side
                for q in outline {
                    let R2 = max(1e-4, simd_length_squared(q))
                    let p2 = q * s
                    pos.append(center + (ax * p2.x + ay * p2.y) * size + az * z)
                    // ふくらみの面の向き（楕円体と同じ考え方）
                    let g2 = p2 / R2 / size
                    let nz = z / (thick * thick)
                    nor.append(simd_normalize(ax * g2.x + ay * g2.y + az * nz + az * (side * 1e-4)))
                    if let color { col.append(color) }
                }
            }
            let mm = UInt32(m)
            for k in 0..<UInt32(rings) {
                for j in 0..<mm {
                    let a = base + k * mm + j, b = base + k * mm + (j + 1) % mm
                    let c = a + mm, d = b + mm
                    if side > 0 { idx += [a, b, c, b, d, c] } else { idx += [a, c, b, b, c, d] }
                }
            }
        }
    }

    mutating func addSphere(_ center: V3, _ r: Float, lat: Int = 6, lon: Int = 10, color: V3? = nil) {
        let base = UInt32(pos.count)
        for i in 0...lat {
            let th = Float.pi * Float(i) / Float(lat)
            for j in 0...lon {
                let ph = 2 * Float.pi * Float(j) / Float(lon)
                let d = V3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
                pos.append(center + d * r)
                nor.append(d)
                if let color { col.append(color) }
            }
        }
        let row = UInt32(lon + 1)
        for i in 0..<UInt32(lat) {
            for j in 0..<UInt32(lon) {
                let a = base + i * row + j, b = a + 1, c = a + row, d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
    }
}

// MARK: - Materials

enum BrushMaterials {
    /// グラデーションの金属（同じ色の組み合わせは使い回す）
    private static var gradientMetalCache: [String: [SCNMaterial]] = [:]
    static let gradientBands = 16

    /// 作った材質の使い回し（同じブラシ・同じ色なら同じ材質）。
    /// 金属は映り込みの画像を毎回作ると重く、調整中に線を作り直すたびに作るとメモリが足りなくなるため
    private static var cache: [String: [SCNMaterial]] = [:]
    private static let cacheLock = NSLock()

    static func make(_ brush: Brush, _ c: UIColor, rainbow: Bool = false, ramp: ColorRamp? = nil,
                     decoBase: DecoBase = .ribbon) -> [SCNMaterial] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let colorKey = c.getRed(&r, green: &g, blue: &b, alpha: &a)
            ? String(format: "%.4f,%.4f,%.4f,%.4f", r, g, b, a) : c.description
        let key = "\(brush.rawValue)|\(decoBase.rawValue)|\(colorKey)|\(rainbow)|\(ramp.map { "\($0.colors)" } ?? "-")"
        cacheLock.lock()
        if let ms = cache[key] { cacheLock.unlock(); return ms }
        cacheLock.unlock()
        let ms = makeNew(brush, c, rainbow: rainbow, ramp: ramp, decoBase: decoBase)
        cacheLock.lock(); cache[key] = ms; cacheLock.unlock()
        return ms
    }

    /// 新しく材質を作る（手を加えてよい、ほかの線と共有していない材質）
    private static func makeNew(_ brush: Brush, _ c: UIColor, rainbow: Bool = false, ramp: ColorRamp? = nil,
                                decoBase: DecoBase = .ribbon) -> [SCNMaterial] {
        if let ramp, brush == .metallic || brush == .voxelMetal || brush == .dotsMetal || brush == .dotsHeart || brush == .dotsStar {
            // 金属は映り込みが色を消すので、グラデーションの色ごとの金属材質を使い分ける
            let key = "\(ramp.colors)"
            if let ms = gradientMetalCache[key] { return ms }
            let ms = (0..<gradientBands).map { i in
                metal(ramp.uiColor((Float(i) + 0.5) / Float(gradientBands)))
            }
            gradientMetalCache[key] = ms
            return ms
        }
        // 色の不透明度（カラーピッカーで設定）：不透明な色で作ってから全体を透かす（レインボーは対象外）
        let alpha = c.cgColor.alpha
        if !rainbow && alpha < 0.995 {
            let ms = makeNew(brush, c.withAlphaComponent(1), decoBase: decoBase)
            for m in ms {
                // 材質の透明度の設定だけでは効かないブラシがあるので、シェーダーで直接透かす
                let total = max(0.02, m.transparency * alpha)
                m.transparency = 1
                m.writesToDepthBuffer = false
                // 明るさをそろえるシェーダーがあれば、その後ろに透かす処理をつなげる
                let base = m.shaderModifiers?[.fragment] ?? ""
                m.shaderModifiers = [.fragment: "#pragma transparent\n#pragma body\n" + base + "\n_output.color *= \(total);"]
            }
            return ms
        }
        if rainbow {
            // 色は頂点カラーで付けるので、材質は白で作る
            let w = UIColor.white
            switch brush {
            // 金属は映り込みが色を消してしまうので、色相ごとの金属材質を使い分ける
            case .metallic, .voxelMetal, .dotsMetal, .dotsHeart, .dotsStar: return rainbowMetal
            case .marker, .watercolor:
                // 頂点カラーだと透明度が効かないので、シェーダーで透けさせる
                let ms = makeNew(brush, w)
                for m in ms {
                    let a = brush == .marker ? 0.7 : m.transparency
                    m.transparency = 1
                    m.shaderModifiers = [.fragment: "#pragma transparent\n#pragma body\n_output.color *= \(a);"]
                }
                return ms
            case .neon:
                let glow = flat(w, 0.35, depthWrite: false)
                glow.blendMode = .add
                return [flat(w, 1, depthWrite: true), glow]
            case .voxel:
                // ブロック（ランダム）：虹色の上でも3段階の明るさの違いが見えるように
                return [lambert(UIColor(white: 0.76, alpha: 1)),
                        lambert(UIColor(white: 0.88, alpha: 1)),
                        lambert(UIColor(white: 1.0, alpha: 1))]
            case .brush, .calligraphyBrush, .ribbon, .dots, .pencil:
                // 陰影つきのブラシは虹色が暗く見えるので、陰影を少し残して明るくする
                let ms = [rainbowLit(brush, w)]
                for m in ms {
                    if brush == .ribbon { m.metalness.contents = 0.15 }
                    if brush == .pencil {
                        // 鉛筆は灰色を混ぜて金属っぽくしているので、レインボーでは外す
                        m.diffuse.contents = w
                        m.metalness.contents = 0.1
                    }
                    m.shaderModifiers = [
                        .fragment: "_output.color.rgb = mix(_output.color.rgb, _surface.diffuse.rgb, 0.6);"
                    ]
                }
                return ms
            case .voxelSimple: return [lambert(w)]
            case .decoCheck, .decoStripe, .decoPaisley, .decoCamo, .decoLace, .decoRaimon, .decoBubble, .decoZebra, .decoTiger, .decoLeopard, .decoGiraffe, .decoCow, .decoSnake, .decoPawCat, .decoPawDog:
                // 白い部分（ある柄だけ）は虹色にせず白のまま
                let p = brush.decoPattern ?? .check
                return [deco(p, w, keepWhite: p.fixedWhiteSlot != nil, base: decoBase, rainbow: true)]
            default: return make(brush, w)
            }
        }
        // 陰影つきのブラシは周りの明るさで暗くなり、白がグレーに見えてしまうので、
        // 正面から見たときに選んだ色そのままの明るさになるようにシェーダーで陰影を付ける
        switch brush {
        case .brush: return [shaded(c, edge: 0.8, spec: 0.25, shininess: 30)]
        case .metallic: return [metal(c, bright: true)]
        case .sumi: return [flat(c, 1, depthWrite: true)]
        case .calligraphyBrush: return [shaded(c, edge: 0.82, spec: 0.12, shininess: 20)]
        case .airbrush: return [flat(c, 0.8, depthWrite: false)]
        case .marker: return [flat(c, 0.85, depthWrite: false)]
        case .pencil: return [shaded(c, edge: 0.78, spec: 0.35, shininess: 40)]
        case .crayon: return [crayon(c)]
        case .watercolor: return [flat(c, 0.3, depthWrite: false), flat(c, 0.13, depthWrite: false)]
        case .neon:
            let glow = flat(c, 0.35, depthWrite: false)
            glow.blendMode = .add
            return [flat(c.blended(with: .white, amount: 0.55), 1, depthWrite: true), glow]
        case .ribbon: return [shaded(c, edge: 0.8, spec: 0.45, shininess: 50)]
        case .dots: return [shaded(c, edge: 0.75, spec: 0.3, shininess: 40)]
        case .dotsMetal, .dotsHeart, .dotsStar: return [metal(c, bright: true)]
        case .voxelSimple: return [block(c)]
        case .voxelMetal: return [blockMetalStrong(c)]
        case .voxel:
            return [block(c),
                    block(c.blended(with: .black, amount: 0.12)),
                    block(c.blended(with: .white, amount: 0.12))]
        case .decoCheck, .decoStripe, .decoPaisley, .decoCamo, .decoLace, .decoRaimon, .decoBubble, .decoZebra, .decoTiger, .decoLeopard, .decoGiraffe, .decoCow, .decoSnake, .decoPawCat, .decoPawDog:
            return [deco(brush.decoPattern ?? .check, c, base: decoBase)]
        }
    }

    /// デコレーションリボン：柄の画像を貼った帯。正面から見たとき柄の色がそのまま見えるよう陰影は控えめ
    private static func deco(_ p: DecoPattern, _ c: UIColor, keepWhite: Bool = false, base: DecoBase = .ribbon,
                             rainbow: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        // ブロックは上下のブロックとも柄がつながるよう、縦は折り返して並べる（レースは1面ずつ）
        let tileV = (base == .block && p != .lace) || base == .metallic
        let blockArt = base == .block && p.hasBlockVariant
        let mask = keepWhite ? p.whiteMask(block: blockArt) : nil
        if let mask {
            // 白のままにする部分の量を発光の画像に入れておき、シェーダーで白に戻す（頂点カラーが掛からない）
            m.emission.contents = mask
            m.emission.wrapS = .repeat
            m.emission.wrapT = blockArt ? .repeat : (tileV ? .mirror : .clamp)
            m.emission.mipFilter = .linear
        }
        m.lightingModel = .constant
        m.diffuse.contents = p.image(c, rainbow: rainbow, block: blockArt)
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = blockArt ? .repeat : (tileV ? .mirror : .clamp)
        m.diffuse.mipFilter = .linear
        m.isDoubleSided = true
        if p.isTranslucent {
            m.blendMode = .alpha
            m.transparencyMode = .aOne
            m.writesToDepthBuffer = false
        }
        // 形ごとの陰影：リボンは控えめ、メタリックは強い映り込みとふちの暗さ、ブロックは面ごとの明るさ
        let shade: String
        switch base {
        case .ribbon:
            shade = "_output.color.rgb = base * (0.82 + 0.18 * facing) + float3(hl * 0.25) * _surface.diffuse.a;"
        case .metallic:
            // 金属：周りの景色の映り込み（明るい帯と暗い帯）と強いハイライト
            shade = """
            float3 rr = reflect(-sv, sn);
            float ry = rr.y;
            float env = 0.22
                      + 0.5 * smoothstep(-0.05, 0.7, ry)
                      + 1.1 * exp(-((ry - 0.12) / 0.11) * ((ry - 0.12) / 0.11))
                      + 0.3 * exp(-((ry + 0.45) / 0.15) * ((ry + 0.45) / 0.15));
            float sp = pow(max(dot(rr, normalize(float3(0.35, 0.8, 0.45))), 0.0), 60.0);
            float rim = pow(1.0 - facing, 3.0);
            _output.color.rgb = base * env + float3(sp * 1.3 + hl * 0.35) + base * rim * 0.4;
            """
        case .block:
            shade = """
            float lit = 0.72 + 0.28 * clamp(dot(sn, normalize(float3(0.35, 0.85, 0.4))), 0.0, 1.0);
            _output.color.rgb = base * lit + float3(hl * 0.15);
            """
        }
        m.shaderModifiers = [.fragment: """
        float3 sn = normalize(_surface.normal);
        float3 sv = normalize(_surface.view);
        if (dot(sn, sv) < 0.0) { sn = -sn; }
        float facing = clamp(dot(sn, sv), 0.0, 1.0);
        float hl = pow(max(dot(reflect(-sv, sn), normalize(float3(0.3, 0.8, 0.5))), 0.0), 40.0);
        float3 base = _surface.diffuse.rgb;
        \(mask != nil ? "base = mix(base, float3(1.0), clamp(_surface.emission.r, 0.0, 1.0));" : "")
        \(shade)
        """]
        return m
    }

    /// クレヨン：平らで陰影なし。ざらざらの模様（白い抜けと荒いふち）でところどころ透ける
    private static func crayon(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.transparent.contents = crayonMask
        m.transparent.wrapS = .repeat
        m.transparent.wrapT = .clamp
        m.transparencyMode = .aOne
        m.blendMode = .alpha
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        return m
    }

    /// クレヨンの模様（横方向につなぎ目なく繰り返す。アルファ＝色の乗り具合）
    private static let crayonMask: UIImage = {
        let w = 512, h = 128
        func hsh(_ x: Int, _ y: Int, _ s: Int) -> Float { hash01((x &* 7919 &+ y) & 0xFFFFFF, s) }
        // 横方向にループする値ノイズ
        func noise(_ x: Float, _ y: Float, _ period: Int, _ s: Int) -> Float {
            let x0 = Int(floor(x)), y0 = Int(floor(y))
            let fx = x - floor(x), fy = y - floor(y)
            let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
            func v(_ xi: Int, _ yi: Int) -> Float { hsh(((xi % period) + period) % period, yi, s) }
            let a = v(x0, y0) + (v(x0 + 1, y0) - v(x0, y0)) * ux
            let b = v(x0, y0 + 1) + (v(x0 + 1, y0 + 1) - v(x0, y0 + 1)) * ux
            return a + (b - a) * uy
        }
        var px = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h {
            let v = Float(y) / Float(h - 1)
            for x in 0..<w {
                // 細かいざらざら（紙の凹凸）
                let grain = noise(Float(x) / 3, Float(y) / 3, w / 3, 11) * 0.55
                          + noise(Float(x) / 7, Float(y) / 7, w / 7, 23) * 0.3
                          + hsh(x, y, 37) * 0.15
                // ふちの荒さ
                let ragged = noise(Float(x) / 10, Float(y) / 40, w / 10, 51) * 0.18
                let edge = min(v, 1 - v) * 2      // 真ん中 1、ふち 0
                let body = max(0, min(1, (edge + ragged - 0.12) / 0.45))
                // 真ん中ほど色がしっかり乗り、ふちほど抜けが多い
                let threshold = 0.62 - 0.32 * body
                var a: Float = grain > threshold ? 1 : 0.12
                a *= body
                a = max(0, min(1, a * (0.8 + 0.2 * body)))
                px[(y * w + x) * 4 + 3] = UInt8(a * 255)
            }
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let data = Data(px) as CFData
        guard let provider = CGDataProvider(data: data),
              let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return UIImage() }
        return UIImage(cgImage: img)
    }()

    /// レインボー用の陰影つき材質（単色は shaded に変えたので、レインボーは従来どおりの材質を使う）
    private static func rainbowLit(_ brush: Brush, _ w: UIColor) -> SCNMaterial {
        switch brush {
        case .calligraphyBrush: return pbr(w, 0.5, 0)
        case .pencil: return pbr(w, 0.6, 0.45)
        case .ribbon: return pbr(w, 0.2, 0.5)
        case .dots: return pbr(w, 0.3, 0.1)
        default: return pbr(w, 0.35, 0.05)
        }
    }

    /// レインボーの金属用：色相を細かく分けた金属材質（全部の線で使い回す）
    static let bandCount = 24
    private static let rainbowMetal: [SCNMaterial] = (0..<bandCount).map { i in
        metal(UIColor(hue: CGFloat(i) / CGFloat(bandCount), saturation: 0.95, brightness: 1, alpha: 1))
    }

    private static func pbr(_ c: UIColor, _ rough: CGFloat, _ metal: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c
        m.roughness.contents = rough
        m.metalness.contents = metal
        m.isDoubleSided = true
        return m
    }

    /// 不透明でくっきり光る金属。周りの映り込みはカメラ映像ではなく、
    /// 色に合わせて作ったスタジオ風の景色を使う
    /// bright: 単色のとき。暗い部分を浅くして、ほかのブラシと明るさをそろえる
    private static func metal(_ c: UIColor, rainbow: Bool = false, bright: Bool = false) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        // レインボーは頂点カラーが diffuse に掛かるので、色が見えるよう明るめに
        m.diffuse.contents = rainbow ? UIColor(white: 0.75, alpha: 1)
            : c.blended(with: .black, amount: bright ? 0.35 : 0.7)
        m.specular.contents = UIColor.white
        m.shininess = 80
        m.reflective.contents = MetalEnvironment.cubeMap(tint: c, darkness: bright ? 0.5 : 1)
        m.reflective.intensity = rainbow ? 0.35 : 1.0
        m.fresnelExponent = 0
        m.transparency = 1
        m.writesToDepthBuffer = true
        m.isDoubleSided = true
        return m
    }

    /// ブロック（メタリック）用：面ごとの明暗をはっきりさせた金属
    private static func blockMetalStrong(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .blinn
        m.diffuse.contents = c.blended(with: .black, amount: 0.75)
        m.specular.contents = UIColor.white
        m.shininess = 120
        m.reflective.contents = MetalEnvironment.blockCubeMap(tint: c)
        m.reflective.intensity = 1.0
        m.fresnelExponent = 0
        m.isDoubleSided = true
        return m
    }

    /// 金属の光り方をシェーダーで作る（映り込み＝スタジオ照明風の明暗、強いハイライト）。
    /// 色は材質の色×頂点カラーなので、レインボーでもなめらかなグラデーションになる
    private static let metalShaderBody = """
    float3 n = normalize(_surface.normal);
    float3 v = normalize(_surface.view);
    float3 r = reflect(-v, n);
    float y = r.y;
    float env = 0.18
              + 0.55 * smoothstep(-0.05, 0.7, y)
              + 1.25 * exp(-((y - 0.12) / 0.11) * ((y - 0.12) / 0.11))
              + 0.35 * exp(-((y + 0.45) / 0.15) * ((y + 0.45) / 0.15));
    float spec = pow(max(dot(r, normalize(float3(0.35, 0.8, 0.45))), 0.0), 70.0);
    float3 tint = _surface.diffuse.rgb;

    """

    private static func shaderMetal(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.isDoubleSided = true
        m.shaderModifiers = [.fragment: "#pragma body\n" + metalShaderBody + """
        _output.color.rgb = tint * env + float3(spec * 1.2);
        """]
        return m
    }

    /// ブロック用の金属：面ごとに斜めのグラデーション、明るい縁取り、斜めの光の筋を付ける
    private static func blockMetal(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.isDoubleSided = true
        m.shaderModifiers = [.fragment: "#pragma arguments\nfloat cell;\n#pragma body\n" + metalShaderBody + """
        float3 wp = (scn_frame.inverseViewTransform * float4(_surface.position, 1.0)).xyz;
        float3 wn = (scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz;
        float3 an = abs(wn);
        float3 f = fract(wp / max(cell, 0.0001));
        float2 uv = an.x > an.y && an.x > an.z ? f.zy : (an.y > an.z ? f.xz : f.xy);
        float edge = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
        float rim = 1.0 - smoothstep(0.02, 0.1, edge);
        float grad = 1.0 - (uv.x + (1.0 - uv.y)) * 0.5;
        float sd = (uv.x - uv.y) / 0.13;
        float shine = exp(-sd * sd);
        float3 col = tint * (0.3 + 0.7 * env) * (0.65 + 0.7 * grad);
        _output.color.rgb = col + float3(0.45 * shine + 0.4 * rim + spec);
        """]
        return m
    }

    /// 周りの明るさに左右されない陰影。正面を向いた面は選んだ色そのもの、
    /// 縁にいくほど edge 倍まで暗くなり、ハイライトを少し足す
    private static func shaded(_ c: UIColor, edge: Float, spec: Float, shininess: Float) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.isDoubleSided = true
        m.shaderModifiers = [.fragment: """
        float3 sn = normalize(_surface.normal);
        float3 sv = normalize(_surface.view);
        if (dot(sn, sv) < 0.0) { sn = -sn; }
        float facing = clamp(dot(sn, sv), 0.0, 1.0);
        float hl = pow(max(dot(reflect(-sv, sn), normalize(float3(0.3, 0.8, 0.5))), 0.0), \(shininess));
        _output.color.rgb = _surface.diffuse.rgb * (\(edge) + \(1 - edge) * facing) + float3(hl * \(spec));
        """]
        return m
    }

    /// ブロック用：面の向き（上・横・下）で決まった明るさにする。上の面が選んだ色そのもの
    private static func block(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.shaderModifiers = [.fragment: """
        float3 wn = normalize((scn_frame.inverseViewTransform * float4(_surface.normal, 0.0)).xyz);
        float shade = clamp(0.88 + 0.12 * wn.y + 0.05 * wn.x, 0.0, 1.0);
        _output.color.rgb = _surface.diffuse.rgb * shade;
        """]
        return m
    }

    private static func lambert(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = c
        return m
    }

    private static func flat(_ c: UIColor, _ alpha: CGFloat, depthWrite: Bool) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = c
        m.transparency = alpha
        m.blendMode = .alpha
        m.writesToDepthBuffer = depthWrite
        m.isDoubleSided = true
        return m
    }
}

// MARK: - 金属用の映り込み

enum MetalEnvironment {
    /// +X, -X, +Y, -Y, +Z, -Z の6面
    /// darkness: 暗い部分の濃さ（1 = 元の濃さ、小さいほど明るい）
    static func cubeMap(tint c: UIColor, darkness k: CGFloat = 1) -> [UIImage] {
        let side = sideImage(c, k)
        let top = solid(c.blended(with: .white, amount: 0.75))
        let bottom = solid(c.blended(with: .black, amount: 0.85 * k))
        return [side, side, top, bottom, side, side]
    }

    private static let size = CGSize(width: 128, height: 128)

    /// ブロック用の映り込み：面ごとに明るさを大きく変え、斜めの光の筋を入れる
    /// （+X, -X, +Y, -Y, +Z, -Z）
    static func blockCubeMap(tint c: UIColor) -> [UIImage] {
        [face(c, tone: 0.45, band: 0.95),    // +X 明るい横
         face(c, tone: -0.55, band: 0.35),   // -X 暗い横
         face(c, tone: 0.8, band: 1.0),      // 上：とても明るい
         face(c, tone: -0.85, band: 0.15),   // 下：とても暗い
         face(c, tone: 0.15, band: 0.85),    // +Z 中くらい
         face(c, tone: -0.35, band: 0.5)]    // -Z やや暗い
    }

    /// tone: プラスで白に、マイナスで黒に寄せる。band: 斜めの光の筋の強さ
    private static func face(_ c: UIColor, tone: CGFloat, band: CGFloat) -> UIImage {
        func shade(_ t: CGFloat) -> UIColor {
            t >= 0 ? c.blended(with: .white, amount: t) : c.blended(with: .black, amount: -t)
        }
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let stops: [(CGFloat, UIColor)] = [
                (0.00, shade(tone - 0.15)),
                (0.38, shade(tone)),
                (0.46, shade(min(1, tone + band))),
                (0.52, shade(tone + band * 0.4)),
                (0.70, shade(tone - 0.25)),
                (1.00, shade(tone - 0.4)),
            ]
            let colors = stops.map { $0.1.cgColor } as CFArray
            guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors,
                                        locations: stops.map { $0.0 }) else { return }
            ctx.cgContext.drawLinearGradient(grad, start: .zero,
                                             end: CGPoint(x: size.width, y: size.height), options: [])
        }
    }

    private static func solid(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// 上が明るく、地平線あたりに強いハイライト、下が暗い
    private static func sideImage(_ c: UIColor, _ k: CGFloat) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            let stops: [(CGFloat, UIColor)] = [
                (0.00, c.blended(with: .white, amount: 0.55)),
                (0.30, c.blended(with: .black, amount: 0.25 * k)),
                (0.42, c.blended(with: .white, amount: 0.92)),
                (0.48, c.blended(with: .white, amount: 0.6)),
                (0.56, c.blended(with: .black, amount: 0.55 * k)),
                (0.75, c.blended(with: .black, amount: 0.8 * k)),
                (0.86, c.blended(with: .white, amount: 0.2)),
                (1.00, c.blended(with: .black, amount: 0.85 * k)),
            ]
            let colors = stops.map { $0.1.cgColor } as CFArray
            let locations = stops.map { $0.0 }
            guard let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors, locations: locations) else { return }
            ctx.cgContext.drawLinearGradient(grad, start: .zero,
                                             end: CGPoint(x: 0, y: size.height), options: [])
        }
    }
}

// MARK: - Stroke

/// 1本の線。点のデータを持ち、ブラシに応じて形を作る。
/// 長い線はチャンクに分け、描いている間は最後のチャンクだけ作り直す。
final class Stroke {
    let brush: Brush
    /// デコレーションの柄をどの形に貼るか（リボン・メタリック・ブロック）
    let decoBase: DecoBase
    /// ブロックとして積む線か（ブロックのブラシ、またはブロックのデコレーション）
    var isVoxel: Bool { brush.isVoxel || (brush.isDeco && decoBase == .block) }
    let color: UIColor
    let radius: Float
    let nib: V3
    let seed: Int
    /// 描いている途中で色が変わる（レインボー、またはグラデーション）
    let rainbow: Bool
    /// グラデーション（nil でレインボー）
    let ramp: ColorRamp?
    /// 「線全体で1回」のグラデーションの範囲（消しゴムで分かれた線は元の線の範囲を引き継ぐ）
    var rampSpan: SIMD2<Float>?
    /// 描いている途中に、色の配分を作り直した長さ
    private var rampBuiltLength: Float = 0
    /// 点ごとの色相（レインボー用。線の長さに沿って進む）
    private(set) var hues: [Float] = []
    /// 描いた順番（消しゴムで分かれた線は元の順番を引き継ぐ）
    let order: Int
    private static var nextOrder = 0

    /// 直線・曲線モードで描いた線の形（調整モードで使う）
    var shapeParams: ShapeParams?
    /// グループ番号（グループ化した線どうしは同じ番号）
    var groupID: Int?

    /// 後から置かれたブロックに隠されたマス
    private(set) var hiddenVoxels = Set<SIMD3<Int32>>()
    let node = SCNNode()

    private(set) var points: [V3] = []
    private(set) var views: [V3] = []
    private(set) var finished = false

    private let materials: [SCNMaterial]
    private var chunkStarts: [Int] = []
    private var chunkNodes: [SCNNode] = []
    private static let chunkSize = 48

    // ブロック用：マス目ごとに1個だけ置く
    private var voxelKeys: [SIMD3<Int32>] = []
    private var voxelOwner: [Int] = []
    private var voxelSet = Set<SIMD3<Int32>>()
    private var voxelDone = 0
    private var voxelSize: Float { max(0.008, radius * 3) }
    private var frameCache = Frames()
    private var dirtyFrom: Int?

    var lastPoint: V3? { points.last }

    init(brush: Brush, color: UIColor, radius: Float, nib: V3, rainbow: Bool = false, ramp: ColorRamp? = nil,
         seed: Int = Int.random(in: 0..<1_000_000), order: Int? = nil, decoBase: DecoBase = .ribbon) {
        self.decoBase = brush.isDeco ? decoBase : .ribbon
        if let order {
            self.order = order
        } else {
            self.order = Stroke.nextOrder
            Stroke.nextOrder += 1
        }
        self.brush = brush
        self.color = color
        self.radius = radius
        self.nib = nib
        self.seed = seed
        self.rainbow = rainbow || ramp != nil
        self.ramp = ramp
        self.materials = BrushMaterials.make(brush, color, rainbow: rainbow || ramp != nil, ramp: ramp,
                                                 decoBase: brush.isDeco ? decoBase : .ribbon)

    }

    /// 消しゴムで分割された一部から新しい線を作る
    convenience init(fragmentOf s: Stroke, points: [V3], views: [V3], hues: [Float], radius: Float? = nil) {
        self.init(brush: s.brush, color: s.color, radius: radius ?? s.radius, nib: s.nib, rainbow: s.rainbow,
                  ramp: s.ramp, seed: s.seed, order: s.order, decoBase: s.decoBase)
        self.groupID = s.groupID
        self.rampSpan = s.rampSpan ?? (s.hues.isEmpty ? nil : s.currentSpan)
        self.points = points
        self.views = views
        self.hues = hues.count == points.count ? hues : [Float](repeating: 0, count: points.count)
        finished = true
        chunkStarts = [0]
        while points.count - chunkStarts[chunkStarts.count - 1] > Stroke.chunkSize {
            chunkStarts.append(chunkStarts[chunkStarts.count - 1] + Stroke.chunkSize - 1)
        }
        chunkNodes = chunkStarts.map { _ in makeChunkNode() }
        rebuildAll()
    }

    /// 調整中だけ使う「代わり」の線。形は元の線のものを使い回し、位置・向き・大きさだけ変えて表示する
    /// （毎フレーム形を作り直さないので軽い。指を離したときに本物を1回だけ作る）
    private(set) var isProxy = false

    convenience init(proxyOf s: Stroke, transform t: simd_float4x4, points pts: [V3], views vs: [V3], radius r: Float) {
        self.init(brush: s.brush, color: s.color, radius: r, nib: s.nib, rainbow: s.rainbow,
                  ramp: s.ramp, seed: s.seed, order: s.order, decoBase: s.decoBase)
        isProxy = true
        groupID = s.groupID
        rampSpan = s.rampSpan
        points = pts
        views = vs
        hues = s.hues
        finished = true
        let look = s.node.clone()
        look.simdTransform = t
        look.isHidden = false
        node.addChildNode(look)
    }

    /// 色だけ変えた線（形・グループ・重なり順はそのまま）
    /// 色の位置（hues）を差し替えて作り直す。保存から戻した直線・曲線に、保存したときの色の付き方を戻すため
    func applyHues(_ h: [Float]) {
        guard h.count == points.count, !h.isEmpty else { return }
        hues = h
        rebuildAll()
    }

    convenience init(recolorOf s: Stroke, color: UIColor, rainbow: Bool, ramp: ColorRamp? = nil,
                     hues newHues: [Float]? = nil) {
        self.init(brush: s.brush, color: color, radius: s.radius, nib: s.nib, rainbow: rainbow, ramp: ramp,
                  seed: s.seed, order: s.order, decoBase: s.decoBase)
        rampSpan = s.rampSpan
        groupID = s.groupID
        shapeParams = s.shapeParams
        points = s.points
        views = s.views
        if let newHues, newHues.count == s.points.count {
            hues = newHues
        } else {
            hues = s.hues.count == s.points.count ? s.hues : [Float](repeating: 0, count: s.points.count)
        }
        // グラデーション（マーブル）に塗り直すとき、色の位置（hues）が前の範囲から外れていたら範囲を合わせ直す。
        // （レインボーで塗り直すと位置が置きかわるので、そのままだとグラデーションの片端の色だけになる）
        if let ramp, !ramp.repeating, let lo = hues.min(), let hi = hues.max(), hi - lo > 1e-5 {
            if let sp = rampSpan {
                let a = min(sp.x, sp.y), b = max(sp.x, sp.y), tol = (b - a) * 0.02 + 1e-5
                if lo < a - tol || hi > b + tol { rampSpan = SIMD2(lo, hi) }
            } else if (hues.first ?? 0) != lo || (hues.last ?? 0) != hi {
                rampSpan = SIMD2(lo, hi)
            }
        }
        finished = true
        chunkStarts = [0]
        while points.count - chunkStarts[chunkStarts.count - 1] > Stroke.chunkSize {
            chunkStarts.append(chunkStarts[chunkStarts.count - 1] + Stroke.chunkSize - 1)
        }
        chunkNodes = chunkStarts.map { _ in makeChunkNode() }
        rebuildAll()
    }

    /// コピー（ずらして貼り付け用）。新しく描いた線として一番上に重なる
    convenience init(copyOf s: Stroke, offset: V3) {
        self.init(brush: s.brush, color: s.color, radius: s.radius, nib: s.nib, rainbow: s.rainbow, ramp: s.ramp,
                  seed: s.seed, decoBase: s.decoBase)
        rampSpan = s.rampSpan
        if var sp = s.shapeParams {
            sp.a += offset; sp.b += offset; sp.c += offset; sp.origin += offset
            shapeParams = sp
        }
        points = s.points.map { $0 + offset }
        views = s.views
        hues = s.hues.count == points.count ? s.hues : [Float](repeating: 0, count: points.count)
        finished = true
        chunkStarts = [0]
        while points.count - chunkStarts[chunkStarts.count - 1] > Stroke.chunkSize {
            chunkStarts.append(chunkStarts[chunkStarts.count - 1] + Stroke.chunkSize - 1)
        }
        chunkNodes = chunkStarts.map { _ in makeChunkNode() }
        rebuildAll()
    }

    /// 点を追加するだけ（形の作り直しは flush でまとめて行う）
    func add(_ p: V3, view: V3) {
        if let last = points.last, let lh = hues.last {
            hues.append(lh + simd_distance(last, p) / Rainbow.period)
        } else {
            hues.append(0)
        }
        points.append(p)
        views.append(safeNormalize(view, V3(0, 0, -1)))
        if dirtyFrom == nil { dirtyFrom = max(0, points.count - 2) }
        if chunkStarts.isEmpty {
            chunkStarts = [0]
            chunkNodes = [makeChunkNode()]
        } else if points.count - chunkStarts[chunkStarts.count - 1] > Stroke.chunkSize + 1 {
            // 前のチャンクを新しい点まで含めて確定してから、次のチャンクへ
            refreshFrames()
            rebuildChunk(chunkStarts.count - 1, frames: frameCache)
            chunkStarts.append(points.count - 2)
            chunkNodes.append(makeChunkNode())
        }
    }

    /// 追加された点を反映する（1コマに1回）
    func flush() {
        guard dirtyFrom != nil, !chunkStarts.isEmpty else { return }
        // 「線全体で1回」のグラデーションは、線が伸びると色の配分が変わるので、
        // ある程度伸びたら全体を作り直す（毎コマだと重いので間引く）
        if let ramp, !ramp.repeating, rampSpan == nil, let len = hues.last, len > rampBuiltLength * 1.1 + 0.02 {
            rampBuiltLength = len
            rebuildAll()
            return
        }
        refreshFrames()
        rebuildChunk(chunkStarts.count - 1, frames: frameCache)
    }

    /// グラデーションの範囲（固定されていなければ線全体）
    var currentSpan: SIMD2<Float> { rampSpan ?? SIMD2(hues.first ?? 0, hues.last ?? 0) }

    /// 点 i の色（レインボー・グラデーション）
    private func multiColor(_ i: Int) -> V3 {
        guard i < hues.count else { return V3(repeating: 1) }
        guard let ramp else { return Rainbow.color(hues[i]) }
        return ramp.color(ramp.t(hue: hues[i], span: currentSpan))
    }

    func finish() {
        finished = true
        rebuildAll()
    }

    // MARK: Build

    private func makeChunkNode() -> SCNNode {
        let c = SCNNode()
        node.addChildNode(c)
        return c
    }

    private func refreshFrames() {
        guard let from = dirtyFrom else { return }
        frameCache.update(points: points, firstView: views.first, from: from)
        dirtyFrom = nil
    }

    private func rebuildAll() {
        dirtyFrom = 0
        refreshFrames()
        for i in chunkStarts.indices { rebuildChunk(i, frames: frameCache) }
    }

    private func rebuildChunk(_ ci: Int, frames f: Frames) {
        let start = chunkStarts[ci]
        let hasNext = ci + 1 < chunkStarts.count
        let end = hasNext ? min(points.count, chunkStarts[ci + 1] + 2) : points.count
        let ownEnd = hasNext ? chunkStarts[ci + 1] : points.count
        let geos = build(f, range: start..<end, own: start..<ownEnd)

        let holder = chunkNodes[ci]
        let kids = holder.childNodes
        if kids.count == geos.count {
            for (k, g) in zip(kids, geos) {
                k.geometry = g.0
                k.renderingOrder = g.1
            }
        } else {
            kids.forEach { $0.removeFromParentNode() }
            for (g, order) in geos {
                let k = SCNNode(geometry: g)
                k.renderingOrder = order
                holder.addChildNode(k)
            }
        }
    }

    /// ブロックのマス目の大きさ（同じ大きさどうしだけ重なりを判定する）
    var voxelGrid: Int { Int((voxelSize * 100_000).rounded()) }

    /// このブロック線が置いたマスの一覧
    func voxelCells() -> [SIMD3<Int32>] {
        updateVoxels()
        return voxelKeys
    }

    /// 隠すマスを設定して、変わったときだけ作り直す
    func setHiddenVoxels(_ cells: Set<SIMD3<Int32>>) {
        guard cells != hiddenVoxels else { return }
        hiddenVoxels = cells
        rebuildAll()
    }

    private func voxelKey(_ p: V3) -> SIMD3<Int32> {
        let s = voxelSize
        return SIMD3<Int32>(Int32(floor(p.x / s)), Int32(floor(p.y / s)), Int32(floor(p.z / s)))
    }

    /// マス a からマス b まで、面でつながるようにマスを1つずつたどる。
    /// 同じ傾きなら必ず同じ並び方になるので、規則正しい階段になる
    static func voxelLine(_ a: SIMD3<Int32>, _ b: SIMD3<Int32>) -> [SIMD3<Int32>] {
        let d = b &- a
        var cur = a
        var out = [a]
        var step = SIMD3<Int32>(0, 0, 0)
        var tMax = SIMD3<Float>(repeating: .infinity)
        var tDelta = SIMD3<Float>(repeating: .infinity)
        var total = 0
        for i in 0..<3 where d[i] != 0 {
            step[i] = d[i] > 0 ? 1 : -1
            tDelta[i] = 1 / Float(abs(d[i]))
            tMax[i] = 0.5 * tDelta[i]
            total += Int(abs(d[i]))
        }
        for _ in 0..<min(total, 20_000) {
            // 一番先に境目に着く向きへ1マス進む（同時なら x→y→z の順）
            var ax = 0
            if tMax[1] < tMax[ax] - 1e-5 { ax = 1 }
            if tMax[2] < tMax[ax] - 1e-5 { ax = 2 }
            cur[ax] += step[ax]
            tMax[ax] += tDelta[ax]
            out.append(cur)
        }
        return out
    }

    /// ほぼ一直線の向きは、ずれを打ち消してまっすぐ（四角柱）にする
    static func snapVoxelLine(_ a: SIMD3<Int32>, _ b: SIMD3<Int32>) -> SIMD3<Int32> {
        var d = b &- a
        let mags = SIMD3<Float>(Float(abs(d.x)), Float(abs(d.y)), Float(abs(d.z)))
        let major = mags.x >= mags.y && mags.x >= mags.z ? 0 : (mags.y >= mags.z ? 1 : 2)
        let limit = max(1, 0.2 * mags[major])   // 約11°以内のずれ
        for i in 0..<3 where i != major && mags[i] <= limit {
            d[i] = 0
        }
        return a &+ d
    }

    private func updateVoxels() {
        let s = voxelSize

        // 直線・曲線モードの線：形から規則正しく並べ直す
        if let sp = shapeParams {
            guard voxelDone != points.count || voxelKeys.isEmpty else { return }
            voxelKeys = []
            voxelOwner = []
            voxelSet = []
            let last = max(0, points.count - 1)
            func add(_ c: SIMD3<Int32>, _ t: Float) {
                if voxelSet.insert(c).inserted {
                    voxelKeys.append(c)
                    voxelOwner.append(min(last, Int((max(0, min(1, t)) * Float(last)).rounded())))
                }
            }
            let a = voxelKey(sp.a)

            // 曲線の面がほぼ壁・床・天井と平行なら、その面にそろえて平らにする
            var fixAxis: Int?
            let nrm = simd_cross(sp.c - sp.a, sp.b - sp.a)
            if sp.isCurve, simd_length(nrm) > 1e-9 {
                let nn = simd_normalize(nrm)
                let mags = SIMD3<Float>(abs(nn.x), abs(nn.y), abs(nn.z))
                let m = mags.x >= mags.y && mags.x >= mags.z ? 0 : (mags.y >= mags.z ? 1 : 2)
                if mags[m] > 0.98 { fixAxis = m }   // 約11°以内
            }

            if !sp.isCurve || simd_length(nrm) <= 1e-9 {
                // 直線（または曲がっていない曲線）
                let b = Stroke.snapVoxelLine(a, voxelKey(sp.b))
                let cells = Stroke.voxelLine(a, b)
                for (i, c) in cells.enumerated() {
                    add(c, cells.count > 1 ? Float(i) / Float(cells.count - 1) : 0)
                }
            } else {
                // 曲線：細かく区切ってマスに置き換え、すき間は面でつながる階段で埋める
                let approx = simd_length(sp.c - sp.a) + simd_length(sp.b - sp.c)
                let n = min(20_000, max(8, Int(ceil(approx / (s * 0.25)))))
                var prev: SIMD3<Int32>?
                for i in 0...n {
                    let t = Float(i) / Float(n)
                    var k = voxelKey(sp.point(t))
                    if let ax = fixAxis { k[ax] = a[ax] }
                    if let p = prev {
                        if p != k {
                            for c in Stroke.voxelLine(p, k).dropFirst() { add(c, t) }
                        }
                    } else {
                        add(k, t)
                    }
                    prev = k
                }
            }
            voxelDone = points.count
            return
        }

        func insert(_ p: V3, _ owner: Int) {
            let k = SIMD3<Int32>(Int32(floor(p.x / s)), Int32(floor(p.y / s)), Int32(floor(p.z / s)))
            if voxelSet.insert(k).inserted {
                voxelKeys.append(k)
                voxelOwner.append(owner)
            }
        }
        while voxelDone < points.count {
            let i = voxelDone
            let p = points[i]
            if i == 0 {
                insert(p, 0)
            } else {
                // 速く動かしてもすき間ができないよう、前の点との間も埋める
                let a = points[i - 1]
                let steps = max(1, Int(ceil(simd_distance(a, p) / (s * 0.5))))
                for k in 1...steps { insert(a + (p - a) * (Float(k) / Float(steps)), i) }
            }
            voxelDone += 1
        }
    }

    /// レインボーの金属用：点 i の色相がどの色の材質にあたるか
    private func hueBand(_ i: Int) -> Int {
        let n = materials.count
        guard n > 1, i < hues.count else { return 0 }
        if let ramp {
            return max(0, min(n - 1, Int(ramp.t(hue: hues[i], span: currentSpan) * Float(n))))
        }
        let h = hues[i] - floor(hues[i])
        return min(n - 1, Int(h * Float(n)))
    }

    /// 立方体の面の向きに合わせた隣のマス（+x, −x, +y, −y, +z, −z）
    static let cubeDirs: [SIMD3<Int32>] = [SIMD3(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, -1, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1)]

    private func buildVoxels(own: Range<Int>) -> [(SCNGeometry, Int)] {
        updateVoxels()
        let s = voxelSize
        let kinds = materials.count
        var ms = [Mesh](repeating: Mesh(), count: kinds)
        for (k, owner) in zip(voxelKeys, voxelOwner) where own.contains(owner) && !hiddenVoxels.contains(k) {
            let center = (V3(Float(k.x), Float(k.y), Float(k.z)) + 0.5) * s
            let metalRainbow = rainbow && brush == .voxelMetal && kinds > 1
            let shade = metalRainbow
                ? hueBand(owner)
                : Int(hash01(Int(k.x) &* 73856093 ^ Int(k.y) &* 19349663, Int(k.z)) * Float(kinds)) % kinds
            let tint: V3? = !metalRainbow && rainbow && owner < hues.count ? multiColor(owner) : nil
            // 隣のマスにもブロックがある面は外から見えないので描かない（頂点・面の数を大きく減らす）
            let open = Stroke.cubeDirs.map { d -> Bool in
                let nb = k &+ d
                return !voxelSet.contains(nb) || hiddenVoxels.contains(nb)
            }
            if !open.contains(true) { continue }
            if brush.isDeco {
                ms[0].addCubeUV(center, s * 0.5, cell: k, color: tint, seamless: brush.decoPattern != .lace, open: open)
            } else {
                ms[shade].addCube(center, s * 0.5, color: tint, open: open)
            }
        }
        var out: [(SCNGeometry, Int)] = []
        for (i, m) in ms.enumerated() {
            if let g = m.geometry(materials[i]) { out.append((g, 0)) }
        }
        return out
    }

    private func build(_ f: Frames, range: Range<Int>, own: Range<Int>) -> [(SCNGeometry, Int)] {
        if isVoxel {
            return buildVoxels(own: points.count == 1 ? 0..<1 : own)
        }
        let pts = points
        let n = pts.count
        let r = radius
        let seed = self.seed
        let finished = self.finished
        let views = self.views
        var out: [(SCNGeometry, Int)] = []
        // レインボー：点ごとの色（頂点カラー）
        let pcs: [V3]? = rainbow && hues.count == n ? (0..<n).map(multiColor) : nil
        func mesh() -> Mesh {
            var m = Mesh()
            m.pointColors = pcs
            return m
        }

        // 筒の始まり（全体の最初の点）と終わり（今いちばん新しい点）を丸く閉じる
        /// ドットの玉を置く場所（点の番号と位置）。
        /// 直線・曲線は、線の長さに沿って等間隔に置き、玉と玉の間を玉の半分あける（カーブでもくっつかない）
        func dotSpots(step fixedStep: Float? = nil) -> [(Int, V3)] {
            // 間隔を決めたとき（ハート・星）は、手描きでも線の長さで等間隔に並べる
            guard (shapeParams != nil || fixedStep != nil), n >= 2 else {
                return own.filter { $0 % 4 == 0 }.map { ($0, pts[$0]) }
            }
            let dia = r * 1.1 * 2
            let step = fixedStep ?? dia * 1.5
            var spots: [(Int, V3)] = []
            if own.contains(0) { spots.append((0, pts[0])) }
            var next = step, acc: Float = 0
            for i in 1..<n {
                let a = pts[i - 1], b = pts[i]
                let seg = simd_distance(a, b)
                while seg > 0, acc + seg >= next {
                    let t = (next - acc) / seg
                    if own.contains(i - 1) { spots.append((i - 1, a + (b - a) * t)) }
                    next += step
                }
                acc += seg
            }
            return spots
        }

        func closeEnds(_ m: inout Mesh, sides: Int, noise: Float = 0, radius: (Int) -> Float) {
            guard n >= 2 else { return }
            if range.lowerBound == 0 {
                m.addDome(pts, f, at: 0, outward: -1, radius: radius(0), sides: sides, noise: noise, seed: seed)
            }
            if range.upperBound == n {
                m.addDome(pts, f, at: n - 1, outward: 1, radius: radius(n - 1), sides: sides, noise: noise, seed: seed)
            }
        }

        func emit(_ m: Mesh, _ mi: Int, _ order: Int = 0) {
            if let g = m.geometry(materials[mi]) { out.append((g, order)) }
        }

        // エアブラシ：細かい点を霧のように散らす
        func spray(_ idxs: Range<Int>, along alongScale: Float) {
            var sp: [SCNVector3] = []
            var spc: [V3] = []
            // 太さに比例して広がる面積（≈r²）に合わせて点の数を増やし、
            // 太くしても密度（色の濃さ）が落ちないようにする
            let k = r / 0.005
            let perPoint = min(220, max(8, Int((10 * k * k).rounded())))
            sp.reserveCapacity(idxs.count * perPoint)
            for i in idxs {
                for j in 0..<perPoint {
                    let h = i &* 256 &+ j
                    let a = hash01(h, seed) * 2 * .pi
                    let g = (hash01(h, seed &+ 1) + hash01(h, seed &+ 2) + hash01(h, seed &+ 3)) / 3
                    let d = abs(g - 0.5) * 2 * r * 3.2
                    let along = (hash01(h, seed &+ 4) - 0.5) * alongScale
                    let dir = cos(a) * f.n[i] + sin(a) * f.b[i]
                    sp.append((pts[i] + dir * d + f.t[i] * along).scn)
                    if let pcs { spc.append(pcs[i]) }
                }
            }
            guard !sp.isEmpty else { return }
            let el = SCNGeometryElement(indices: Array(0..<UInt32(sp.count)), primitiveType: .point)
            el.pointSize = CGFloat(r * 0.45)
            el.minimumPointScreenSpaceRadius = 1
            el.maximumPointScreenSpaceRadius = 8
            var srcs = [SCNGeometrySource(vertices: sp)]
            if !spc.isEmpty { srcs.append(Rainbow.colorSource(spc)) }
            let g = SCNGeometry(sources: srcs, elements: [el])
            g.materials = [materials[0]]
            out.append((g, 3))
        }

        // 1点だけ（タップした瞬間）は球で表示
        if n == 1 {
            if brush == .airbrush {
                // 一瞬タップしたときも塗りつぶしの丸ではなく霧状にする
                spray(0..<1, along: r * 4)
                return out
            }
            var m = Mesh()
            let rr: Float
            switch brush {
            case .pencil: rr = max(r * 0.32, 0.0007)
            case .calligraphyBrush: rr = r * 0.6
            case .neon: rr = r * 0.75
            default: rr = r
            }
            m.addSphere(pts[0], rr, color: pcs?[0])
            emit(m, 0)
            if brush == .neon {
                var g = Mesh()
                g.addSphere(pts[0], r * 2.4, color: pcs?[0])
                emit(g, 1, 10)
            }
            return out
        }

        func taper(_ i: Int, _ minF: Float, _ len: Float = 7) -> Float {
            let a = Float(i + 1) / len
            let b = finished ? Float(n - i) / len : 1
            let t = min(1, min(a, b))
            let e = t * t * (3 - 2 * t)
            return minF + (1 - minF) * e
        }
        // 画面の方を向く横方向
        func facing(_ i: Int) -> V3 {
            let c = simd_cross(f.t[i], views[i])
            let l = simd_length(c)
            return l > 1e-4 ? c / l : f.n[i]
        }

        switch brush {
        case .brush:
            // 筆で描いたように、描き始めと描き終わりを細くすぼませる。
            // 点の数ではなく線の長さで細くするので、速く描いても遅く描いても同じ形になる
            var arc = [Float](repeating: 0, count: n)
            for i in 1..<max(1, n) { arc[i] = arc[i - 1] + simd_distance(pts[i - 1], pts[i]) }
            let total = arc[max(0, n - 1)]
            var startLen = r * 5, endLen = r * 10
            if finished, startLen + endLen > total * 0.9, total > 0 {
                // 短い線は、すぼまりが線の中に収まるよう縮める
                let k = total * 0.9 / (startLen + endLen)
                startLen *= k; endLen *= k
            }
            func brushTip(_ i: Int) -> Float {
                let a = startLen > 0 ? min(1, arc[i] / startLen) : 1
                let b = finished && endLen > 0 ? min(1, (total - arc[i]) / endLen) : 1
                let t = min(a, b)
                // 先は細く、根元に向かってふっくら
                return 0.06 + 0.94 * pow(t, 0.65)
            }
            var m = mesh()
            m.addTube(pts, f, range, sides: 10, radius: { r * brushTip($0) })
            // とがった先の小さな穴を閉じる
            closeEnds(&m, sides: 10) { r * brushTip($0) }
            emit(m, 0)

        case .metallic:
            if rainbow && materials.count > 1 {
                // 色相が同じ区間ごとに、その色の金属でつなげて描く
                var ms = [Mesh](repeating: Mesh(), count: materials.count)
                var runStart = range.lowerBound
                while runStart < range.upperBound - 1 {
                    let b = hueBand(runStart)
                    var end = runStart + 1
                    while end < range.upperBound - 1 && hueBand(end) == b { end += 1 }
                    ms[b].addTube(pts, f, runStart..<(end + 1), sides: 14, radius: { r * taper($0, 0.6, 4) })
                    runStart = end
                }
                // 始まりと終わりを丸く閉じる
                if range.lowerBound == 0 {
                    ms[hueBand(0)].addDome(pts, f, at: 0, outward: -1, radius: r * taper(0, 0.6, 4), sides: 14)
                }
                if range.upperBound == n {
                    ms[hueBand(n - 1)].addDome(pts, f, at: n - 1, outward: 1, radius: r * taper(n - 1, 0.6, 4), sides: 14)
                }
                for (bi, m) in ms.enumerated() { emit(m, bi) }
            } else {
                var m = mesh()
                m.addTube(pts, f, range, sides: 14, radius: { r * taper($0, 0.6, 4) })
                closeEnds(&m, sides: 14) { r * taper($0, 0.6, 4) }
                emit(m, 0)
            }

        case .calligraphyBrush:
            let nibV = nib
            var m = mesh()
            m.addRibbon(pts, f, range, cross: { _ in nibV }, halfWidth: { r * 1.9 * taper($0, 0.04, 10) })
            emit(m, 0)

        case .airbrush:
            spray(own, along: r * 1.4)

        case .crayon:
            // 平らな帯に、線の長さに沿ってざらざら模様を貼る（伸ばしても模様は引き伸ばされない）
            var arc = [Float](repeating: 0, count: n)
            for i in 1..<n { arc[i] = arc[i - 1] + simd_distance(pts[i - 1], pts[i]) }
            let hw0 = r * 1.6
            let tileLen = hw0 * 2 * 4      // 模様の画像は横:縦 = 4:1
            var m = mesh()
            m.addRibbon(pts, f, range, cross: facing, halfWidth: { i in
                hw0 * (0.9 + 0.2 * valueNoise(Float(i) * 0.15, seed)) * taper(i, 0.55, 4)
            })
            if range.count >= 2 {
                for i in range {
                    let u = arc[i] / tileLen
                    m.uv.append(SIMD2<Float>(u, 0))
                    m.uv.append(SIMD2<Float>(u, 1))
                }
            }
            emit(m, 0, 4)

        case .marker:
            var m = mesh()
            m.addRibbon(pts, f, range, cross: facing, halfWidth: { _ in r * 1.6 })
            emit(m, 0, 4)

        case .sumi:
            // 毛筆：平らな面（陰影なし）。毛の束を何本も並べ、離したときに終わりをかすれさせる
            var arc = [Float](repeating: 0, count: n)
            for i in 1..<n { arc[i] = arc[i - 1] + simd_distance(pts[i - 1], pts[i]) }
            let total = arc[n - 1]
            func body(_ i: Int) -> Float {
                let L = arc[i]
                let entry = 0.2 + 0.8 * sqrt(min(1, L / (r * 3)))      // 太く丸く入る
                let drain = max(0.4, 1 - L / 0.6)                      // 墨が減って細くなる
                var w = r * 2.6 * entry * drain * (0.9 + 0.2 * valueNoise(Float(i) * 0.2, seed))
                if finished, total > 0 {
                    let rest = (total - L) / max(r * 4, total * 0.3)  // 終わりに向かって細く抜ける
                    w *= 0.25 + 0.75 * min(1, rest)
                }
                return w
            }
            let strands = 10
            let tailStart = finished ? Int(Float(n) * 0.55) : n
            var m = mesh()
            for k in 0..<strands {
                let v = -1 + 2 * (Float(k) + 0.5) / Float(strands)
                // 端の毛ほど早く終わる（かすれ）
                let reach = 1 - 0.55 * abs(v) * hash01(k, seed &+ 31)
                let endIdx = finished ? tailStart + Int(Float(n - tailStart) * reach) : n
                var runStart: Int?
                func flush(_ endExclusive: Int) {
                    if let s0 = runStart, endExclusive - s0 >= 2 {
                        m.addRibbon(pts, f, s0..<endExclusive, cross: facing,
                                    halfWidth: { body($0) / Float(strands) * 1.4 },
                                    offset: { facing($0) * (v * body($0)) })
                    }
                    runStart = nil
                }
                for i in range {
                    var draw = i < endIdx
                    if draw, i > tailStart {
                        // かすれ：終わりに近いほど途切れやすい
                        let prog = Float(i - tailStart) / Float(max(1, n - tailStart))
                        draw = valueNoise(Float(i) * 0.35, seed &+ k &* 13) > 0.35 * prog
                    }
                    if draw {
                        if runStart == nil { runStart = max(range.lowerBound, i - 1) }
                    } else {
                        flush(i)
                    }
                }
                flush(range.upperBound)
            }
            emit(m, 0)

        case .pencil:
            var m = mesh()
            let pr = max(r * 0.32, 0.0007)
            // 直線・曲線モードの線はざらつき（太さの揺れ）を付けず、まっすぐきれいに
            let pencilNoise: Float = shapeParams == nil ? 0.3 : 0
            m.addTube(pts, f, range, sides: shapeParams == nil ? 5 : 8, noise: pencilNoise, seed: seed,
                      radius: { pr * taper($0, 0.5, 4) })
            // 描き始めと終わりを半球で閉じる
            closeEnds(&m, sides: shapeParams == nil ? 5 : 8, noise: pencilNoise) { pr * taper($0, 0.5, 4) }
            emit(m, 0)

        case .watercolor:
            var inner = mesh(), outer = mesh()
            inner.addRibbon(pts, f, range, cross: facing, halfWidth: { i in
                r * 1.7 * (0.75 + 0.5 * valueNoise(Float(i) * 0.12, seed)) * taper(i, 0.3, 10)
            })
            outer.addRibbon(pts, f, range, cross: facing, halfWidth: { i in
                r * 2.6 * (0.7 + 0.6 * valueNoise(Float(i) * 0.08, seed &+ 5)) * taper(i, 0.3, 10)
            })
            emit(outer, 1, 5)
            emit(inner, 0, 6)

        case .neon:
            var core = mesh(), glow = mesh()
            core.addTube(pts, f, range, sides: 8, radius: { r * 0.75 * taper($0, 0.5, 4) })
            // 芯の描き始めと終わりを半球で閉じる
            closeEnds(&core, sides: 8) { r * 0.75 * taper($0, 0.5, 4) }
            // 外側の光も半球で閉じる
            closeEnds(&glow, sides: 8) { r * 2.4 * taper($0, 0.5, 4) }
            glow.addTube(pts, f, range, sides: 8, radius: { r * 2.4 * taper($0, 0.5, 4) })
            emit(core, 0)
            emit(glow, 1, 10)

        case .ribbon:
            var m = mesh()
            m.addRibbon(pts, f, range, cross: { f.n[$0] }, halfWidth: { r * 2.2 * taper($0, 0.15, 8) })
            emit(m, 0)

        case .decoCheck, .decoStripe, .decoPaisley, .decoCamo, .decoLace, .decoRaimon, .decoBubble, .decoZebra, .decoTiger, .decoLeopard, .decoGiraffe, .decoCow, .decoSnake, .decoPawCat, .decoPawDog:
            // デコレーションリボン：ひらひらねじれる帯に、線の長さに沿って柄を貼る（伸ばしても柄は引き伸ばされない）
            var arc = [Float](repeating: 0, count: n)
            for i in 1..<max(1, n) { arc[i] = arc[i - 1] + simd_distance(pts[i - 1], pts[i]) }
            let hw = r * 2.6
            let tileLen = hw * 2 * 2      // 柄の画像は横:縦 = 2:1
            if decoBase == .metallic {
                // メタリック：柄を巻いた丸い筒。端は細くして閉じる
                let tr = r * 1.6
                let circ = 2 * Float.pi * tr
                var m = mesh()
                m.addTubeUV(pts, f, range, sides: 12, arc: arc, tileLen: circ,
                            radius: { i in
                                let a = Float(i) / 3, b = finished ? Float(n - 1 - i) / 3 : 1
                                let t = min(1, min(a, b))
                                return tr * max(0.02, sqrt(max(0, t * (2 - t))))
                            })
                emit(m, 0, brush.decoPattern?.isTranslucent == true ? 4 : 0)
                return out
            }
            var m = mesh()
            m.addRibbon(pts, f, range, cross: { f.n[$0] }, halfWidth: { hw * taper($0, 0.55, 6) })
            if range.count >= 2 {
                for i in range {
                    let u = arc[i] / tileLen
                    m.uv.append(SIMD2<Float>(u, 0))
                    m.uv.append(SIMD2<Float>(u, 1))
                }
            }
            emit(m, 0, brush.decoPattern?.isTranslucent == true ? 4 : 0)

        case .voxelSimple, .voxel, .voxelMetal:
            break

        case .dots:
            var m = Mesh()
            for (i, p) in dotSpots() {
                m.addSphere(p, r * 1.1, color: pcs?[i])
            }
            emit(m, 0)

        case .dotsHeart, .dotsStar:
            // 金属のハート・星。曲げても隣とぶつからないよう、大きさの3倍ほどの間をあけて並べる。
            // いつも画面の方を向き、上下は世界の上向きにそろえる
            let outline = brush == .dotsHeart ? DotShapes.heart : DotShapes.star
            let size = r * 1.45
            var ms = [Mesh](repeating: Mesh(), count: max(1, materials.count))
            for (i, p) in dotSpots(step: size * 3.1) {
                let az = simd_normalize(f.b[min(i, f.b.count - 1)])
                var ay = V3(0, 1, 0) - az * simd_dot(V3(0, 1, 0), az)
                if simd_length(ay) < 0.2 { ay = f.n[min(i, f.n.count - 1)] }
                ay = simd_normalize(ay)
                let ax = simd_cross(ay, az)
                let b = rainbow && materials.count > 1 ? hueBand(i) : 0
                ms[b].addPuffy(p, ax: ax, ay: ay, az: az, outline: outline, size: size, thick: size * 0.42)
            }
            for (bi, m) in ms.enumerated() { emit(m, bi) }

        case .dotsMetal:
            // 金属の玉。レインボー・グラデーションは玉ごとにその色の金属を使う
            var ms = [Mesh](repeating: Mesh(), count: max(1, materials.count))
            for (i, p) in dotSpots() {
                let b = rainbow && materials.count > 1 ? hueBand(i) : 0
                ms[b].addSphere(p, r * 1.1, lat: 10, lon: 16)
            }
            for (bi, m) in ms.enumerated() { emit(m, bi) }
        }
        return out
    }
}

// MARK: - 直線・曲線（あとから調整できる線）

/// 2次ベジェ曲線：a=始点 b=終点 c=制御点（直線なら中点）
struct ShapeParams {
    var a: V3
    var b: V3
    var c: V3
    var isCurve: Bool
    /// 描いたときのカメラ位置（線の向きの計算に使う）
    var origin: V3

    func point(_ t: Float) -> V3 {
        let u = 1 - t
        return a * (u * u) + c * (2 * u * t) + b * (t * t)
    }

    /// 曲線の真ん中の点
    var mid: V3 { point(0.5) }
}

extension Stroke {
    static func shape(_ sp: ShapeParams, brush: Brush, color: UIColor, radius: Float,
                      nib: V3, rainbow: Bool = false, ramp: ColorRamp? = nil, order: Int? = nil,
                      keepHuesOf source: Stroke? = nil, decoBase: DecoBase = .ribbon) -> Stroke {
        let spacing = max(0.0015, radius * 0.6)
        let approx = simd_length(sp.c - sp.a) + simd_length(sp.b - sp.c)
        let count = min(4000, max(2, Int(ceil(approx / spacing)) + 1))
        let fallback = safeNormalize(sp.mid - sp.origin, V3(0, 0, -1))

        let st = Stroke(brush: brush, color: color, radius: radius, nib: nib, rainbow: rainbow, ramp: ramp, order: order,
                        decoBase: decoBase)
        // 点を足す前に形を設定（ブロックの直線補正で使う）
        st.shapeParams = sp
        for i in 0..<count {
            let p = sp.point(Float(i) / Float(count - 1))
            st.add(p, view: safeNormalize(p - sp.origin, fallback))
        }
        // 元の線の色の並びを引き継ぐ（形を作る前に入れて、作り直しを1回で済ませる）
        if let src = source, src.rainbow, src.hues.count >= 2, st.points.count >= 2 {
            let m = st.points.count, h = src.hues
            st.hues = (0..<m).map { i in
                let f = Float(i) / Float(m - 1) * Float(h.count - 1)
                let k = min(h.count - 2, Int(f))
                return h[k] + (h[k + 1] - h[k]) * (f - Float(k))
            }
            st.rampSpan = src.rampSpan
        }
        st.finish()
        return st
    }

    /// 同じ見た目のまま、形だけ変えた線を作る
    func reshaped(_ sp: ShapeParams, radius newRadius: Float? = nil) -> Stroke {
        // 拡大縮小・回転・端の移動をしても、色の並び（レインボー・グラデーション）はそのまま保つ
        let st = Stroke.shape(sp, brush: brush, color: color, radius: newRadius ?? radius, nib: nib,
                              rainbow: rainbow, ramp: ramp, order: order, keepHuesOf: self,
                              decoBase: decoBase)
        st.groupID = groupID
        return st
    }
}
