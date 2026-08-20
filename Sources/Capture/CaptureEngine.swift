import AVFoundation

// Owns the AVCaptureSession: back camera video (BGRA) + microphone audio.
// Frames flow out through closures; the engine has no idea rendering exists.

final class CaptureEngine: NSObject {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "emulsion.session")
    private let videoQueue = DispatchQueue(label: "emulsion.video")
    private let audioQueue = DispatchQueue(label: "emulsion.audio")
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()
    private var configured = false

    var onVideoFrame: ((CVPixelBuffer, CMTime) -> Void)?
    var onAudioSample: ((CMSampleBuffer) -> Void)?
    private(set) var hasCamera = false

    func start(fps: Int) {
        sessionQueue.async { [self] in
            requestAccessIfNeeded()
            if !configured { configure() }
            setFrameRate(fps)
            if hasCamera && !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func requestAccessIfNeeded() {
        for media in [AVMediaType.video, .audio] where AVCaptureDevice.authorizationStatus(for: media) == .notDetermined {
            let sem = DispatchSemaphore(value: 0)
            AVCaptureDevice.requestAccess(for: media) { _ in sem.signal() }
            sem.wait()
        }
    }

    private func configure() {
        configured = true
        session.beginConfiguration()
        session.sessionPreset = .hd1920x1080

        if let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
           let input = try? AVCaptureDeviceInput(device: camera),
           session.canAddInput(input) {
            session.addInput(input)
            hasCamera = true
        }

        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
        if let conn = videoOutput.connection(with: .video), conn.isVideoRotationAngleSupported(90) {
            conn.videoRotationAngle = 90  // portrait
        }

        if let mic = AVCaptureDevice.default(for: .audio),
           let micInput = try? AVCaptureDeviceInput(device: mic),
           session.canAddInput(micInput) {
            session.addInput(micInput)
            audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
            if session.canAddOutput(audioOutput) { session.addOutput(audioOutput) }
        }

        session.commitConfiguration()
    }

    private func setFrameRate(_ fps: Int) {
        guard let input = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first(where: { $0.device.hasMediaType(.video) })
        else { return }
        let device = input.device
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
        guard device.activeFormat.videoSupportedFrameRateRanges.contains(where: {
            $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate
        }) else { return }
        do {
            try device.lockForConfiguration()
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
            device.unlockForConfiguration()
        } catch {}
    }

    func focus(at point: CGPoint) {
        sessionQueue.async { [self] in
            guard let input = session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }).first(where: { $0.device.hasMediaType(.video) })
            else { return }
            let device = input.device
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = point
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = point
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }
}

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        if output === videoOutput {
            guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
            onVideoFrame?(pb, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
        } else {
            onAudioSample?(sampleBuffer)
        }
    }
}
