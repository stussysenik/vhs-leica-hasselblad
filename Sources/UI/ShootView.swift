import SwiftUI
import MetalKit

struct ShootView: View {
    let instrument: Instrument
    @StateObject private var controller: CameraController
    @Environment(\.dismiss) private var dismiss

    init(instrument: Instrument) {
        self.instrument = instrument
        _controller = StateObject(wrappedValue: CameraController(instrument: instrument))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            viewfinder
            controls
        }
        .background(Color.black.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden()
        .onAppear { controller.start() }
        .onDisappear { controller.stop() }
        .overlay(alignment: .top) { toastView }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(instrument.body).font(.instrument(15)).foregroundStyle(Theme.ink)
                Text(instrument.mediumName).font(.tech(10)).foregroundStyle(Theme.amber.opacity(0.85))
            }
            Spacer()
            if controller.isRecording {
                HStack(spacing: 6) {
                    Circle().fill(Theme.record).frame(width: 8, height: 8)
                    Text(timecode).font(.tech(12)).foregroundStyle(Theme.ink)
                }
            } else {
                Text(instrument.formatBadge).font(.tech(11)).foregroundStyle(Theme.inkFaint)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    private var viewfinder: some View {
        GeometryReader { geo in
            ZStack {
                if let renderer = controller.renderer {
                    ViewfinderView(renderer: renderer, fps: instrument.fps)
                        .onTapGesture { location in
                            controller.focus(atViewPoint: location, in: geo.size)
                        }
                } else {
                    Text("Metal unavailable").font(.tech(12)).foregroundStyle(Theme.inkDim)
                }
                Color.white.opacity(controller.flash ? 0.85 : 0)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(CGFloat(instrument.aspectH) / CGFloat(instrument.aspectW), contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var controls: some View {
        VStack(spacing: 14) {
            exposureDial
            HStack {
                modePicker
                Spacer()
                shutterButton
                Spacer()
                // balance the layout
                Color.clear.frame(width: 76, height: 10)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 28)
    }

    private var exposureDial: some View {
        VStack(spacing: 4) {
            Text(String(format: "%+.1f EV", controller.exposureEV))
                .font(.tech(11))
                .foregroundStyle(controller.exposureEV == 0 ? Theme.inkFaint : Theme.amber)
            Slider(value: $controller.exposureEV, in: -2...2, step: 1.0 / 3.0)
                .tint(Theme.amber.opacity(0.7))
        }
    }

    private var modePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(CaptureMode.allCases, id: \.rawValue) { mode in
                Button {
                    guard !controller.isRecording else { return }
                    controller.mode = mode
                } label: {
                    Text(mode.rawValue)
                        .font(.tech(11)).tracking(2)
                        .foregroundStyle(controller.mode == mode ? Theme.ink : Theme.inkFaint)
                }
            }
        }
        .frame(width: 76, alignment: .leading)
    }

    private var shutterButton: some View {
        Button { controller.shutter() } label: {
            ZStack {
                Circle()
                    .strokeBorder(Theme.ink.opacity(0.9), lineWidth: 3)
                    .frame(width: 72, height: 72)
                if controller.mode == .video {
                    RoundedRectangle(cornerRadius: controller.isRecording ? 6 : 27)
                        .fill(Theme.record)
                        .frame(width: controller.isRecording ? 28 : 54,
                               height: controller.isRecording ? 28 : 54)
                        .animation(.spring(duration: 0.3), value: controller.isRecording)
                } else {
                    Circle().fill(Theme.ink).frame(width: 54, height: 54)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var toastView: some View {
        Group {
            if let toast = controller.toast {
                Text(toast)
                    .font(.tech(11))
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 60)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: controller.toast)
    }

    private var timecode: String {
        String(format: "%02d:%02d", controller.recordSeconds / 60, controller.recordSeconds % 60)
    }
}

struct ViewfinderView: UIViewRepresentable {
    let renderer: Renderer
    let fps: Int

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView()
        view.device = renderer.device
        view.delegate = renderer
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = fps
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        view.preferredFramesPerSecond = fps
    }
}
