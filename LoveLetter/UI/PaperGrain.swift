import AppKit
import QuartzCore
import SwiftUI

/// A very faint paper grain over the whole window. The grain is generated once (tileable, 256 pt at 2x:
/// fine noise plus a hint of horizontal fibres) and tiled by Core Animation as a mask over a warm tint layer,
/// so changing the palette or strength only changes a color and an opacity, never the texture.
enum PaperGrain {
    static let tilePoints = 256
    static let scale = 2

    /// Grain as an alpha mask (white with varying alpha), made once.
    static let mask: CGImage? = makeMask()

    private static func makeMask() -> CGImage? {
        let size = tilePoints * scale
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        var rng = SplitMix64(seed: 0x10_7E1E_77E2)

        // Low-frequency "fibres": a coarse grid, stretched horizontally, smoothly interpolated and wrapped.
        let gridX = 16, gridY = 48
        let coarse = (0..<(gridX * gridY)).map { _ in Double(rng.next() % 1000) / 1000 }
        func fibre(_ x: Int, _ y: Int) -> Double {
            let fx = Double(x) / Double(size) * Double(gridX), fy = Double(y) / Double(size) * Double(gridY)
            let x0 = Int(fx) % gridX, y0 = Int(fy) % gridY
            let x1 = (x0 + 1) % gridX, y1 = (y0 + 1) % gridY
            let tx = smooth(fx - floor(fx)), ty = smooth(fy - floor(fy))
            let a = coarse[y0 * gridX + x0], b = coarse[y0 * gridX + x1]
            let c = coarse[y1 * gridX + x0], d = coarse[y1 * gridX + x1]
            return (a + (b - a) * tx) * (1 - ty) + (c + (d - c) * tx) * ty
        }

        for y in 0..<size {
            for x in 0..<size {
                let white = Double(rng.next() % 1000) / 1000
                let value = 0.78 * white + 0.22 * fibre(x, y)
                // Keep it sparse: only the darker part of the noise shows.
                let alpha = max(0, value - 0.35) / 0.65
                let i = (y * size + x) * 4
                let a = UInt8(min(255, alpha * 255))
                pixels[i] = a; pixels[i + 1] = a; pixels[i + 2] = a; pixels[i + 3] = a   // premultiplied white
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    /// Deterministic, so the grain is the same on every launch.
    private struct SplitMix64 {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// The grain layer itself: a warm tint masked by the tiled grain, multiplied (light) or soft-lit (dark) over the
/// window. Doesn't scroll, ignores the mouse.
struct PaperGrainOverlay: NSViewRepresentable {
    /// 0 (off) ... 10.
    let strength: Double
    let tint: NSColor
    let dark: Bool

    func makeNSView(context: Context) -> GrainView { GrainView() }

    func updateNSView(_ view: GrainView, context: Context) {
        view.apply(opacity: Theme.paperGrainOpacity(strength: strength, dark: dark), tint: tint, dark: dark)
    }

    final class GrainView: NSView {
        private let tintLayer = CALayer()
        private let grainLayer = CALayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.addSublayer(tintLayer)
            tintLayer.mask = grainLayer
            tintLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            grainLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            if let mask = PaperGrain.mask {
                let image = NSImage(cgImage: mask, size: NSSize(width: PaperGrain.tilePoints, height: PaperGrain.tilePoints))
                grainLayer.backgroundColor = NSColor(patternImage: image).cgColor
            }
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tintLayer.frame = bounds
            grainLayer.frame = bounds
            CATransaction.commit()
        }

        func apply(opacity: Float, tint: NSColor, dark: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            tintLayer.backgroundColor = tint.cgColor
            tintLayer.opacity = opacity
            tintLayer.compositingFilter = dark ? "softLightBlendMode" : "multiplyBlendMode"
            isHidden = opacity <= 0
            CATransaction.commit()
        }
    }
}
