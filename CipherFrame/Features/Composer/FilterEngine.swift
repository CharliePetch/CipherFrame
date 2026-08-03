import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

/// Owns a single shared `CIContext` and renders Core Image graphs to `UIImage`.
///
/// All filtering in the composer goes through this engine so we only ever pay
/// for one GPU context. Thumbnails downscale the source **once** to a small
/// preview image and then apply each preset to that small image, which keeps the
/// filter strip responsive even for large photos.
final class FilterEngine {

    /// App-wide shared engine. Cheap to keep alive — it's just one CIContext.
    static let shared = FilterEngine()

    /// One context for the whole app. Created with the default device; works on
    /// both Metal-backed devices and the simulator.
    private let context: CIContext

    init() {
        // `useSoftwareRenderer: false` lets Core Image pick GPU when available.
        self.context = CIContext(options: [.useSoftwareRenderer: false])
    }

    // MARK: - Full-resolution rendering

    /// Render a `CIImage` to a `UIImage` at full resolution, honouring the
    /// source orientation that's already baked into the CIImage extent.
    func render(_ ciImage: CIImage) -> UIImage? {
        let rect = ciImage.extent
        guard !rect.isInfinite, !rect.isEmpty,
              let cg = context.createCGImage(ciImage, from: rect) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    /// Apply a preset to a source `CIImage` and render to a `UIImage`.
    func renderFiltered(_ source: CIImage, with preset: FilterPreset) -> UIImage? {
        render(preset.apply(source))
    }

    /// JPEG-encode a filtered CIImage for upload. Renders through the shared
    /// context (the heavy part) and encodes the resulting bitmap to JPEG.
    func jpegData(_ ciImage: CIImage, quality: CGFloat) -> Data? {
        let rect = ciImage.extent
        guard !rect.isInfinite, !rect.isEmpty,
              let color = CGColorSpace(name: CGColorSpace.sRGB),
              let cg = context.createCGImage(ciImage, from: rect, format: .RGBA8, colorSpace: color) else {
            return nil
        }
        return UIImage(cgImage: cg).jpegData(compressionQuality: quality)
    }

    // MARK: - Thumbnail strip

    /// Downscale a source image once to roughly `maxDimension` on the long edge.
    /// Returns a `CIImage` suitable for cheaply previewing every preset.
    func downscaledPreview(from image: UIImage, maxDimension: CGFloat = 200) -> CIImage? {
        guard let ci = ciImage(from: image) else { return nil }
        let extent = ci.extent
        guard extent.width > 0, extent.height > 0 else { return ci }
        let longest = max(extent.width, extent.height)
        let scale = min(1, maxDimension / longest)
        if scale >= 1 { return ci }
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = ci
        lanczos.scale = Float(scale)
        lanczos.aspectRatio = 1
        return lanczos.outputImage ?? ci
    }

    /// Build one thumbnail `UIImage` for a preset from an already-downscaled
    /// preview CIImage. Cheap because the input is tiny.
    func thumbnail(from smallSource: CIImage, preset: FilterPreset) -> UIImage? {
        render(preset.apply(smallSource))
    }

    // MARK: - Conversions

    /// Convert a `UIImage` to a `CIImage`, applying the orientation so the
    /// resulting extent is upright (filters and exports stay correctly rotated).
    func ciImage(from image: UIImage) -> CIImage? {
        if let ci = image.ciImage {
            return ci.oriented(forExifOrientation: exifOrientation(image.imageOrientation))
        }
        guard let cg = image.cgImage else { return nil }
        return CIImage(cgImage: cg)
            .oriented(forExifOrientation: exifOrientation(image.imageOrientation))
    }

    private func exifOrientation(_ orientation: UIImage.Orientation) -> Int32 {
        switch orientation {
        case .up: return 1
        case .upMirrored: return 2
        case .down: return 3
        case .downMirrored: return 4
        case .leftMirrored: return 5
        case .right: return 6
        case .rightMirrored: return 7
        case .left: return 8
        @unknown default: return 1
        }
    }
}
