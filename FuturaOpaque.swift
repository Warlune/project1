import Foundation
import AppKit
import CoreGraphics
import CoreText
import CryptoKit

// One generic high-resolution Futura raster on an opaque sRGB ground.
// No challenge pixels or key text. Run only after approving the one-shot plan.
let alphabet = Array("0123456789abcdefx")
let alphabetString = String(alphabet)
let targetDigitHeightPixels = 48.0 // High-resolution pixels, before 2x reduction.
let scale = 2
let cellWidth = 176
let singleRowHeight = 128
let singleBaselineOffset = 96
let singleXInset = 24
let pairRowTop = 4 * singleRowHeight
let pairRowHeight = 128
let pairBaselineOffset = 96
let pairXInset = 16
let width = 18 * cellWidth
let height = pairRowTop + pairRowHeight
let phases: [(Double, Double)] = [(0, 0), (1, 0), (0, 1), (1, 1)]
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "artifacts/futura-opaque",
                 isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
// A no-alpha channel is materially different from a transparent RGBA context
// whose pixels were merely filled to opacity 1.
let bitmapInfo = CGImageAlphaInfo.noneSkipLast.rawValue
               | CGBitmapInfo.byteOrder32Big.rawValue

func exactFont(_ name: String, _ pointSize: Double) -> NSFont? {
    guard let font = NSFont(name: name, size: CGFloat(pointSize)),
          font.fontName.caseInsensitiveCompare(name) == .orderedSame else {
        return nil
    }
    return font
}

func line(_ text: String, _ font: NSFont) -> CTLine {
    let attributed = NSAttributedString(string: text,
                                        attributes: [.font: font,
                                                     .foregroundColor: NSColor(srgbRed: 233.0 / 255.0,
                                                                               green: 224.0 / 255.0,
                                                                               blue: 209.0 / 255.0,
                                                                               alpha: 1.0)])
    return CTLineCreateWithAttributedString(attributed)
}

func widthPixels(_ value: CTLine) -> Double {
    CTLineGetTypographicBounds(value, nil, nil, nil) * Double(scale)
}

func glyphCount(_ value: CTLine) -> Int {
    let runs = CTLineGetGlyphRuns(value) as NSArray
    var count = 0
    for index in 0..<runs.count {
        count += CTRunGetGlyphCount(runs[index] as! CTRun)
    }
    return count
}

func draw(_ value: CTLine, _ context: CGContext,
          xPixel: Double, baselineTopPixel: Double) {
    context.saveGState()
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: xPixel / Double(scale),
                                   y: (Double(height) - baselineTopPixel) / Double(scale))
    CTLineDraw(value, context)
    context.restoreGState()
}

func measuredPointSize(_ font: NSFont) -> (Double, Double) {
    let digit = line("0", font)
    let bounds = CTLineGetBoundsWithOptions(digit, .useGlyphPathBounds)
    let heightPixels = Double(bounds.height) * Double(scale)
    guard heightPixels.isFinite && heightPixels > 3 else {
        return (18.0, heightPixels)
    }
    let raw = Double(font.pointSize) * targetDigitHeightPixels / heightPixels
    let rounded = (raw * 2).rounded() / 2
    return (min(26.0, max(12.0, rounded)), heightPixels)
}

