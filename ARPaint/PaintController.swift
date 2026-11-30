import ARKit
import SceneKit
import SwiftUI
import UIKit

enum Tool: String, CaseIterable, Identifiable {
    case pen = "ペン"
    case eraser = "消しゴム"
    var id: String { rawValue }
}

enum DrawMode: String, CaseIterable, Identifiable {
    case free = "フリー"
    case line = "直線"
    case curve = "曲線"
    var id: String { rawValue }
}

/// タッチを遅延なく直接受け取る ARSCNView
final class PaintSceneView: ARSCNView {
    enum Phase { case began, moved, ended }
    var onTouch: ((Phase, [CGPoint]) -> Void)?
    var onLayout: ((CGSize) -> Void)?
    private var activeTouch: UITouch?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?(bounds.size)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let t = touches.first else { return }
        activeTouch = t
        onTouch?(.began, [t.location(in: self)])
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        // 間引かれたタッチも全部使って、速く動かしても点が飛ばないように
        let all = event?.coalescedTouches(for: t) ?? [t]
        onTouch?(.moved, all.map { $0.location(in: self) })
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        activeTouch = nil
        onTouch?(.ended, [t.location(in: self)])
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }
}

/// そのコマに表示されるカメラから、画面上の点の向きを求める
private struct CameraRay {
    let origin: V3
    let right: V3
    let up: V3
    let forward: V3
    let inverseVP: simd_float4x4
    let projection: simd_float4x4
    let view: simd_float4x4
    let size: CGSize

    init?(frame: ARFrame, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return nil }
        let proj = frame.camera.projectionMatrix(for: .portrait, viewportSize: size, zNear: 0.001, zFar: 1000)
        let viewM = frame.camera.viewMatrix(for: .portrait)
        let camToWorld = viewM.inverse
        origin = V3(camToWorld.columns.3.x, camToWorld.columns.3.y, camToWorld.columns.3.z)
        right = V3(camToWorld.columns.0.x, camToWorld.columns.0.y, camToWorld.columns.0.z)
        up = V3(camToWorld.columns.1.x, camToWorld.columns.1.y, camToWorld.columns.1.z)
        forward = -V3(camToWorld.columns.2.x, camToWorld.columns.2.y, camToWorld.columns.2.z)
        projection = proj
        view = viewM
        inverseVP = (proj * viewM).inverse
        self.size = size
    }

    /// 画面の点を、カメラから見て depth の奥行（正面方向の距離）にある空間の点にする
    func point(at p: CGPoint, depth: Float) -> V3 {
        let dir = direction(at: p)
        let d = max(0.05, simd_dot(dir, forward))
        return origin + dir * (depth / d)
    }

    func depth(of q: V3) -> Float {
        simd_dot(q - origin, forward)
    }

    /// 空間の点を画面の点にする（カメラの後ろなら nil）
    func screen(_ q: V3) -> CGPoint? {
        let vp: simd_float4x4 = projection * view
        let c: SIMD4<Float> = vp * SIMD4<Float>(q.x, q.y, q.z, 1)
        guard c.w > 0 else { return nil }
        let nx: Float = (c.x / c.w + 1) * 0.5
        let ny: Float = (1 - c.y / c.w) * 0.5
        return CGPoint(x: CGFloat(nx) * size.width, y: CGFloat(ny) * size.height)
    }

    func direction(at p: CGPoint) -> V3 {
        let nx = 2 * Float(p.x / size.width) - 1
        let ny = 1 - 2 * Float(p.y / size.height)
        let v = inverseVP * SIMD4<Float>(nx, ny, 0.5, 1)
        let world = V3(v.x, v.y, v.z) / v.w
        return safeNormalize(world - origin, V3(0, 0, -1))
    }
}

final class PaintController: NSObject, ObservableObject, ARSCNViewDelegate, UIGestureRecognizerDelegate {
    // MARK: 設定（メインスレッド）
    @Published var tool: Tool = .pen { didSet { if tool != oldValue { enqueue(.finishShape) } } }
    /// 調整モード（直線・曲線をあとから動かす）
    @Published var editMode = false {
        didSet {
            guard editMode != oldValue else { return }
            enqueue(.finishShape)
            enqueue(.setEditMode(editMode))
            pinch.isEnabled = editMode
            twist.isEnabled = editMode
        }
    }
    @Published var drawMode: DrawMode = .free { didSet { if drawMode != oldValue { enqueue(.finishShape) } } }
    /// 曲線の曲がり具合（度）
    @Published var bend: Double = 30 { didSet { enqueue(.setBend(Float(bend))) } }
    @Published var brush: Brush = .brush
    @Published var color: Color = Color(red: 1.0, green: 0.3, blue: 0.55)
    /// レインボー（描いている途中で色が虹色に変わる）
    @Published var rainbow = false
    /// 線の太さ（半径・メートル）
    @Published var radius: Double = 0.005
    /// 指からどれだけ先に描くか（メートル）
    @Published var distance: Double = 0.35
    /// 消しゴムの大きさ（画面上の半径・pt）
    @Published var eraserSize: Double = 30

    // MARK: 状態
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    /// 直線・曲線の進み具合：0=始点待ち 1=終点待ち 2=曲線を調整中
    @Published private(set) var shapeStage = 0
    /// コピーした線があるか（ペーストボタンを出す）
    @Published private(set) var hasClipboard = false
    /// 一時保存した作品があるか
    @Published private(set) var hasSave = ArtworkStore.hasSave
    /// 保存した作品を元の場所に戻すため、部屋を認識している途中か
    @Published private(set) var restoring = false
    @Published private(set) var hasStrokes = false
    @Published private(set) var trackingMessage: String?
    @Published var toast: String?
    @Published private(set) var isRecording = false
    @Published private(set) var recordingSeconds = 0

    private var recorder: VideoRecorder?
    private var recordTimer: Timer?

    let sceneView = PaintSceneView(frame: .zero)
    private let eraserRing = UIView()
    private let pinch = UIPinchGestureRecognizer()
    private let twist = UIRotationGestureRecognizer()
    private var activeGestures = Set<ObjectIdentifier>()
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    // MARK: メイン → 描画スレッドへの受け渡し

    private struct PenSettings {
        let brush: Brush
        let color: UIColor
        let rainbow: Bool
        let radius: Float
        let distance: Float
    }

    private enum Command {
        case beginPen(CGPoint, PenSettings)
        case beginErase(CGPoint, Float)
        case move([CGPoint])
        case end
        case undo
        case redo
        case clear
        case shapeTap(CGPoint, PenSettings, DrawMode, Float)
        case setBend(Float)
        case confirmShape
        case cancelShape
        /// 曲線を調整中なら確定、始点だけなら取り消す（他のボタンを触ったとき）
        case finishShape
        case setEditMode(Bool)
        case editBegin(CGPoint)
        case pinchBegin
        case pinchScale(Float)
        case twist(Float)
        case pinchEnd
        case paste
        case save
        /// 保存した作品を置く準備（relocalize: 部屋を認識してから元の場所に置く）
        case beginRestore(SavedArtwork, relocalize: Bool)
        case restoreInFront
        case cancelRestore
    }

    private let lock = NSLock()
    private var pending: [Command] = []
    private var viewportSize: CGSize = .zero

    // MARK: 描画スレッドだけが触る状態

    private enum Action {
        case add(Stroke)
        case erase(removed: [Stroke], added: [Stroke])
    }

    private var strokes: [Stroke] = []
    private var undoStack: [Action] = []
    private var redoStack: [Action] = []
    private var shape: ShapeState?

