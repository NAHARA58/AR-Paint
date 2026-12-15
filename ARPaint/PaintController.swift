import ARKit
import AVFoundation
import SceneKit
import SwiftUI
import UIKit

enum Tool: String, CaseIterable, Identifiable {
    case pen
    case eraser
    var id: String { rawValue }
}

enum DrawMode: String, CaseIterable, Identifiable {
    case free
    case line
    case curve
    var id: String { rawValue }
    var label: String {
        switch self {
        case .free: return tr("フリー", "Freehand")
        case .line: return tr("直線", "Line")
        case .curve: return tr("曲線", "Curve")
        }
    }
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

    /// インカメラ用：SceneKit が実際に描いているカメラ（左右反転も含む）から作る
    init?(pov: SCNNode, size: CGSize) {
        guard size.width > 0, size.height > 0, let cam = pov.camera else { return nil }
        let proj = simd_float4x4(cam.projectionTransform)
        let camToWorld = pov.simdWorldTransform
        let viewM = camToWorld.inverse
        origin = V3(camToWorld.columns.3.x, camToWorld.columns.3.y, camToWorld.columns.3.z)
        right = simd_normalize(V3(camToWorld.columns.0.x, camToWorld.columns.0.y, camToWorld.columns.0.z))
        up = simd_normalize(V3(camToWorld.columns.1.x, camToWorld.columns.1.y, camToWorld.columns.1.z))
        forward = -simd_normalize(V3(camToWorld.columns.2.x, camToWorld.columns.2.y, camToWorld.columns.2.z))
        projection = proj
        view = viewM
        inverseVP = (proj * viewM).inverse
        self.size = size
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
    @Published var rainbow = false { didSet { if rainbow { gradient = false } } }
    /// グラデーション（選んだ2〜3色で色が変わる）
    @Published var gradient = false { didSet { if gradient { rainbow = false } } }
    /// グラデーションの色と付き方（次に起動したときも使う）
    @Published var ramp: ColorRamp = PaintController.loadRamp() {
        didSet {
            if let data = try? JSONEncoder().encode(ramp) { UserDefaults.standard.set(data, forKey: "colorRamp") }
        }
    }
    private static func loadRamp() -> ColorRamp {
        guard let data = UserDefaults.standard.data(forKey: "colorRamp"),
              let r = try? JSONDecoder().decode(ColorRamp.self, from: data) else { return .default }
        return r
    }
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
    /// まとめて選んでいる線の本数（2本以上でグループ化できる）
    @Published private(set) var multiSelectCount = 0
    /// グループを選んでいるか（グループ解除できる）
    @Published private(set) var groupSelected = false
    /// 調整モードで線を選んでいる
    @Published private(set) var hasSelection = false
    /// 選んだ線の色を変えるパネルを開いている
    @Published var recolorOpen = false
    /// 一時保存した作品があるか
    @Published private(set) var hasSave = ArtworkStore.hasSave
    /// 保存した作品を元の場所に戻すため、部屋を認識している途中か
    @Published private(set) var restoring = false
    @Published private(set) var hasStrokes = false
    /// 位置の認識が不安定なときの案内（日本語・英語の組。表示するときに今の言語にする）
    @Published private var trackingText: (ja: String, en: String)?
    /// 言語を切り替えたときも、その場で表示が変わるように読むたびに訳す
    var trackingMessage: String? { trackingText.map { tr($0.ja, $0.en) } }
    /// 短い通知（日本語・英語の組。表示するときに今の言語にする）
    @Published private var toastText: L10n?
    var toast: String? { toastText?.text }
    @Published private(set) var isRecording = false
    /// インカメラ（自撮り側）で描いているか
    @Published private(set) var frontCamera = false
    /// 描画スレッドから読む用（frontCamera と同じ値）
    private var frontCameraForRender = false
    /// この端末でインカメラの AR が使えるか（TrueDepth カメラのある機種）
    static var frontCameraSupported: Bool { ARFaceTrackingConfiguration.isSupported }
    @Published private(set) var recordingSeconds = 0

    private var recorder: VideoRecorder?
    /// 録画中の音声（メインスレッドだけが触る）
    private var audioCapture: AudioCapture?
    private var recordTimer: Timer?

    let sceneView = PaintSceneView(frame: .zero)
    private let eraserRing = UIView()
    private let marqueeView = UIView()
    private let marqueeLayer = CAShapeLayer()
    private let pinch = UIPinchGestureRecognizer()
    private let twist = UIRotationGestureRecognizer()
    private var activeGestures = Set<ObjectIdentifier>()
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    // MARK: メイン → 描画スレッドへの受け渡し

    private struct PenSettings {
        let brush: Brush
        let color: UIColor
        let rainbow: Bool
        let ramp: ColorRamp?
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
        case selectVisible
        case group
        case ungroup
        case pinchBegin
        case pinchScale(Float)
        case twist(Float)
        case pinchEnd
        case paste
        case recolor(UIColor, rainbow: Bool, ramp: ColorRamp?)
        case save
        /// 保存した作品を置く準備（relocalize: 部屋を認識してから元の場所に置く）
        case beginRestore(SavedArtwork, relocalize: Bool)
        case restoreInFront
        case cancelRestore
    }

    private let lock = NSLock()
    private var pending: [Command] = []
    private var viewportSize: CGSize = .zero
    /// 操作アイコンを置いてよい範囲（画面の上から何ptまで・どこより上まで）
    private var iconTopLimit: CGFloat = 0
    private var iconBottomLimit: CGFloat = .infinity

    // MARK: 描画スレッドだけが触る状態

    private enum Action {
        case add(Stroke)
        case erase(removed: [Stroke], added: [Stroke])
        /// グループ化・グループ解除（線ごとのグループ番号の前後）
        case regroup([Stroke], before: [Int?], after: [Int?])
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
    /// 調整中の状態。グループなら originals に全部の線が入る
    private struct DragState {
        let kind: DragKind
        let originals: [Stroke]
        /// 直線・曲線なら形、フリーハンドなら nil（originals と同じ順）
        let starts: [ShapeParams?]
        let grab: V3
        var previews: [Stroke] = []
        /// 回転・移動・拡大縮小中の変形（指を離したときに、これで本物の線を作る）
        var xform: (center: V3, scale: Float, rotation: simd_quatf, offset: V3)?

        init(kind: DragKind, targets: [Stroke], grab: V3) {
            self.kind = kind
            originals = targets
            starts = targets.map { $0.shapeParams }
            self.grab = grab
        }

        var original: Stroke { originals[0] }
        var start: ShapeParams? { starts[0] }
    }
    private var editing = false
    private var selected: Stroke?
    /// 選んでいるグループの線（グループ選択中だけ）
    private var selectedGroup: [Stroke] = []
    /// まとめて選んだ線（グループ化する前の複数選択）
    private var multiSel: [Stroke] = []
    private var lastPublishedSelection = (0, false, false)
    /// 直前の色変更で作った線（続けて色を変えたら「1つ戻る」を1回分にまとめる）
    private var lastRecolored: [Stroke] = []
    // 囲んで選択
    private var marqueeStart: CGPoint?
    private var marqueeEnd: CGPoint?
    private var marqueeActive = false
    /// まとめて選んだ線の両端に付ける小さな〇（目印）
    private var markerNodes: [SCNNode] = []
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
    private var clipboard: (strokes: [Stroke], depth: Float)?
    /// 回転中は ↻ と奥行き回転のハンドルを動かさない（つかんだときの位置で固定）
    private var frozenHandles: (rotate: V3, pitch: V3, tilt: V3)?
    private var pitchNode: SCNNode?
    private var pasteNode: SCNNode?
    private var paletteNode: SCNNode?
    /// 指で押している操作アイコン（グレーにする）
    private var pressedIcon: SCNNode?
    // 再開待ちの作品（描画スレッド）
    private var pendingRestore: (art: SavedArtwork, relocalize: Bool)?
    private var sawRelocalizing = false
    private var restoreArmTime: CFTimeInterval = 0
    /// 指を離したときに行う操作
    private enum IconAction { case copy, paste, palette, delete }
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

        // 囲んで選択の点線の四角
        marqueeView.isUserInteractionEnabled = false
        marqueeView.isHidden = true
        marqueeView.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        marqueeLayer.strokeColor = UIColor.white.cgColor
        marqueeLayer.fillColor = UIColor.clear.cgColor
        marqueeLayer.lineWidth = 2
        marqueeLayer.lineDashPattern = [6, 4]
        marqueeView.layer.addSublayer(marqueeLayer)
        sceneView.addSubview(marqueeView)
        haptic.prepare()
    }

    // MARK: セッション

    private func makeConfig() -> ARConfiguration {
        if frontCamera {
            // インカメラ：顔のトラッキング用の設定で前のカメラを使う（絵はスマホの前の空間に固定される）
            let config = ARFaceTrackingConfiguration()
            config.isLightEstimationEnabled = true
            return config
        }
        let config = ARWorldTrackingConfiguration()
        config.environmentTexturing = .automatic
        return config
    }

    /// 外カメラ ⇄ インカメラを切り替える（描いた線は消える）
    func switchCamera() {
        guard !isRecording else { return }
        guard frontCamera || Self.frontCameraSupported else {
            showToast(L10n("この端末はインカメラのARに対応していません", "This device doesn't support AR with the front camera"))
            return
        }
        editMode = false
        enqueue(.clear)
        frontCamera.toggle()
        lock.lock(); frontCameraForRender = frontCamera; lock.unlock()
        trackingText = nil
        sceneView.session.run(makeConfig(), options: [.resetTracking, .removeExistingAnchors])
        showToast(frontCamera ? L10n("インカメラに切り替えました", "Switched to the front camera")
                              : L10n("外カメラに切り替えました", "Switched to the back camera"))
    }

    /// 描画スレッドで使うカメラの向き（インカメラは SceneKit のカメラから作る）
    private func cameraRay(_ frame: ARFrame?, size: CGSize) -> CameraRay? {
        lock.lock(); let front = frontCameraForRender; lock.unlock()
        if front, let pov = sceneView.pointOfView { return CameraRay(pov: pov, size: size) }
        return frame.flatMap { CameraRay(frame: $0, size: size) }
    }

    func start() {
        guard frontCamera || ARWorldTrackingConfiguration.isSupported else {
            trackingText = ("この端末はARに対応していません", "This device doesn't support AR")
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
            showToast(L10n("録画を開始できませんでした", "Couldn't start recording"))
            return
        }
        lock.lock(); recorder = rec; lock.unlock()
        isRecording = true
        startAudioIfAllowed()
        recordingSeconds = 0
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        recordTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.recordingSeconds += 1
        }
    }

