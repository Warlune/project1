import Foundation
import AppKit
import CoreGraphics
import CoreText

// Generic glyph census. No challenge image, key text, address, or recovered
// material is read or rendered. The 27 px target is a public visible glyph
// height measurement; it contains no pixels or characters from the challenge.
let alphabet = Array("0123456789abcdefx")
let alphabetString = String(alphabet)
let targetDigitHeightPixels = 27.0
let scale = 2
let cellWidth = 88
let singleRowHeight = 64
let singleBaselineOffset = 48
let singleXInset = 12
let pairRowTop = 4 * singleRowHeight
let pairRowHeight = 64
let pairBaselineOffset = 48
let pairXInset = 8
let width = 18 * cellWidth
let height = pairRowTop + pairRowHeight
let phases: [(Double, Double)] = [(0, 0), (0.5, 0), (0, 0.5), (0.5, 0.5)]
let maxPNGBytes = 70 * 1024 * 1024  // reserve room for pair metrics and face inventory
let maxRenderSeconds = 20.0 * 60.0  // workflow timeout is 25 minutes
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "artifacts/census",
                 isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let started = Date()

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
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
                                                     .foregroundColor: NSColor.white])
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
    context.clear(CGRect(x: 0, y: 0, width: width, height: height))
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

let available = CTFontManagerCopyAvailablePostScriptNames() as NSArray
let names = Array(Set(available.compactMap { $0 as? String })).sorted()
var faceRecords: [[String: Any]] = []
var candidates: [[String: Any]] = []
var pngBytes = 0
var haltReason = "none"

for (faceIndex, name) in names.enumerated() {
    if Date().timeIntervalSince(started) >= maxRenderSeconds {
        haltReason = "runtime_cap"
        for remaining in names[faceIndex...] {
            faceRecords.append(["postscript_name": remaining,
                                "status": "not_processed_runtime_cap"])
        }
        break
    }
    guard let reference = exactFont(name, 22) else {
        faceRecords.append(["postscript_name": name, "status": "exact_resolution_failed"])
        continue
    }
    guard alphabetString.unicodeScalars.allSatisfy({ reference.coveredCharacterSet.contains($0) }) else {
        faceRecords.append(["postscript_name": name, "status": "missing_generic_ascii_glyph"])
        continue
    }
    let (matchedSize, referenceDigitHeight) = measuredPointSize(reference)
    let sizes: [(Double, String)] = matchedSize == 22
        ? [(22.0, "digit27_target_and_22pt")]
        : [(matchedSize, "digit27_target"), (22.0, "22pt_control")]
    var rendered = 0
    var failures: [String] = []
    for (sizeIndex, pair) in sizes.enumerated() {
        if Date().timeIntervalSince(started) >= maxRenderSeconds {
            haltReason = "runtime_cap"
            break
        }
        let (pointSize, kind) = pair
        guard let font = exactFont(name, pointSize) else {
            failures.append("\(kind): exact resolution failed")
            continue
        }
        do {
            let (png, singles, widths, counts, skipped) = try autoreleasepool {
                try renderCandidate(font)
            }
            if pngBytes + png.count > maxPNGBytes {
                haltReason = "artifact_cap"
                break
            }
            let filename = String(format: "face_%04d_size_%d.png", faceIndex, sizeIndex)
            try png.write(to: output.appendingPathComponent(filename))
            pngBytes += png.count
            rendered += 1
            candidates.append([
                "font_requested": name,
                "font_resolved": font.fontName,
                "family_resolved": font.familyName ?? "",
                "size_pt": pointSize,
                "size_kind": kind,
                "file": filename,
                "single_width_px": singles,
                "pair_width_px": widths,
                "pair_glyph_count": counts,
                "pair_sprites_skipped_for_width": skipped,
                "digit_height_px_at_22pt": referenceDigitHeight,
                "digit_height_px_at_render": Double(CTLineGetBoundsWithOptions(
                    line("0", font), .useGlyphPathBounds).height) * Double(scale)
            ])
        } catch {
            failures.append("\(kind): \(error.localizedDescription)")
        }
    }
    faceRecords.append([
        "postscript_name": name,
        "status": haltReason == "none" ? (rendered > 0 ? "rendered" : "render_failed") : "partial_cap",
        "rendered_size_count": rendered,
        "size_failures": failures,
        "reference_digit_height_px": referenceDigitHeight,
        "matched_size_pt": matchedSize
    ])
    if haltReason != "none" {
        if faceIndex + 1 < names.count {
            for remaining in names[(faceIndex + 1)...] {
                faceRecords.append(["postscript_name": remaining,
                                    "status": "not_processed_\(haltReason)"])
            }
        }
        break
    }
}

let manifest: [String: Any] = [
    "probe_version": 1,
    "alphabet": alphabetString,
    "scale": scale,
    "target_digit_height_px": targetDigitHeightPixels,
    "target_digit_height_note": "numeric visible-line ink height; no challenge pixels or characters uploaded",
    "mac_os": ProcessInfo.processInfo.operatingSystemVersionString,
    "enumerated_postscript_face_count": names.count,
    "faces": faceRecords,
    "candidates": candidates,
    "complete": haltReason == "none",
    "halt_reason": haltReason,
    "png_bytes": pngBytes,
    "elapsed_seconds": Date().timeIntervalSince(started),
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
let json = try JSONSerialization.data(withJSONObject: manifest,
                                      options: [.sortedKeys])
if pngBytes + json.count > 100 * 1024 * 1024 {
    // Keep the upload bounded even if a future font inventory makes JSON
    // unexpectedly large. An inventory-only failure artifact is still useful.
    for candidate in candidates {
        if let filename = candidate["file"] as? String {
            try? FileManager.default.removeItem(at: output.appendingPathComponent(filename))
        }
    }
    let limited: [String: Any] = [
        "probe_version": 1,
        "complete": false,
        "halt_reason": "total_artifact_cap",
        "enumerated_postscript_face_count": names.count,
        "faces": faceRecords,
        "candidates": []
    ]
    let limitedJSON = try JSONSerialization.data(withJSONObject: limited,
                                                 options: [.sortedKeys])
    try limitedJSON.write(to: output.appendingPathComponent("manifest.json"))
    fatalError("Generic font census exceeded its 100 MiB total artifact cap")
}
try json.write(to: output.appendingPathComponent("manifest.json"))
print("Enumerated \(names.count) exact PostScript names, rendered \(candidates.count) generic atlases; \(pngBytes) PNG bytes; complete=\(haltReason == "none")")
if haltReason != "none" {
    fatalError("Incomplete generic font census: \(haltReason); manifest records every unprocessed face")
}
