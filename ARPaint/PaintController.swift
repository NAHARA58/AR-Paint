import ARKit
import SceneKit
import SwiftUI
import UIKit

enum DrawMode: String, CaseIterable, Identifiable {
    case air = "空中"
    case surface = "壁・床"
    var id: String { rawValue }
}

final class PaintController: NSObject, ObservableObject, ARSessionDelegate, ARSCNViewDelegate {
    // MARK: 設定
    @Published var color: Color = Color(red: 1.0, green: 0.3, blue: 0.55)
    /// 線の太さ（半径・メートル）
    @Published var radius: Double = 0.005
    /// 空中モードで指からどれだけ先に描くか（メートル）
    @Published var distance: Double = 0.35
    @Published var mode: DrawMode = .air
    @Published var neon = false

    // MARK: 状態
    @Published private(set) var strokeCount = 0
    @Published private(set) var trackingMessage: String?
    @Published var toast: String?

    let sceneView = ARSCNView(frame: .zero)

    private var strokes: [Stroke] = []
    private var current: Stroke?
    private var touchLocation: CGPoint?
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    override init() {
        super.init()
        sceneView.scene = SCNScene()
        sceneView.delegate = self
        sceneView.session.delegate = self
        sceneView.autoenablesDefaultLighting = true
        sceneView.automaticallyUpdatesLighting = true
        sceneView.antialiasingMode = .multisampling4X

        let press = UILongPressGestureRecognizer(target: self, action: #selector(handlePress(_:)))
        press.minimumPressDuration = 0
        sceneView.addGestureRecognizer(press)
    }

    // MARK: セッション

    func start() {
        guard ARWorldTrackingConfiguration.isSupported else {
            trackingMessage = "この端末はARに対応していません"
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        sceneView.session.run(config)
    }

    func pause() {
        sceneView.session.pause()
    }

    func resetWorld() {
        clear()
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        sceneView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    // MARK: 操作

    func undo() {
        guard let last = strokes.popLast() else { return }
        last.node.removeFromParentNode()
        strokeCount = strokes.count
    }

    func clear() {
        strokes.forEach { $0.node.removeFromParentNode() }
        strokes.removeAll()
        strokeCount = 0
    }

    func saveSnapshot() {
        let image = sceneView.snapshot()
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast("写真に保存しました")
    }

    private func showToast(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            if self?.toast == text { self?.toast = nil }
        }
    }

    // MARK: タッチ

    @objc private func handlePress(_ g: UILongPressGestureRecognizer) {
        let loc = g.location(in: sceneView)
        switch g.state {
        case .began:
            touchLocation = loc
            let stroke = Stroke(color: UIColor(color), radius: Float(radius), neon: neon)
            sceneView.scene.rootNode.addChildNode(stroke.node)
            current = stroke
            haptic.impactOccurred()
            addPoint()
        case .changed:
            touchLocation = loc
            addPoint()
        default:
            endStroke()
        }
    }

    private func endStroke() {
        touchLocation = nil
        guard let stroke = current else { return }
        current = nil
        if stroke.pointCount == 0 {
            stroke.node.removeFromParentNode()
            if mode == .surface { showToast("面が見つかりません。ゆっくり周囲を映してください") }
            return
        }
        stroke.finish()
        strokes.append(stroke)
        strokeCount = strokes.count
    }

    private func addPoint() {
        guard let loc = touchLocation, let stroke = current,
              let p = worldPoint(at: loc) else { return }
        let minSpacing = max(0.0015, stroke.radius * 0.6)
        if let last = stroke.lastPoint, simd_distance(last, p) < minSpacing { return }
        stroke.add(p)
    }

    private func worldPoint(at screen: CGPoint) -> SIMD3<Float>? {
        switch mode {
        case .air:
            let x = Float(screen.x), y = Float(screen.y)
            let near = SIMD3<Float>(sceneView.unprojectPoint(SCNVector3(x, y, 0)))
            let far = SIMD3<Float>(sceneView.unprojectPoint(SCNVector3(x, y, 1)))
            let dir = simd_normalize(far - near)
            return near + dir * Float(distance)

        case .surface:
            guard let query = sceneView.raycastQuery(from: screen, allowing: .estimatedPlane, alignment: .any),
                  let hit = sceneView.session.raycast(query).first else { return nil }
            let t = hit.worldTransform
            let pos = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            let normal = simd_normalize(SIMD3<Float>(t.columns.1.x, t.columns.1.y, t.columns.1.z))
            // 面に埋もれないよう少し浮かせる
            return pos + normal * (Float(radius) + 0.001)
        }
    }

    // MARK: ARSessionDelegate

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        // 指を止めたままスマホを動かしても描けるよう毎フレーム追加
        if current != nil { addPoint() }
    }

    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let message: String?
        switch camera.trackingState {
        case .normal:
            message = nil
        case .notAvailable:
            message = "トラッキングできません"
        case .limited(let reason):
            switch reason {
            case .initializing: message = "準備中… スマホをゆっくり動かしてください"
            case .excessiveMotion: message = "動きが速すぎます"
            case .insufficientFeatures: message = "もっと模様のある場所を映してください"
            case .relocalizing: message = "位置を再認識しています"
            @unknown default: message = "トラッキングが不安定です"
            }
        }
        DispatchQueue.main.async { self.trackingMessage = message }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async { self.endStroke() }
    }
}
