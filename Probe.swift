import Foundation
import CoreImage
import CoreGraphics

// Synthetic Core Image calibration only. No challenge screenshot or key is read.
let width = 512
let height = 512
let size = CGSize(width: CGFloat(width), height: CGFloat(height))
let bounds = CGRect(origin: .zero, size: size)
let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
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

func filtered(_ name: String, input: CIImage, parameters: [String: Any]) -> CIImage {
    guard let filter = CIFilter(name: name) else {
        fatalError("Core Image filter unavailable: \(name)")
    }
    filter.setValue(input, forKey: kCIInputImageKey)
    for (key, value) in parameters {
        filter.setValue(value, forKey: key)
    }
    guard let result = filter.outputImage else {
        fatalError("No output from \(name)")
    }
    return result
}

func writePNG(_ image: CIImage, _ filename: String, context: CIContext) throws {
    guard let png = context.pngRepresentation(of: image.cropped(to: bounds),
                                              format: .RGBA8,
                                              colorSpace: srgb,
                                              options: [:]) else {
        fatalError("PNG render failed: \(filename)")
    }
    try png.write(to: outputDirectory.appendingPathComponent(filename))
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

// R/G carry the low 8 bits of x/y. Blue carries the high bits plus a
// 6-bit checksum. This identifies a point sample if its encoded color survives
// the color-space round trip. An averaged sample may accidentally look valid;
// compare patches and the original PNG, not just one decoded pixel.
let coordinateImage = bitmap { x, y in
    let high = ((x >> 8) << 7) | ((y >> 8) << 6)
    let checksum = (x &* 7 &+ y &* 11) & 63
    return (UInt8(x & 255), UInt8(y & 255), UInt8(high | checksum))
}
let stepImage = bitmap { x, _ in
    let value: UInt8 = x < width / 2 ? 0 : 255
    return (value, value, value)
}

let defaultContext = CIContext()
let unmanagedContext = CIContext(options: [.workingColorSpace: NSNull()])
try writePNG(coordinateImage, "coordinate_input.png", context: defaultContext)
try writePNG(stepImage, "step_input.png", context: defaultContext)

for scale in [19, 59] {
    let image = filtered("CIHexagonalPixellate", input: coordinateImage,
                         parameters: [
                            kCIInputCenterKey: CIVector(x: CGFloat(width) / 2,
                                                        y: CGFloat(height) / 2),
                            kCIInputScaleKey: NSNumber(value: scale)
                         ])
    try writePNG(image, "hex_scale_\(scale).png", context: defaultContext)
}

for radius in [19, 59] {
    let image = filtered("CIGaussianBlur", input: stepImage,
                         parameters: [kCIInputRadiusKey: NSNumber(value: radius)])
    try writePNG(image, "gaussian_radius_\(radius)_default.png",
                 context: defaultContext)
    if radius == 19 {
        try writePNG(image, "gaussian_radius_19_unmanaged.png",
                     context: unmanagedContext)
    }
}

let manifest: [String: Any] = [
    "probeVersion": 1,
    "dimensions": ["width": width, "height": height],
    "inputColorSpace": "sRGB",
    "outputColorSpace": "sRGB RGBA8 PNG",
    "defaultWorkingColorSpace": "Core Image default",
    "comparisonWorkingColorSpace": "NSNull (no color management)",
    "hexCenter": ["x": width / 2, "y": height / 2],
    "hexScales": [19, 59],
    "gaussianRadii": [19, 59],
    "sourceCoordinates": "R=x mod 256, G=y mod 256, B=(x div 256)*128+(y div 256)*64+((7*x+11*y) mod 64)",
    "macOS": ProcessInfo.processInfo.operatingSystemVersionString,
    "swift": swiftVersion(),
    "files": [
        "coordinate_input.png", "step_input.png",
        "hex_scale_19.png", "hex_scale_59.png",
        "gaussian_radius_19_default.png", "gaussian_radius_59_default.png",
        "gaussian_radius_19_unmanaged.png"
    ]
]
let json = try JSONSerialization.data(withJSONObject: manifest,
                                      options: [.prettyPrinted, .sortedKeys])
try json.write(to: outputDirectory.appendingPathComponent("manifest.json"))
print("Wrote Core Image calibration to \(outputDirectory.path)")

