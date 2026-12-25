import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let side = 1024
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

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

let target = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(target, context.makeImage()!, nil)
guard CGImageDestinationFinalize(target) else { fatalError("could not write \(out.path)") }
