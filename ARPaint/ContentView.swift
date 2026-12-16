import SwiftUI
import ARKit

struct ARViewContainer: UIViewRepresentable {
    let controller: PaintController
    func makeUIView(context: Context) -> PaintSceneView { controller.sceneView }
    func updateUIView(_ uiView: PaintSceneView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var paint = PaintController()
    @State private var confirmClear = false
    @State private var panelOpen = true
    @State private var showBrushes = false
    @State private var showDecoRibbons = false
    @State private var confirmOpen = false
    /// 調整モードの説明文を表示する（ふだんは隠す）
    @State private var showEditHelp = false
    /// 色を変えるパネルで最後に選んだ色
    @State private var recolorPick: Color?
    @State private var recolorRainbow = false
    @State private var recolorGradient = false
    /// グラデーションの設定画面
    @State private var showGradientEditor = false
    @AppStorage("showGuide") private var showGuide = true
    /// 表示言語（変えると画面の文言が切り替わる）
    @AppStorage(Lang.key) private var lang = "ja"

    private let palette: [Color] = [
        Color(red: 1.0, green: 0.3, blue: 0.55),
        Color(red: 1.0, green: 0.42, blue: 0.2),
        Color(red: 1.0, green: 0.85, blue: 0.2),
        Color(red: 0.3, green: 0.9, blue: 0.45),
        Color(red: 0.2, green: 0.8, blue: 1.0),
        Color(red: 0.35, green: 0.4, blue: 1.0),
        Color(red: 0.7, green: 0.35, blue: 1.0),
        .white,
        Color(white: 0.12),
    ]

    var body: some View {
        ZStack {
            ARViewContainer(controller: paint)
                .ignoresSafeArea()

            if showGuide {
                PerspectiveGuide(distance: paint.distance)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }

            VStack(spacing: 12) {
                topBar
                HStack {
                    languageButton
                    Spacer()
                }
                .padding(.top, -4)
                // 操作アイコンはこの下端より上に出さない
                .background(GeometryReader { g in
                    Color.clear.preference(key: IconTopLimitKey.self, value: g.frame(in: .global).maxY)
                })
                if paint.restoring {
                    // 保存した作品を元の場所に戻すため、部屋を認識している途中
                    VStack(spacing: 10) {
                        Label(tr("保存したときの場所を、ゆっくり見回してください", "Slowly look around the place where you saved it"), systemImage: "viewfinder")
                            .font(.subheadline.weight(.medium))
                        HStack(spacing: 10) {
                            Button(tr("目の前に置く", "Place in front")) { paint.placeSavedInFront() }
                                .buttonStyle(.borderedProminent)
                            Button(tr("やめる", "Cancel")) { paint.cancelRestore() }
                                .buttonStyle(.bordered)
                                .tint(.white)
                        }
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else if paint.isRecording {
                    HStack(spacing: 6) {
                        Circle().fill(Color.white).frame(width: 8, height: 8)
                        Text(String(format: "%d:%02d", paint.recordingSeconds / 60, paint.recordingSeconds % 60))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .fixedSize()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.85), in: Capsule())
                    .allowsHitTesting(false)
                } else if let msg = paint.trackingMessage {
                    pill(msg, icon: "viewfinder")
                } else if paint.editMode && !paint.hasSelection {
                    pill(tr("線をタップして選択", "Tap a line to select it"), icon: "hand.point.up.left")
                } else if paint.tool == .pen && paint.drawMode != .free {
                    pill(shapeHint, icon: "hand.tap")
                } else if !paint.hasStrokes {
                    pill(tr("画面をなぞって空間に描こう", "Trace the screen to draw in space"), icon: "hand.draw")
                }
                Spacer()
                if let toast = paint.toast {
                    pill(toast, icon: "checkmark.circle.fill")
                        .transition(.opacity)
                }
                if paint.editMode && paint.recolorOpen {
                    recolorPanel
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .background(GeometryReader { g in
                            Color.clear.preference(key: IconBottomLimitKey.self, value: g.frame(in: .global).minY)
                        })
                }
                bottomPanel
                    // 操作アイコンはパネルの上端より下に出さない
                    .background(GeometryReader { g in
                        Color.clear.preference(key: IconBottomLimitKey.self, value: g.frame(in: .global).minY)
                    })
            }
            .onPreferenceChange(IconTopLimitKey.self) { paint.setIconLimits(top: $0, bottom: nil) }
            .onPreferenceChange(IconBottomLimitKey.self) { paint.setIconLimits(top: nil, bottom: $0) }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .animation(.easeOut(duration: 0.2), value: paint.toast)
            .animation(.easeOut(duration: 0.2), value: panelOpen)
            .animation(.easeOut(duration: 0.2), value: paint.tool)
            .animation(.easeOut(duration: 0.2), value: paint.drawMode)
            .animation(.easeOut(duration: 0.2), value: paint.shapeStage)
            .animation(.easeOut(duration: 0.2), value: paint.editMode)
            .animation(.easeOut(duration: 0.2), value: paint.recolorOpen)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            paint.start()
        }
        .onDisappear { paint.pause() }
        .confirmationDialog(tr("すべての線を消しますか？", "Erase all lines?"), isPresented: $confirmClear, titleVisibility: .visible) {
            Button(tr("すべて消す", "Erase all"), role: .destructive) { paint.clear() }
            Button(tr("消して位置もリセット", "Erase and reset position"), role: .destructive) { paint.resetWorld() }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(tr("今の作品は消えます。保存した作品を開きますか？", "Your current artwork will be cleared. Open the saved artwork?"), isPresented: $confirmOpen,
                            titleVisibility: .visible) {
            Button(tr("開く", "Open"), role: .destructive) { paint.openSaved() }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .sheet(isPresented: $showBrushes) {
            BrushPicker(selected: $paint.brush, color: paint.color, multi: multiColors)
        }
        .sheet(isPresented: $showDecoRibbons) {
            BrushPicker(selected: $paint.brush, color: paint.color, multi: multiColors, deco: true, decoBase: $paint.decoBase)
        }
        .sheet(isPresented: $showGradientEditor, onDismiss: {
            // 調整モードで線の色を変えているときは、設定したグラデーションをそのまま反映
            if paint.editMode && paint.recolorOpen && recolorGradient { paint.recolorSelectionGradient() }
        }) {
            GradientEditor(ramp: $paint.ramp)
        }
    }

    private var shapeHint: String {
        switch paint.shapeStage {
        case 0: return tr("始点をタップ", "Tap the start point")
        case 1: return tr("終点をタップ", "Tap the end point")
        default: return tr("曲がりを調整して「確定」", "Adjust the bend, then tap Done")
        }
    }

    // MARK: 上部ボタン

    /// 画面の幅が狭い機種（iPhone SE・mini など、幅375pt）では、上のボタン列が収まるように少し小さく・詰めて並べる
    private var narrowScreen: Bool { UIScreen.main.bounds.width < 400 }
    private var topButtonSize: CGFloat { narrowScreen ? 40 : 44 }

    private var topBar: some View {
        HStack(spacing: narrowScreen ? 5 : 8) {
            circleButton("arrow.uturn.backward", disabled: !paint.canUndo) { paint.undo() }
            circleButton("arrow.uturn.forward", disabled: !paint.canRedo) { paint.redo() }
            circleButton("trash", disabled: !paint.hasStrokes) { confirmClear = true }
            Spacer(minLength: 4)
            saveMenu
            guideButton
            recordButton
            circleButton("camera.fill") { paint.saveSnapshot() }
                .disabled(paint.isRecording)
                .opacity(paint.isRecording ? 0.4 : 1)
        }
    }

    /// 日本語 ⇄ English の切り替え
    private var languageButton: some View {
        // タップで言語の一覧を出して選ぶ
        Menu {
            Picker("", selection: $lang) {
                ForEach(Lang.all, id: \.code) { l in
                    Text(l.name).tag(l.code)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                    .font(.system(size: 13, weight: .semibold))
                Text(Lang.name(lang))
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(.ultraThinMaterial, in: Capsule())
        }
        .accessibilityLabel(tr("言語を切り替える", "Switch language"))
    }

    /// 一時保存・再開
    private var saveMenu: some View {
        Menu {
            Button {
                paint.saveArtwork()
            } label: {
                Label(tr("一時保存", "Save"), systemImage: "square.and.arrow.down")
            }
            .disabled(!paint.hasStrokes)
            Button {
                if paint.hasStrokes { confirmOpen = true } else { paint.openSaved() }
            } label: {
                Label(tr("保存した作品を開く", "Open saved artwork"), systemImage: "folder")
            }
            .disabled(!paint.hasSave)
        } label: {
            Image(systemName: "folder.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: topButtonSize, height: topButtonSize)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(tr("保存・再開", "Save and open"))
    }

    private var guideButton: some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) { showGuide.toggle() }
        } label: {
            Image(systemName: "perspective")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(showGuide ? Color.black : Color.white)
                .frame(width: topButtonSize, height: topButtonSize)
                .background {
                    if showGuide {
                        Circle().fill(Color.white.opacity(0.9))
                    } else {
                        Circle().fill(.ultraThinMaterial)
                    }
                }
        }
        .accessibilityLabel(showGuide ? tr("補助線を隠す", "Hide guide") : tr("補助線を表示", "Show guide"))
    }

    private var recordButton: some View {
        Button {
            paint.toggleRecording()
        } label: {
            Image(systemName: paint.isRecording ? "stop.fill" : "video.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(paint.isRecording ? Color.red : Color.white)
                .frame(width: topButtonSize, height: topButtonSize)
                .background(.ultraThinMaterial, in: Circle())
        }
        .accessibilityLabel(paint.isRecording ? tr("録画を止める", "Stop recording") : tr("録画する", "Record"))
    }

    // MARK: 下部パネル

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            ZStack {
                // ペン・消しゴム・手（調整）を中央にそろえて表示
                HStack(spacing: 8) {
                    modeButton("pencil", selected: !paint.editMode && paint.tool == .pen, label: tr("ペン", "Pen")) {
                        // ペンを選んでいる状態でもう一度タップしたら、ペンの選択画面を出す
                        if !paint.editMode && paint.tool == .pen {
                            showBrushes = true
                        } else {
                            paint.editMode = false
                            paint.tool = .pen
                        }
                    }
                    modeButton("eraser", selected: !paint.editMode && paint.tool == .eraser, label: tr("消しゴム", "Eraser")) {
                        paint.editMode = false
                        paint.tool = .eraser
                    }
                    modeButton("hand.point.up.left.fill", selected: paint.editMode, label: tr("調整モード", "Edit mode")) {
                        paint.editMode = true
                    }
                }
                .frame(maxWidth: .infinity)

                if !paint.editMode {
                    Button {
                        panelOpen.toggle()
                    } label: {
                        // 開閉ボタン（説明文の表示ボタンと同じ見た目）
                        Image(systemName: panelOpen ? "chevron.down" : "chevron.up")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 40)
                            .background(Color.white.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .accessibilityLabel(panelOpen ? tr("パネルを閉じる", "Collapse panel") : tr("パネルを開く", "Expand panel"))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            if paint.editMode {
                // まとめて選択・グループ
                HStack(spacing: 8) {
                    editActionButton(tr("グループ化", "Group"), icon: "square.on.square", enabled: paint.multiSelectCount >= 2) {
                        paint.makeGroup()
                    }
                    editActionButton(tr("グループ解除", "Ungroup"), icon: "square.dashed", enabled: paint.groupSelected) {
                        paint.ungroup()
                    }
                    // 説明文の表示・非表示
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { showEditHelp.toggle() }
                    } label: {
                        Image(systemName: showEditHelp ? "chevron.down" : "chevron.up")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 40)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .accessibilityLabel(showEditHelp ? tr("説明を隠す", "Hide help") : tr("説明を表示", "Show help"))
                }
                if showEditHelp {
                    Text(paint.multiSelectCount >= 2
                         ? trSelected(paint.multiSelectCount)
                         : tr("線をタップすると〇と操作アイコンが出ます。何もない所をドラッグして四角で囲むと、まとめて選べます。アイコンは上の段が 横回転・縦回転・立体回転、下の段が コピー・ペースト・色変更・削除です。",
                              "Tap a line to show its handles and icons. Drag on an empty spot to draw a box and select several lines. Top row: spin, flip, tilt. Bottom row: copy, paste, recolor, delete."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .transition(.opacity)
                }
            } else if paint.tool == .pen {
                drawModePicker

                if paint.drawMode == .curve {
                    curveControls
                }
                // 縮小中も色だけは選べるようにする
                if !panelOpen {
                    colorRow
                }
            }

            if panelOpen && !paint.editMode {
                if paint.tool == .pen {
                    penControls
                } else {
                    eraserControls
                }
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// 色の選択（レインボー・保存した色・カラーピッカー）
    private var colorRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                rainbowSwatch
                gradientSwatch
                ForEach(palette.indices, id: \.self) { i in
                    swatch(palette[i])
                }
                ColorPicker("", selection: Binding(
                    get: { paint.color },
                    set: { paint.color = $0; paint.rainbow = false; paint.gradient = false }
                ), supportsOpacity: true)
                    .labelsHidden()
                    .frame(width: 34, height: 34)
            }
            .padding(.vertical, 2)
        }
    }

    /// 描き方（フリー・直線・曲線）をアイコンで切り替える
    private var drawModePicker: some View {
        HStack(spacing: 4) {
            ForEach(DrawMode.allCases) { mode in
                let selected = paint.drawMode == mode
                Button {
                    paint.drawMode = mode
                } label: {
                    DrawModeIcon(mode: mode)
                        .foregroundStyle(selected ? Color.black : Color.white)
                        .frame(width: 30, height: 22)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(selected ? Color.white.opacity(0.9) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.label)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var curveControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Text("\(Int(paint.bend))°")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44)
                Slider(value: $paint.bend, in: -80...80, step: 1)
                Text(tr("曲がり", "Bend"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 40)
            }
            if paint.shapeStage == 2 {
                HStack(spacing: 12) {
                    Button {
                        paint.cancelShape()
                    } label: {
                        Text(tr("やめる", "Cancel")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)

                    Button {
                        paint.confirmCurve()
                    } label: {
                        Text(tr("確定", "Done")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    /// ブラシ・デコレーションの行（選んでいる方を枠で示す）
    private func brushRow(title: String, brush: Brush?, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer()
                if let b = brush {
                    Group {
                        if let mc = multiColors, b.isDeco {
                            BrushPreview(brush: b, color: .white, multi: mc, base: paint.decoBase)
                        } else if let mc = multiColors {
                            LinearGradient(colors: mc, startPoint: .leading, endPoint: .trailing)
                                .mask(BrushPreview(brush: b, color: .white))
                        } else {
                            BrushPreview(brush: b, color: paint.color, base: paint.decoBase)
                        }
                    }
                    .frame(width: 110, height: 28)
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .background(Color.white.opacity(active ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.white.opacity(active ? 0.55 : 0), lineWidth: 1.5))
            .opacity(active ? 1 : 0.7)
        }
        .foregroundStyle(.white)
    }

    private var penControls: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                brushRow(title: paint.brush.isDeco ? tr("ブラシ", "Brush") : paint.brush.name,
                         brush: paint.brush.isDeco ? nil : paint.brush,
                         active: !paint.brush.isDeco) { showBrushes = true }
                brushRow(title: paint.brush.isDeco ? paint.decoBase.name + tr("：", ": ") + paint.brush.name : tr("デコレーション", "Decoration"),
                         brush: paint.brush.isDeco ? paint.brush : nil,
                         active: paint.brush.isDeco) { showDecoRibbons = true }
            }

            colorRow

            HStack(spacing: 12) {
                Circle()
                    .fill(paint.rainbow
                          ? AnyShapeStyle(AngularGradient(colors: rainbowColors, center: .center))
                          : paint.gradient
                          ? AnyShapeStyle(LinearGradient(colors: rampColors(paint.ramp), startPoint: .topLeading, endPoint: .bottomTrailing))
                          : AnyShapeStyle(paint.color))
                    // 上限を2倍にしたので、見本の丸は枠に収まるよう控えめに拡大
                    .frame(width: CGFloat(4 + paint.radius * 900),
                           height: CGFloat(4 + paint.radius * 900))
                    .frame(width: 44, height: 40)
                Slider(value: $paint.radius, in: 0.0015...0.04)
                Text(tr("太さ", "Size"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 34)
            }

            HStack(spacing: 12) {
                Text(String(format: "%.0fcm", paint.distance * 100))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44)
                Slider(value: $paint.distance, in: 0.1...1.5)
                VStack(spacing: 2) {
                    DepthArrowIcon()
                        .frame(width: 34, height: 26)
                    Text(tr("奥行", "Depth"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: 34)
            }
        }
    }

    private var eraserControls: some View {
        VStack(spacing: 14) {
            Text(tr("消したい線を指でなぞってください", "Trace over the lines you want to erase"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                Circle()
                    .stroke(.white, lineWidth: 2)
                    .frame(width: CGFloat(paint.eraserSize * 0.6), height: CGFloat(paint.eraserSize * 0.6))
                    .frame(width: 44, height: 40)
                Slider(value: $paint.eraserSize, in: 12...70)
                Text(tr("大きさ", "Size"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 40)
            }
        }
    }

    // MARK: パーツ

    /// 調整モードのボタン（全選択・グループ化・グループ解除）
    private func editActionButton(_ title: String, icon: String, enabled: Bool,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private func modeButton(_ icon: String, selected: Bool, label: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .frame(width: 58, height: 40)
                .background(selected ? Color.white.opacity(0.9) : Color.white.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 選んだ線の色を変える

    private var recolorPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(tr("選んだ線の色を変える", "Change color of selected lines"), systemImage: "paintpalette.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    paint.recolorOpen = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.15), in: Circle())
                }
                .accessibilityLabel(tr("閉じる", "Close"))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        recolorRainbow = true
                        recolorGradient = false
                        recolorPick = nil
                        paint.recolorSelection(.white, rainbow: true)
                    } label: {
                        Circle()
                            .fill(AngularGradient(colors: rainbowColors, center: .center))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: recolorRainbow ? 3 : 1)
                                .opacity(recolorRainbow ? 1 : 0.4))
                            .padding(2)
                    }
                    .accessibilityLabel(tr("レインボー", "Rainbow"))
                    Button {
                        if recolorGradient {
                            showGradientEditor = true
                        } else {
                            recolorGradient = true
                            recolorRainbow = false
                            recolorPick = nil
                            paint.recolorSelectionGradient()
                        }
                    } label: {
                        Circle()
                            .fill(LinearGradient(colors: rampColors(paint.ramp), startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: recolorGradient ? 3 : 1)
                                .opacity(recolorGradient ? 1 : 0.4))
                            .padding(2)
                    }
                    .accessibilityLabel(tr("グラデーション", "Gradient"))
                    ForEach(palette.indices, id: \.self) { i in
                        let c = palette[i]
                        let on = !recolorRainbow && !recolorGradient && recolorPick.map { UIColor($0) == UIColor(c) } == true
                        Button {
                            recolorRainbow = false
                            recolorGradient = false
                            recolorPick = c
                            paint.recolorSelection(c, rainbow: false)
                        } label: {
                            Circle()
                                .fill(c)
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(.white, lineWidth: on ? 3 : 1).opacity(on ? 1 : 0.4))
                                .padding(2)
                        }
                    }
                    ColorPicker("", selection: Binding(
                        get: { recolorPick ?? paint.color },
                        set: {
                            recolorRainbow = false
                            recolorGradient = false
                            recolorPick = $0
                            paint.recolorSelection($0, rainbow: false)
                        }
                    ), supportsOpacity: true)
                        .labelsHidden()
                        .frame(width: 34, height: 34)
                }
                .padding(.vertical, 2)
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .environment(\.colorScheme, .dark)
        .onAppear {
            recolorPick = nil
            recolorGradient = false
            recolorRainbow = false
        }
    }

    /// レインボー・グラデーション中の見本の色（単色なら nil）
    private var multiColors: [Color]? {
        paint.rainbow ? rainbowColors : paint.gradient ? rampColors(paint.ramp) : nil
    }

    private func rampColors(_ r: ColorRamp) -> [Color] {
        r.colors.filter { $0.count >= 3 }.map { Color(red: Double($0[0]), green: Double($0[1]), blue: Double($0[2])) }
    }

    /// グラデーション：1回タップで選ぶ、選んでいるときにもう1回タップで設定画面
    private var gradientSwatch: some View {
        Button {
            if paint.gradient { showGradientEditor = true } else { paint.gradient = true }
        } label: {
            Circle()
                .fill(LinearGradient(colors: rampColors(paint.ramp), startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(.white, lineWidth: paint.gradient ? 3 : 1).opacity(paint.gradient ? 1 : 0.4))
                .padding(2)
        }
        .accessibilityLabel(tr("グラデーション", "Gradient"))
        .accessibilityAddTraits(paint.gradient ? .isSelected : [])
    }

    private var rainbowColors: [Color] {
        [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .red]
    }

    /// レインボー：描いている途中で色が虹色に変わる
    private var rainbowSwatch: some View {
        Button {
            paint.rainbow = true
        } label: {
            Circle()
                .fill(AngularGradient(colors: rainbowColors, center: .center))
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(.white, lineWidth: paint.rainbow ? 3 : 1).opacity(paint.rainbow ? 1 : 0.4))
                .padding(2)
        }
        .accessibilityLabel(tr("レインボー", "Rainbow"))
        .accessibilityAddTraits(paint.rainbow ? .isSelected : [])
    }

    private func swatch(_ c: Color) -> some View {
        let selected = !paint.rainbow && !paint.gradient && UIColor(c) == UIColor(paint.color)
        return Button {
            paint.color = c
            paint.rainbow = false
            paint.gradient = false
        } label: {
            Circle()
                .fill(c)
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(.white, lineWidth: selected ? 3 : 1).opacity(selected ? 1 : 0.4))
                .padding(2)
        }
    }

    private func circleButton(_ icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .frame(width: topButtonSize, height: topButtonSize)
                .background(.ultraThinMaterial, in: Circle())
        }
        .foregroundStyle(.white)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }

    private func pill(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .allowsHitTesting(false)
    }
}

struct BrushPicker: View {
    @Binding var selected: Brush
    let color: Color
    /// レインボー・グラデーション選択中は見本もその色にする
    var multi: [Color]? = nil
    /// true：デコレーションの柄の一覧
    var deco = false
    /// デコレーションの形（リボン・メタリック・ブロック）
    var decoBase: Binding<DecoBase>? = nil
    private var base: DecoBase { decoBase?.wrappedValue ?? .ribbon }
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Lang.key) private var lang = "ja"

    var body: some View {
        NavigationStack {
            List(deco ? Brush.decoRibbons : Brush.standard) { b in
                Button {
                    selected = b
                    dismiss()
                } label: {
                    HStack {
                        Text(b.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        Group {
                            if let multi, b.isDeco {
                                BrushPreview(brush: b, color: .white, multi: multi, base: base)
                            } else if let multi {
                                LinearGradient(colors: multi, startPoint: .leading, endPoint: .trailing)
                                    .mask(BrushPreview(brush: b, color: .white))
                            } else {
                                BrushPreview(brush: b, color: color, base: base)
                            }
                        }
                        .frame(width: 120, height: 30)
                    }
                }
                .listRowBackground(b == selected ? Color.accentColor.opacity(0.2) : Color(.secondarySystemGroupedBackground))
                // iOS 26 の新しい見た目では行の上下の余白が広がるので、以前の高さ（44pt）に戻す
                .listRowInsets(EdgeInsets(top: 7, leading: 20, bottom: 7, trailing: 20))
            }
            .environment(\.defaultMinListRowHeight, 44)
            .safeAreaInset(edge: .bottom) {
                // デコレーション：柄を貼る形の切り替え
                if deco, let decoBase {
                    Picker("", selection: decoBase) {
                        ForEach(DecoBase.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.large)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .background(.bar)
                }
            }
            .navigationTitle(deco ? tr("デコレーション", "Decoration") : tr("ブラシ", "Brushes"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.large])
    }
}

/// 描き方アイコン：フリー＝波線、直線＝斜めの線、曲線＝アーチ
struct DrawModeIcon: View {
    let mode: DrawMode

    var body: some View {
        IconShape(mode: mode)
            .stroke(style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
    }

    private struct IconShape: Shape {
        let mode: DrawMode

        func path(in r: CGRect) -> Path {
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: r.minX + x * r.width, y: r.minY + y * r.height)
            }
            var path = Path()
            switch mode {
            case .free:
                path.move(to: p(0.04, 0.65))
                path.addCurve(to: p(0.38, 0.35), control1: p(0.12, 0.05), control2: p(0.28, 0.05))
                path.addCurve(to: p(0.66, 0.6), control1: p(0.46, 0.6), control2: p(0.54, 0.95))
                path.addCurve(to: p(0.96, 0.3), control1: p(0.78, 0.25), control2: p(0.88, 0.1))
            case .line:
                path.move(to: p(0.14, 0.1))
                path.addLine(to: p(0.86, 0.9))
            case .curve:
                path.move(to: p(0.08, 0.88))
                path.addQuadCurve(to: p(0.92, 0.88), control: p(0.5, -0.5))
            }
            return path
        }
    }
}

/// 奥行きアイコン：上（奥）が小さく、下（手前）が大きい両矢印
struct DepthArrowIcon: View {
    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width / 28, size.height / 40)
            let ox = (size.width - 28 * s) / 2
            let oy = (size.height - 40 * s) / 2
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * s, y: oy + y * s) }
            func line(_ pts: [CGPoint], _ width: CGFloat) {
                var path = Path()
                path.addLines(pts)
                ctx.stroke(path, with: .style(.secondary),
                           style: StrokeStyle(lineWidth: width * s, lineCap: .round, lineJoin: .round))
            }
            line([p(14, 6), p(14, 34)], 2.6)
            line([p(11, 9), p(14, 5.5), p(17, 9)], 2.4)
            line([p(7.5, 28), p(14, 35), p(20.5, 28)], 3)
        }
        .accessibilityLabel(tr("奥行き", "Depth"))
    }
}

/// 奥行の補助線：画面の四隅から中心への線と、ペン先の奥行の位置を示す枠
struct PerspectiveGuide: View {
    let distance: Double

    var body: some View {
        Canvas { ctx, size in
            let inset: CGFloat = 8
            let outer = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            // 奥行が深いほど内側の枠を小さく
            let frac = CGFloat(min(0.95, max(0.08, 0.16 / distance)))
            let inner = CGRect(x: c.x - outer.width / 2 * frac, y: c.y - outer.height / 2 * frac,
                               width: outer.width * frac, height: outer.height * frac)

            var path = Path()
            path.addRoundedRect(in: outer, cornerSize: CGSize(width: 10, height: 10))
            path.addRect(inner)
            for corner in [CGPoint(x: outer.minX, y: outer.minY), CGPoint(x: outer.maxX, y: outer.minY),
                           CGPoint(x: outer.minX, y: outer.maxY), CGPoint(x: outer.maxX, y: outer.maxY)] {
                path.move(to: corner)
                path.addLine(to: c)
            }
            ctx.stroke(path, with: .color(.white.opacity(0.38)), lineWidth: 1)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 2.5, y: c.y - 2.5, width: 5, height: 5)),
                     with: .color(.white.opacity(0.5)))
        }
    }
}


/// グラデーションの設定（2〜3色と、色の付き方）
struct GradientEditor: View {
    @Binding var ramp: ColorRamp
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Lang.key) private var lang = "ja"

    private var colors: [Color] {
        ramp.colors.filter { $0.count >= 3 }.map { Color(red: Double($0[0]), green: Double($0[1]), blue: Double($0[2])) }
    }

    private func binding(_ i: Int) -> Binding<Color> {
        Binding(
            get: { i < colors.count ? colors[i] : .white },
            set: { c in
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                let ui = UIColor(c)
                if !ui.getRed(&r, green: &g, blue: &b, alpha: &a),
                   let cs = CGColorSpace(name: CGColorSpace.sRGB),
                   let cg = ui.cgColor.converted(to: cs, intent: .defaultIntent, options: nil),
                   let comps = cg.components, comps.count >= 3 {
                    r = comps[0]; g = comps[1]; b = comps[2]
                }
                guard i < ramp.colors.count else { return }
                ramp.colors[i] = [Float(max(0, min(1, r))), Float(max(0, min(1, g))), Float(max(0, min(1, b)))]
            }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                // 見本
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: ramp.repeating ? colors + colors.reversed().dropFirst() : colors,
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 30)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 18) {
                        ForEach(0..<ramp.colors.count, id: \.self) { i in
                            ColorPicker("", selection: binding(i), supportsOpacity: false)
                                .labelsHidden()
                                .scaleEffect(1.5)
                                .frame(width: 48, height: 48)
                        }
                        Spacer()
                        Button {
                            if ramp.colors.count > 2 {
                                ramp.colors.removeLast()
                            } else {
                                // 2色の間の色を足して3色にする
                                let a = ramp.colors[0], b = ramp.colors[1]
                                let mid = zip(a, b).map { ($0 + $1) / 2 }
                                ramp.colors = [a, mid, b]
                            }
                        } label: {
                            Image(systemName: ramp.colors.count > 2 ? "minus" : "plus")
                                .font(.system(size: 17, weight: .bold))
                                .frame(width: 40, height: 40)
                                .background(Color.white.opacity(0.15), in: Circle())
                        }
                        .accessibilityLabel(ramp.colors.count > 2 ? tr("2色にする", "Use 2 colors") : tr("3色にする", "Use 3 colors"))
                    }
                    Text(tr("丸をタップで色を選ぶ / − で2色、＋で3色", "Tap a circle to pick a color. − for 2 colors, + for 3."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Picker("", selection: $ramp.repeating) {
                    Text(tr("線全体で1回", "Once per line")).tag(false)
                    Text(tr("くり返す", "Repeat")).tag(true)
                }
                .pickerStyle(.segmented)

                Spacer()
            }
            .padding(20)
            .navigationTitle(tr("グラデーション", "Gradient"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完了", "Done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .preferredColorScheme(.dark)
    }
}


/// 選択中の操作アイコンを置いてよい範囲（上の端・下の端）を画面から測る
struct IconTopLimitKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct IconBottomLimitKey: PreferenceKey {
    static var defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}
