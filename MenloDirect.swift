import Foundation
import AppKit
import CoreGraphics
import CoreText
import CryptoKit

// Synthetic glyph source only. No challenge image, address, or key text.
let sample = "0123456789abcdef0123456789abcdef"
let phases: [Double] = [0.0, 0.25, 0.5, 0.75]
let baselinesTopPx: [Double] = [50.0, 110.0, 170.0, 230.0]
let width = 1024
let height = 280
let xOriginPx = 64.0
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "artifacts/menlo-direct",
                 isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

func render(_ fontPx: Double, _ filename: String) throws -> [String: Any] {
    guard let context = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: srgb,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fatalError("Could not create an sRGB bitmap context")
    }
    context.setFillColor(CGColor(colorSpace: srgb,
                                 components: [13.0 / 255.0, 10.0 / 255.0,
                                              19.0 / 255.0, 1.0])!)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setShouldAntialias(true)
    context.setShouldSmoothFonts(false)
    context.setAllowsFontSubpixelPositioning(true)
    context.setShouldSubpixelPositionFonts(true)
    context.setAllowsFontSubpixelQuantization(true)

    let font = CTFontCreateWithName("Menlo-Bold" as CFString, fontPx, nil)
    let resolved = CTFontCopyPostScriptName(font) as String
    guard resolved == "Menlo-Bold" else {
        fatalError("Menlo-Bold was substituted with \(resolved)")
    }
    let white = CGColor(colorSpace: srgb, components: [1.0, 1.0, 1.0, 1.0])!
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): white
    ]
    let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: sample, attributes: attributes))
    let lineWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
    let runs = CTLineGetGlyphRuns(line) as NSArray
    var positionsPx: [Double] = []
    for index in 0..<runs.count {
        let run = runs[index] as! CTRun
        let count = CTRunGetGlyphCount(run)
        var positions = [CGPoint](repeating: .zero, count: count)
        if count > 0 {
            CTRunGetPositions(run, CFRangeMake(0, 0), &positions)
        }
        positionsPx.append(contentsOf: positions.map { Double($0.x) })
    }
    guard positionsPx.count == sample.count else {
        fatalError("Generic text did not produce one glyph per symbol")
    }
    for (index, phase) in phases.enumerated() {
        context.saveGState()
        context.textPosition = CGPoint(x: xOriginPx + phase,
                                       y: Double(height) - baselinesTopPx[index])
        CTLineDraw(line, context)
        context.restoreGState()
    }
    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image)
              .representation(using: .png, properties: [:]) else {
        fatalError("Could not encode synthetic PNG")
    }
    try png.write(to: output.appendingPathComponent(filename))
    let digest = SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined()
    return ["file": filename, "font_px": fontPx,
            "font_resolved": resolved, "line_width_px": lineWidth,
            "glyph_positions_x_px": positionsPx,
            "png_sha256": digest]
}

let images = try [
    render(42.63, "menlo_direct_42_63.png"),
    render(44.0, "menlo_direct_44.png")
]
let manifest: [String: Any] = [
    "probe_version": 1,
    "complete": true,
    "synthetic_text": sample,
    "mac_os": ProcessInfo.processInfo.operatingSystemVersionString,
    "canvas_px": [width, height],
    "x_origin_px": xOriginPx,
    "phase_x_px": phases,
    "baselines_top_px": baselinesTopPx,
    "background_rgb": [13, 10, 19],
    "foreground_rgb": [255, 255, 255],
    "context": "opaque-filled premultiplied RGBA sRGB, 1x physical pixels",
    "render_flags": ["antialias_on", "font_smoothing_off",
                     "font_subpixel_position_on", "font_subpixel_quantization_allowed"],
    "images": images
]
let json = try JSONSerialization.data(withJSONObject: manifest,
                                      options: [.prettyPrinted, .sortedKeys])
try json.write(to: output.appendingPathComponent("manifest.json"))
print("Wrote synthetic Menlo glyph rasters only")
