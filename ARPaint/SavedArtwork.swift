import ARKit
import SceneKit
import UIKit
import simd

/// 一時保存する作品のデータ（線の点・色・ブラシなど）
struct SavedArtwork: Codable {
    var version = 1
    var strokes: [SavedStroke]
    /// 保存したときのカメラの位置と向き（「目の前に置く」で使う）
    var camera: [Float]
    var savedAt = Date()
}

struct SavedShape: Codable {
    var a: [Float]
    var b: [Float]
    var c: [Float]
    var origin: [Float]
    var isCurve: Bool
}

struct SavedStroke: Codable {
    var brush: String
    var color: [Double]
    var radius: Float
    var nib: [Float]
    var seed: Int
    var rainbow: Bool
    var points: [Float]
    var views: [Float]
    var hues: [Float]
    var shape: SavedShape?
    /// グループ番号（古い保存データには無い）
    var group: Int?
    /// グラデーション（古い保存データには無い）
    var ramp: ColorRamp?
    var rampSpan: [Float]?
    /// デコレーションの形（古い保存データには無い＝リボン）
    var decoBase: String?
}

private func flat(_ vs: [V3]) -> [Float] {
    var out: [Float] = []
    out.reserveCapacity(vs.count * 3)
    for v in vs { out += [v.x, v.y, v.z] }
    return out
}

private func unflat(_ fs: [Float]) -> [V3] {
    stride(from: 0, to: fs.count - 2, by: 3).map { V3(fs[$0], fs[$0 + 1], fs[$0 + 2]) }
}

private func v3(_ fs: [Float]) -> V3 {
    fs.count >= 3 ? V3(fs[0], fs[1], fs[2]) : V3(repeating: 0)
}

extension Stroke {
    /// 保存用のデータにする
    func saved() -> SavedStroke {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if !color.getRed(&r, green: &g, blue: &b, alpha: &a),
           let cs = CGColorSpace(name: CGColorSpace.extendedSRGB),
           let c = color.cgColor.converted(to: cs, intent: .defaultIntent, options: nil),
           let comps = c.components, comps.count >= 3 {
            r = comps[0]; g = comps[1]; b = comps[2]; a = comps.count >= 4 ? comps[3] : 1
        }
        let shape = shapeParams.map {
            SavedShape(a: [$0.a.x, $0.a.y, $0.a.z], b: [$0.b.x, $0.b.y, $0.b.z],
                       c: [$0.c.x, $0.c.y, $0.c.z], origin: [$0.origin.x, $0.origin.y, $0.origin.z],
                       isCurve: $0.isCurve)
        }
        return SavedStroke(brush: brush.rawValue, color: [Double(r), Double(g), Double(b), Double(a)],
                           radius: radius, nib: [nib.x, nib.y, nib.z], seed: seed, rainbow: rainbow,
                           points: flat(points), views: flat(views), hues: hues, shape: shape, group: groupID,
                           ramp: ramp, rampSpan: rampSpan.map { [$0.x, $0.y] },
                           decoBase: brush.isDeco ? decoBase.rawValue : nil)
    }

    /// 保存データから線を作り直す。tf で位置と向きを動かせる（「目の前に置く」用）
    static func restored(_ s: SavedStroke, move tf: (V3) -> V3 = { $0 },
                         turn rot: simd_quatf = simd_quatf(angle: 0, axis: V3(0, 1, 0))) -> Stroke? {
        guard let brush = Brush(rawValue: s.brush) else { return nil }
        let c = s.color.count >= 3 ? s.color : [1, 0.3, 0.55, 1]
        let color = UIColor(red: CGFloat(c[0]), green: CGFloat(c[1]), blue: CGFloat(c[2]),
                            alpha: CGFloat(c.count >= 4 ? c[3] : 1))
        let nib = rot.act(v3(s.nib))
        let deco = DecoBase(rawValue: s.decoBase ?? "") ?? .ribbon
        if let sh = s.shape {
            let sp = ShapeParams(a: tf(v3(sh.a)), b: tf(v3(sh.b)), c: tf(v3(sh.c)),
                                 isCurve: sh.isCurve, origin: tf(v3(sh.origin)))
            let st = Stroke.shape(sp, brush: brush, color: color, radius: s.radius, nib: nib, rainbow: s.rainbow,
                                  ramp: s.ramp, decoBase: deco)
            st.groupID = s.group
            // 選択モードで付けたレインボー（場所で決まる色）も、保存したとおりに戻す
            if s.rainbow, s.ramp == nil { st.applyHues(s.hues) }
            return st
        }
        let pts = unflat(s.points).map(tf)
        guard !pts.isEmpty else { return nil }
        var views = unflat(s.views).map { rot.act($0) }
        if views.count != pts.count { views = [V3](repeating: V3(0, 0, -1), count: pts.count) }
        let base = Stroke(brush: brush, color: color, radius: s.radius, nib: nib, rainbow: s.rainbow, ramp: s.ramp,
                          seed: s.seed, decoBase: deco)
        base.groupID = s.group
        if let sp = s.rampSpan, sp.count == 2 { base.rampSpan = SIMD2(sp[0], sp[1]) }
        return Stroke(fragmentOf: base, points: pts, views: views, hues: s.hues)
    }
}

/// 保存ファイル（作品データと部屋の形）
enum ArtworkStore {
    private static var dir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static var artworkURL: URL { dir.appendingPathComponent("artwork.json") }
    static var mapURL: URL { dir.appendingPathComponent("artwork.worldmap") }

    static var hasSave: Bool { FileManager.default.fileExists(atPath: artworkURL.path) }

    static func write(_ art: SavedArtwork, map: ARWorldMap?) throws {
        let data = try JSONEncoder().encode(art)
        try data.write(to: artworkURL, options: .atomic)
        if let map {
            let mapData = try NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true)
            try mapData.write(to: mapURL, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: mapURL)
        }
    }

    static func read() -> (SavedArtwork, ARWorldMap?)? {
        guard let data = try? Data(contentsOf: artworkURL),
              let art = try? JSONDecoder().decode(SavedArtwork.self, from: data) else { return nil }
        var map: ARWorldMap?
        if let mapData = try? Data(contentsOf: mapURL) {
            map = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: mapData)
        }
        return (art, map)
    }
}
