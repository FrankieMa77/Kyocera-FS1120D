import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

func render(size: Int) -> CGImage? {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    let s = CGFloat(size)
    let inset = s * 0.08
    let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let radius = body.width * 0.225
    context.addPath(CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    let gradient = CGGradient(
        colorsSpace: space,
        colors: [CGColor(red: 0.93, green: 0.42, blue: 0.2, alpha: 1), CGColor(red: 0.62, green: 0.16, blue: 0.14, alpha: 1)] as CFArray,
        locations: [0, 1]
    )!
    context.drawLinearGradient(gradient, start: CGPoint(x: s / 2, y: s - inset), end: CGPoint(x: s / 2, y: inset), options: [])

    let tray = CGRect(x: s * 0.2, y: s * 0.22, width: s * 0.6, height: s * 0.2)
    context.setFillColor(CGColor(red: 0.16, green: 0.12, blue: 0.14, alpha: 1))
    context.addPath(CGPath(roundedRect: tray, cornerWidth: s * 0.04, cornerHeight: s * 0.04, transform: nil))
    context.fillPath()

    let paper = CGRect(x: s * 0.3, y: s * 0.34, width: s * 0.4, height: s * 0.44)
    context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    context.addPath(CGPath(roundedRect: paper, cornerWidth: s * 0.02, cornerHeight: s * 0.02, transform: nil))
    context.fillPath()
    context.setFillColor(CGColor(red: 0.62, green: 0.34, blue: 0.3, alpha: 1))
    for line in 0..<4 {
        let width = paper.width * (line == 3 ? 0.45 : 0.72)
        context.fill(CGRect(x: paper.minX + paper.width * 0.14, y: paper.maxY - s * 0.07 - CGFloat(line) * s * 0.06, width: width, height: s * 0.022))
    }

    let slot = CGRect(x: s * 0.26, y: s * 0.38, width: s * 0.48, height: s * 0.03)
    context.setFillColor(CGColor(red: 0.98, green: 0.82, blue: 0.3, alpha: 1))
    context.addPath(CGPath(roundedRect: slot, cornerWidth: slot.height / 2, cornerHeight: slot.height / 2, transform: nil))
    context.fillPath()
    return context.makeImage()
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: AppIconGenerator <iconset-dir>\n".utf8))
    exit(2)
}
let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

let variants: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in variants {
    guard let image = render(size: size),
          let destination = CGImageDestinationCreateWithURL(
              directory.appendingPathComponent("\(name).png") as CFURL, UTType.png.identifier as CFString, 1, nil
          ) else { exit(1) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
}
