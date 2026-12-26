import SwiftUI
import AppKit

/// Colori ricavati dalla copertina.
///
/// Apple non rende pubblico il suo metodo: questo è regolato confrontando le barre
/// di macOS con la copertina. Ogni barra riprende la zona di copertina che ha dietro.
struct ArtworkPalette {
    let soft: Color
    /// Colori delle sei barre, dall'alto in basso.
    let bars: [[Color]]

    private static let side = 3
    /// Quanto le differenze tra le zone della copertina si vedono nelle barre.
    private static let variation = 0.15

    init?(_ image: NSImage) {
        let n = Self.side
        guard let grid = Self.bitmap(n), let context = NSGraphicsContext(bitmapImageRep: grid) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()

        var cells: [[Double]] = []
        for y in 0..<n {
            for x in 0..<n {
                guard let c = grid.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return nil }
                cells.append([Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)])
            }
        }
        let mean = (0..<3).map { k in cells.reduce(0) { $0 + $1[k] } / Double(cells.count) }
        let average = NSColor(srgbRed: mean[0], green: mean[1], blue: mean[2], alpha: 1)
        let hue = average.hueComponent, saturation = average.saturationComponent
        let base = NSColor(colorSpace: .sRGB, hue: hue, saturation: min(0.4, saturation * 0.45), brightness: 0.69, alpha: 1)
        soft = Color(nsColor: base)

        // Una sfumatura verticale per ciascuna delle sei barre, da sinistra a destra.
        let start = [Double(base.redComponent), Double(base.greenComponent), Double(base.blueComponent)]
        bars = (0..<6).map { bar in
            let position = Double(bar) / 5 * Double(n - 1)
            let left = min(Int(position), n - 2)
            let mix = position - Double(left)
            return (0..<n).map { row in
                let a = cells[row * n + left], b = cells[row * n + left + 1]
                let c = (0..<3).map { k -> Double in
                    let value = a[k] * (1 - mix) + b[k] * mix
                    return min(1, max(0, start[k] + (value - mean[k]) * Self.variation))
                }
                return Color(red: c[0], green: c[1], blue: c[2])
            }
        }
    }

    private static func bitmap(_ side: Int) -> NSBitmapImageRep? {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side,
                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)?
            .retagging(with: .sRGB)
    }
}
