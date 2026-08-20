import simd
import Foundation

// Data-only catalog. Every instrument is a complete signal chain:
// body + glass + medium. Parameter values are derived from published
// characteristic curves, format specs and era measurements (see README).

struct FilmStock {
    let name: String
    // spectral coupling rows: scene RGB -> layer exposure (rows ~sum to 1;
    // tungsten balance is encoded as channel gain bias)
    let sensR: SIMD3<Float>
    let sensG: SIMD3<Float>
    let sensB: SIMD3<Float>
    let dirAmount: Float            // DIR coupler inhibition (saturation/separation)
    let curveR: SIMD4<Float>        // Dmin, Dmax, gamma, logE speed offset
    let curveG: SIMD4<Float>
    let curveB: SIMD4<Float>
    let toe: Float                  // softness of toe (density units)
    let shoulder: Float
    let isBW: Bool
    let isSlide: Bool
    let grainPitch: Float           // clump size in px at 1080p on a 35mm frame
    let grainStrength: Float        // density-domain sigma at mid density
    let grainDecorrelation: Float   // 0 = mono grain, 1 = fully per-dye
    let halation: Float             // red-layer re-exposure gain
    let halationGreenLeak: Float
    let printGamma: Float           // paper/scan gamma (negatives only)
    let printEV: Float
    let paperShoulder: Float
    let saturation: Float
    let weaveAmp: Float             // gate weave px (motion mode)
    let flicker: Float
}

struct TapeDeck {
    let name: String
    let lumaTVL: Float              // horizontal luma resolution, TV lines
    let chromaTVL: Float            // color-under chroma resolution
    let ringing: Float              // FM pre-emphasis overshoot amount
    let ringRadius: Float           // overshoot support, px
    let tbeAmp: Float               // time-base error, px
    let waveAmp: Float              // slow tracking wave, px
    let waveSpeed: Float
    let headSwitchHeight: Float     // px band at frame bottom
    let headSwitchShift: Float
    let headSwitchNoise: Float
    let lumaNoise: Float
    let chromaNoise: Float
    let dropoutRate: Float          // probability per line per frame
    let dropoutLen: Float           // px
    let saturation: Float
    let hueError: Float             // radians of per-line phase noise
    let chromaDelay: Float          // px subcarrier delay
    let lineAverage: Float          // 0/1: 2-line chroma averaging
    let blackLift: Float
    let whiteKnee: Float
}

struct CCDCamera {
    let name: String
    let clipLevel: Float            // full-well in linear light
    let bloom: Float
    let smear: Float                // vertical smear strength
    let smearReach: Float           // fraction of frame height
    let sharpenAmount: Float
    let sharpenRadius: Float
    let saturation: Float
    let contrast: Float
    let lumaNoise: Float
    let chromaNoise: Float
    let chromaBlur: Float           // blotch size px
    let bandingLevels: Float
    let bandingAmount: Float
    let whiteBalance: SIMD3<Float>
}

struct LensProfile {
    let name: String
    let vignette: SIMD4<Float>      // strength, falloff power, clip radius, feather
    let veilingFlare: Float
    let highlightGlow: Float
    let microContrast: Float        // <1 gentler (pre-ASPH), >1 modern bite
    let caPixels: Float             // lateral CA at corner, px
    let distortion: Float           // k1
    let cornerSoftness: Float       // px at corner
    let glowSigma: Float            // blur sigma (quarter-res px) for its halo
    let glowThreshold: Float        // linear threshold feeding the blur chain
}

enum Medium {
    case film(FilmStock)
    case tape(TapeDeck)
    case ccd(CCDCamera)
}

enum InstrumentFamily: String, CaseIterable {
    case film = "FILM"
    case tape = "TAPE"
    case ccd = "CCD"
}

struct Instrument: Identifiable {
    let id: String
    let body: String
    let era: String
    let note: String
    let lens: LensProfile
    let medium: Medium
    let aspectW: Float
    let aspectH: Float
    let formatWidth: Float          // mm, scales grain relative to 35mm
    let fps: Int

    var family: InstrumentFamily {
        switch medium {
        case .film: return .film
        case .tape: return .tape
        case .ccd: return .ccd
        }
    }

    var mediumName: String {
        switch medium {
        case .film(let s): return s.name
        case .tape(let d): return d.name
        case .ccd(let c): return c.name
        }
    }

    var formatBadge: String {
        if aspectW == aspectH { return "6×6" }
        if aspectW / aspectH > 1.4 { return "135 · 3:2" }
        return "4:3"
    }
}

// MARK: - Glass

enum Glass {
    static let summilux35preASPH = LensProfile(
        name: "Summilux 35 f/1.4 pre-ASPH",
        vignette: SIMD4(0.55, 0.9, 0.72, 0.35),
        veilingFlare: 0.06, highlightGlow: 0.38, microContrast: 0.92,
        caPixels: 2.4, distortion: -0.015, cornerSoftness: 2.6,
        glowSigma: 9, glowThreshold: 0.9)