    /// マイクが許可されていれば音声も録る（許可しないときは音なしで録画）
    private func startAudioIfAllowed() {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            audioCapture = AudioCapture()
        case .undetermined:
            session.requestRecordPermission { [weak self] ok in
                DispatchQueue.main.async {
                    guard ok, let self, self.isRecording, self.audioCapture == nil else { return }
                    self.audioCapture = AudioCapture()
                }
            }
        default:
            break
        }
    }

    private func stopRecording() {
        lock.lock(); let rec = recorder; recorder = nil; lock.unlock()
        recordTimer?.invalidate()
        recordTimer = nil
        isRecording = false
        let audio = audioCapture?.stop()
        audioCapture = nil
        guard let rec else {
            if let audio { try? FileManager.default.removeItem(at: audio.url) }
            return
        }
        showToast(L10n("動画を保存しています…", "Saving video…"))
        rec.stop { [weak self] videoURL in
            guard let videoURL else {
                if let audio { try? FileManager.default.removeItem(at: audio.url) }
                DispatchQueue.main.async { self?.showToast(L10n("動画を保存できませんでした", "Couldn't save the video")) }
                return
            }
            // 音声があれば重ねる（うまくいかなければ映像だけで保存）
            func finish(_ url: URL) {
                self?.savePhotosVideo(url)
            }
            guard let audio, let vStart = rec.videoStartHost else { finish(videoURL); return }
            VideoRecorder.merge(video: videoURL, audio: audio.url, audioOffset: audio.startHost - vStart) { merged in
                try? FileManager.default.removeItem(at: audio.url)
                if let merged {
                    try? FileManager.default.removeItem(at: videoURL)
                    finish(merged)
                } else {
                    finish(videoURL)
                }
            }
        }
    }

    private func savePhotosVideo(_ url: URL) {
        VideoRecorder.saveToPhotos(url) { [weak self] ok in
            DispatchQueue.main.async {
                self?.showToast(ok ? L10n("動画を写真に保存しました", "Video saved to Photos") : L10n("写真への保存が許可されていません", "Saving to Photos isn't allowed"))
            }
        }
    }

    // MARK: 一時保存・再開（メインスレッド）

    /// 今の作品と部屋の形を保存する
    func saveArtwork() { enqueue(.save) }

    /// 保存した作品を開く。部屋の形があれば、その部屋を認識したときに元の場所に置く
    func openSaved() {
        guard let loaded = ArtworkStore.read() else {
            showToast(L10n("保存した作品が見つかりません", "No saved artwork found"))
            return
        }
        let (art, map) = loaded
        editMode = false
        enqueue(.clear)
        let config = makeConfig()
        // インカメラでは部屋の形は使えないので、目の前に置く
        let useMap = frontCamera ? nil : map
        (config as? ARWorldTrackingConfiguration)?.initialWorldMap = useMap
        sceneView.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        enqueue(.beginRestore(art, relocalize: useMap != nil))
        restoring = useMap != nil
        if useMap == nil { showToast(L10n("部屋の情報がないので、作品を目の前に置きます", "No room data, so the artwork will be placed in front of you")) }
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
    /// 画面に映っている線をまとめて選ぶ
    func selectVisible() { enqueue(.selectVisible) }
    func makeGroup() { enqueue(.group) }
    /// 操作アイコンを置いてよい範囲を設定（言語ボタンの下〜下のパネルの上）
    func setIconLimits(top: CGFloat?, bottom: CGFloat?) {
        lock.lock()
        if let top { iconTopLimit = top }
        if let bottom { iconBottomLimit = bottom }
        lock.unlock()
    }
    /// 選んでいる線（グループ・複数選択はまとめて）の色を変える
    func recolorSelection(_ c: Color, rainbow: Bool) { enqueue(.recolor(UIColor(c), rainbow: rainbow, ramp: nil)) }
    /// 選んでいる線を、今のグラデーションにする
    func recolorSelectionGradient() { enqueue(.recolor(.white, rainbow: true, ramp: ramp)) }
    func ungroup() { enqueue(.ungroup) }

    /// 囲んで選択の四角を表示（nil で隠す）
    private func showMarquee(_ rect: CGRect?) {
        guard let rect else {
            marqueeView.isHidden = true
            return
        }
        marqueeView.isHidden = false
        marqueeView.frame = rect
        marqueeLayer.frame = marqueeView.bounds
        marqueeLayer.path = UIBezierPath(rect: marqueeView.bounds).cgPath
    }
    func cancelShape() { enqueue(.cancelShape) }
    func clear() { enqueue(.clear) }

    func saveSnapshot() {
        let image = sceneView.snapshot()
        UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(L10n("写真に保存しました", "Saved to Photos"))
    }

    private func showToast(_ m: L10n) {
        toastText = m
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            if self?.toastText == m { self?.toastText = nil }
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
                let s = PenSettings(brush: brush, color: UIColor(color), rainbow: rainbow || gradient,
                                    ramp: gradient ? ramp : nil,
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

        let ray = cameraRay(sceneView.session.currentFrame, size: size)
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
                } else if marqueeStart != nil, let p = pts.last {
                    updateMarquee(p)
                }
            case .end:
                heldLocation = nil
                if current != nil { endStroke(); changed = true }
                if erasing { finishErase(); changed = true }
                if marqueeActive {
                    finishMarquee(ray: ray)
                } else {
                    endMarquee()
                }
                if pendingDeselect { clearSelection(); pendingDeselect = false }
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
                if !on { cancelDrag(); clearSelection(); endMarquee() }
            case .selectVisible:
                selectVisible(ray: ray)
            case .group:
                if groupSelection() { changed = true }
            case .ungroup:
                if ungroupSelection() { changed = true }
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
            case .recolor(let c, let rb, let rp):
                if recolorSelection(c, rainbow: rb, ramp: rp, ray: ray) { changed = true }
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

        if drag == nil {
            // 取り消しなどで消えた線は選択から外す
            if let sel = selected, !strokes.contains(where: { $0 === sel }) { selected = nil }
            if !selectedGroup.isEmpty {
                selectedGroup = selectedGroup.filter { s in strokes.contains { $0 === s } }
            }
            if !multiSel.isEmpty {
                multiSel = multiSel.filter { s in strokes.contains { $0 === s } }
                if multiSel.count == 1 {
                    selected = multiSel[0]
                    multiSel = []
                }
            }
        }
        publishSelection()
        updateHandles(ray: ray)

        if changed || current?.brush.isVoxel == true
            || drag?.previews.contains(where: { $0.brush.isVoxel && !$0.isProxy }) == true
            || shape?.preview?.brush.isVoxel == true {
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
        list.append(contentsOf: (drag?.previews ?? []).filter { $0.brush.isVoxel && !$0.isProxy })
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
                            rainbow: s.rainbow, ramp: s.ramp)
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
        case .regroup(let list, _, let after):
            for (s, g) in zip(list, after) { s.groupID = g }
        }
        selectedGroup = []
        multiSel = []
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
        m.diffuse.contents = s.ramp.map { $0.uiColor(0) } ?? (s.rainbow ? UIColor.red : s.color)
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
                            rainbow: s.rainbow, ramp: s.ramp)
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

    /// 今操作の対象になっている線：グループならその全部、1本ならその線
    private var editTargets: [Stroke] {
        if !selectedGroup.isEmpty { return selectedGroup }
        return selected.map { [$0] } ?? []
    }

    private func screenDistance(to ss: [Stroke], from p: CGPoint, ray: CameraRay) -> CGFloat {
        ss.map { screenDistance(to: $0, from: p, ray: ray) }.min() ?? .infinity
    }

    /// 選択をすべて外す
    private func clearSelection() {
        selected = nil
        selectedGroup = []
        multiSel = []
    }

    /// 線が削除されたら true
    @discardableResult
    private func editBegin(at p: CGPoint, ray: CameraRay?) -> Bool {
        pendingDeselect = false
        pendingIconAction = nil
        pressedIcon = nil
        endMarquee()
        guard editing, let ray else { return false }

        let t = editTargets
        if !t.isEmpty {
            func hit(_ q: CGPoint) -> Bool { hypot(q.x - p.x, q.y - p.y) < 30 }
            let c = center(of: t)
            if let side = sideHandleScreens(for: t, ray: ray) {
                // コピー・ペースト・削除は指を離したときに行う
                if hit(side.delete) { pendingIconAction = .delete; pressedIcon = deleteNode; return false }
                if hit(side.copy) { pendingIconAction = .copy; pressedIcon = copyNode; return false }
                if hit(side.paste) { pendingIconAction = .paste; pressedIcon = pasteNode; return false }
                if hit(side.palette) { pendingIconAction = .palette; pressedIcon = paletteNode; return false }
                // 縦回転（上下ドラッグ）
                if hit(side.pitch) {
                    freezeSideHandles(for: t, ray: ray)
                    pressedIcon = pitchNode
                    drag = DragState(kind: .pitch(c, ray.right, p), targets: t, grab: c)
                    return false
                }
                // 立体回転
                if hit(side.tilt) {
                    freezeSideHandles(for: t, ray: ray)
                    pressedIcon = tiltNode
                    drag = DragState(kind: .tilt(c, ray.up, ray.right, p), targets: t, grab: c)
                    return false
                }
            }
            // 横回転（左右ドラッグでコマのように回る）
            if let rh = rotateHandleScreen(for: t, ray: ray), hit(rh) {
                freezeSideHandles(for: t, ray: ray)
                pressedIcon = rotateNode
                drag = DragState(kind: .yaw(c, ray.up, p), targets: t, grab: c)
                return false
            }
            // 1本だけ選んでいるときは、両端（と曲線の真ん中）の〇で伸ばせる
            if selectedGroup.isEmpty, let sel = selected {
                for (i, h) in handlePoints(for: sel).enumerated() {
                    if let q = ray.screen(h), hit(q) {
                        drag = DragState(kind: .handle(i), targets: [sel], grab: h)
                        return false
                    }
                }
            }
            // 線そのもの（グループならどれか1本）をつかんだら全体を動かす
            if screenDistance(to: t, from: p, ray: ray) < 24 {
                let ref: V3
                if t.count == 1, let s = t.first {
                    ref = s.shapeParams?.mid ?? s.points[s.points.count / 2]
                } else {
                    ref = c
                }
                let grab = ray.point(at: p, depth: ray.depth(of: ref))
                drag = DragState(kind: .body, targets: t, grab: grab)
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
            if let g = b.groupID {
                // グループの線をタップしたら、グループ全体を選ぶ
                selectedGroup = strokes.filter { $0.groupID == g }
                selected = nil
                multiSel = []
            } else if !multiSel.isEmpty {
                // 複数選択中は、タップで足したり外したりする
                if let i = multiSel.firstIndex(where: { $0 === b }) {
                    multiSel.remove(at: i)
                } else {
                    multiSel.append(b)
                }
                // 残り1本になったら、ふつうの1本選択にする
                if multiSel.count == 1 {
                    selected = multiSel[0]
                    multiSel = []
                }
            } else {
                selected = b
                selectedGroup = []
            }
        } else {
            // 何もない所：ドラッグすれば囲んで選択、そのまま離せば選択を外す
            pendingDeselect = true
            marqueeStart = p
        }
        return false
    }

    // MARK: 囲んで選択・全選択・グループ化（描画スレッド）

    private func updateMarquee(_ p: CGPoint) {
        guard let s = marqueeStart else { return }
        if !marqueeActive && hypot(p.x - s.x, p.y - s.y) > 12 {
            marqueeActive = true
            pendingDeselect = false
        }
        guard marqueeActive else { return }
        marqueeEnd = p
        let rect = CGRect(x: min(s.x, p.x), y: min(s.y, p.y), width: abs(p.x - s.x), height: abs(p.y - s.y))
        DispatchQueue.main.async { self.showMarquee(rect) }
    }

    private func endMarquee() {
        if marqueeActive { DispatchQueue.main.async { self.showMarquee(nil) } }
        marqueeStart = nil
        marqueeEnd = nil
        marqueeActive = false
    }

    /// 囲み終わったら、半分以上が四角の中に入っている線を選ぶ
    private func finishMarquee(ray: CameraRay?) {
        defer { endMarquee() }
        guard marqueeActive, let s = marqueeStart, let e = marqueeEnd, let ray else { return }
        let rect = CGRect(x: min(s.x, e.x), y: min(s.y, e.y), width: abs(e.x - s.x), height: abs(e.y - s.y))
        let picked = strokes.filter { st in
            let pts = st.points
            guard !pts.isEmpty else { return false }
            let step = max(1, pts.count / 100)
            var inside = 0, total = 0
            var i = 0
            while i < pts.count {
                total += 1
                if let q = ray.screen(pts[i]), rect.contains(q) { inside += 1 }
                i += step
            }
            return inside * 2 >= total
        }
        applySelection(picked)
    }

    /// 画面に映っている線を全部選ぶ
    private func selectVisible(ray: CameraRay?) {
        guard let ray else { return }
        let bounds = CGRect(origin: .zero, size: ray.size)
        let picked = strokes.filter { st in
            let pts = st.points
            let step = max(1, pts.count / 100)
            var i = 0
            while i < pts.count {
                if let q = ray.screen(pts[i]), bounds.contains(q) { return true }
                i += step
            }
            return false
        }
        applySelection(picked)
    }

    /// まとめて選んだ線を選択にする（グループの線が入っていればグループ全体を含める）
    private func applySelection(_ picked: [Stroke]) {
        var list: [Stroke] = []
        func add(_ s: Stroke) { if !list.contains(where: { $0 === s }) { list.append(s) } }
        for s in picked {
            if let g = s.groupID {
                strokes.filter { $0.groupID == g }.forEach(add)
            } else {
                add(s)
            }
        }
        clearSelection()
        guard !list.isEmpty else { return }
        let groups = Set(list.compactMap { $0.groupID })
        if groups.count == 1, list.allSatisfy({ $0.groupID != nil }) {
            selectedGroup = list
        } else if list.count == 1 {
            selected = list[0]
        } else {
            multiSel = list
        }
    }

    private func newGroupID() -> Int {
        (strokes.compactMap { $0.groupID }.max() ?? 0) + 1
    }

    /// 複数選択した線をグループにする。変わったら true
    private func groupSelection() -> Bool {
        guard multiSel.count >= 2 else { return false }
        let before = multiSel.map { $0.groupID }
        let gid = newGroupID()
        multiSel.forEach { $0.groupID = gid }
        undoStack.append(.regroup(multiSel, before: before, after: multiSel.map { $0.groupID }))
        redoStack.removeAll()
        selectedGroup = multiSel
        multiSel = []
        selected = nil
        return true
    }

    /// 選んでいるグループを解除（線はバラバラにして複数選択のまま残す）。変わったら true
    private func ungroupSelection() -> Bool {
        guard !selectedGroup.isEmpty else { return false }
        let members = selectedGroup
        let before = members.map { $0.groupID }
        members.forEach { $0.groupID = nil }
        undoStack.append(.regroup(members, before: before, after: members.map { $0.groupID }))
        redoStack.removeAll()
        selectedGroup = []
        multiSel = members.count >= 2 ? members : []
        selected = members.count == 1 ? members[0] : nil
        return true
    }

    /// 選択の状態を画面（パネルのボタン）に知らせる
    private func publishSelection() {
        let state = (multiSel.count, !selectedGroup.isEmpty, editing && !editTargets.isEmpty)
        guard state != lastPublishedSelection else { return }
        lastPublishedSelection = state
        DispatchQueue.main.async {
            self.multiSelectCount = state.0
            self.groupSelected = state.1
            self.hasSelection = state.2
            if !state.2 { self.recolorOpen = false }
        }
    }

    // MARK: 2本指で拡大・縮小（描画スレッド）

    private func center(of ss: [Stroke]) -> V3 {
        var lo = V3(repeating: .greatestFiniteMagnitude), hi = V3(repeating: -.greatestFiniteMagnitude)
        var any = false
        for s in ss {
            for p in s.points { lo = simd_min(lo, p); hi = simd_max(hi, p); any = true }
        }
        return any ? (lo + hi) * 0.5 : .zero
    }

    private func center(of s: Stroke) -> V3 { center(of: [s]) }

    private func pinchBegin(ray: CameraRay?) {
        pendingDeselect = false
        pendingIconAction = nil
        pressedIcon = nil
        endMarquee()
        cancelDrag()
        gestureScale = 1
        gestureAngle = 0
        gestureAxis = ray?.forward ?? V3(0, 0, -1)
        let t = editTargets
        guard editing, !t.isEmpty else { return }
        let c = center(of: t)
        drag = DragState(kind: .pinch(c), targets: t, grab: c)
    }

    private func applyGesture() {
        guard let d = drag, case .pinch(let c) = d.kind else { return }
        let q = simd_quatf(angle: gestureAngle, axis: safeNormalize(gestureAxis, V3(0, 0, -1)))
        applyTransform(center: c, scale: gestureScale, rotation: q)
    }

    /// 1本の線を、中心まわりに回転・拡大縮小・移動したものを作る（太さも一緒に拡大縮小）
    private func transformed(_ o: Stroke, _ start: ShapeParams?, center c: V3, scale k: Float,
                             rotation rot: simd_quatf, offset: V3 = .zero) -> Stroke {
        func tf(_ p: V3) -> V3 { c + rot.act(p - c) * k + offset }
        let newRadius = max(0.0005, o.radius * k)
        if var sp = start {
            sp.a = tf(sp.a)
            sp.b = tf(sp.b)
            sp.c = tf(sp.c)
            sp.origin = c + rot.act(sp.origin - c) + offset
            return o.reshaped(sp, radius: newRadius)
        }
        return Stroke(fragmentOf: o, points: o.points.map(tf), views: o.views.map { rot.act($0) },
                      hues: o.hues, radius: newRadius)
    }

    /// 回転・移動・拡大縮小の途中は、形を作り直さずに元の線をそのまま動かして見せる
    private func showMoved(center c: V3, scale k: Float, rotation rot: simd_quatf, offset: V3 = .zero) {
        guard var d = drag else { return }
        func tf(_ p: V3) -> V3 { c + rot.act(p - c) * k + offset }
        // 中心へ寄せる → 拡大縮小 → 回転 → 元の位置（＋移動）へ戻す
        var toOrigin = matrix_identity_float4x4; toOrigin.columns.3 = SIMD4(-c, 1)
        var back = matrix_identity_float4x4; back.columns.3 = SIMD4(c + offset, 1)
        let scaleM = simd_float4x4(diagonal: SIMD4(k, k, k, 1))
        let t = back * simd_float4x4(rot) * scaleM * toOrigin
        let proxies = zip(d.originals, d.starts).map { o, start -> Stroke in
            let st = Stroke(proxyOf: o, transform: t, points: o.points.map(tf),
                            views: o.views.map { rot.act($0) }, radius: max(0.0005, o.radius * k))
            if var sp = start {
                sp.a = tf(sp.a); sp.b = tf(sp.b); sp.c = tf(sp.c)
                sp.origin = c + rot.act(sp.origin - c) + offset
                st.shapeParams = sp
            }
            return st
        }
        d.xform = (c, k, rot, offset)
        drag = d
        showPreviews(proxies)
    }

    /// 調整中の見た目（元の線は隠して、作り直した線を表示）
    private func showPreviews(_ list: [Stroke]) {
        guard var d = drag else { return }
        d.originals.forEach { $0.node.isHidden = true }
        d.previews.forEach { $0.node.removeFromParentNode() }
        list.forEach { sceneView.scene.rootNode.addChildNode($0.node) }
        d.previews = list
        drag = d
    }

    /// 対象の線（グループなら全部）を、全体の中心まわりに回転・拡大縮小する
    private func applyTransform(center c: V3, scale: Float, rotation rot: simd_quatf) {
        guard drag != nil else { return }
        let k = max(0.05, min(20, scale))
        showMoved(center: c, scale: k, rotation: rot)
    }

    /// 画面上でのハンドルの丸の直径（pt）
    private func handleDiameter(for ss: [Stroke], at rh: CGPoint, ray: CameraRay) -> CGFloat {
        let world = ray.point(at: rh, depth: max(0.1, ray.depth(of: center(of: ss))))
        let scaleW = max(0.05, simd_distance(world, ray.origin)) * 0.06
        if let a = ray.screen(world), let b = ray.screen(world + ray.right * (scaleW * 0.81)) {
            return max(20, hypot(b.x - a.x, b.y - a.y))
        }
        return 36
    }

    /// 2段・左揃え
    /// 上段 [横回転][縦回転][立体回転]
    /// 下段 [コピー][ペースト][パレット][削除]
    private func rawSideHandleScreens(for ss: [Stroke], ray: CameraRay)
        -> (copy: CGPoint, pitch: CGPoint, tilt: CGPoint, delete: CGPoint, paste: CGPoint, palette: CGPoint)? {
        guard let rh = rawRotateHandleScreen(for: ss, ray: ray) else { return nil }
        let d = handleDiameter(for: ss, at: rh, ray: ray)
        func at(_ k: CGFloat, row: CGFloat) -> CGPoint { CGPoint(x: rh.x + d * k, y: rh.y + d * 1.3 * row) }
        return (at(0, row: 1), at(1.3, row: 0), at(2.6, row: 0), at(3.9, row: 1), at(1.3, row: 1), at(2.6, row: 1))
    }

    // MARK: 一時保存・再開（描画スレッド）

    private func saveArtwork(ray: CameraRay?) {
        let list = strokes.filter { !$0.points.isEmpty }.sorted { $0.order < $1.order }
        guard !list.isEmpty else {
            DispatchQueue.main.async { self.showToast(L10n("保存する線がありません", "Nothing to save")) }
            return
        }
        let o = ray?.origin ?? V3(repeating: 0)
        let f = ray?.forward ?? V3(0, 0, -1)
        let art = SavedArtwork(strokes: list.map { $0.saved() }, camera: [o.x, o.y, o.z, f.x, f.y, f.z])
        DispatchQueue.main.async {
            self.showToast(L10n("保存しています…", "Saving…"))
            self.sceneView.session.getCurrentWorldMap { map, _ in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try ArtworkStore.write(art, map: map)
                        DispatchQueue.main.async {
                            self.hasSave = true
                            self.showToast(map != nil
                                ? L10n("保存しました（再開時に元の場所へ戻せます）", "Saved (it can return to the same spot when you reopen it)")
                                : L10n("作品を保存しました（部屋の情報が足りないため、再開時は目の前に置きます）", "Saved (not enough room data, so it will be placed in front of you when reopened)"))
                        }
                    } catch {
                        DispatchQueue.main.async { self.showToast(L10n("保存できませんでした", "Couldn't save")) }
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
        // インカメラは顔が映っていなくても置けるようにする
        lock.lock(); let front = frontCameraForRender; lock.unlock()
        if !front { guard case .normal = state else { return false } }
        if pr.relocalize && !sawRelocalizing { return false }

        lock.lock(); let size = viewportSize; lock.unlock()
        var tf: (V3) -> V3 = { $0 }
        var rot = simd_quatf(angle: 0, axis: V3(0, 1, 0))
        if !pr.relocalize, let ray = cameraRay(frame, size: size), pr.art.camera.count >= 6 {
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
        let msg = pr.relocalize ? L10n("作品を元の場所に戻しました", "Artwork restored to its original spot") : L10n("作品を目の前に置きました", "Artwork placed in front of you")
        DispatchQueue.main.async {
            self.restoring = false
            self.showToast(msg)
        }
        return true
    }

    /// コピー・ペースト・削除（指を離したときに行う）。線が増減したら true
    private func performIconAction(_ act: IconAction, ray: CameraRay?) -> Bool {
        let t = editTargets
        guard !t.isEmpty else { return false }
        switch act {
        case .copy:
            let depth = ray.map { max(0.1, $0.depth(of: center(of: t))) } ?? 0.35
            clipboard = (t.sorted { $0.order < $1.order }, depth)
            let msg = t.count > 1 ? L10n("グループをコピーしました。ペーストのアイコンで画面の真ん中に貼り付けます", "Group copied. Tap the paste icon to place it in the center of the screen")
                                  : L10n("コピーしました。ペーストのアイコンで画面の真ん中に貼り付けます", "Copied. Tap the paste icon to place it in the center of the screen")
            DispatchQueue.main.async {
                self.hasClipboard = true
                self.showToast(msg)
            }
            return false
        case .paste:
            return pasteClipboard(ray: ray)
        case .palette:
            DispatchQueue.main.async { self.recolorOpen = true }
            return false
        case .delete:
            for s in t {
                s.node.removeFromParentNode()
                strokes.removeAll { $0 === s }
            }
            undoStack.append(.erase(removed: t, added: []))
            redoStack.removeAll()
            clearSelection()
            return true
        }
    }

    /// 選んでいる線の色を変える（形・グループ・重なり順はそのまま）
    private func recolorSelection(_ color: UIColor, rainbow: Bool, ramp: ColorRamp? = nil, ray: CameraRay? = nil) -> Bool {
        let t = editTargets
        guard editing, drag == nil, !t.isEmpty else { return false }
        // レインボーは、選んだ線全体を、画面の左上→右下の向きに赤〜紫の7色で塗る（場所で色が決まる）
        var spatial: [[Float]]? = nil
        if rainbow, ramp == nil, let ray {
            let dir = simd_normalize(ray.right - ray.up)
            let proj = t.map { $0.points.map { simd_dot($0, dir) } }
            let all = proj.flatMap { $0 }
            if let lo = all.min(), let hi = all.max(), hi - lo > 1e-4 {
                spatial = proj.map { $0.map { 0.83 * ($0 - lo) / (hi - lo) } }
            }
        }
        let made = t.enumerated().map { i, s in
            Stroke(recolorOf: s, color: color, rainbow: rainbow, ramp: ramp, hues: spatial?[i])
        }
        for s in t { s.node.removeFromParentNode() }
        for (o, n) in zip(t, made) {
            if let i = strokes.firstIndex(where: { $0 === o }) { strokes[i] = n } else { strokes.append(n) }
            sceneView.scene.rootNode.addChildNode(n.node)
        }
        // 続けて色を選び直したときは、最初の色に戻るよう1回分にまとめる
        if case .erase(let removed, let added)? = undoStack.last, !lastRecolored.isEmpty,
           added.count == t.count, zip(added, t).allSatisfy({ $0 === $1 }),
           zip(lastRecolored, t).allSatisfy({ $0 === $1 }) {
            undoStack[undoStack.count - 1] = .erase(removed: removed, added: made)
        } else {
            undoStack.append(.erase(removed: t, added: made))
        }
        redoStack.removeAll()
        lastRecolored = made
        if !multiSel.isEmpty {
            multiSel = made
        } else if !selectedGroup.isEmpty {
            selectedGroup = made
        } else {
            selected = made.first
        }
        return true
    }

    /// コピーした線（グループならまとめて）を、画面の真ん中（コピーしたときと同じ奥行き）に貼り付ける
    private func pasteClipboard(ray: CameraRay?) -> Bool {
        guard editing, let clip = clipboard, !clip.strokes.isEmpty, let ray else { return false }
        let mid = CGPoint(x: ray.size.width / 2, y: ray.size.height / 2)
        let target = ray.point(at: mid, depth: clip.depth)
        let offset = target - center(of: clip.strokes)
        let gid: Int? = clip.strokes.count > 1 ? newGroupID() : nil
        let copies = clip.strokes.map { s -> Stroke in
            let c = Stroke(copyOf: s, offset: offset)
            c.groupID = gid
            return c
        }
        copies.forEach { sceneView.scene.rootNode.addChildNode($0.node) }
        strokes.append(contentsOf: copies)
        undoStack.append(.erase(removed: [], added: copies))
        redoStack.removeAll()
        clearSelection()
        if copies.count == 1 { selected = copies[0] } else { selectedGroup = copies }
        return true
    }

    private func freezeSideHandles(for ss: [Stroke], ray: CameraRay) {
        let depth = max(0.1, ray.depth(of: center(of: ss)))
        guard let rh = rotateHandleScreen(for: ss, ray: ray),
              let side = sideHandleScreens(for: ss, ray: ray) else {
            frozenHandles = nil
            return
        }
        frozenHandles = (ray.point(at: rh, depth: depth), ray.point(at: side.pitch, depth: depth),
                         ray.point(at: side.tilt, depth: depth))
    }

    // MARK: 操作アイコンの位置（手ぶれでアイコンが揺れないように、空間に置いたまま保つ）

    /// アイコン（横回転・縦回転・立体回転・コピー・ペースト・パレット・削除）を空間に置いた位置
    private struct IconCache {
        var key: [ObjectIdentifier]
        var world: [V3]
        var moving: Bool
    }
    private var iconCache: IconCache?

    private func iconTargets(for ss: [Stroke], ray: CameraRay) -> [CGPoint]? {
        guard let rh = rawRotateHandleScreen(for: ss, ray: ray),
              let side = rawSideHandleScreens(for: ss, ray: ray) else { return nil }
        return [rh, side.pitch, side.tilt, side.copy, side.paste, side.palette, side.delete]
    }

    /// 1コマに1回：アイコンの置き場所を更新する。
    /// 少しのカメラの揺れでは動かさず、線から大きく離れたり画面の範囲を出たりしたときだけ、なめらかに移す
    private func updateIconCache(for ss: [Stroke], ray: CameraRay) {
        guard !ss.isEmpty, let targets = iconTargets(for: ss, ray: ray) else { iconCache = nil; return }
        let depth = max(0.1, ray.depth(of: center(of: ss)))
        let targetWorld = targets.map { ray.point(at: $0, depth: depth) }
        let key = ss.map { ObjectIdentifier($0) }
        guard var c = iconCache, c.key == key, c.world.count == targetWorld.count,
              let shown = ray.screen(c.world[0]) else {
            iconCache = IconCache(key: key, world: targetWorld, moving: false)
            return
        }
        let d = handleDiameter(for: ss, at: targets[0], ray: ray)
        let dist = hypot(shown.x - targets[0].x, shown.y - targets[0].y)
        lock.lock(); let topLim = iconTopLimit, botLim = iconBottomLimit; lock.unlock()
        let lowest = ray.screen(c.world[6]).map { $0.y } ?? .infinity
        let outside = shown.y - d * 0.5 < topLim + 4 || (botLim.isFinite && lowest + d * 0.5 > botLim)
            || shown.x < 0 || shown.x > ray.size.width
        if dist > d * 1.2 || outside { c.moving = true }
        if c.moving {
            if dist < 1.5 {
                c.world = targetWorld
                c.moving = false
            } else {
                c.world = zip(c.world, targetWorld).map { simd_mix($0, $1, V3(repeating: 0.3)) }
            }
        }
        iconCache = c
    }

    /// 画面上のアイコン位置（置いた位置を今のカメラで見た場所）
    private func shownIcons(for ss: [Stroke], ray: CameraRay) -> [CGPoint]? {
        if let c = iconCache, c.key == ss.map({ ObjectIdentifier($0) }) {
            let pts = c.world.compactMap { ray.screen($0) }
            if pts.count == c.world.count { return pts }
        }
        return iconTargets(for: ss, ray: ray)
    }

    private func rotateHandleScreen(for ss: [Stroke], ray: CameraRay) -> CGPoint? {
        shownIcons(for: ss, ray: ray)?.first
    }

    private func sideHandleScreens(for ss: [Stroke], ray: CameraRay)
        -> (copy: CGPoint, pitch: CGPoint, tilt: CGPoint, delete: CGPoint, paste: CGPoint, palette: CGPoint)? {
        guard let p = shownIcons(for: ss, ray: ray), p.count == 7 else { return nil }
        return (p[3], p[1], p[2], p[6], p[4], p[5])
    }

    /// 横回転ハンドル（列の左端）の画面上の位置：線（グループなら全体）の上側
    private func rawRotateHandleScreen(for ss: [Stroke], ray: CameraRay) -> CGPoint? {
        var minY = CGFloat.infinity, minX = CGFloat.infinity, maxX = -CGFloat.infinity
        for s in ss {
            let pts = s.points
            let step = max(1, pts.count / 200)
            var i = 0
            while i < pts.count {
                if let q = ray.screen(pts[i]) {
                    minY = min(minY, q.y); minX = min(minX, q.x); maxX = max(maxX, q.x)
                }
                i += step
            }
        }
        guard minY.isFinite else { return nil }
        // アイコンは2段（幅は丸 約4個分）。線の上に置き、真ん中にそろえ、画面からはみ出さないようにずらす
        let cx = (minX + maxX) / 2
        let d = handleDiameter(for: ss, at: CGPoint(x: cx, y: max(70, minY - 48)), ray: ray)
        // 言語ボタンより下、下のパネルより上に収める（線が画面からはみ出していても）
        lock.lock(); let topLim = iconTopLimit, botLim = iconBottomLimit; lock.unlock()
        let top = max(70, topLim + 14) + d * 0.5
        let bottom = (botLim.isFinite ? botLim - 10 : ray.size.height - 200) - d * 0.5 - d * 1.3
        let y = max(top, min(bottom, minY - 48 - d * 1.3))
        let span = d * 3.9
        let margin = d * 0.7
        let x0 = min(max(cx - span / 2, margin), max(margin, ray.size.width - margin - span))
        return CGPoint(x: x0, y: y)
    }

    private func updateDrag(to p: CGPoint, ray: CameraRay?) {
        guard let d = drag, let ray else { return }
        let identity = simd_quatf(angle: 0, axis: V3(0, 1, 0))
        switch d.kind {
        case .rotate(let c, let axis, let a0):
            guard let sc = ray.screen(c) else { return }
            let a = Float(atan2(p.y - sc.y, p.x - sc.x))
            applyTransform(center: c, scale: 1,
                           rotation: simd_quatf(angle: a - a0, axis: safeNormalize(axis, V3(0, 0, -1))))
        case .yaw(let c, let up, let p0):
            // 左右ドラッグだけ：縦軸まわりに回す（右へドラッグで手前側が右へ）
            let q = simd_quatf(angle: Float(p.x - p0.x) * 0.012, axis: safeNormalize(up, V3(0, 1, 0)))
            applyTransform(center: c, scale: 1, rotation: q)
        case .pitch(let c, let right, let p0):
            // 上下ドラッグだけ：横軸まわりに手前・奥へ倒す
            let q = simd_quatf(angle: Float(p.y - p0.y) * 0.012, axis: safeNormalize(right, V3(1, 0, 0)))
            applyTransform(center: c, scale: 1, rotation: q)
        case .tilt(let c, let up, let right, let p0):
            // 左右ドラッグ：縦軸まわり、上下ドラッグ：横軸まわり
            let perPoint: Float = 0.012
            let yaw = simd_quatf(angle: Float(p.x - p0.x) * perPoint, axis: safeNormalize(up, V3(0, 1, 0)))
            let pitch = simd_quatf(angle: Float(p.y - p0.y) * perPoint, axis: safeNormalize(right, V3(1, 0, 0)))
            applyTransform(center: c, scale: 1, rotation: yaw * pitch)
        case .pinch:
            return
        case .body:
            // 線そのもの（グループなら全部）を平行に動かす
            let target = ray.point(at: p, depth: ray.depth(of: d.grab))
            let delta = target - d.grab
            showMoved(center: .zero, scale: 1, rotation: identity, offset: delta)
        case .handle(let i):
            // 1本の線の〇：直線・曲線は端や曲がりを動かす、フリーハンドは反対の端を基準に伸び縮み
            let o = d.original
            let target = ray.point(at: p, depth: ray.depth(of: d.grab))
            if var sp = d.start {
                let bendOffset = sp.c - (sp.a + sp.b) * 0.5
                switch i {
                case 0:
                    sp.a = target
                    sp.c = (sp.a + sp.b) * 0.5 + (sp.isCurve ? bendOffset : .zero)
                case 1:
                    sp.b = target
                    sp.c = (sp.a + sp.b) * 0.5 + (sp.isCurve ? bendOffset : .zero)
                default:
                    // 真ん中の〇：曲線の真ん中がそこを通るように制御点を決める
                    sp.c = target * 2 - (sp.a + sp.b) * 0.5
                }
                showPreviews([o.reshaped(sp)])
            } else {
                let pts = o.points
                guard let first = pts.first, let last = pts.last else { return }
                let anchor = i == 0 ? last : first
                let end0 = i == 0 ? first : last
                let axis = end0 - anchor
                let l2 = simd_length_squared(axis)
                let k = l2 > 1e-8 ? max(0.05, simd_dot(target - anchor, axis) / l2) : 1
                let newPts = pts.map { anchor + ($0 - anchor) * k }
                showPreviews([Stroke(fragmentOf: o, points: newPts, views: o.views, hues: o.hues)])
            }
        }
    }

    /// 調整を確定。形が変わったら true
    private func commitDrag() -> Bool {
        guard var d = drag else { return false }
        drag = nil
        frozenHandles = nil
        pressedIcon = nil
        d.originals.forEach { $0.node.isHidden = false }
        // 動かしている間は「代わり」の線だったので、ここで本物の線を1回だけ作る
        if let x = d.xform, d.previews.contains(where: { $0.isProxy }) {
            d.previews.forEach { $0.node.removeFromParentNode() }
            let real = zip(d.originals, d.starts).map {
                transformed($0.0, $0.1, center: x.center, scale: x.scale, rotation: x.rotation, offset: x.offset)
            }
            real.forEach { sceneView.scene.rootNode.addChildNode($0.node) }
            d.previews = real
        }
        guard !d.previews.isEmpty else { return false }
        for (o, st) in zip(d.originals, d.previews) {
            o.node.removeFromParentNode()
            if let i = strokes.firstIndex(where: { $0 === o }) {
                strokes[i] = st
            } else {
                strokes.append(st)
            }
        }
        undoStack.append(.erase(removed: d.originals, added: d.previews))
        redoStack.removeAll()
        if !selectedGroup.isEmpty {
            selectedGroup = d.previews
        } else {
            selected = d.previews.first
        }
        return true
    }

    private func cancelDrag() {
        guard let d = drag else { return }
        drag = nil
        frozenHandles = nil
        pressedIcon = nil
        d.previews.forEach { $0.node.removeFromParentNode() }
        d.originals.forEach { $0.node.isHidden = false }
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
    /// 色を変えるボタン（白い丸にパレット）
    private static let paletteImage: UIImage = {
        let size = CGSize(width: 64, height: 64)
        return UIGraphicsImageRenderer(size: size).image { _ in
            let r = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            let path = UIBezierPath(ovalIn: r)
            UIColor.white.setFill(); path.fill()
            UIColor(white: 0.35, alpha: 1).setStroke()
            path.lineWidth = 5
            path.stroke()
            let cfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .bold)
            if let sym = UIImage(systemName: "paintpalette.fill", withConfiguration: cfg)?
                .withTintColor(UIColor(white: 0.3, alpha: 1), renderingMode: .alwaysOriginal) {
                let s = sym.size
                sym.draw(in: CGRect(x: (size.width - s.width) / 2, y: (size.height - s.height) / 2,
                                    width: s.width, height: s.height))
            }
        }
    }()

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
                                paste: Bool = false, palette: Bool = false) -> SCNNode {
        let plane = SCNPlane(width: 1, height: 1)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = palette ? Self.paletteImage : paste ? Self.pasteImage : pitch ? Self.pitchImage : copy ? Self.copyImage : tilt ? Self.tiltImage : (delete ? Self.deleteImage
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

    /// 〇やアイコンの位置と大きさを毎コマ更新（画面上でいつも同じ大きさに見えるように）
    private func updateHandles(ray: CameraRay?) {
        if handleNodes.isEmpty {
            handleNodes = [makeHandleNode(yellow: false), makeHandleNode(yellow: false), makeHandleNode(yellow: true)]
            rotateNode = makeHandleNode(yellow: false, rotate: true)
            deleteNode = makeHandleNode(yellow: false, delete: true)
            tiltNode = makeHandleNode(yellow: false, tilt: true)
            copyNode = makeHandleNode(yellow: false, copy: true)
            pitchNode = makeHandleNode(yellow: false, pitch: true)
            pasteNode = makeHandleNode(yellow: false, paste: true)
            paletteNode = makeHandleNode(yellow: false, palette: true)
        }
        let targets: [Stroke] = drag.map { $0.previews.isEmpty ? $0.originals : $0.previews } ?? editTargets
        // 両端の〇は1本だけ選んでいるときだけ
        let single = selectedGroup.isEmpty && targets.count == 1
        let pts = (editing && single) ? handlePoints(for: targets[0]) : []

        var showRotate = false
        var showDelete = false
        var showTilt = false
        var showCopy = false
        var showPitch = false
        func place(_ n: SCNNode?, _ w: V3, _ ray: CameraRay) {
            n?.simdPosition = w
            n?.simdScale = V3(repeating: max(0.05, simd_distance(w, ray.origin)) * 0.06)
        }
        if editing, !targets.isEmpty, let ray, let fz = frozenHandles {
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
        } else if editing, !targets.isEmpty, let ray {
            // つまむ・ひねる操作中は隠す
            updateIconCache(for: targets, ray: ray)
            if case .pinch = drag?.kind {} else if let rh = rotateHandleScreen(for: targets, ray: ray),
                                                     let side = sideHandleScreens(for: targets, ray: ray) {
                let depth = max(0.1, ray.depth(of: center(of: targets)))
                place(rotateNode, ray.point(at: rh, depth: depth), ray); showRotate = true
                place(pitchNode, ray.point(at: side.pitch, depth: depth), ray); showPitch = true
                place(tiltNode, ray.point(at: side.tilt, depth: depth), ray); showTilt = true
                // コピー・ペースト・削除は調整中は隠す
                if drag == nil {
                    place(deleteNode, ray.point(at: side.delete, depth: depth), ray); showDelete = true
                    place(copyNode, ray.point(at: side.copy, depth: depth), ray)
                    place(pasteNode, ray.point(at: side.paste, depth: depth), ray)
                    place(paletteNode, ray.point(at: side.palette, depth: depth), ray)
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
        paletteNode?.isHidden = !showCopy
        pitchNode?.isHidden = !showPitch
        // 押しているアイコンはグレー、離したら白
        for n in [rotateNode, pitchNode, tiltNode, copyNode, pasteNode, paletteNode, deleteNode] {
            guard let n, let m = n.geometry?.firstMaterial else { continue }
            let pressed = n === pressedIcon
            if (m.multiply.contents as? UIColor) != (pressed ? Self.pressedGray : UIColor.white) {
                m.multiply.contents = pressed ? Self.pressedGray : UIColor.white
            }
        }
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
        // 複数選択・グループ選択中は、選んだ線それぞれの両端に小さな〇を付ける
        let marked: [Stroke] = editing ? (!multiSel.isEmpty ? multiSel : (drag == nil ? selectedGroup : [])) : []
        var ends: [V3] = []
        for s in marked {
            guard let f = s.points.first, let l = s.points.last else { continue }
            ends.append(f)
            if s.points.count > 1 { ends.append(l) }
        }
        while markerNodes.count < ends.count {
            let n = makeHandleNode(yellow: false)
            n.renderingOrder = 999
            markerNodes.append(n)
        }
        for (i, n) in markerNodes.enumerated() {
            guard i < ends.count, let ray else {
                n.isHidden = true
                continue
            }
            n.isHidden = false
            n.simdPosition = ends[i]
            n.simdScale = V3(repeating: max(0.05, simd_distance(ends[i], ray.origin)) * 0.035)
        }

        // 選んでいない線は薄くしない（選んだ線は両端の〇で分かる）
        for s in strokes where s.node.opacity != 1 { s.node.opacity = 1 }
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
        case .regroup(let list, let before, _):
            for (s, g) in zip(list, before) { s.groupID = g }
        }
        selectedGroup = []
        multiSel = []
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
        // インカメラは顔のトラッキングの状態なので、空間のトラッキングの案内は出さない
        lock.lock(); let front = frontCameraForRender; lock.unlock()
        if front {
            DispatchQueue.main.async { self.trackingText = nil }
            return
        }
        let message: (ja: String, en: String)?
        switch camera.trackingState {
        case .normal:
            message = nil
        case .notAvailable:
            message = ("トラッキングできません", "Tracking unavailable")
        case .limited(let reason):
            switch reason {
            case .initializing: message = ("準備中… スマホをゆっくり動かしてください", "Getting ready… move your phone slowly")
            case .excessiveMotion: message = ("動きが速すぎます", "Moving too fast")
            case .insufficientFeatures: message = ("もっと模様のある場所を映してください", "Point at a surface with more detail")
            case .relocalizing: message = ("位置を再認識しています", "Relocalizing…")
            @unknown default: message = ("トラッキングが不安定です", "Tracking is unstable")
            }
        }
        DispatchQueue.main.async { self.trackingText = message }
    }

    func sessionWasInterrupted(_ session: ARSession) {
        DispatchQueue.main.async { self.eraserRing.isHidden = true }
        enqueue(.end)
    }
}
