import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The app icon: one bar of voice in solid bone, and the sound around it printed in ordered dither until it's gone.
/// The same paper, ink and 8×8 pattern as the icons of the other apps on Press.
enum Icon {
    private static let pattern: [[Double]] = [
        [0, 32, 8, 40, 2, 34, 10, 42], [48, 16, 56, 24, 50, 18, 58, 26], [12, 44, 4, 36, 14, 46, 6, 38], [60, 28, 52, 20, 62, 30, 54, 22],
        [3, 35, 11, 43, 1, 33, 9, 41], [51, 19, 59, 27, 49, 17, 57, 25], [15, 47, 7, 39, 13, 45, 5, 37], [63, 31, 55, 23, 61, 29, 53, 21],
    ]
    private static let paper = CGColor(red: 0.047, green: 0.047, blue: 0.043, alpha: 1), ink = CGColor(red: 0.925, green: 0.906, blue: 0.867, alpha: 1)

    /// Drawn size by size, because dither that's been shrunk is grey mush. Nothing under 64 pixels: macOS puts a pale plate behind
    /// any drawing that small, whatever its shape, and shrinks the 64 cleanly by itself.
    static func writeSet(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for points in [32, 128, 256, 512] {
            for scale in [1, 2] where points * scale >= 64 {
                let file = folder.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png")
                guard let image = drawn(at: points * scale), let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
                CGImageDestinationAddImage(out, image, nil)
                guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
            }
        }
    }

    static func drawn(at size: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // Worked out on a 1024 square, inside Apple's rounded square with its margin and shadow.
        let unit = Double(size) / 1024
        page.scaleBy(x: unit, y: unit)
        let body = CGRect(x: 100, y: 100, width: 824, height: 824), shape = CGPath(roundedRect: body, cornerWidth: 185.4, cornerHeight: 185.4, transform: nil)
        page.saveGState()
        page.setShadow(offset: CGSize(width: 0, height: -10 * unit), blur: 22 * unit, color: CGColor(gray: 0, alpha: 0.35))
        page.addPath(shape); page.setFillColor(paper); page.fillPath()
        page.restoreGState()
        page.addPath(shape); page.clip()
        page.translateBy(x: 512, y: 512)
        page.scaleBy(x: 824 / 1024, y: 824 / 1024)
        page.setFillColor(ink)

        func bar(_ x: Double, width: Double, height: Double) {
            page.addPath(CGPath(roundedRect: CGRect(x: x - width / 2, y: -height / 2, width: width, height: height), cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
            page.fillPath()
        }
        // One dot of the screen, so what's small stays sharp.
        let dot = 1024 / 824 / unit
        guard size > 64 else {
            // There's room for a few dots here, but not for tones.
            bar(0, width: 6 * dot, height: 36 * dot)
            for (number, rows) in [4, 2, 1].enumerated() {
                for row in 0 ..< rows {
                    for (x, y) in [(1.0, 1.0), (-1, 1), (1, -1), (-1, -1)] {
                        page.fill(CGRect(x: (x * (6 + 4 * Double(number)) - 1) * dot, y: (y * (2 + 3 * Double(row)) - 1) * dot, width: 2 * dot, height: 2 * dot))
                    }
                }
            }
            return page.makeImage()
        }
        // Fewer, larger dots at 128.
        let cell = size >= 256 ? 16.0 : 32, gap = size >= 256 ? 3 : 1, thick = size >= 256 ? 4 : 2
        bar(0, width: 88, height: 672)
        for (number, height) in [480.0, 304, 160, 64].enumerated() {
            for column in 0 ..< thick {
                let across = 2 * gap + number * (thick + gap) + column
                for row in 0 ..< Int((height / 2 / cell).rounded()) {
                    // Corners off, so each printed bar has the round ends of the solid one.
                    if thick == 4, column == 0 || column == 3, row == Int((height / 2 / cell).rounded()) - 1 { continue }
                    let tone = 1.06 - Double(across) * cell / 480
                    guard tone > (pattern[row & 7][across & 7] + 0.5) / 64 else { continue }
                    // Both halves mirror each other, up and down and left and right.
                    for (x, y) in [(1.0, 1.0), (-1, 1), (1, -1), (-1, -1)] {
                        let side = cell * 0.82
                        page.fill(CGRect(x: x * (Double(across) + 0.5) * cell - side / 2, y: y * (Double(row) + 0.5) * cell - side / 2, width: side, height: side))
                    }
                }
            }
        }
        return page.makeImage()
    }
}
