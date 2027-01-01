import Foundation
import AppKit
import CoreGraphics
import CoreText

// One synthetic font screen. No challenge image, address, visible key prefix,
// recovered key, or hidden text is read or rendered by this program.
let alphabet = Array("0123456789abcdefx")
let requestedFaces = [
    "TrebuchetMS-Bold", "TrebuchetMS", "ArialMT", "Arial-BoldMT",
    "HelveticaNeue", "HelveticaNeue-Medium", "HelveticaNeue-Bold",
    "Helvetica", "Verdana", "AvenirNext-Regular",
    "AvenirNext-DemiBold", "Menlo-Bold"
]
let pointSizes = [16, 18, 20, 22]
let scale = 2
let cellWidth = 88
let singleRowHeight = 64
let singleBaselineOffset = 48
let pairRowHeight = 60
let pairBaselineOffset = 43
let pairGridTop = 4 * singleRowHeight
let width = alphabet.count * cellWidth
let height = pairGridTop + alphabet.count * pairRowHeight
let phases: [(Double, Double)] = [(0, 0), (0.5, 0), (0, 0.5), (0.5, 0.5)]
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "artifacts/current-font",
                 isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
               | CGBitmapInfo.byteOrder32Big.rawValue

func makeLine(_ string: String, _ font: NSFont) -> CTLine {
    let attributed = NSAttributedString(string: string,
                                        attributes: [.font: font,
                                                     .foregroundColor: NSColor.white])
    return CTLineCreateWithAttributedString(attributed)
}

func lineWidthPixels(_ line: CTLine) -> Double {
    return CTLineGetTypographicBounds(line, nil, nil, nil) * Double(scale)
}

func runSummary(_ line: CTLine) -> [[String: Any]] {
    let runs = CTLineGetGlyphRuns(line) as NSArray
    var result: [[String: Any]] = []
    for index in 0..<runs.count {
        let run = runs[index] as! CTRun
        let count = CTRunGetGlyphCount(run)
        var glyphs = [CGGlyph](repeating: 0, count: count)
        var positions = [CGPoint](repeating: .zero, count: count)
        if count > 0 {
            CTRunGetGlyphs(run, CFRangeMake(0, 0), &glyphs)
            CTRunGetPositions(run, CFRangeMake(0, 0), &positions)
        }
        result.append([
            "glyph_ids": glyphs.map { Int($0) },
            "positions_px": positions.map { [Double($0.x) * Double(scale),
                                               Double($0.y) * Double(scale)] }
        ])
    }
    return result
}

func draw(_ line: CTLine, _ context: CGContext,
          xPixel: Double, baselineTopPixel: Double) {
    context.saveGState()
    context.textMatrix = .identity
    context.textPosition = CGPoint(x: xPixel / Double(scale),
                                   y: (Double(height) - baselineTopPixel) / Double(scale))
    CTLineDraw(line, context)
    context.restoreGState()
}

var candidates: [[String: Any]] = []
var unavailable: [String] = []

for face in requestedFaces {
    for size in pointSizes {
        guard let font = NSFont(name: face, size: CGFloat(size)),
              font.fontName.caseInsensitiveCompare(face) == .orderedSame else {
            unavailable.append("\(face) \(size)pt")
            continue
        }

        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: bitmapInfo) else {
            fatalError("Cannot create alpha bitmap")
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

        var singleWidths: [String: Double] = [:]
        var pairWidths: [String: Double] = [:]
        var pairRuns: [String: [[String: Any]]] = [:]

        for (column, symbol) in alphabet.enumerated() {
            let key = String(symbol)
            let line = makeLine(key, font)
            singleWidths[key] = lineWidthPixels(line)
            for (row, phase) in phases.enumerated() {
                draw(line, context,
                     xPixel: Double(column * cellWidth + 12) + phase.0,
                     baselineTopPixel: Double(row * singleRowHeight
                                              + singleBaselineOffset) + phase.1)
            }
        }

        for (row, first) in alphabet.enumerated() {
            for (column, second) in alphabet.enumerated() {
                let key = String([first, second])
                let line = makeLine(key, font)
                pairWidths[key] = lineWidthPixels(line)
                pairRuns[key] = runSummary(line)
                draw(line, context,
                     xPixel: Double(column * cellWidth + 10),
                     baselineTopPixel: Double(pairGridTop + row * pairRowHeight
                                              + pairBaselineOffset))
            }
        }

        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image)
                  .representation(using: .png, properties: [:]) else {
            fatalError("Cannot encode alpha PNG")
        }
        let filename = "\(face.lowercased().replacingOccurrences(of: "-", with: "_"))_\(size).png"
        try png.write(to: output.appendingPathComponent(filename))
        candidates.append([
            "font_requested": face,
            "font_resolved": font.fontName,
            "family_resolved": font.familyName ?? "",
            "size_pt": size,
            "file": filename,
            "single_width_px": singleWidths,
            "pair_width_px": pairWidths,
            "pair_runs": pairRuns
        ])
    }
}

guard !candidates.isEmpty else {
    fatalError("No requested font resolved exactly; refusing fallback")
}

let manifest: [String: Any] = [
    "probe_version": 1,
    "purpose": "generic macOS Core Text source-font screen",
    "alphabet": String(alphabet),
    "requested_faces": requestedFaces,
    "point_sizes": pointSizes,
    "unavailable_exact_faces": unavailable,
    "scale": scale,
    "mac_os": ProcessInfo.processInfo.operatingSystemVersionString,
    "geometry": [
        "cell_width_px": cellWidth,
        "single_row_height_px": singleRowHeight,
        "single_baseline_offset_px": singleBaselineOffset,
        "single_x_inset_px": 12,
        "pair_row_height_px": pairRowHeight,
        "pair_baseline_offset_px": pairBaselineOffset,
        "pair_grid_top_px": pairGridTop,
        "pair_x_inset_px": 10,
        "pair_phase_offset_pixels": [0, 0],
        "width_px": width,
        "height_px": height,
        "phase_offsets_pixels": phases.map { [$0.0, $0.1] }
    ],
    "candidates": candidates
]
let json = try JSONSerialization.data(withJSONObject: manifest,
                                      options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appendingPathComponent("manifest.json"))
print("Wrote \(candidates.count) generic Core Text font atlases; no challenge material loaded")
