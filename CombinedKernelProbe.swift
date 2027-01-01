import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreGraphics

// One synthetic response and two fixed controls. All pixels are generated here.
let width = 512
let height = 512
let size = CGSize(width: CGFloat(width), height: CGFloat(height))
let bounds = CGRect(origin: .zero, size: size)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let background: (UInt8, UInt8, UInt8) = (13, 10, 19)
let pale: (UInt8, UInt8, UInt8) = (249, 248, 243)
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "artifacts",
                          isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory,
                                        withIntermediateDirectories: true,
                                        attributes: nil)

func bitmap(_ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CIImage {
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for y in 0..<height {
        for x in 0..<width {
            let (r, g, b) = pixel(x, y)
            let i = (y * width + x) * 4
            bytes[i] = r
            bytes[i + 1] = g
            bytes[i + 2] = b
            bytes[i + 3] = 255
        }
    }
    return CIImage(bitmapData: Data(bytes), bytesPerRow: width * 4,
                   size: size, format: .RGBA8, colorSpace: srgb)
}

func clamp(_ image: CIImage) -> CIImage {
    let filter = CIFilter.affineClamp()
    filter.inputImage = image
    filter.transform = .identity
    guard let result = filter.outputImage else { fatalError("CIAffineClamp failed") }
    return result
}

func filtered(_ name: String, input: CIImage, parameters: [String: Any]) -> CIImage {
    guard let filter = CIFilter(name: name) else { fatalError("Unavailable: \(name)") }
    filter.setValue(input, forKey: kCIInputImageKey)
    for (parameterName, value) in parameters {
        filter.setValue(value, forKey: parameterName)
    }
    guard let result = filter.outputImage else { fatalError("No output: \(name)") }
    return result
}

let context = CIContext()  // Match the prior default-working-color-space probe.

func writePNG(_ image: CIImage, _ filename: String) throws {
    guard let png = context.pngRepresentation(of: image.cropped(to: bounds),
                                              format: .RGBA8,
                                              colorSpace: srgb,
                                              options: [:]) else {
        fatalError("PNG render failed: \(filename)")
    }
    try png.write(to: outputDirectory.appendingPathComponent(filename))
}

func writeFloat32(_ image: CIImage, _ filename: String) throws {
    var pixels = [Float](repeating: 0, count: width * height * 4)
    pixels.withUnsafeMutableBufferPointer { buffer in
        context.render(image.cropped(to: bounds),
                       toBitmap: UnsafeMutableRawPointer(buffer.baseAddress!),
                       rowBytes: width * 4 * MemoryLayout<Float>.stride,
                       bounds: bounds,
                       format: .RGBAf,
                       colorSpace: srgb)
    }
    let data = pixels.withUnsafeBufferPointer { buffer in
        Data(bytes: buffer.baseAddress!,
             count: buffer.count * MemoryLayout<Float>.stride)
    }
    try data.write(to: outputDirectory.appendingPathComponent(filename))
}

func swiftVersion() -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = ["swift", "--version"]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    do {
        try process.run()
        process.waitUntilExit()
        return String(data: pipe.fileHandleForReading.readDataToEndOfFile(),
                      encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? "unavailable"
    } catch {
        return "unavailable: \(error)"
    }
}

// An 8x8 plateau covers the bilinear source sample at the center. The next
// hexagon center is 59 pixels away, so just one hexagon receives pale color.
let singleInput = bitmap { x, y in
    (252..<260).contains(x) && (252..<260).contains(y) ? pale : background
}
let singleHex = filtered("CIHexagonalPixellate", input: clamp(singleInput),
                         parameters: [
                            kCIInputCenterKey: CIVector(x: 256, y: 256),
                            kCIInputScaleKey: NSNumber(value: 59)
                         ])
let singleCombined = filtered("CIGaussianBlur", input: singleHex,
                              parameters: [kCIInputRadiusKey: NSNumber(value: 59)])

// Same black/white step and Gaussian setting as the earlier stage probe.
let stepInput = bitmap { x, _ in
    let value: UInt8 = x < width / 2 ? 0 : 255
    return (value, value, value)
}
let stepBlur = filtered("CIGaussianBlur", input: stepInput,
                        parameters: [kCIInputRadiusKey: NSNumber(value: 59)])

try writePNG(singleInput, "single_input.png")
try writePNG(singleHex, "single_hex.png")
try writePNG(singleCombined, "single_combined.png")
try writeFloat32(singleCombined, "single_combined_rgba32f.raw")
try writePNG(stepInput, "step_input.png")
try writePNG(stepBlur, "step_blur59_default.png")

let byteOrder = UInt16(littleEndian: 1) == 1 ? "little" : "big"
let manifest: [String: Any] = [
    "probeVersion": 1,
    "dimensions": ["width": width, "height": height],
    "backgroundRGB8": [13, 10, 19],
    "paleRGB8": [249, 248, 243],
    "samplePlateau": ["xStart": 252, "xEndExclusive": 260,
                      "yStart": 252, "yEndExclusive": 260],
    "filterOrder": ["CIAffineClamp", "CIHexagonalPixellate", "CIGaussianBlur"],
    "clampTransform": "identity",
    "hexCenter": ["x": 256, "y": 256],
    "hexScale": 59,
    "gaussianRadius": 59,
    "workingColorSpace": "Core Image default",
    "inputColorSpace": "sRGB RGBA8",
    "outputColorSpace": "sRGB",
    "floatOutput": ["file": "single_combined_rgba32f.raw",
                    "format": "interleaved float32 RGBA, 4 channels per pixel",
                    "rowBytes": width * 4 * MemoryLayout<Float>.stride,
                    "byteOrder": byteOrder,
                    "bounds": [0, 0, width, height]],
    "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
    "swift": swiftVersion(),
    "runnerArchitecture": ProcessInfo.processInfo.environment["RUNNER_ARCH"] ?? "unknown",
    "files": ["single_input.png", "single_hex.png", "single_combined.png",
              "single_combined_rgba32f.raw", "step_input.png",
              "step_blur59_default.png"]
]
let json = try JSONSerialization.data(withJSONObject: manifest,
                                      options: [.prettyPrinted, .sortedKeys])
try json.write(to: outputDirectory.appendingPathComponent("manifest.json"))
print("Wrote one combined synthetic response to \(outputDirectory.path)")