func renderCandidate(_ font: NSFont) throws -> (Data, [Double], [Double], [Int], Int) {
    guard let context = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8,
                                  bytesPerRow: width * 4,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo) else {
        throw NSError(domain: "FontCensus", code: 1,
                      userInfo: [NSLocalizedDescriptionKey: "Cannot create bitmap"])
    }
    context.setFillColor(red: 13.0 / 255.0, green: 10.0 / 255.0,
                         blue: 19.0 / 255.0, alpha: 1.0)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.setAllowsFontSmoothing(true)
    context.setShouldSmoothFonts(true)
    context.setAllowsFontSubpixelPositioning(true)
    context.setShouldSubpixelPositionFonts(true)
    context.setAllowsFontSubpixelQuantization(false)
    context.setShouldSubpixelQuantizeFonts(false)

    var singles = [Double](repeating: 0, count: alphabet.count)
    var pairWidths = [Double](repeating: 0, count: alphabet.count * alphabet.count)
    var pairGlyphCounts = [Int](repeating: 0, count: pairWidths.count)
    var pairSpritesSkipped = 0
    for (column, symbol) in alphabet.enumerated() {
        let value = line(String(symbol), font)
        let bounds = CTLineGetBoundsWithOptions(value, .useGlyphPathBounds)
        let left = Double(singleXInset) + Double(bounds.minX) * Double(scale)
        let right = Double(singleXInset) + Double(bounds.maxX) * Double(scale) + 0.5
        let top = Double(singleBaselineOffset) - Double(bounds.maxY) * Double(scale)
        let bottom = Double(singleBaselineOffset) - Double(bounds.minY) * Double(scale) + 0.5
        guard left >= 1, right <= Double(cellWidth - 1),
              top >= 1, bottom <= Double(singleRowHeight - 1) else {
            throw NSError(domain: "FontCensus", code: 3,
                          userInfo: [NSLocalizedDescriptionKey:
                                     "Generic single glyph overflows its cell"])
        }
        singles[column] = widthPixels(value)
        for (row, phase) in phases.enumerated() {
            draw(value, context,
                 xPixel: Double(column * cellWidth + singleXInset) + phase.0,
                 baselineTopPixel: Double(row * singleRowHeight
                                          + singleBaselineOffset) + phase.1)
        }
    }

    for (row, first) in alphabet.enumerated() {
        for (column, second) in alphabet.enumerated() {
            let value = line(String([first, second]), font)
            let index = row * alphabet.count + column
            pairWidths[index] = widthPixels(value)
            pairGlyphCounts[index] = glyphCount(value)
        }
    }
    // Repeated pairs and 0x are generic context controls. Pair widths above
    // cover every ordered pair; bitmaps for all 289 pairs would be too large.
    for (column, symbol) in alphabet.enumerated() {
        let value = line(String(repeating: String(symbol), count: 2), font)
        let bounds = CTLineGetBoundsWithOptions(value, .useGlyphPathBounds)
        let fits = Double(pairXInset) + Double(bounds.minX) * Double(scale) >= 1
            && Double(pairXInset) + Double(bounds.maxX) * Double(scale) <= Double(cellWidth - 1)
            && Double(pairBaselineOffset) - Double(bounds.maxY) * Double(scale) >= 1
            && Double(pairBaselineOffset) - Double(bounds.minY) * Double(scale) <= Double(pairRowHeight - 1)
        if fits {
            draw(value, context,
                 xPixel: Double(column * cellWidth + pairXInset),
                 baselineTopPixel: Double(pairRowTop + pairBaselineOffset))
        } else {
            pairSpritesSkipped += 1
        }
    }
    let zeroX = line("0x", font)
    let zeroXBounds = CTLineGetBoundsWithOptions(zeroX, .useGlyphPathBounds)
    let zeroXFits = Double(pairXInset) + Double(zeroXBounds.minX) * Double(scale) >= 1
        && Double(pairXInset) + Double(zeroXBounds.maxX) * Double(scale) <= Double(cellWidth - 1)
        && Double(pairBaselineOffset) - Double(zeroXBounds.maxY) * Double(scale) >= 1
        && Double(pairBaselineOffset) - Double(zeroXBounds.minY) * Double(scale) <= Double(pairRowHeight - 1)
    if zeroXFits {
        draw(zeroX, context,
             xPixel: Double(17 * cellWidth + pairXInset),
             baselineTopPixel: Double(pairRowTop + pairBaselineOffset))
    } else {
        pairSpritesSkipped += 1
    }

    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image)
              .representation(using: .png, properties: [:]) else {
        throw NSError(domain: "FontCensus", code: 2,
                      userInfo: [NSLocalizedDescriptionKey: "Cannot encode PNG"])
    }
    return (png, singles, pairWidths, pairGlyphCounts, pairSpritesSkipped)
}

let name = "Futura-Medium"
let pointSize = 31.0
guard let font = exactFont(name, pointSize) else {
    fatalError("Futura-Medium did not resolve exactly on this runner")
}
guard alphabetString.unicodeScalars.allSatisfy({ font.coveredCharacterSet.contains($0) }) else {
    fatalError("Futura-Medium lacks a generic ASCII glyph")
}
let (png, singles, pairWidths, pairGlyphCounts, skipped) = try renderCandidate(font)
let filename = "futura_medium_31_retina2_opaque.png"
try png.write(to: output.appendingPathComponent(filename))
let pngDigest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
let digitHeight = Double(CTLineGetBoundsWithOptions(
    line("0", font), .useGlyphPathBounds).height) * Double(scale)
let manifest: [String: Any] = [
    "probe_version": 4,
    "background_rgb": [13, 10, 19],
    "foreground_rgb": [233, 224, 209],
    "render_mode": "text_direct_on_no_alpha_srgb",
    "complete": true,
    "alphabet": alphabetString,
    "scale": scale,
    "mac_os": ProcessInfo.processInfo.operatingSystemVersionString,
    "font": name,
    "point_size_pt": pointSize,
    "rendered_digit_zero_path_height_px": digitHeight,
    "target_digit_height_px": targetDigitHeightPixels,
    "downsample_factor_for_local_test": 2,
    "downsample_method_for_local_test": "2x2 opaque RGB box average",
    "png_sha256": pngDigest,
    "candidates": [[
        "font_requested": name,
        "font_resolved": font.fontName,
        "family_resolved": font.familyName ?? "",
        "size_pt": pointSize,
        "size_kind": "31pt_retina2_then_box2",
        "file": filename,
        "sha256": pngDigest,
        "single_width_px": singles,
        "pair_width_px": pairWidths,
        "pair_glyph_count": pairGlyphCounts,
        "pair_sprites_skipped_for_width": skipped,
        "digit_height_px_at_render": digitHeight
    ]],
    "geometry": [
        "cell_width_px": cellWidth,
        "single_row_height_px": singleRowHeight,
        "single_baseline_offset_px": singleBaselineOffset,
        "single_x_inset_px": singleXInset,
        "pair_row_top_px": pairRowTop,
        "pair_row_height_px": pairRowHeight,
        "pair_baseline_offset_px": pairBaselineOffset,
        "pair_x_inset_px": pairXInset,
        "width_px": width,
        "height_px": height,
        "phase_offsets_pixels": phases.map { [$0.0, $0.1] },
        "pair_phase_offset_pixels": [0, 0]
    ],
    "pair_sprite_labels": alphabet.map { String(repeating: String($0), count: 2) } + ["0x"]
]
let json = try JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys])
try json.write(to: output.appendingPathComponent("manifest.json"))
print("Rendered generic Futura-Medium 31pt Retina atlas, PNG SHA256 " + pngDigest)