    // 調整モード
    /// rotate: 回転ハンドル（中心・回転軸・つかんだときの画面上の角度）
    /// tilt: 奥行き回転ハンドル（中心・画面の上方向・右方向・つかんだ画面位置）
    /// pitch: 手前・奥だけに倒すハンドル（中心・画面の右方向・つかんだ画面位置）
    private enum DragKind {
        case handle(Int), body, pinch(V3), rotate(V3, V3, Float), tilt(V3, V3, V3, CGPoint), pitch(V3, V3, CGPoint)
        /// 横回転：左右ドラッグで縦軸まわり（コマのように）
        case yaw(V3, V3, CGPoint)
    }
    private struct DragState {
        let kind: DragKind
        let original: Stroke
        /// 直線・曲線なら形、フリーハンドなら nil
        let start: ShapeParams?
        let grab: V3
        var preview: Stroke?
    }
    private var editing = false
    private var selected: Stroke?
    private var pendingDeselect = false
    private var gestureScale: Float = 1
    private var gestureAngle: Float = 0
    private var gestureAxis = V3(0, 0, -1)
    private var drag: DragState?
    private var handleNodes: [SCNNode] = []
    private var rotateNode: SCNNode?
    private var deleteNode: SCNNode?
    private var tiltNode: SCNNode?
    private var copyNode: SCNNode?
    /// コピーした線と、コピーしたときのカメラからの奥行き
    private var clipboard: (stroke: Stroke, depth: Float)?
    /// 回転中は ↻ と奥行き回転のハンドルを動かさない（つかんだときの位置で固定）
    private var frozenHandles: (rotate: V3, pitch: V3, tilt: V3)?
    private var pitchNode: SCNNode?
    private var pasteNode: SCNNode?
    /// 指で押している操作アイコン（グレーにする）
    private var pressedIcon: SCNNode?
    // 再開待ちの作品（描画スレッド）
    private var pendingRestore: (art: SavedArtwork, relocalize: Bool)?
    private var sawRelocalizing = false
    private var restoreArmTime: CFTimeInterval = 0
    /// 指を離したときに行う操作
    private enum IconAction { case copy, paste, delete }
    private var pendingIconAction: IconAction?
    private var bendDegrees: Float = 30
    private var current: Stroke?
    private var penSettings: PenSettings?
    private var erasing = false
    private var eraseRadius: Float = 30
    private var eraseRemoved: [Stroke] = []
    private var eraseAdded: [Stroke] = []
    private var heldLocation: CGPoint?

