import AVFoundation
import Metal
import CoreVideo

// Writes the processed outTex frames plus microphone audio to a .mov.
// Video appends ride the render command buffer's completion; audio comes
// straight from the capture callback. A serial queue orders both.

final class Recorder {
    let url: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let audioInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private let appendQueue = DispatchQueue(label: "emulsion.recorder")
    private var textureCache: CVMetalTextureCache?
    private var sessionStarted = false
    private(set) var isRecording = false

    init?(device: MTLDevice, width: Int, height: Int, fps: Int) {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("mov")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return nil }
        self.writer = writer

        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 24_000_000,
                AVVideoExpectedSourceFrameRateKey: fps,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = true
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])

        audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: 44_100,
            AVEncoderBitRateKey: 96_000,
        ])
        audioInput.expectsMediaDataInRealTime = true

        guard writer.canAdd(videoInput), writer.canAdd(audioInput) else { return nil }
        writer.add(videoInput)
        writer.add(audioInput)
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
        guard writer.startWriting() else { return nil }
        isRecording = true
    }

    func appendVideo(texture: MTLTexture, pts: CMTime, commandBuffer: MTLCommandBuffer) {
        guard isRecording, videoInput.isReadyForMoreMediaData,
              let pool = adaptor.pixelBufferPool, let cache = textureCache else { return }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pb)
        guard let pixelBuffer = pb else { return }
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pixelBuffer, nil,
                                                  .bgra8Unorm, texture.width, texture.height, 0, &cvTex)
        guard let cvTex, let dst = CVMetalTextureGetTexture(cvTex),
              let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        blit.copy(from: texture, to: dst)
        blit.endEncoding()

        let keepAlive = cvTex
        commandBuffer.addCompletedHandler { [weak self] _ in
            _ = keepAlive
            guard let self else { return }
            self.appendQueue.async {
                guard self.isRecording else { return }
                if !self.sessionStarted {
                    self.writer.startSession(atSourceTime: pts)
                    self.sessionStarted = true
                }
                if self.videoInput.isReadyForMoreMediaData {
                    self.adaptor.append(pixelBuffer, withPresentationTime: pts)
                }
            }
        }
    }

    func appendAudio(_ sample: CMSampleBuffer) {
        appendQueue.async { [self] in
            guard isRecording, sessionStarted, audioInput.isReadyForMoreMediaData else { return }
            audioInput.append(sample)
        }
    }

    func finish(completion: @escaping (URL?) -> Void) {
        appendQueue.async { [self] in
            guard isRecording else { completion(nil); return }
            isRecording = false
            guard sessionStarted else {
                writer.cancelWriting()
                completion(nil)
                return
            }
            videoInput.markAsFinished()
            audioInput.markAsFinished()
            writer.finishWriting { [self] in
                completion(writer.status == .completed ? url : nil)
            }
        }
    }
}
