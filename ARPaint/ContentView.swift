import SwiftUI
import ARKit

struct ARViewContainer: UIViewRepresentable {
    let controller: PaintController
    func makeUIView(context: Context) -> ARSCNView { controller.sceneView }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

struct ContentView: View {
    @StateObject private var paint = PaintController()
    @State private var confirmClear = false
    @State private var panelOpen = true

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

            VStack(spacing: 12) {
                topBar
                if let msg = paint.trackingMessage {
                    pill(msg, icon: "viewfinder")
                } else if paint.strokeCount == 0 {
                    pill(paint.mode == .air ? "画面をなぞって空間に描こう" : "壁や床をなぞって描こう",
                         icon: "hand.draw")
                }
                Spacer()
                if let toast = paint.toast {
                    pill(toast, icon: "checkmark.circle.fill")
                        .transition(.opacity)
                }
                bottomPanel
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .animation(.easeOut(duration: 0.2), value: paint.toast)
            .animation(.easeOut(duration: 0.2), value: panelOpen)
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            paint.start()
        }
        .onDisappear { paint.pause() }
        .confirmationDialog("すべての線を消しますか？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("すべて消す", role: .destructive) { paint.clear() }
            Button("消して位置もリセット", role: .destructive) { paint.resetWorld() }
            Button("キャンセル", role: .cancel) {}
        }
    }

    // MARK: 上部ボタン

    private var topBar: some View {
        HStack(spacing: 10) {
            circleButton("arrow.uturn.backward", disabled: paint.strokeCount == 0) { paint.undo() }
            circleButton("trash", disabled: paint.strokeCount == 0) { confirmClear = true }
            Spacer()
            circleButton("camera.fill") { paint.saveSnapshot() }
        }
    }

    // MARK: 下部パネル

    private var bottomPanel: some View {
        VStack(spacing: 14) {
            HStack {
                Picker("モード", selection: $paint.mode) {
                    ForEach(DrawMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                Button {
                    panelOpen.toggle()
                } label: {
                    Image(systemName: panelOpen ? "chevron.down" : "slider.horizontal.3")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 32)
                }
                .foregroundStyle(.white)
            }

            if panelOpen {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(palette.indices, id: \.self) { i in
                            swatch(palette[i])
                        }
                        ColorPicker("", selection: $paint.color, supportsOpacity: false)
                            .labelsHidden()
                            .frame(width: 34, height: 34)
                    }
                    .padding(.vertical, 2)
                }

                HStack(spacing: 12) {
                    Circle()
                        .fill(paint.color)
                        .frame(width: CGFloat(4 + paint.radius * 1400),
                               height: CGFloat(4 + paint.radius * 1400))
                        .frame(width: 34, height: 34)
                    Slider(value: $paint.radius, in: 0.0015...0.02)
                    Text("太さ").font(.caption).foregroundStyle(.secondary)
                }

                if paint.mode == .air {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.up.and.down.and.sparkles")
                            .frame(width: 34)
                        Slider(value: $paint.distance, in: 0.1...1.5)
                        Text(String(format: "%.0fcm", paint.distance * 100))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }

                Toggle(isOn: $paint.neon) {
                    Label("ネオン", systemImage: "sparkles")
                }
                .tint(paint.color)
            }
        }
        .padding(16)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: パーツ

    private func swatch(_ c: Color) -> some View {
        let selected = UIColor(c) == UIColor(paint.color)
        return Button {
            paint.color = c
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
                .frame(width: 46, height: 46)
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