    override init() {
        super.init()
        sceneView.scene = SCNScene()
        sceneView.delegate = self
        sceneView.autoenablesDefaultLighting = true
        sceneView.automaticallyUpdatesLighting = true
        sceneView.antialiasingMode = .multisampling2X
        sceneView.preferredFramesPerSecond = 60
        sceneView.onTouch = { [weak self] phase, pts in self?.handleTouch(phase, pts) }
        pinch.addTarget(self, action: #selector(handlePinch(_:)))
        pinch.isEnabled = false
        pinch.delegate = self
        sceneView.addGestureRecognizer(pinch)
        twist.addTarget(self, action: #selector(handleTwist(_:)))
        twist.isEnabled = false
        twist.delegate = self
        sceneView.addGestureRecognizer(twist)
        sceneView.onLayout = { [weak self] size in
            guard let self else { return }
            self.lock.lock(); self.viewportSize = size; self.lock.unlock()
        }

        eraserRing.isUserInteractionEnabled = false
        eraserRing.isHidden = true
        eraserRing.layer.borderColor = UIColor.white.cgColor
        eraserRing.layer.borderWidth = 2
        eraserRing.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        sceneView.addSubview(eraserRing)
        haptic.prepare()
    }

    // MARK: セッション

    private func makeConfig() -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.environmentTexturing = .automatic
        return config
    }

    func start() {
        guard ARWorldTrackingConfiguration.isSupported else {
            trackingMessage = "この端末はARに対応していません"
            return
        }
        sceneView.session.run(makeConfig())
    }

    func pause() {
        if isRecording { stopRecording() }
        sceneView.session.pause()
    }

    // MARK: 録画（メインスレッド）

    func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        guard let device = sceneView.device,
              let rec = VideoRecorder(device: device, scene: sceneView.scene, viewSize: sceneView.bounds.size) else {
            showToast("録画を開始できませんでした")
            return
        }
        lock.lock(); recorder = rec; lock.unlock()
        isRecording = true
        recordingSeconds = 0
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        recordTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.recordingSeconds += 1
        }
    }

    private func stopRecording() {
        lock.lock(); let rec = recorder; recorder = nil; lock.unlock()
        recordTimer?.invalidate()
        recordTimer = nil
        isRecording = false
        guard let rec else { return }
        showToast("動画を保存しています…")
        rec.stop { [weak self] url in
            guard let url else {
                DispatchQueue.main.async { self?.showToast("動画を保存できませんでした") }
                return
            }
            VideoRecorder.saveToPhotos(url) { ok in
                DispatchQueue.main.async {
                    self?.showToast(ok ? "動画を写真に保存しました" : "写真への保存が許可されていません")
                }
            }
        }
    }

    // MARK: 一時保存・再開（メインスレッド）

    /// 今の作品と部屋の形を保存する
    func saveArtwork() { enqueue(.save) }

    /// 保存した作品を開く。部屋の形があれば、その部屋を認識したときに元の場所に置く
    func openSaved() {
        guard let loaded = ArtworkStore.read() else {
            showToast("保存した作品が見つかりません")
            return
        }
        let (art, map) = loaded
        editMode = false
        enqueue(.clear)
        let config = makeConfig()
        config.initialWorldMap = map
        sceneView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        enqueue(.beginRestore(art, relocalize: map != nil))
        restoring = map != nil
        if map == nil { showToast("部屋の情報がないので、作品を目の前に置きます") }
    }

    /// 元の場所が見つからないとき：保存したときの見え方のまま、目の前に置く
    func placeSavedInFront() {
        sceneView.session.run(makeConfig(), options: [.resetTracking, .removeExistingAnchors])
        enqueue(.restoreInFront)
        restoring = false
    }

    func cancelRestore() {
        enqueue(.cancelRestore)
        sceneView.session.run(makeConfig(), options: [.resetTracking, .removeExistingAnchors])
        restoring = false
    }

    func resetWorld() {
        enqueue(.clear)
        sceneView.session.run(makeConfig(), options: [.resetTracking, .removeExistingAnchors])
    }

    // MARK: 操作（メインスレッド）

    func undo() { enqueue(.undo) }
    func redo() { enqueue(.redo) }
    func confirmCurve() { enqueue(.confirmShape) }
    func paste() { enqueue(.paste) }
    func cancelShape() { enqueue(.cancelShape) }
    func clear() { enqueue(.clear) }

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

    private func enqueue(_ c: Command) {
        lock.lock()
        pending.append(c)
        lock.unlock()
    }

    private func handleTouch(_ phase: PaintSceneView.Phase, _ pts: [CGPoint]) {
        guard let last = pts.last else { return }
        switch phase {
        case .began:
            if editMode {
                enqueue(.editBegin(last))
            } else if tool == .pen {
                let s = PenSettings(brush: brush, color: UIColor(color), rainbow: rainbow,
                                    radius: Float(radius), distance: Float(distance))
                if drawMode == .free {
                    enqueue(.beginPen(last, s))
                } else {
                    enqueue(.shapeTap(last, s, drawMode, Float(bend)))
                }
                haptic.impactOccurred()
            } else {
                moveRing(to: last)
                eraserRing.isHidden = false
                enqueue(.beginErase(last, Float(eraserSize)))
            }
        case .moved:
            if !editMode && tool == .pen && drawMode != .free { return }
            if !eraserRing.isHidden { moveRing(to: last) }
            enqueue(.move(pts))
        case .ended:
            eraserRing.isHidden = true
            enqueue(.end)
        }
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began: gestureBegan(g)
        case .changed: enqueue(.pinchScale(Float(g.scale)))
        case .ended, .cancelled, .failed: gestureEnded(g)
        default: break
        }
    }

    /// 2本指でひねって回転
    /// つまむ（拡大縮小）とひねる（回転）を同時に使えるように
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (g === pinch && other === twist) || (g === twist && other === pinch)
    }

    @objc private func handleTwist(_ g: UIRotationGestureRecognizer) {
        switch g.state {
        case .began: gestureBegan(g)
        case .changed: enqueue(.twist(Float(g.rotation)))
        case .ended, .cancelled, .failed: gestureEnded(g)
        default: break
        }
    }

    // つまむ・ひねるは同時に使えるので、両方終わったときに確定する
    private func gestureBegan(_ g: UIGestureRecognizer) {
        if activeGestures.isEmpty { enqueue(.pinchBegin) }
        activeGestures.insert(ObjectIdentifier(g))
    }

    private func gestureEnded(_ g: UIGestureRecognizer) {
        guard activeGestures.remove(ObjectIdentifier(g)) != nil else { return }
        if activeGestures.isEmpty { enqueue(.pinchEnd) }
    }

    private func moveRing(to p: CGPoint) {
        let s = CGFloat(eraserSize)
        eraserRing.frame = CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)
        eraserRing.layer.cornerRadius = s
    }

    // MARK: 描画スレッド（毎コマ、描画の直前に呼ばれる）

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        let cmds = pending
        pending.removeAll()
        let size = viewportSize
        lock.unlock()

        let ray = sceneView.session.currentFrame.flatMap { CameraRay(frame: $0, size: size) }
        var changed = false

        for c in cmds {
            switch c {
            case .beginPen(let p, let s):
                endStroke()
                finishErase()
                heldLocation = p
                penSettings = s
                if let ray { beginStroke(s, ray: ray) }
                addPoint(at: p, ray: ray)
            case .beginErase(let p, let size):
                endStroke()
                finishErase()
                heldLocation = p
                erasing = true
                eraseRadius = size
                eraseRemoved = []
                eraseAdded = []
                if erase(at: p, ray: ray) { changed = true }
            case .move(let pts):
                heldLocation = pts.last ?? heldLocation
                if current != nil {
                    pts.forEach { addPoint(at: $0, ray: ray) }
                } else if erasing {
                    for p in pts where erase(at: p, ray: ray) { changed = true }
                } else if drag != nil, let p = pts.last {
                    updateDrag(to: p, ray: ray)
                }
            case .end:
                heldLocation = nil
                if current != nil { endStroke(); changed = true }
                if erasing { finishErase(); changed = true }
                if pendingDeselect { selected = nil; pendingDeselect = false }
                if let act = pendingIconAction {
                    pendingIconAction = nil
                    pressedIcon = nil
                    if performIconAction(act, ray: ray) { changed = true }
                }
                // 2本指の操作中は、1本目の指が離れても確定しない（pinchEnd で確定）
                if let d = drag {
                    if case .pinch = d.kind {} else if commitDrag() { changed = true }
                }
            case .setEditMode(let on):
                editing = on
                if !on { cancelDrag(); selected = nil }
            case .editBegin(let p):
                heldLocation = nil
                if editBegin(at: p, ray: ray) { changed = true }
            case .pinchBegin:
                pinchBegin(ray: ray)
            case .pinchScale(let k):
                gestureScale = k
                applyGesture()
            case .twist(let a):
                gestureAngle = a
                applyGesture()
            case .save:
                saveArtwork(ray: ray)
            case .beginRestore(let art, let relocalize):
                pendingRestore = (art, relocalize)
                sawRelocalizing = false
                restoreArmTime = CACurrentMediaTime() + 0.6
            case .restoreInFront:
                if let pr = pendingRestore { pendingRestore = (pr.art, false) }
                restoreArmTime = CACurrentMediaTime() + 0.6
            case .cancelRestore:
                pendingRestore = nil
            case .paste:
                if pasteClipboard(ray: ray) { changed = true }
            case .pinchEnd:
                if case .pinch = drag?.kind, commitDrag() { changed = true }
            case .undo:
                // 調整中の曲線は確定してから戻す（＝その曲線が取り消され、1つ進むで戻せる）
                finishPendingShape()
                undoLast()
                changed = true
            case .redo:
                finishPendingShape()
                redoLast()
                changed = true
            case .clear:
                cancelShapeState()
                current?.node.removeFromParentNode()
                current = nil
                strokes.forEach { $0.node.removeFromParentNode() }
                strokes.removeAll()
                undoStack.removeAll()
                redoStack.removeAll()
                changed = true
            case .shapeTap(let p, let s, let mode, let b):
                bendDegrees = b
                if shapeTap(at: p, settings: s, mode: mode, ray: ray) { changed = true }
            case .setBend(let b):
                bendDegrees = b
                updateShapePreview()
            case .confirmShape:
                if commitCurve() { changed = true }
            case .cancelShape:
                cancelShapeState()
            case .finishShape:
                finishPendingShape()
                changed = true
            }
        }

        // 指を止めたままスマホを動かしても描ける／消せる
        if let loc = heldLocation {
            if current == nil, let s = penSettings, !erasing, let ray {
                // 最初のコマでカメラが取れなかった場合
                beginStroke(s, ray: ray)
            }
            if current != nil {
                addPoint(at: loc, ray: ray)
            } else if erasing, erase(at: loc, ray: ray) {
                changed = true
            }
        }
        current?.flush()

        if let sel = selected, drag == nil, !strokes.contains(where: { $0 === sel }) {
            selected = nil
        }
        updateHandles(ray: ray)

        if changed || current?.brush.isVoxel == true || drag?.preview?.brush.isVoxel == true || shape?.preview?.brush.isVoxel == true {
            resolveVoxels()
        }
        if tryRestore() { changed = true }

        if changed { publishFlags() }
    }

    private struct VoxelKey: Hashable {
        let grid: Int
        let cell: SIMD3<Int32>
    }

    /// 同じマスに複数のブロックがあるときは、後から置いたものだけ表示する
    /// （ぴったり重なった面がちらつくのを防ぐ）
    private func resolveVoxels() {
        var list = strokes.filter { $0.brush.isVoxel && !$0.node.isHidden }
        if let p = drag?.preview, p.brush.isVoxel { list.append(p) }
        if let c = current, c.brush.isVoxel { list.append(c) }
        if let p = shape?.preview, p.brush.isVoxel { list.append(p) }
        guard list.count > 1 || list.contains(where: { !$0.hiddenVoxels.isEmpty }) else { return }
        list.sort { $0.order < $1.order }

        var owner: [VoxelKey: ObjectIdentifier] = [:]
        var cellsOf: [ObjectIdentifier: [SIMD3<Int32>]] = [:]
        for s in list {
            let cells = s.voxelCells()
            cellsOf[ObjectIdentifier(s)] = cells
            for c in cells { owner[VoxelKey(grid: s.voxelGrid, cell: c)] = ObjectIdentifier(s) }
        }
        for s in list {
            let id = ObjectIdentifier(s)
            var hidden = Set<SIMD3<Int32>>()
            for c in cellsOf[id] ?? [] where owner[VoxelKey(grid: s.voxelGrid, cell: c)] != id {
                hidden.insert(c)
            }
            s.setHiddenVoxels(hidden)
        }
    }

    private func publishFlags() {
        let undo = !undoStack.isEmpty
        let redo = !redoStack.isEmpty
        let has = !strokes.isEmpty
        DispatchQueue.main.async {
            if self.canUndo != undo { self.canUndo = undo }
            if self.canRedo != redo { self.canRedo = redo }
            if self.hasStrokes != has { self.hasStrokes = has }
        }
    }

    private func beginStroke(_ s: PenSettings, ray: CameraRay) {
        // カリグラフィのペン先は画面に対して45°
        let stroke = Stroke(brush: s.brush, color: s.color, radius: s.radius, nib: nibVector(ray),
                            rainbow: s.rainbow)
        sceneView.scene.rootNode.addChildNode(stroke.node)
        current = stroke
    }

    private func endStroke() {
        penSettings = nil
        guard let stroke = current else { return }
        current = nil
        if stroke.points.isEmpty {
            stroke.node.removeFromParentNode()
            return
        }
        stroke.finish()
        recordAdd(stroke)
    }

    private func recordAdd(_ stroke: Stroke) {
        strokes.append(stroke)
        undoStack.append(.add(stroke))
        redoStack.removeAll()
    }

    private func nibVector(_ ray: CameraRay) -> V3 {
        let c = cos(Float.pi / 4), sn = sin(Float.pi / 4)
        return safeNormalize(ray.right * c + ray.up * sn, V3(1, 0, 0))
    }

    private func addPoint(at screen: CGPoint, ray: CameraRay?) {
        guard let stroke = current, let ray, let s = penSettings else { return }
        let dir = ray.direction(at: screen)
        let p = ray.origin + dir * s.distance
        let minSpacing = max(0.0015, stroke.radius * 0.6)
        if let lastP = stroke.lastPoint, simd_distance(lastP, p) < minSpacing { return }
        stroke.add(p, view: dir)
    }

    private func redoLast() {
        guard let action = redoStack.popLast() else { return }
        switch action {
        case .add(let s):
            sceneView.scene.rootNode.addChildNode(s.node)
            strokes.append(s)
        case .erase(let removed, let added):
            for s in removed {
                s.node.removeFromParentNode()
                strokes.removeAll { $0 === s }
            }
            for s in added {
                sceneView.scene.rootNode.addChildNode(s.node)
                strokes.append(s)
            }
        }
        undoStack.append(action)
    }

    // MARK: 直線・曲線（描画スレッド）

    private struct ShapeState {
        let mode: DrawMode
        let settings: PenSettings
        let start: V3
        let nib: V3
        let marker: SCNNode
        var end: V3?
        var origin: V3
        var preview: Stroke?
    }

    private func makeMarker(at p: V3, _ s: PenSettings) -> SCNNode {
        let sphere = SCNSphere(radius: CGFloat(max(s.radius * 1.3, 0.004)))
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = s.rainbow ? UIColor.red : s.color
        sphere.materials = [m]
        let n = SCNNode(geometry: sphere)
        n.simdPosition = p
        sceneView.scene.rootNode.addChildNode(n)
        return n
    }

    /// タップ処理。線が確定したら true
    private func shapeTap(at screen: CGPoint, settings s: PenSettings, mode: DrawMode, ray: CameraRay?) -> Bool {
        guard let ray else { return false }
        let p = ray.origin + ray.direction(at: screen) * s.distance
        var committed = false

        // 曲線を調整中にタップしたら、その曲線を確定して新しい始点にする
        if shape?.end != nil {
            committed = commitCurve()
        }

        if let sh = shape, sh.end == nil, sh.mode == mode {
            if mode == .line {
                let st = makeShapeStroke(sh, end: p, bend: 0, origin: ray.origin)
                sh.marker.removeFromParentNode()
                shape = nil
                sceneView.scene.rootNode.addChildNode(st.node)
                recordAdd(st)
                committed = true
            } else {
                shape?.end = p
                shape?.origin = ray.origin
                updateShapePreview()
            }
        } else {
            cancelShapeState()
            shape = ShapeState(mode: mode, settings: s, start: p, nib: nibVector(ray),
                               marker: makeMarker(at: p, s), end: nil, origin: ray.origin, preview: nil)
        }
        publishShapeStage()
        return committed
    }

    private func updateShapePreview() {
        guard let sh = shape, let end = sh.end else { return }
        sh.preview?.node.removeFromParentNode()
        let st = makeShapeStroke(sh, end: end, bend: bendDegrees, origin: sh.origin)
        sceneView.scene.rootNode.addChildNode(st.node)
        shape?.preview = st
    }

    /// 調整中の曲線を確定。確定したら true
    private func commitCurve() -> Bool {
        guard let sh = shape, sh.end != nil, let st = sh.preview else { return false }
        sh.marker.removeFromParentNode()
        shape = nil
        recordAdd(st)
        publishShapeStage()
        return true
    }

    /// 調整中の曲線があれば確定し、始点だけのときは取り消す
    private func finishPendingShape() {
        if shape?.end != nil {
            _ = commitCurve()
        } else {
            cancelShapeState()
        }
    }

    private func cancelShapeState() {
        guard let sh = shape else { return }
        sh.marker.removeFromParentNode()
        sh.preview?.node.removeFromParentNode()
        shape = nil
        publishShapeStage()
    }

    private func publishShapeStage() {
        let stage = shape == nil ? 0 : (shape?.end == nil ? 1 : 2)
        DispatchQueue.main.async {
            if self.shapeStage != stage { self.shapeStage = stage }
        }
    }

    /// 始点→終点の線を作る。bend は端での曲がり角（度）、0で直線
    private func makeShapeStroke(_ sh: ShapeState, end b: V3, bend: Float, origin: V3) -> Stroke {
        let s = sh.settings
        let a = sh.start
        let chord = b - a
        let len = simd_length(chord)
        let mid = (a + b) * 0.5
        let viewDir = safeNormalize(mid - origin, V3(0, 0, -1))
        let perp = safeNormalize(simd_cross(viewDir, chord), V3(0, 1, 0))
        let h = len * 0.5 * tan(max(-80, min(80, bend)) * .pi / 180)
        let c = mid + perp * h

        let sp = ShapeParams(a: a, b: b, c: c, isCurve: sh.mode == .curve, origin: origin)
        return Stroke.shape(sp, brush: s.brush, color: s.color, radius: s.radius, nib: sh.nib,
                            rainbow: s.rainbow)
    }

    // MARK: 調整モード（描画スレッド）

    /// 選んだ線の〇の位置：直線は両端、曲線は両端と真ん中
    private func handlePoints(_ sp: ShapeParams) -> [V3] {
        sp.isCurve ? [sp.a, sp.b, sp.mid] : [sp.a, sp.b]
    }

    /// 画面上で線にどれだけ近いか（pt）
    private func screenDistance(to s: Stroke, from p: CGPoint, ray: CameraRay) -> CGFloat {
        let pts = s.points
        guard !pts.isEmpty else { return .infinity }
        let step = max(1, pts.count / 300)
        var best = CGFloat.infinity
        var i = 0
        while i < pts.count {
            if let q = ray.screen(pts[i]) {
                best = min(best, hypot(q.x - p.x, q.y - p.y))
            }
            i += step
        }
        return best
    }

    /// 線の〇の位置：直線・曲線はその形の点、フリーハンドは両端
    private func handlePoints(for s: Stroke) -> [V3] {
        if let sp = s.shapeParams { return handlePoints(sp) }
        guard let f = s.points.first, let l = s.points.last else { return [] }
        return s.points.count > 1 ? [f, l] : [f]
    }

    /// 線が削除されたら true
    @discardableResult
    private func editBegin(at p: CGPoint, ray: CameraRay?) -> Bool {
        pendingDeselect = false
        pendingIconAction = nil
        pressedIcon = nil
        guard editing, let ray else { return false }

        // ゴミ箱をタップしたら、選んでいる線を削除（1つ戻るで戻せる）
        if let sel = selected, let dh = deleteHandleScreen(for: sel, ray: ray),
           hypot(dh.x - p.x, dh.y - p.y) < 30 {
            pendingIconAction = .delete
            pressedIcon = deleteNode
            return false
        }

        // コピーをタップしたか
        if let sel = selected, let cp = copyHandleScreen(for: sel, ray: ray),
           hypot(cp.x - p.x, cp.y - p.y) < 30 {
            pendingIconAction = .copy
            pressedIcon = copyNode
            return false
        }

        // 手前・奥ハンドルをつかんだか
        if let sel = selected, let ph = pitchHandleScreen(for: sel, ray: ray),
           hypot(ph.x - p.x, ph.y - p.y) < 30 {
            let c = center(of: sel)
            freezeSideHandles(for: sel, ray: ray)
            pressedIcon = pitchNode
            drag = DragState(kind: .pitch(c, ray.right, p), original: sel, start: sel.shapeParams,
                             grab: c, preview: nil)
            return false
        }

        // 奥行き回転ハンドルをつかんだか
        if let sel = selected, let th = tiltHandleScreen(for: sel, ray: ray),
           hypot(th.x - p.x, th.y - p.y) < 30 {
            let c = center(of: sel)
            freezeSideHandles(for: sel, ray: ray)
            pressedIcon = tiltNode
            drag = DragState(kind: .tilt(c, ray.up, ray.right, p), original: sel, start: sel.shapeParams,
                             grab: c, preview: nil)
            return false
        }

        // ペーストをタップしたか（コピーしていないときは何もしない）
        if let sel = selected, let pp = sideHandleScreens(for: sel, ray: ray)?.paste,
           hypot(pp.x - p.x, pp.y - p.y) < 30 {
            pendingIconAction = .paste
            pressedIcon = pasteNode
            return false
        }

        // 横回転ハンドルをつかんだか（左右ドラッグでコマのように回る）
        if let sel = selected, let rh = rotateHandleScreen(for: sel, ray: ray),
           hypot(rh.x - p.x, rh.y - p.y) < 30 {
            let c = center(of: sel)
            freezeSideHandles(for: sel, ray: ray)
            pressedIcon = rotateNode
            drag = DragState(kind: .yaw(c, ray.up, p), original: sel, start: sel.shapeParams,
                             grab: c, preview: nil)
            return false
        }

        // 選んでいる線の〇をつかんだか
        if let sel = selected {
            for (i, h) in handlePoints(for: sel).enumerated() {
                if let q = ray.screen(h), hypot(q.x - p.x, q.y - p.y) < 30 {
                    drag = DragState(kind: .handle(i), original: sel, start: sel.shapeParams, grab: h, preview: nil)
                    return false
                }
            }
            // 線そのものをつかんだら全体を動かす
            if screenDistance(to: sel, from: p, ray: ray) < 24 {
                let ref = sel.shapeParams?.mid ?? sel.points[sel.points.count / 2]
                let grab = ray.point(at: p, depth: ray.depth(of: ref))
                drag = DragState(kind: .body, original: sel, start: sel.shapeParams, grab: grab, preview: nil)
                return false
            }
        }

        // タップした近くの線を選ぶ
        var best: (Stroke, CGFloat)?
        for s in strokes where !s.points.isEmpty {
            let d = screenDistance(to: s, from: p, ray: ray)
            if d < 28, d < (best?.1 ?? .infinity) { best = (s, d) }
        }
        if let b = best?.0 {
            selected = b
        } else {
            // 何もない所に触れただけでは選択を外さない（2本指の拡大縮小のため）。
            // 指を離したとき（タップ）に外す
            pendingDeselect = true
        }
        return false
    }

    // MARK: 2本指で拡大・縮小（描画スレッド）

    private func center(of s: Stroke) -> V3 {
        guard var lo = s.points.first else { return .zero }
        var hi = lo
        for p in s.points { lo = simd_min(lo, p); hi = simd_max(hi, p) }
        return (lo + hi) * 0.5
    }

    private func pinchBegin(ray: CameraRay?) {
        pendingDeselect = false
        pendingIconAction = nil
        pressedIcon = nil
        cancelDrag()
        gestureScale = 1
        gestureAngle = 0
        gestureAxis = ray?.forward ?? V3(0, 0, -1)
        guard editing, let sel = selected, !sel.points.isEmpty else { return }
        let c = center(of: sel)
        drag = DragState(kind: .pinch(c), original: sel, start: sel.shapeParams, grab: c, preview: nil)
    }

    private func applyGesture() {
        guard let d = drag, case .pinch(let c) = d.kind else { return }
        let q = simd_quatf(angle: gestureAngle, axis: safeNormalize(gestureAxis, V3(0, 0, -1)))
        applyTransform(center: c, scale: gestureScale, rotation: q)
    }

    /// 線全体を中心まわりに回転・拡大縮小したものを作って表示する（太さも一緒に拡大縮小）
    private func applyTransform(center c: V3, scale: Float, rotation rot: simd_quatf) {
        guard var d = drag else { return }
        let k = max(0.05, min(20, scale))
        func tf(_ p: V3) -> V3 { c + rot.act(p - c) * k }
        let newRadius = max(0.0005, d.original.radius * k)
        let st: Stroke
        if var sp = d.start {
            sp.a = tf(sp.a)
            sp.b = tf(sp.b)
            sp.c = tf(sp.c)
            sp.origin = c + rot.act(sp.origin - c)
            st = d.original.reshaped(sp, radius: newRadius)
        } else {
            let o = d.original
            st = Stroke(fragmentOf: o, points: o.points.map(tf), views: o.views.map { rot.act($0) },
                        hues: o.hues, radius: newRadius)
        }
        d.original.node.isHidden = true
        d.preview?.node.removeFromParentNode()
        sceneView.scene.rootNode.addChildNode(st.node)
        d.preview = st
        drag = d
    }

    /// 画面上でのハンドルの丸の直径（pt）
    private func handleDiameter(for s: Stroke, at rh: CGPoint, ray: CameraRay) -> CGFloat {
        let world = ray.point(at: rh, depth: max(0.1, ray.depth(of: center(of: s))))
        let scaleW = max(0.05, simd_distance(world, ray.origin)) * 0.06
        if let a = ray.screen(world), let b = ray.screen(world + ray.right * (scaleW * 0.81)) {
            return max(20, hypot(b.x - a.x, b.y - a.y))
        }
        return 36
    }

    /// ↻ の右に [コピー][奥行き回転][ゴミ箱] を並べる（右にはみ出すときは ↻ の左に同じ並びで）
    /// 1列に [↻]（すき間）[コピー][手前・奥][奥行き回転][ゴミ箱] を並べる
    private func sideHandleScreens(for s: Stroke, ray: CameraRay)
        -> (copy: CGPoint, pitch: CGPoint, tilt: CGPoint, delete: CGPoint, paste: CGPoint)? {
        guard let rh = rotateHandleScreen(for: s, ray: ray) else { return nil }
        let d = handleDiameter(for: s, at: rh, ray: ray)
        func at(_ k: CGFloat) -> CGPoint { CGPoint(x: rh.x + d * k, y: rh.y) }
        // [横回転][縦回転][立体回転][コピー][ペースト][削除] を等間隔に
        return (at(3.9), at(1.3), at(2.6), at(6.5), at(5.2))
    }

    /// 手前・奥にだけ倒すハンドル
    private func pitchHandleScreen(for s: Stroke, ray: CameraRay) -> CGPoint? {
        sideHandleScreens(for: s, ray: ray)?.pitch
    }

    private func copyHandleScreen(for s: Stroke, ray: CameraRay) -> CGPoint? {
        sideHandleScreens(for: s, ray: ray)?.copy
    }

    // MARK: 一時保存・再開（描画スレッド）

    private func saveArtwork(ray: CameraRay?) {
        let list = strokes.filter { !$0.points.isEmpty }.sorted { $0.order < $1.order }
        guard !list.isEmpty else {
            DispatchQueue.main.async { self.showToast("保存する線がありません") }
            return
        }
        let o = ray?.origin ?? V3(repeating: 0)
        let f = ray?.forward ?? V3(0, 0, -1)
        let art = SavedArtwork(strokes: list.map { $0.saved() }, camera: [o.x, o.y, o.z, f.x, f.y, f.z])
        DispatchQueue.main.async {
            self.showToast("保存しています…")
            self.sceneView.session.getCurrentWorldMap { map, _ in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try ArtworkStore.write(art, map: map)
                        DispatchQueue.main.async {
                            self.hasSave = true
                            self.showToast(map != nil
                                ? "保存しました（再開時に元の場所へ戻せます）"
                                : "作品を保存しました（部屋の情報が足りないため、再開時は目の前に置きます）")
                        }
                    } catch {
                        DispatchQueue.main.async { self.showToast("保存できませんでした") }
                    }
                }
            }
        }
    }

    /// 再開待ちの作品を置けるようになったら置く。置いたら true
    private func tryRestore() -> Bool {
        guard let pr = pendingRestore, CACurrentMediaTime() >= restoreArmTime,
              let frame = sceneView.session.currentFrame else { return false }
        let state = frame.camera.trackingState
        if case .limited(.relocalizing) = state { sawRelocalizing = true }
        guard case .normal = state else { return false }
        if pr.relocalize && !sawRelocalizing { return false }

        lock.lock(); let size = viewportSize; lock.unlock()
        var tf: (V3) -> V3 = { $0 }
        var rot = simd_quatf(angle: 0, axis: V3(0, 1, 0))
        if !pr.relocalize, let ray = CameraRay(frame: frame, size: size), pr.art.camera.count >= 6 {
            // 保存したときのカメラから見た位置関係のまま、今のカメラの前に置く（上下の向きは保つ）
            let c = pr.art.camera
            let p0 = V3(c[0], c[1], c[2]), f0 = V3(c[3], c[4], c[5])
            let h0 = atan2(f0.x, f0.z), h1 = atan2(ray.forward.x, ray.forward.z)
            let q = simd_quatf(angle: h1 - h0, axis: V3(0, 1, 0))
            let p1 = ray.origin
            tf = { q.act($0 - p0) + p1 }
            rot = q
        }

        var added: [Stroke] = []
        for s in pr.art.strokes {
            if let st = Stroke.restored(s, move: tf, turn: rot) {
                sceneView.scene.rootNode.addChildNode(st.node)
                added.append(st)
            }
        }
        strokes.append(contentsOf: added)
        undoStack.removeAll()
        redoStack.removeAll()
        selected = nil
        pendingRestore = nil
        let msg = pr.relocalize ? "作品を元の場所に戻しました" : "作品を目の前に置きました"
        DispatchQueue.main.async {
            self.restoring = false
            self.showToast(msg)
        }
        return true
    }

    /// コピー・ペースト・削除（指を離したときに行う）。線が増減したら true
    private func performIconAction(_ act: IconAction, ray: CameraRay?) -> Bool {
        guard let sel = selected else { return false }
        switch act {
        case .copy:
            let depth = ray.map { max(0.1, $0.depth(of: center(of: sel))) } ?? 0.35
            clipboard = (sel, depth)
            DispatchQueue.main.async {
                self.hasClipboard = true
                self.showToast("コピーしました。ペーストのアイコンで画面の真ん中に貼り付けます")
            }
            return false
        case .paste:
            return pasteClipboard(ray: ray)
        case .delete:
            sel.node.removeFromParentNode()
            strokes.removeAll { $0 === sel }
            undoStack.append(.erase(removed: [sel], added: []))
            redoStack.removeAll()
            selected = nil
            return true
        }
    }

    /// コピーした線を、画面の真ん中（コピーしたときと同じ奥行き）に貼り付ける
    private func pasteClipboard(ray: CameraRay?) -> Bool {
        guard editing, let clip = clipboard, let ray else { return false }
        let mid = CGPoint(x: ray.size.width / 2, y: ray.size.height / 2)
        let target = ray.point(at: mid, depth: clip.depth)
        let st = Stroke(copyOf: clip.stroke, offset: target - center(of: clip.stroke))
        sceneView.scene.rootNode.addChildNode(st.node)
        recordAdd(st)
        selected = st
        return true
    }

    private func deleteHandleScreen(for s: Stroke, ray: CameraRay) -> CGPoint? {
        sideHandleScreens(for: s, ray: ray)?.delete
    }

    /// 奥行き回転ハンドル：ゴミ箱の左隣
    private func tiltHandleScreen(for s: Stroke, ray: CameraRay) -> CGPoint? {
        sideHandleScreens(for: s, ray: ray)?.tilt
    }

    private func freezeSideHandles(for s: Stroke, ray: CameraRay) {
        let depth = max(0.1, ray.depth(of: center(of: s)))
        guard let rh = rotateHandleScreen(for: s, ray: ray),
              let side = sideHandleScreens(for: s, ray: ray) else {
            frozenHandles = nil
            return
        }
        frozenHandles = (ray.point(at: rh, depth: depth), ray.point(at: side.pitch, depth: depth),
                         ray.point(at: side.tilt, depth: depth))
    }

    /// 回転ハンドル（↻）の画面上の位置：線の上側、少し離れた所
    private func rotateHandleScreen(for s: Stroke, ray: CameraRay) -> CGPoint? {
        let pts = s.points
        guard !pts.isEmpty else { return nil }
        let step = max(1, pts.count / 200)
        var minY = CGFloat.infinity, minX = CGFloat.infinity, maxX = -CGFloat.infinity
        var i = 0
        while i < pts.count {
            if let q = ray.screen(pts[i]) {
                minY = min(minY, q.y); minX = min(minX, q.x); maxX = max(maxX, q.x)
            }
            i += step
        }
        guard minY.isFinite else { return nil }
        // ハンドルの列（幅は丸 約6.1個分）を線の真ん中にそろえ、画面からはみ出さないようにずらす
        let y = max(70, minY - 48)
        let cx = (minX + maxX) / 2
        let d = handleDiameter(for: s, at: CGPoint(x: cx, y: y), ray: ray)
        let span = d * 6.5
        let margin = d * 0.7
        let x0 = min(max(cx - span / 2, margin), max(margin, ray.size.width - margin - span))
        return CGPoint(x: x0, y: y)
    }

    private func updateDrag(to p: CGPoint, ray: CameraRay?) {
        guard var d = drag, let ray else { return }
        if case .rotate(let c, let axis, let a0) = d.kind {
            guard let sc = ray.screen(c) else { return }
            let a = Float(atan2(p.y - sc.y, p.x - sc.x))
            applyTransform(center: c, scale: 1,
                           rotation: simd_quatf(angle: a - a0, axis: safeNormalize(axis, V3(0, 0, -1))))
            return
        }
        if case .yaw(let c, let up, let p0) = d.kind {
            // 左右ドラッグだけ：縦軸まわりに回す（右へドラッグで手前側が右へ）
            let q = simd_quatf(angle: Float(p.x - p0.x) * 0.012, axis: safeNormalize(up, V3(0, 1, 0)))
            applyTransform(center: c, scale: 1, rotation: q)
            return
        }
        if case .pitch(let c, let right, let p0) = d.kind {
            // 上下ドラッグだけ：横軸まわりに手前・奥へ倒す
            let q = simd_quatf(angle: Float(p.y - p0.y) * 0.012, axis: safeNormalize(right, V3(1, 0, 0)))
            applyTransform(center: c, scale: 1, rotation: q)
            return
        }
        if case .tilt(let c, let up, let right, let p0) = d.kind {
            // 左右ドラッグ：縦軸まわり（手前が左右へ）、上下ドラッグ：横軸まわり（手前が上下へ）
            let perPoint: Float = 0.012
            let yaw = simd_quatf(angle: Float(p.x - p0.x) * perPoint, axis: safeNormalize(up, V3(0, 1, 0)))
            let pitch = simd_quatf(angle: Float(p.y - p0.y) * perPoint, axis: safeNormalize(right, V3(1, 0, 0)))
            applyTransform(center: c, scale: 1, rotation: yaw * pitch)
            return
        }
        let target = ray.point(at: p, depth: ray.depth(of: d.grab))
        let st: Stroke

        if var sp = d.start {
            // 直線・曲線
            let chordMid0 = (sp.a + sp.b) * 0.5
            let bendOffset = sp.c - chordMid0
            switch d.kind {
            case .handle(0):
                sp.a = target
                sp.c = (sp.a + sp.b) * 0.5 + (sp.isCurve ? bendOffset : .zero)
            case .handle(1):
                sp.b = target
                sp.c = (sp.a + sp.b) * 0.5 + (sp.isCurve ? bendOffset : .zero)
            case .handle(_):
                // 真ん中の〇：曲線の真ん中がそこを通るように制御点を決める
                sp.c = target * 2 - (sp.a + sp.b) * 0.5
            case .body:
                let delta = target - d.grab
                sp.a += delta; sp.b += delta; sp.c += delta
            case .pinch, .rotate, .tilt, .pitch, .yaw:
                return
            }
            st = d.original.reshaped(sp)
        } else {
            // フリーハンド：角度は変えずに、反対の端を基準に伸び縮み／移動
            let pts = d.original.points
            guard let first = pts.first, let last = pts.last else { return }
            var newPts: [V3]
            switch d.kind {
            case .handle(let i):
                let anchor = i == 0 ? last : first
                let end0 = i == 0 ? first : last
                let axis = end0 - anchor
                let l2 = simd_length_squared(axis)
                let k = l2 > 1e-8 ? max(0.05, simd_dot(target - anchor, axis) / l2) : 1
                newPts = pts.map { anchor + ($0 - anchor) * k }
            case .body:
                let delta = target - d.grab
                newPts = pts.map { $0 + delta }
            case .pinch, .rotate, .tilt, .pitch, .yaw:
                return
            }
            st = Stroke(fragmentOf: d.original, points: newPts, views: d.original.views,
                        hues: d.original.hues)
        }

        d.original.node.isHidden = true
        d.preview?.node.removeFromParentNode()
        sceneView.scene.rootNode.addChildNode(st.node)
        d.preview = st
        drag = d
    }

    /// 調整を確定。形が変わったら true
    private func commitDrag() -> Bool {
        guard let d = drag else { return false }
        drag = nil
        frozenHandles = nil
        pressedIcon = nil
        guard let st = d.preview else {
            d.original.node.isHidden = false
            return false
        }
        d.original.node.isHidden = false
        d.original.node.removeFromParentNode()
        if let i = strokes.firstIndex(where: { $0 === d.original }) {
            strokes[i] = st
        } else {
            strokes.append(st)
        }
        undoStack.append(.erase(removed: [d.original], added: [st]))
        redoStack.removeAll()
        selected = st
        return true
    }

    private func cancelDrag() {
        guard let d = drag else { return }
        drag = nil
        frozenHandles = nil
        pressedIcon = nil
        d.preview?.node.removeFromParentNode()
        d.original.node.isHidden = false
    }

    private static let pressedGray = UIColor(white: 0.7, alpha: 1)

    private static let handleImages: (UIImage, UIImage) = {
        func make(_ fill: UIColor) -> UIImage {
            let size = CGSize(width: 64, height: 64)
            return UIGraphicsImageRenderer(size: size).image { _ in
                let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
                let path = UIBezierPath(ovalIn: r)
                fill.setFill(); path.fill()
                UIColor(white: 0.35, alpha: 1).setStroke()
                path.lineWidth = 7
                path.stroke()
            }
        }
        return (make(.white), make(UIColor(red: 1, green: 0.85, blue: 0.1, alpha: 1)))
    }()

    /// 横回転ハンドル（横長の楕円を回る矢印）
    private static let rotateImage: UIImage = orbitImage(vertical: false)

    /// 楕円を回る2本の矢印（横回転＝横長、縦回転＝縦長）。先端は線の矢じり
    private static func orbitImage(vertical: Bool) -> UIImage {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let ring = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); ring.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            ring.lineWidth = 5
            ring.stroke()

            let cx: CGFloat = 32, cy: CGFloat = 32
            let rx: CGFloat = vertical ? 8.5 : 15, ry: CGFloat = vertical ? 15 : 8.5
            func pt(_ deg: CGFloat) -> CGPoint {
                let t = deg * .pi / 180
                return CGPoint(x: cx + rx * cos(t), y: cy + ry * sin(t))
            }
            // 角度が増える向き＝画面で時計回り
            let arcs: [(CGFloat, CGFloat)] = vertical ? [(-80, 52), (100, 232)] : [(170, 302), (350, 482)]
            UIColor(white: 0.3, alpha: 1).setStroke()
            for (a0, a1) in arcs {
                let path = UIBezierPath()
                path.move(to: pt(a0))
                var a = a0
                while a < a1 { a += 4; path.addLine(to: pt(min(a, a1))) }
                path.lineWidth = 3.6
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.stroke()
                // 先端の矢じり（↑のような線）
                let t = a1 * .pi / 180
                var dx = -rx * sin(t), dy = ry * cos(t)
                let l = max(0.001, hypot(dx, dy)); dx /= l; dy /= l
                let tip = pt(a1)
                let len: CGFloat = 7, spread: CGFloat = 0.65
                let head = UIBezierPath()
                head.move(to: CGPoint(x: tip.x - len * (dx * cos(spread) - dy * sin(spread)),
                                      y: tip.y - len * (dy * cos(spread) + dx * sin(spread))))
                head.addLine(to: tip)
                head.addLine(to: CGPoint(x: tip.x - len * (dx * cos(spread) + dy * sin(spread)),
                                         y: tip.y - len * (dy * cos(spread) - dx * sin(spread))))
                head.lineWidth = 3.6
                head.lineCapStyle = .round
                head.lineJoinStyle = .round
                head.stroke()
            }
            _ = ctx
        }
    }

    /// （旧）↻ の画像
    private static let clockImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 30, weight: .bold)
            if let sym = UIImage(systemName: "arrow.clockwise", withConfiguration: cfg)?
                .withTintColor(UIColor(white: 0.3, alpha: 1), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

    /// 削除ボタン（白い丸に赤いゴミ箱）
    private static let deleteImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)
            if let sym = UIImage(systemName: "trash.fill", withConfiguration: cfg)?
                .withTintColor(.systemRed, renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

    /// 縦回転ハンドル（縦長の楕円を回る矢印）
    private static let pitchImage: UIImage = orbitImage(vertical: true)

    /// ペーストのハンドル（白い丸にクリップボード）
    private static let pasteImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .bold)
            if let sym = UIImage(systemName: "doc.on.clipboard.fill", withConfiguration: cfg)?
                .withTintColor(UIColor(white: 0.3, alpha: 1), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

    /// （旧）↕ の画像
    private static let arrowUpDownImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)
            if let sym = UIImage(systemName: "arrow.up.and.down", withConfiguration: cfg)?
                .withTintColor(UIColor(white: 0.3, alpha: 1), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

    /// コピーのハンドル（白い丸に重なった紙）
    private static let copyImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .bold)
            if let sym = UIImage(systemName: "doc.on.doc.fill", withConfiguration: cfg)?
                .withTintColor(UIColor(white: 0.3, alpha: 1), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

    private static let tiltImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)
            let sym = UIImage(systemName: "rotate.3d", withConfiguration: cfg)
                ?? UIImage(systemName: "cube", withConfiguration: cfg)
            if let sym = sym?.withTintColor(UIColor(white: 0.3, alpha: 1), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

    private func makeHandleNode(yellow: Bool, rotate: Bool = false, delete: Bool = false,
                                tilt: Bool = false, copy: Bool = false, pitch: Bool = false,
                                paste: Bool = false) -> SCNNode {
        let plane = SCNPlane(width: 1, height: 1)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = paste ? Self.pasteImage : pitch ? Self.pitchImage : copy ? Self.copyImage : tilt ? Self.tiltImage : (delete ? Self.deleteImage
            : (rotate ? Self.rotateImage : (yellow ? Self.handleImages.1 : Self.handleImages.0)))
        m.readsFromDepthBuffer = false
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        plane.materials = [m]
        let n = SCNNode(geometry: plane)
        n.renderingOrder = 1000
        n.constraints = [SCNBillboardConstraint()]
        sceneView.scene.rootNode.addChildNode(n)
        return n
    }

    /// 〇の位置と大きさを毎コマ更新（画面上でいつも同じ大きさに見えるように）
    private func updateHandles(ray: CameraRay?) {
        if handleNodes.isEmpty {
            handleNodes = [makeHandleNode(yellow: false), makeHandleNode(yellow: false), makeHandleNode(yellow: true)]
            rotateNode = makeHandleNode(yellow: false, rotate: true)
            deleteNode = makeHandleNode(yellow: false, delete: true)
            tiltNode = makeHandleNode(yellow: false, tilt: true)
            copyNode = makeHandleNode(yellow: false, copy: true)
            pitchNode = makeHandleNode(yellow: false, pitch: true)
            pasteNode = makeHandleNode(yellow: false, paste: true)
        }
        let target = drag?.preview ?? selected
        let pts = (editing ? target : nil).map { handlePoints(for: $0) } ?? []

        // 回転ハンドル（つまむ・ひねる操作中は隠す）
        var showRotate = false
        var showDelete = false
        var showTilt = false
        var showCopy = false
        var showPitch = false
        func place(_ n: SCNNode?, _ w: V3, _ ray: CameraRay) {
            n?.simdPosition = w
            n?.simdScale = V3(repeating: max(0.05, simd_distance(w, ray.origin)) * 0.06)
        }
        if editing, target != nil, let ray, let fz = frozenHandles {
            // 回転中：ハンドルはつかんだ位置のまま
            // 回転中：つかんでいるアイコンだけ、つかんだ位置のまま表示
            switch drag?.kind {
            case .yaw?:
                place(rotateNode, fz.rotate, ray); showRotate = true
            case .pitch?:
                place(pitchNode, fz.pitch, ray); showPitch = true
            case .tilt?:
                place(tiltNode, fz.tilt, ray); showTilt = true
            default:
                break
            }
        } else if editing, let t = target, let ray, let rn = rotateNode {
            if case .pinch = drag?.kind {} else if let sp = rotateHandleScreen(for: t, ray: ray) {
                let world = ray.point(at: sp, depth: max(0.1, ray.depth(of: center(of: t))))
                rn.simdPosition = world
                rn.simdScale = V3(repeating: max(0.05, simd_distance(world, ray.origin)) * 0.06)
                showRotate = true
                // ゴミ箱は回転ハンドルの横に（調整中は隠す）
                if drag == nil, let dn = deleteNode, let dp = deleteHandleScreen(for: t, ray: ray) {
                    let dw = ray.point(at: dp, depth: max(0.1, ray.depth(of: center(of: t))))
                    dn.simdPosition = dw
                    dn.simdScale = V3(repeating: max(0.05, simd_distance(dw, ray.origin)) * 0.06)
                    showDelete = true
                }
                if let pp = pitchHandleScreen(for: t, ray: ray) {
                    place(pitchNode, ray.point(at: pp, depth: max(0.1, ray.depth(of: center(of: t)))), ray)
                    showPitch = true
                }
                if let tp = tiltHandleScreen(for: t, ray: ray) {
                    place(tiltNode, ray.point(at: tp, depth: max(0.1, ray.depth(of: center(of: t)))), ray)
                    showTilt = true
                }
                if drag == nil, let side = sideHandleScreens(for: t, ray: ray) {
                    let depth = max(0.1, ray.depth(of: center(of: t)))
                    place(copyNode, ray.point(at: side.copy, depth: depth), ray)
                    place(pasteNode, ray.point(at: side.paste, depth: depth), ray)
                    // コピーしていないときは薄く表示
                    pasteNode?.opacity = clipboard == nil ? 0.35 : 1
                    showCopy = true
                }
            }
        }
        rotateNode?.isHidden = !showRotate
        deleteNode?.isHidden = !showDelete
        tiltNode?.isHidden = !showTilt
        copyNode?.isHidden = !showCopy
        pasteNode?.isHidden = !showCopy
        // 押しているアイコンはグレー、離したら白
        for n in [rotateNode, pitchNode, tiltNode, copyNode, pasteNode, deleteNode] {
            guard let n, let m = n.geometry?.firstMaterial else { continue }
            let pressed = n === pressedIcon
            if (m.multiply.contents as? UIColor) != (pressed ? Self.pressedGray : UIColor.white) {
                m.multiply.contents = pressed ? Self.pressedGray : UIColor.white
            }
        }
        pitchNode?.isHidden = !showPitch
        for (i, n) in handleNodes.enumerated() {
            guard i < pts.count, let ray else {
                n.isHidden = true
                continue
            }
            n.isHidden = false
            n.simdPosition = pts[i]
            let dist = max(0.05, simd_distance(pts[i], ray.origin))
            n.simdScale = V3(repeating: dist * 0.055)
        }
    }

    private func undoLast() {
        guard let action = undoStack.popLast() else { return }
        redoStack.append(action)
        switch action {
        case .add(let s):
            s.node.removeFromParentNode()
            strokes.removeAll { $0 === s }
        case .erase(let removed, let added):
            for s in added {
                s.node.removeFromParentNode()
                strokes.removeAll { $0 === s }
            }
            for s in removed {
                sceneView.scene.rootNode.addChildNode(s.node)
                strokes.append(s)
            }
        }
    }

    // MARK: 消しゴム（描画スレッド）

    /// 何か消えたら true
    private func erase(at screen: CGPoint, ray: CameraRay?) -> Bool {
        guard let ray, !strokes.isEmpty else { return false }
        let vp = ray.projection * ray.view
        let w = Float(ray.size.width), h = Float(ray.size.height)
        let sx = Float(screen.x), sy = Float(screen.y)
        let r2 = eraseRadius * eraseRadius

        var result: [Stroke] = []
        var changed = false

        for s in strokes {
            let pts = s.points
            var keep = [Bool](repeating: true, count: pts.count)
            var hit = false
            for (i, q) in pts.enumerated() {
                let c = vp * SIMD4<Float>(q, 1)
                if c.w <= 0 { continue }
                let x = (c.x / c.w + 1) * 0.5 * w
                let y = (1 - c.y / c.w) * 0.5 * h
                let dx = x - sx, dy = y - sy
                if dx * dx + dy * dy < r2 {
                    keep[i] = false
                    hit = true
                }
            }
            if !hit {
                result.append(s)
                continue
            }

            changed = true
            s.node.removeFromParentNode()
            if let idx = eraseAdded.firstIndex(where: { $0 === s }) {
                eraseAdded.remove(at: idx)
            } else {
                eraseRemoved.append(s)
            }

            // 残った部分を新しい線に分ける
            var segP: [V3] = [], segV: [V3] = [], segH: [Float] = []
            let hues = s.hues
            func flushSegment() {
                if segP.count >= 2 {
                    let ns = Stroke(fragmentOf: s, points: segP, views: segV, hues: segH)
                    sceneView.scene.rootNode.addChildNode(ns.node)
                    result.append(ns)
                    eraseAdded.append(ns)
                }
                segP = []; segV = []; segH = []
            }
            for i in pts.indices {
                if keep[i] {
                    segP.append(pts[i]); segV.append(s.views[i])
                    if i < hues.count { segH.append(hues[i]) }
                } else {
                    flushSegment()
                }
            }
            flushSegment()
        }

        if changed { strokes = result }
        return changed
    }

    private func finishErase() {
        guard erasing else { return }
        erasing = false
        if !eraseRemoved.isEmpty || !eraseAdded.isEmpty {
            undoStack.append(.erase(removed: eraseRemoved, added: eraseAdded))
            redoStack.removeAll()
        }
        eraseRemoved = []
        eraseAdded = []
    }

    func renderer(_ renderer: SCNSceneRenderer, didRenderScene scene: SCNScene, atTime time: TimeInterval) {
        lock.lock(); let rec = recorder; lock.unlock()
        rec?.capture(pointOfView: sceneView.pointOfView, time: time)
    }

    // MARK: ARSessionObserver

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
        DispatchQueue.main.async { self.eraserRing.isHidden = true }
        enqueue(.end)
    }
}
