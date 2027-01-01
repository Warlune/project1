import Foundation
import AppKit
import CoreGraphics
import CoreText

// Synthetic font rendering only. This file contains no challenge screenshot,
// address, private-key prefix, or recovered key.
let sample = "0123456789abcdef0123456789abcdef"
let phasePixels: [CGFloat] = [0, 0.25, 0.5, 0.75]
let baselinePoints: [CGFloat] = [50, 115, 180, 245]
let canvasPoints = CGSize(width: 768, height: 320)
let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "artifacts",
                 isDirectory: true)
try FileManager.default.createDirectory(at: output,
                                        withIntermediateDirectories: true)

guard let font = NSFont(name: "Menlo-Bold", size: 22),
      font.fontName.lowercased().contains("menlo"),
      font.fontName.lowercased().contains("bold") else {
    fatalError("Menlo Bold 22pt is not available; refusing font substitution")
}

let attributed = NSAttributedString(string: sample,
                                    attributes: [.font: font,
                                                 .foregroundColor: NSColor.white])
let line = CTLineCreateWithAttributedString(attributed)
let lineWidthPoints = CTLineGetTypographicBounds(line, nil, nil, nil)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func render(scale: Int, transparent: Bool, smooth: Bool,
            forceSubpixel: Bool, filename: String) throws {
    let pixelWidth = Int(canvasPoints.width) * scale
    let pixelHeight = Int(canvasPoints.height) * scale
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
                   | CGBitmapInfo.byteOrder32Big.rawValue
    guard let context = CGContext(data: nil,
                                  width: pixelWidth,
                                  height: pixelHeight,
                                  bitsPerComponent: 8,
                                  bytesPerRow: pixelWidth * 4,
                                  space: colorSpace,
                                  bitmapInfo: bitmapInfo) else {
        fatalError("Cannot create Core Graphics bitmap context")
    }
    context.clear(CGRect(x: 0, y: 0,
                         width: pixelWidth, height: pixelHeight))
    if !transparent {
        context.setFillColor(CGColor(colorSpace: colorSpace,
                                     components: [0.05, 0.05, 0.05, 1])!)
        context.fill(CGRect(x: 0, y: 0,
                            width: pixelWidth, height: pixelHeight))
    }
    context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    context.setAllowsAntialiasing(true)
    context.setShouldAntialias(true)
    context.setAllowsFontSmoothing(smooth)
    context.setShouldSmoothFonts(smooth)
    if forceSubpixel {
        context.setAllowsFontSubpixelPositioning(true)
        context.setShouldSubpixelPositionFonts(true)
        context.setAllowsFontSubpixelQuantization(false)
        context.setShouldSubpixelQuantizeFonts(false)
    }

    for (index, shift) in phasePixels.enumerated() {
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: 24 + shift / CGFloat(scale),
                                       y: baselinePoints[index])
        CTLineDraw(line, context)
        context.restoreGState()
    }

    guard let image = context.makeImage(),
          let png = NSBitmapImageRep(cgImage: image)
              .representation(using: .png, properties: [:]) else {
        fatalError("Cannot encode Core Text probe PNG")
    }
    try png.write(to: output.appendingPathComponent(filename))
}

try render(scale: 2, transparent: true, smooth: true, forceSubpixel: false,
           filename: "menlo22_2x_alpha_smooth.png")
try render(scale: 2, transparent: true, smooth: true, forceSubpixel: true,
           filename: "menlo22_2x_alpha_subpixel.png")
try render(scale: 2, transparent: true, smooth: false, forceSubpixel: false,
           filename: "menlo22_2x_alpha_unsmoothed.png")
try render(scale: 2, transparent: false, smooth: true, forceSubpixel: false,
           filename: "menlo22_2x_opaque_neutral.png")
try render(scale: 1, transparent: true, smooth: true, forceSubpixel: false,
           filename: "menlo22_1x_alpha_smooth.png")

let manifest: [String: Any] = [
    "probeVersion": 1,
    "syntheticText": sample,
    "fontRequested": "Menlo-Bold 22pt",
    "fontResolved": font.fontName,
    "lineWidthPoints": lineWidthPoints,
    "canvasPoints": ["width": Int(canvasPoints.width),
                      "height": Int(canvasPoints.height)],
    "phaseOffsetsPixels": phasePixels.map { Double($0) },
    "baselinePointsFromBottom": baselinePoints.map { Double($0) },
    "scales": [1, 2],
    "subpixelVariants": "default Core Graphics behavior and explicit positioning without quantization",
    "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
    "files": ["menlo22_2x_alpha_smooth.png",
              "menlo22_2x_alpha_subpixel.png",
              "menlo22_2x_alpha_unsmoothed.png",
              "menlo22_2x_opaque_neutral.png",
              "menlo22_1x_alpha_smooth.png"]
]
let manifestJSON = try JSONSerialization.data(withJSONObject: manifest,
                                               options: [.prettyPrinted, .sortedKeys])
try manifestJSON.write(to: output.appendingPathComponent("manifest.json"))
print("Wrote synthetic Core Text atlas; no challenge material was loaded")