    static let summicron50 = LensProfile(
        name: "Summicron 50 f/2",
        vignette: SIMD4(0.35, 0.7, 0.8, 0.3),
        veilingFlare: 0.02, highlightGlow: 0.12, microContrast: 1.0,
        caPixels: 1.0, distortion: 0.0, cornerSoftness: 1.0,
        glowSigma: 6, glowThreshold: 1.2)

    static let elmarit28 = LensProfile(
        name: "Elmarit 28 f/2.8",
        vignette: SIMD4(0.45, 1.0, 0.7, 0.35),
        veilingFlare: 0.03, highlightGlow: 0.1, microContrast: 1.03,
        caPixels: 1.8, distortion: -0.03, cornerSoftness: 1.6,
        glowSigma: 6, glowThreshold: 1.2)

    static let planar80 = LensProfile(
        name: "Planar 80 f/2.8 T*",
        vignette: SIMD4(0.3, 0.55, 0.85, 0.25),
        veilingFlare: 0.015, highlightGlow: 0.08, microContrast: 1.05,
        caPixels: 0.7, distortion: 0.005, cornerSoftness: 0.7,
        glowSigma: 5, glowThreshold: 1.4)

    static let nikkor50 = LensProfile(
        name: "Nikkor 50 f/1.4 AI-S",
        vignette: SIMD4(0.5, 0.85, 0.75, 0.3),
        veilingFlare: 0.05, highlightGlow: 0.25, microContrast: 0.97,
        caPixels: 2.0, distortion: -0.01, cornerSoftness: 2.0,
        glowSigma: 8, glowThreshold: 1.0)

    static let camcorderZoom = LensProfile(
        name: "f/1.6 servo zoom",
        vignette: SIMD4(0.35, 0.8, 0.75, 0.4),
        veilingFlare: 0.08, highlightGlow: 0.2, microContrast: 0.95,
        caPixels: 3.0, distortion: -0.04, cornerSoftness: 3.0,
        glowSigma: 7, glowThreshold: 0.8)

    static let compactZoom = LensProfile(
        name: "5.8-17.4mm f/2.8",
        vignette: SIMD4(0.3, 0.7, 0.8, 0.35),
        veilingFlare: 0.03, highlightGlow: 0.06, microContrast: 1.05,
        caPixels: 2.2, distortion: -0.03, cornerSoftness: 1.8,
        glowSigma: 5, glowThreshold: 1.2)
}

// MARK: - Stocks

enum Stocks {
    // Kodak Portra 400 — wide latitude, gamma ~0.55, long soft shoulder,
    // restrained coupler saturation tuned for skin.
    static let portra400 = FilmStock(
        name: "Kodak Portra 400",
        sensR: SIMD3(0.88, 0.10, 0.02), sensG: SIMD3(0.07, 0.86, 0.07), sensB: SIMD3(0.02, 0.10, 0.88),
        dirAmount: 0.10,
        curveR: SIMD4(0.18, 2.30, 0.58, 0.00),
        curveG: SIMD4(0.55, 2.65, 0.57, 0.00),
        curveB: SIMD4(0.85, 2.95, 0.56, 0.00),
        toe: 0.16, shoulder: 0.45, isBW: false, isSlide: false,
        grainPitch: 1.7, grainStrength: 0.045, grainDecorrelation: 0.55,
        halation: 0.04, halationGreenLeak: 0.25,
        printGamma: 1.55, printEV: 0.0, paperShoulder: 0.55, saturation: 0.92,
        weaveAmp: 1.1, flicker: 0.02)

    // Kodak Ektar 100 — highest color neg saturation, gamma ~0.65, fine grain.
    static let ektar100 = FilmStock(
        name: "Kodak Ektar 100",
        sensR: SIMD3(0.94, 0.05, 0.01), sensG: SIMD3(0.04, 0.92, 0.04), sensB: SIMD3(0.01, 0.06, 0.93),
        dirAmount: 0.18,
        curveR: SIMD4(0.15, 2.55, 0.66, 0.00),
        curveG: SIMD4(0.50, 2.90, 0.65, 0.00),
        curveB: SIMD4(0.80, 3.20, 0.64, 0.00),
        toe: 0.10, shoulder: 0.30, isBW: false, isSlide: false,
        grainPitch: 1.25, grainStrength: 0.028, grainDecorrelation: 0.5,
        halation: 0.03, halationGreenLeak: 0.2,
        printGamma: 1.55, printEV: 0.0, paperShoulder: 0.5, saturation: 1.12,
        weaveAmp: 1.0, flicker: 0.015)

