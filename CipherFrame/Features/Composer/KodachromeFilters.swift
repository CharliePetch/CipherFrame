import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation

/// A named, pure image transform. Each preset takes a `CIImage` and returns a
/// new `CIImage` with a film-inspired look baked in. Presets are deterministic
/// and side-effect free so they can be applied at both thumbnail and full-res.
struct FilterPreset: Identifiable, Equatable {
    let name: String
    let apply: (CIImage) -> CIImage

    var id: String { name }

    /// The value stored in `PostMetadata.filter`. "Original" is represented as
    /// `nil` so unfiltered posts carry no filter tag.
    var metadataValue: String? {
        name.lowercased() == "original" ? nil : name
    }

    static func == (lhs: FilterPreset, rhs: FilterPreset) -> Bool {
        lhs.name == rhs.name
    }
}

// MARK: - Kodachrome-inspired preset catalogue

/// A small library of ~10 Kodachrome / vintage-film inspired presets. Each is
/// composed entirely from stock `CIFilter`s so there are no external assets and
/// everything is GPU-accelerated through the shared `CIContext`.
enum KodachromeFilters {

    /// Canonical, ordered list shown in the filter strip. "Original" is first.
    static let all: [FilterPreset] = [
        FilterPreset(name: "Original") { $0 },
        FilterPreset(name: "Kodachrome 64", apply: kodachrome64),
        FilterPreset(name: "Ektachrome", apply: ektachrome),
        FilterPreset(name: "Portra", apply: portra),
        FilterPreset(name: "Gold 200", apply: gold200),
        FilterPreset(name: "Vélvia", apply: velvia),
        FilterPreset(name: "Tri-X", apply: triX),
        FilterPreset(name: "Aerochrome", apply: aerochrome),
        FilterPreset(name: "Sunkissed", apply: sunkissed),
        FilterPreset(name: "Faded", apply: faded),
        FilterPreset(name: "Cross-Process", apply: crossProcess)
    ]

    /// The default selection (index 0 — Original).
    static var original: FilterPreset { all[0] }

    /// Lookup a preset by its stored metadata name. Returns Original when the
    /// name is nil/unknown so decoding never fails.
    static func preset(named name: String?) -> FilterPreset {
        guard let name, !name.isEmpty else { return original }
        return all.first { $0.name == name } ?? original
    }

    // MARK: - Building blocks

    private static func colorControls(_ input: CIImage,
                                      saturation: Float = 1,
                                      brightness: Float = 0,
                                      contrast: Float = 1) -> CIImage {
        let f = CIFilter.colorControls()
        f.inputImage = input
        f.saturation = saturation
        f.brightness = brightness
        f.contrast = contrast
        return f.outputImage ?? input
    }

    private static func temperature(_ input: CIImage,
                                    neutralX: CGFloat,
                                    targetX: CGFloat) -> CIImage {
        let f = CIFilter.temperatureAndTint()
        f.inputImage = input
        f.neutral = CIVector(x: neutralX, y: 0)
        f.targetNeutral = CIVector(x: targetX, y: 0)
        return f.outputImage ?? input
    }

    private static func vibrance(_ input: CIImage, amount: Float) -> CIImage {
        let f = CIFilter.vibrance()
        f.inputImage = input
        f.amount = amount
        return f.outputImage ?? input
    }

    private static func gamma(_ input: CIImage, _ value: Float) -> CIImage {
        let f = CIFilter.gammaAdjust()
        f.inputImage = input
        f.power = value
        return f.outputImage ?? input
    }

    private static func highlightShadow(_ input: CIImage,
                                        highlight: Float = 1,
                                        shadow: Float = 0) -> CIImage {
        let f = CIFilter.highlightShadowAdjust()
        f.inputImage = input
        f.highlightAmount = highlight
        f.shadowAmount = shadow
        return f.outputImage ?? input
    }

    /// Subtle film vignette centred on the image. Uses the extent so the radius
    /// scales with whatever resolution we're applying to.
    private static func vignette(_ input: CIImage,
                                 intensity: Float = 0.6,
                                 radius: Float = 1.6) -> CIImage {
        let f = CIFilter.vignette()
        f.inputImage = input
        f.intensity = intensity
        f.radius = radius
        return f.outputImage ?? input
    }

    /// Lift the shadows toward a tint colour (the classic "faded" toe).
    private static func toneCurve(_ input: CIImage,
                                  p0: CGPoint, p1: CGPoint, p2: CGPoint,
                                  p3: CGPoint, p4: CGPoint) -> CIImage {
        let f = CIFilter.toneCurve()
        f.inputImage = input
        f.point0 = p0
        f.point1 = p1
        f.point2 = p2
        f.point3 = p3
        f.point4 = p4
        return f.outputImage ?? input
    }

    // MARK: - Presets

    /// Warm reds, deep blues, punchy contrast — the signature Kodachrome look.
    private static func kodachrome64(_ input: CIImage) -> CIImage {
        var img = temperature(input, neutralX: 6500, targetX: 5400)   // warm
        img = colorControls(img, saturation: 1.18, brightness: -0.02, contrast: 1.12)
        img = vibrance(img, amount: 0.25)
        img = highlightShadow(img, highlight: 0.95, shadow: 0.12)
        img = vignette(img, intensity: 0.55, radius: 1.7)
        return img
    }

