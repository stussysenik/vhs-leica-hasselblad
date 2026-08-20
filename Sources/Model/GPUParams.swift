import simd
import Foundation

// Swift mirrors of the MSL param structs. Every field is a SIMD4<Float>
// (16-byte aligned on both sides) so memory layout matches trivially and the
// structs can be handed to setBytes as-is.

struct LensParamsGPU {
    var vignette: SIMD4<Float>
    var glow: SIMD4<Float>
    var ca: SIMD4<Float>
    var field: SIMD4<Float>
}

struct FilmParamsGPU {
    var sens0: SIMD4<Float>
    var sens1: SIMD4<Float>
    var sens2: SIMD4<Float>
    var dir0: SIMD4<Float>
    var dir1: SIMD4<Float>
    var dir2: SIMD4<Float>
    var curveR: SIMD4<Float>
    var curveG: SIMD4<Float>
    var curveB: SIMD4<Float>
    var shape: SIMD4<Float>
    var grain: SIMD4<Float>
    var halation: SIMD4<Float>
    var printer: SIMD4<Float>
    var motion: SIMD4<Float>
}

struct VHSParamsGPU {
    var res: SIMD4<Float>
    var timing: SIMD4<Float>
    var jitter: SIMD4<Float>
    var headswitch: SIMD4<Float>
    var noise: SIMD4<Float>
    var color: SIMD4<Float>
    var levels: SIMD4<Float>
}

struct CCDParamsGPU {
    var sensor: SIMD4<Float>
    var proc: SIMD4<Float>
    var noise: SIMD4<Float>
    var comp: SIMD4<Float>
    var wb: SIMD4<Float>
}

// Pure Tool -> GPU conversions.
enum ParamBridge {

    static func lens(_ l: LensProfile) -> LensParamsGPU {
        LensParamsGPU(
            vignette: l.vignette,
            glow: SIMD4(l.veilingFlare, 0, l.highlightGlow, l.microContrast),
            ca: SIMD4(l.caPixels, l.distortion, 0, 0),
            field: SIMD4(l.cornerSoftness, 0, 0, 0))
    }

    static func film(_ s: FilmStock, instrument: Instrument, time: Float,
                     seed: Float, outHeight: Float, videoMode: Bool) -> FilmParamsGPU {
        let a = s.dirAmount
        // DIR coupler rows: inhibit own layer less than neighbors, rows sum to 1
        let d0 = SIMD4<Float>(1 + 2 * a, -a, -a, 0)
        let d1 = SIMD4<Float>(-a, 1 + 2 * a, -a, 0)
        let d2 = SIMD4<Float>(-a, -a, 1 + 2 * a, 0)
        // grain is physical: fixed clump size on the emulsion means a larger
        // gate (6x6) renders finer relative grain than 135
        let pitch = max(s.grainPitch * (36.0 / instrument.formatWidth) * (outHeight / 1080.0), 0.7)
        let weave: Float = videoMode ? s.weaveAmp * (outHeight / 1080.0) : 0
        let flicker: Float = videoMode ? s.flicker : 0
        return FilmParamsGPU(
            sens0: SIMD4(s.sensR, 0), sens1: SIMD4(s.sensG, 0), sens2: SIMD4(s.sensB, 0),
            dir0: d0, dir1: d1, dir2: d2,
            curveR: s.curveR, curveG: s.curveG, curveB: s.curveB,
            shape: SIMD4(s.toe, s.shoulder, s.isBW ? 1 : 0, s.isSlide ? 1 : 0),
            grain: SIMD4(pitch, s.grainStrength, s.grainDecorrelation, seed),
            halation: SIMD4(s.halation, s.halationGreenLeak, 0, 0),
            printer: SIMD4(s.printGamma, s.printEV, s.paperShoulder, s.saturation),
            motion: SIMD4(weave, 0.45, flicker, time))
    }

    static func tape(_ d: TapeDeck, time: Float, seed: Float, outHeight: Float) -> VHSParamsGPU {
        let k = outHeight / 1080.0
        return VHSParamsGPU(
            res: SIMD4(d.lumaTVL, d.chromaTVL, d.ringing, d.ringRadius * k),
            timing: SIMD4(time, seed, 1, 0),
            jitter: SIMD4(d.tbeAmp * k, 1, d.waveAmp * k, d.waveSpeed),
            headswitch: SIMD4(d.headSwitchHeight * k, d.headSwitchShift * k, d.headSwitchNoise, 0),
            noise: SIMD4(d.lumaNoise, d.chromaNoise, d.dropoutRate, d.dropoutLen * k),
            color: SIMD4(d.saturation, d.hueError, d.chromaDelay * k, d.lineAverage),
            levels: SIMD4(d.blackLift, d.whiteKnee, 0, 0))
    }

    static func ccd(_ c: CCDCamera, time: Float, seed: Float) -> CCDParamsGPU {
        CCDParamsGPU(
            sensor: SIMD4(c.clipLevel, c.bloom, c.smear, seed),
            proc: SIMD4(c.sharpenAmount, c.sharpenRadius, c.saturation, c.contrast),
            noise: SIMD4(c.lumaNoise, c.chromaNoise, c.chromaBlur, time),
            comp: SIMD4(c.bandingLevels, c.bandingAmount, 0, 0),
            wb: SIMD4(c.whiteBalance, 0))
    }
}