    // CineStill 800T — Vision3 500T with rem-jet removed: tungsten balance
    // under daylight and unmistakable red halation.
    static let cinestill800T = FilmStock(
        name: "CineStill 800T",
        sensR: SIMD3(0.72, 0.10, 0.02), sensG: SIMD3(0.06, 0.86, 0.08), sensB: SIMD3(0.02, 0.10, 1.14),
        dirAmount: 0.12,
        curveR: SIMD4(0.20, 2.40, 0.55, 0.15),
        curveG: SIMD4(0.55, 2.70, 0.54, 0.15),
        curveB: SIMD4(0.85, 3.00, 0.53, 0.15),
        toe: 0.18, shoulder: 0.50, isBW: false, isSlide: false,
        grainPitch: 2.1, grainStrength: 0.065, grainDecorrelation: 0.6,
        halation: 0.55, halationGreenLeak: 0.18,
        printGamma: 1.6, printEV: 0.0, paperShoulder: 0.55, saturation: 0.98,
        weaveAmp: 1.3, flicker: 0.03)

    // Kodak Tri-X 400 — panchromatic, gamma ~0.62, famous gritty grain.
    static let triX400 = FilmStock(
        name: "Kodak Tri-X 400",
        sensR: SIMD3(0.88, 0.10, 0.02), sensG: SIMD3(0.07, 0.86, 0.07), sensB: SIMD3(0.02, 0.10, 0.88),
        dirAmount: 0.0,
        curveR: SIMD4(0.25, 2.40, 0.62, 0.00),
        curveG: SIMD4(0.25, 2.40, 0.62, 0.00),
        curveB: SIMD4(0.25, 2.40, 0.62, 0.00),
        toe: 0.14, shoulder: 0.40, isBW: true, isSlide: false,
        grainPitch: 2.3, grainStrength: 0.085, grainDecorrelation: 0.0,
        halation: 0.06, halationGreenLeak: 0.3,
        printGamma: 1.7, printEV: 0.0, paperShoulder: 0.6, saturation: 1.0,
        weaveAmp: 1.2, flicker: 0.03)

    // Kodak Ektachrome E100 — reversal: steep (effective gamma ~1.8),
    // deep Dmax, clean cool neutrals, tight latitude.
    static let e100 = FilmStock(
        name: "Ektachrome E100",
        sensR: SIMD3(0.93, 0.06, 0.01), sensG: SIMD3(0.05, 0.91, 0.04), sensB: SIMD3(0.01, 0.05, 0.96),
        dirAmount: 0.10,
        curveR: SIMD4(0.20, 3.60, -1.75, 0.00),
        curveG: SIMD4(0.20, 3.70, -1.80, 0.00),
        curveB: SIMD4(0.20, 3.80, -1.78, 0.00),
        toe: 0.22, shoulder: 0.16, isBW: false, isSlide: true,
        grainPitch: 1.3, grainStrength: 0.030, grainDecorrelation: 0.45,
        halation: 0.03, halationGreenLeak: 0.2,
        printGamma: 1.0, printEV: 0.0, paperShoulder: 0.35, saturation: 1.08,
        weaveAmp: 1.0, flicker: 0.02)
}

// MARK: - Decks & sensors

enum Decks {
    // Consumer VHS, SP speed: ~240 TVL luma, ~40 TVL color-under chroma.
    static let vhsSP = TapeDeck(
        name: "VHS · SP",
        lumaTVL: 240, chromaTVL: 40, ringing: 0.55, ringRadius: 2.2,
        tbeAmp: 0.9, waveAmp: 1.4, waveSpeed: 2.2,
        headSwitchHeight: 14, headSwitchShift: 9, headSwitchNoise: 0.35,
        lumaNoise: 0.020, chromaNoise: 0.055,
        dropoutRate: 0.004, dropoutLen: 90,
        saturation: 0.82, hueError: 0.10, chromaDelay: 2.5, lineAverage: 1,
        blackLift: 0.035, whiteKnee: 0.86)

    // Worn EP rental tape: half the linear tape speed, everything degrades.
    static let vhsEP = TapeDeck(
        name: "VHS · EP rental",
        lumaTVL: 200, chromaTVL: 30, ringing: 0.75, ringRadius: 2.8,
        tbeAmp: 1.8, waveAmp: 2.6, waveSpeed: 3.1,
        headSwitchHeight: 18, headSwitchShift: 14, headSwitchNoise: 0.6,
        lumaNoise: 0.045, chromaNoise: 0.10,
        dropoutRate: 0.014, dropoutLen: 160,
        saturation: 0.72, hueError: 0.17, chromaDelay: 3.5, lineAverage: 1,
        blackLift: 0.06, whiteKnee: 0.8)