    /// Cooler slide film — crisp, slightly cyan, clean highlights.
    private static func ektachrome(_ input: CIImage) -> CIImage {
        var img = temperature(input, neutralX: 6500, targetX: 7100)   // cool
        img = colorControls(img, saturation: 1.1, brightness: 0.01, contrast: 1.08)
        img = vibrance(img, amount: 0.2)
        return img
    }

    /// Portrait negative — soft contrast, gentle warmth, flattering skin tones.
    private static func portra(_ input: CIImage) -> CIImage {
        var img = temperature(input, neutralX: 6500, targetX: 6100)
        img = colorControls(img, saturation: 1.04, brightness: 0.03, contrast: 0.96)
        img = highlightShadow(img, highlight: 1.0, shadow: 0.25)
        img = toneCurve(img,
                        p0: CGPoint(x: 0, y: 0.04),
                        p1: CGPoint(x: 0.25, y: 0.26),
                        p2: CGPoint(x: 0.5, y: 0.52),
                        p3: CGPoint(x: 0.75, y: 0.78),
                        p4: CGPoint(x: 1, y: 0.97))
        return img
    }

    /// Consumer gold film — sunny, golden, mid saturation.
    private static func gold200(_ input: CIImage) -> CIImage {
        var img = temperature(input, neutralX: 6500, targetX: 5200)
        img = colorControls(img, saturation: 1.14, brightness: 0.02, contrast: 1.05)
        img = vibrance(img, amount: 0.18)
        img = gamma(img, 0.95)
        return img
    }

    /// Velvia — ultra-saturated landscape slide film with deep contrast.
    private static func velvia(_ input: CIImage) -> CIImage {
        var img = colorControls(input, saturation: 1.45, brightness: -0.02, contrast: 1.2)
        img = vibrance(img, amount: 0.4)
        img = temperature(img, neutralX: 6500, targetX: 6300)
        img = vignette(img, intensity: 0.5, radius: 1.8)
        return img
    }

    /// Tri-X — classic black & white with rich grain-like contrast.
    private static func triX(_ input: CIImage) -> CIImage {
        let mono = CIFilter.photoEffectNoir()
        mono.inputImage = input
        var img = mono.outputImage ?? input
        img = colorControls(img, saturation: 0, brightness: 0.0, contrast: 1.12)
        img = vignette(img, intensity: 0.65, radius: 1.6)
        return img
    }

    /// Aerochrome — surreal infrared look: foliage shifts toward magenta/red.
    private static func aerochrome(_ input: CIImage) -> CIImage {
        // Swap toward magenta by warming heavily then boosting saturation; a
        // false-colour approximation of infrared film.
        var img = temperature(input, neutralX: 6500, targetX: 4200)
        img = colorControls(img, saturation: 1.5, brightness: 0.02, contrast: 1.1)
        let f = CIFilter.colorMonochrome()
        f.inputImage = img
        f.color = CIColor(red: 0.9, green: 0.3, blue: 0.5)
        f.intensity = 0.22
        img = f.outputImage ?? img
        img = vibrance(img, amount: 0.3)
        return img
    }

    /// Sunkissed — warm golden-hour glow with lifted, soft highlights.
    private static func sunkissed(_ input: CIImage) -> CIImage {
        var img = temperature(input, neutralX: 6500, targetX: 4900)
        img = colorControls(img, saturation: 1.12, brightness: 0.05, contrast: 0.98)
        img = highlightShadow(img, highlight: 1.0, shadow: 0.3)
        let f = CIFilter.colorMonochrome()
        f.inputImage = img
        f.color = CIColor(red: 1.0, green: 0.78, blue: 0.42)
        f.intensity = 0.12
        img = f.outputImage ?? img
        return img
    }

    /// Faded — washed, low-contrast matte with lifted black point.
    private static func faded(_ input: CIImage) -> CIImage {
        var img = colorControls(input, saturation: 0.85, brightness: 0.04, contrast: 0.82)
        img = toneCurve(img,
                        p0: CGPoint(x: 0, y: 0.12),
                        p1: CGPoint(x: 0.25, y: 0.32),
                        p2: CGPoint(x: 0.5, y: 0.52),
                        p3: CGPoint(x: 0.75, y: 0.72),
                        p4: CGPoint(x: 1, y: 0.9))
        return img
    }

    /// Cross-process — colour-shifted darkroom accident: cyan shadows, yellow highlights.
    private static func crossProcess(_ input: CIImage) -> CIImage {
        var img = colorControls(input, saturation: 1.25, brightness: 0.0, contrast: 1.18)
        img = temperature(img, neutralX: 6500, targetX: 5800)
        img = toneCurve(img,
                        p0: CGPoint(x: 0, y: 0.06),
                        p1: CGPoint(x: 0.25, y: 0.20),
                        p2: CGPoint(x: 0.5, y: 0.55),
                        p3: CGPoint(x: 0.75, y: 0.82),
                        p4: CGPoint(x: 1, y: 0.92))
        img = vibrance(img, amount: 0.2)
        return img
    }
}
