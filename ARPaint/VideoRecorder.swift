import AVFoundation
import CoreVideo
import Metal
import Photos
import SceneKit

/// ARの映像（カメラ＋描いた線）だけを別に描画して動画ファイルに書き出す。
/// 画面上のボタンやパネルは映らない。
final class VideoRecorder {
    let url: URL

    private let renderer: SCNRenderer
    private let commandQueue: MTLCommandQueue
    private var textureCache: CVMetalTextureCache?
    private let depthTexture: MTLTexture
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let width: Int
    private let height: Int

    private let writeQueue = DispatchQueue(label: "arpaint.video.write")
    private let group = DispatchGroup()
    private let lock = NSLock()
    private var accepting = true

    // 描画スレッドだけが触る
    private var startTime: TimeInterval?
    private var lastTime: TimeInterval = -1

    // writeQueue だけが触る
    private var framesWritten = 0

    private static let fps: Double = 30

    init?(device: MTLDevice, scene: SCNScene, viewSize: CGSize) {
        guard viewSize.width > 0, viewSize.height > 0 else { return nil }
        let w = 1080
        let h = Int((Double(w) * Double(viewSize.height / viewSize.width) / 2).rounded()) * 2
        width = w
        height = h

        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ARPaint-\(UUID().uuidString).mp4")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        self.writer = writer

        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
            // 画面（写真）と同じ sRGB 相当の色として記録する
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = true
        self.input = input

        adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            ]
        )

        guard writer.canAdd(input) else { return nil }
        writer.add(input)
        guard writer.startWriting() else { return nil }
        writer.startSession(atSourceTime: .zero)

        CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache)

        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float,
                                                          width: w, height: h, mipmapped: false)
        dd.usage = .renderTarget
        dd.storageMode = .private
        guard let depth = device.makeTexture(descriptor: dd),
              let queue = device.makeCommandQueue() else { return nil }
        depthTexture = depth
        commandQueue = queue

        renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.usesReverseZ = true
        renderer.autoenablesDefaultLighting = true
    }

    /// 描画スレッドから毎コマ呼ぶ（30fpsに間引く）
    func capture(pointOfView: SCNNode?, time: TimeInterval) {
        lock.lock(); let ok = accepting; lock.unlock()
        guard ok, let pov = pointOfView else { return }
        if startTime != nil, time - lastTime < 1 / Self.fps - 0.003 { return }
        guard input.isReadyForMoreMediaData,
              let pool = adaptor.pixelBufferPool,
              let cache = textureCache else { return }

        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        guard let pixelBuffer = pb else { return }

        var cvTexture: CVMetalTexture?
        // _srgb にすると、SceneKit の明るさの計算結果が画面と同じ sRGB で書き込まれる
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixelBuffer, nil, .bgra8Unorm_srgb,
                                                  width, height, 0, &cvTexture)
        guard let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture),
              let cb = commandQueue.makeCommandBuffer() else { return }

        if startTime == nil { startTime = time }
        lastTime = time
        let pts = CMTime(seconds: time - (startTime ?? time), preferredTimescale: 600)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depthTexture
        pass.depthAttachment.loadAction = .clear
        // SceneKit は奥行きを逆向き（手前が1、奥が0）で扱うので 0 でクリアする
        pass.depthAttachment.clearDepth = 0
        pass.depthAttachment.storeAction = .dontCare

        renderer.pointOfView = pov
        renderer.render(atTime: time,
                        viewport: CGRect(x: 0, y: 0, width: width, height: height),
                        commandBuffer: cb, passDescriptor: pass)

        group.enter()
        cb.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            self.writeQueue.async {
                withExtendedLifetime(cvTexture) {
                    if self.input.isReadyForMoreMediaData,
                       self.adaptor.append(pixelBuffer, withPresentationTime: pts) {
                        self.framesWritten += 1
                    }
                }
                self.group.leave()
            }
        }
        cb.commit()
    }

    /// 録画を止めてファイルを仕上げる。失敗・0コマなら nil
    func stop(completion: @escaping (URL?) -> Void) {
        lock.lock(); accepting = false; lock.unlock()
        group.notify(queue: writeQueue) {
            guard self.framesWritten > 0 else {
                self.writer.cancelWriting()
                completion(nil)
                return
            }
            self.input.markAsFinished()
            self.writer.finishWriting {
                completion(self.writer.status == .completed ? self.url : nil)
            }
        }
    }

    /// 写真アプリに保存して、一時ファイルを消す
    static func saveToPhotos(_ url: URL, completion: @escaping (Bool) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                try? FileManager.default.removeItem(at: url)
                completion(false)
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }, completionHandler: { ok, _ in
                try? FileManager.default.removeItem(at: url)
                completion(ok)
            })
        }
    }
}
