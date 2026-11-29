import SceneKit
import UIKit
import simd

// MARK: - SIMD helpers

extension SIMD3 where Scalar == Float {
    init(_ v: SCNVector3) { self.init(v.x, v.y, v.z) }
    var scn: SCNVector3 { SCNVector3(x, y, z) }
}

// MARK: - Tube mesh builder

/// 点列からチューブ状のメッシュを作る
enum TubeBuilder {
    static func geometry(points: [SIMD3<Float>], radius: Float, sides: Int = 10) -> SCNGeometry? {
        guard points.count >= 2 else { return nil }

        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [UInt32] = []
        vertices.reserveCapacity(points.count * sides)
        normals.reserveCapacity(points.count * sides)
        indices.reserveCapacity((points.count - 1) * sides * 6)

        var prevTangent = safeNormalize(points[1] - points[0], fallback: SIMD3(0, 0, 1))
        var frameNormal = perpendicular(to: prevTangent)

        for i in 0..<points.count {
            let raw: SIMD3<Float>
            if i == 0 {
                raw = points[1] - points[0]
            } else if i == points.count - 1 {
                raw = points[i] - points[i - 1]
            } else {
                raw = points[i + 1] - points[i - 1]
            }
            let tangent = safeNormalize(raw, fallback: prevTangent)

            // 簡易的な平行移動フレーム（ねじれを抑える）
            var n = frameNormal - simd_dot(frameNormal, tangent) * tangent
            if simd_length(n) < 1e-4 { n = perpendicular(to: tangent) }
            n = simd_normalize(n)
            let b = simd_cross(tangent, n)
            frameNormal = n
            prevTangent = tangent

            let p = points[i]
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                let dir = cos(a) * n + sin(a) * b
                vertices.append((p + dir * radius).scn)
                normals.append(dir.scn)
            }
        }

        let s = UInt32(sides)
        for i in 0..<UInt32(points.count - 1) {
            for k in 0..<s {
                let k2 = (k + 1) % s
                let a = i * s + k
                let b = i * s + k2
                let c = (i + 1) * s + k
                let d = (i + 1) * s + k2
                indices += [a, c, b, b, c, d]
            }
        }

        let geo = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        return geo
    }

    private static func safeNormalize(_ v: SIMD3<Float>, fallback: SIMD3<Float>) -> SIMD3<Float> {
        let l = simd_length(v)
        return l > 1e-6 ? v / l : fallback
    }

    private static func perpendicular(to v: SIMD3<Float>) -> SIMD3<Float> {
        let axis: SIMD3<Float> = abs(v.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
        return simd_normalize(simd_cross(v, axis))
    }
}

// MARK: - Stroke

/// 1本の線。長くなったらチャンクに分けて再構築コストを抑える
final class Stroke {
    let node = SCNNode()
    let radius: Float
    let neon: Bool

    private(set) var pointCount = 0
    private(set) var lastPoint: SIMD3<Float>?

    private var chunkPoints: [SIMD3<Float>] = []
    private var coreNode: SCNNode?
    private var glowNode: SCNNode?

    private let coreMaterial: SCNMaterial
    private let glowMaterial: SCNMaterial?
    private static let maxChunkPoints = 160

    init(color: UIColor, radius: Float, neon: Bool) {
        self.radius = radius
        self.neon = neon

        let m = SCNMaterial()
        m.isDoubleSided = true
        if neon {
            // 芯は白っぽく明るく
            m.lightingModel = .constant
            m.diffuse.contents = color.blended(with: .white, amount: 0.55)
        } else {
            m.lightingModel = .physicallyBased
            m.diffuse.contents = color
            m.roughness.contents = 0.35
            m.metalness.contents = 0.05
        }
        coreMaterial = m

        if neon {
            let g = SCNMaterial()
            g.lightingModel = .constant
            g.diffuse.contents = color
            g.transparency = 0.35
            g.blendMode = .add
            g.writesToDepthBuffer = false
            g.isDoubleSided = true
            glowMaterial = g
        } else {
            glowMaterial = nil
        }
    }

    func add(_ p: SIMD3<Float>) {
        if lastPoint == nil { addCap(at: p) }
        chunkPoints.append(p)
        lastPoint = p
        pointCount += 1
        rebuildChunk()

        if chunkPoints.count >= Stroke.maxChunkPoints {
            // チャンクを確定し、継ぎ目を球で隠して次へ
            addCap(at: p)
            coreNode = nil
            glowNode = nil
            chunkPoints = Array(chunkPoints.suffix(2))
        }
    }

    func finish() {
        if let p = lastPoint, pointCount > 1 { addCap(at: p) }
    }

    private func rebuildChunk() {
        guard let core = TubeBuilder.geometry(points: chunkPoints, radius: radius) else { return }
        core.materials = [coreMaterial]
        if coreNode == nil {
            let n = SCNNode()
            node.addChildNode(n)
            coreNode = n
        }
        coreNode?.geometry = core

        if let glowMaterial,
           let glow = TubeBuilder.geometry(points: chunkPoints, radius: radius * 2.4, sides: 8) {
            glow.materials = [glowMaterial]
            if glowNode == nil {
                let n = SCNNode()
                n.renderingOrder = 10
                node.addChildNode(n)
                glowNode = n
            }
            glowNode?.geometry = glow
        }
    }

    private func addCap(at p: SIMD3<Float>) {
        let sphere = SCNSphere(radius: CGFloat(radius))
        sphere.segmentCount = 12
        sphere.materials = [coreMaterial]
        let n = SCNNode(geometry: sphere)
        n.simdPosition = p
        node.addChildNode(n)

        if let glowMaterial {
            let g = SCNSphere(radius: CGFloat(radius * 2.4))
            g.segmentCount = 10
            g.materials = [glowMaterial]
            let gn = SCNNode(geometry: g)
            gn.renderingOrder = 10
            gn.simdPosition = p
            node.addChildNode(gn)
        }
    }
}

extension UIColor {
    func blended(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, amount))
        return UIColor(red: r1 + (r2 - r1) * t,
                       green: g1 + (g2 - g1) * t,
                       blue: b1 + (b2 - b1) * t,
                       alpha: a1)
    }
}