    // Video8: FM luma ~260 TVL, cleaner transport, less chroma delay.
    static let video8 = TapeDeck(
        name: "Video8",
        lumaTVL: 270, chromaTVL: 60, ringing: 0.4, ringRadius: 1.8,
        tbeAmp: 0.5, waveAmp: 0.8, waveSpeed: 1.6,
        headSwitchHeight: 10, headSwitchShift: 5, headSwitchNoise: 0.25,
        lumaNoise: 0.015, chromaNoise: 0.04,
        dropoutRate: 0.003, dropoutLen: 70,
        saturation: 0.88, hueError: 0.06, chromaDelay: 1.5, lineAverage: 1,
        blackLift: 0.025, whiteKnee: 0.88)
}

enum Sensors {
    // 1/2.5" interline CCD compact, ~2003: harsh clip, vertical smear,
    // crunchy sharpening, blotchy chroma after denoise.
    static let ccd2003 = CCDCamera(
        name: "1/2.5″ CCD · 4 MP",
        clipLevel: 1.0, bloom: 0.35, smear: 0.30, smearReach: 0.65,
        sharpenAmount: 0.9, sharpenRadius: 1.4,
        saturation: 1.18, contrast: 1.12,
        lumaNoise: 0.020, chromaNoise: 0.10, chromaBlur: 9,
        bandingLevels: 52, bandingAmount: 0.35,
        whiteBalance: SIMD3(1.04, 1.0, 0.94))
}

// MARK: - The gallery

enum Catalog {
    static let instruments: [Instrument] = [
        Instrument(id: "m6-portra",
                   body: "Leica M6", era: "1984",
                   note: "The reportage kit. Portra’s long shoulder forgives everything; the pre-ASPH glow flatters skin wide open.",
                   lens: Glass.summilux35preASPH, medium: .film(Stocks.portra400),
                   aspectW: 3, aspectH: 2, formatWidth: 36, fps: 24),
        Instrument(id: "m3-trix",
                   body: "Leica M3", era: "1954",
                   note: "Panchromatic single layer, gamma 0.62, grit that scales with density. Shoot into the light.",
                   lens: Glass.summicron50, medium: .film(Stocks.triX400),
                   aspectW: 3, aspectH: 2, formatWidth: 36, fps: 24),
        Instrument(id: "hasselblad-ektar",
                   body: "Hasselblad 500C/M", era: "1970",
                   note: "6×6 square. The 56 mm gate makes Ektar’s grain almost invisible; Planar draws it flat and honest.",
                   lens: Glass.planar80, medium: .film(Stocks.ektar100),
                   aspectW: 1, aspectH: 1, formatWidth: 56, fps: 24),
        Instrument(id: "f3-cinestill",
                   body: "Nikon F3", era: "1980",
                   note: "500T with the rem-jet washed off — tungsten balance and red halos around every night light.",
                   lens: Glass.nikkor50, medium: .film(Stocks.cinestill800T),
                   aspectW: 3, aspectH: 2, formatWidth: 36, fps: 24),
        Instrument(id: "m4-e100",
                   body: "Leica M4", era: "1967",
                   note: "Reversal. One and a half stops of latitude, effective gamma 1.8 — expose for the highlights or lose them.",
                   lens: Glass.elmarit28, medium: .film(Stocks.e100),
                   aspectW: 3, aspectH: 2, formatWidth: 36, fps: 24),
        Instrument(id: "vhsc-89",
                   body: "Panasonic VHS-C", era: "1989",
                   note: "240 lines of luma, 40 of chroma, head-switch tear at the bottom of every field. Birthday-tape truth.",
                   lens: Glass.camcorderZoom, medium: .tape(Decks.vhsSP),
                   aspectW: 4, aspectH: 3, formatWidth: 36, fps: 30),
        Instrument(id: "vhs-ep",
                   body: "Rented deck", era: "1993",
                   note: "EP speed on a worn rental: time-base error, dropouts, chroma barely hanging on.",
                   lens: Glass.camcorderZoom, medium: .tape(Decks.vhsEP),
                   aspectW: 4, aspectH: 3, formatWidth: 36, fps: 30),
        Instrument(id: "handycam-93",
                   body: "Sony Handycam", era: "1993",
                   note: "Video8. Cleaner transport, tighter chroma — home video one notch up.",
                   lens: Glass.camcorderZoom, medium: .tape(Decks.video8),
                   aspectW: 4, aspectH: 3, formatWidth: 36, fps: 30),
        Instrument(id: "ixus-03",
                   body: "Digicam", era: "2003",
                   note: "Interline CCD: hard clip, vertical smear off every streetlight, sharpening halos and blotchy chroma.",
                   lens: Glass.compactZoom, medium: .ccd(Sensors.ccd2003),
                   aspectW: 4, aspectH: 3, formatWidth: 36, fps: 30),
    ]
}
