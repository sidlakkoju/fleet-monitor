import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// make-icon.swift <output.png>          the iPhone icon
// make-icon.swift --mac <folder>        the Mac icon in all its sizes, on a rounded tile
let isMac = CommandLine.arguments[1] == "--mac"
let side = 1024
let out = URL(fileURLWithPath: CommandLine.arguments[isMac ? 2 : 1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func canvas(_ side: Int) -> CGContext {
    CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
              bitmapInfo: (isMac ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
}

let context = canvas(side)
if isMac {
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil))
    context.clip()
    context.translateBy(x: tile.minX, y: tile.minY)
    context.scaleBy(x: tile.width / Double(side), y: tile.height / Double(side))
}

func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [r, g, b, a])!
}

let backdrop = CGGradient(colorsSpace: space, colors: [color(0.03, 0.04, 0.05), color(0.08, 0.10, 0.13)] as CFArray, locations: [0, 1])!
context.drawLinearGradient(backdrop, start: .zero, end: CGPoint(x: 0, y: side), options: [])

func ramp(_ t: Double) -> (Double, Double, Double) {
    let stops = [(0.27, 0.84, 0.50), (0.96, 0.82, 0.30), (0.97, 0.36, 0.36)]
    let x = min(max(t, 0), 1) * 2
    let i = min(Int(x), 1)
    let f = x - Double(i)
    let a = stops[i], b = stops[i + 1]
    return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
}

let heights = [2, 3, 5, 4, 6, 9, 7, 5, 6, 8, 10, 7]
let rows = 10
let pitch = 64.0
let dot = 46.0
let originX = (Double(side) - pitch * Double(heights.count) + (pitch - dot)) / 2
let originY = (Double(side) - pitch * Double(rows) + (pitch - dot)) / 2
for (column, height) in heights.enumerated() {
    for row in 0..<rows {
        let lit = row < height
        let c = ramp(Double(row) / Double(rows - 1))
        context.setFillColor(lit ? color(c.0, c.1, c.2) : color(1, 1, 1, 0.055))
        let rect = CGRect(x: originX + Double(column) * pitch, y: originY + Double(row) * pitch, width: dot, height: dot)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 12, cornerHeight: 12, transform: nil))
        context.fillPath()
    }
}

func write(_ image: CGImage, to url: URL) {
    let target = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { fatalError("could not write \(url.path)") }
}

let image = context.makeImage()!
if isMac {
    for size in [16, 32, 64, 128, 256, 512, 1024] {
        let small = canvas(size)
        small.interpolationQuality = .high
        small.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
        write(small.makeImage()!, to: out.appendingPathComponent("mac-\(size).png"))
    }
} else {
    write(image, to: out)
}
