import SwiftUI
import Metal
import CoreMedia

enum CaptureMode: String, CaseIterable {
    case photo = "PHOTO"
    case video = "VIDEO"
}

// Glues capture -> renderer -> recorder for one instrument session.
@MainActor
final class CameraController: ObservableObject {
    let instrument: Instrument
    let renderer: Renderer?
    private let engine = CaptureEngine()
    private var recorder: Recorder?

    @Published var mode: CaptureMode {
        didSet { renderer?.videoMode = mode == .video }
    }
    @Published var exposureEV: Float = 0 {
        didSet { renderer?.exposureEV = exposureEV }
    }
    @Published var isRecording = false
    @Published var recordSeconds = 0
    @Published var toast: String?
    @Published var flash = false
    private var timer: Timer?

    init(instrument: Instrument) {
        self.instrument = instrument
        self.renderer = Renderer(instrument: instrument)
        let initialMode: CaptureMode = instrument.family == .film ? .photo : .video
        self.mode = initialMode
        renderer?.videoMode = initialMode == .video

        engine.onVideoFrame = { [weak self] pb, pts in
            self?.renderer?.ingest(pixelBuffer: pb, pts: pts)
        }
        engine.onAudioSample = { [weak self] sample in
            self?.recorder?.appendAudio(sample)
        }
    }

    func start() { engine.start(fps: instrument.fps) }

    func stop() {
        if isRecording { stopRecording() }
        engine.stop()
    }

    func focus(atViewPoint p: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        // portrait (90°) view -> landscape sensor coordinates
        engine.focus(at: CGPoint(x: p.y / size.height, y: 1 - p.x / size.width))
    }

    func shutter() {
        switch mode {
        case .photo: capturePhoto()
        case .video: isRecording ? stopRecording() : startRecording()
        }
    }

    private func capturePhoto() {
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        withAnimation(.easeIn(duration: 0.05)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            withAnimation(.easeOut(duration: 0.25)) { self.flash = false }
        }
        renderer?.requestPhoto { [weak self] image in
            MediaSaver.save(image: image) { ok in
                self?.show(ok ? "Saved to library" : "Could not save")
            }
        }
    }

    private func startRecording() {
        guard let renderer else { return }
        let size = Renderer.outputSize(srcW: 1080, srcH: 1920,
                                       aspectW: instrument.aspectW, aspectH: instrument.aspectH)
        guard let rec = Recorder(device: renderer.device, width: size.width,
                                 height: size.height, fps: instrument.fps) else {
            show("Recorder unavailable")
            return
        }
        recorder = rec
        renderer.recorder = rec
        isRecording = true
        recordSeconds = 0
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recordSeconds += 1 }
        }
    }

    private func stopRecording() {
        timer?.invalidate()
        timer = nil
        isRecording = false
        renderer?.recorder = nil
        let rec = recorder
        recorder = nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        rec?.finish { [weak self] url in
            guard let url else {
                Task { @MainActor in self?.show("Nothing recorded") }
                return
            }
            MediaSaver.save(videoURL: url) { ok in
                self?.show(ok ? "Take saved to library" : "Could not save take")
            }
        }
    }

    private func show(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.toast == message { self?.toast = nil }
        }
    }
}
