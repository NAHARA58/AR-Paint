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

    /// 最初のコマを撮った時刻（音声と合わせるため。CACurrentMediaTime と同じ時計）
    private(set) var videoStartHost: CFTimeInterval?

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

        if startTime == nil {
            startTime = time
            videoStartHost = CACurrentMediaTime()
        }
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

    /// 映像だけの動画に音声を重ねた動画を作る。audioOffset：映像の始まりから見た音声の始まり（秒）
    static func merge(video: URL, audio: URL, audioOffset: Double, completion: @escaping (URL?) -> Void) {
        let vAsset = AVURLAsset(url: video)
        let aAsset = AVURLAsset(url: audio)
        let comp = AVMutableComposition()
        guard let vt = vAsset.tracks(withMediaType: .video).first,
              let cvt = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { completion(nil); return }
        let vDur = vAsset.duration
        do {
            try cvt.insertTimeRange(CMTimeRange(start: .zero, duration: vDur), of: vt, at: .zero)
        } catch { completion(nil); return }
        cvt.preferredTransform = vt.preferredTransform

        if let at = aAsset.tracks(withMediaType: .audio).first,
           let cat = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let aDur = aAsset.duration.seconds
            // 音声が映像より先に始まっていたら、その分を切る。後なら、その分ずらして置く
            let skip = max(0, -audioOffset)
            let place = max(0, audioOffset)
            let len = min(aDur - skip, vDur.seconds - place)
            if len > 0.05 {
                let src = CMTimeRange(start: CMTime(seconds: skip, preferredTimescale: 48000),
                                      duration: CMTime(seconds: len, preferredTimescale: 48000))
                try? cat.insertTimeRange(src, of: at, at: CMTime(seconds: place, preferredTimescale: 48000))
            }
        }

        let out = FileManager.default.temporaryDirectory.appendingPathComponent("ARPaint-\(UUID().uuidString).mp4")
        guard let export = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else {
            completion(nil); return
        }
        export.outputURL = out
        export.outputFileType = .mp4
        export.exportAsynchronously {
            completion(export.status == .completed ? out : nil)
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


/// 録画中の音声をマイクから録る（ほかのアプリの音楽は止めない）
final class AudioCapture {
    let url: URL
    private let engine = AVAudioEngine()
    private var file: AVAudioFile?
    private let lock = NSLock()
    /// 最初の音を録った時刻（CACurrentMediaTime と同じ時計）
    private var startHost: CFTimeInterval?

    /// マイクの使用が許可されているときだけ使う
    init?() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("ARPaint-\(UUID().uuidString).m4a")
        let session = AVAudioSession.sharedInstance()
        do {
            // 音楽を流したままにして、その音も一緒に録る
            try session.setCategory(.playAndRecord, mode: .videoRecording,
                                    options: [.mixWithOthers, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch { return nil }
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        guard fmt.sampleRate > 0, fmt.channelCount > 0 else { return nil }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: fmt.sampleRate,
            AVNumberOfChannelsKey: fmt.channelCount,
            AVEncoderBitRateKey: 128_000,
        ]
        guard let f = try? AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: fmt.commonFormat, interleaved: fmt.isInterleaved) else { return nil }
        file = f
        input.installTap(onBus: 0, bufferSize: 4096, format: fmt) { [weak self] buffer, when in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            if self.startHost == nil {
                self.startHost = when.isHostTimeValid ? AVAudioTime.seconds(forHostTime: when.hostTime) : CACurrentMediaTime()
            }
            try? self.file?.write(from: buffer)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return nil
        }
    }

    /// 止めて、録れたファイルと始まりの時刻を返す
    func stop() -> (url: URL, startHost: CFTimeInterval)? {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock()
        file = nil   // 閉じてファイルを仕上げる
        let start = startHost
        lock.unlock()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard let start else {
            try? FileManager.default.removeItem(at: url)
            return nil
        }
        return (url, start)
    }
}
