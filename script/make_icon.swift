import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                        bytesPerRow: 0, space: colorSpace,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

let bounds = CGRect(x: 96, y: 96, width: 832, height: 832)
let tile = CGPath(roundedRect: bounds, cornerWidth: 185, cornerHeight: 185, transform: nil)
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -18), blur: 28,
                  color: CGColor(red: 0.06, green: 0.05, blue: 0.27, alpha: 0.4))
context.addPath(tile)
context.setFillColor(CGColor(red: 0.17, green: 0.13, blue: 0.40, alpha: 1))
context.fillPath()
context.restoreGState()

context.addPath(tile)
context.clip()
let tileGradient = CGGradient(colorsSpace: colorSpace, colors: [
    CGColor(red: 0.42, green: 0.44, blue: 0.94, alpha: 1),
    CGColor(red: 0.23, green: 0.23, blue: 0.66, alpha: 1),
    CGColor(red: 0.15, green: 0.12, blue: 0.40, alpha: 1)
] as CFArray, locations: [0, 0.58, 1])!
context.drawLinearGradient(tileGradient, start: CGPoint(x: 165, y: 943),
                           end: CGPoint(x: 876, y: 125),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
let glow = CGGradient(colorsSpace: colorSpace, colors: [
    CGColor(red: 0.43, green: 0.81, blue: 1, alpha: 0.62),
    CGColor(red: 0.32, green: 0.56, blue: 1, alpha: 0)
] as CFArray, locations: [0, 1])!
let center = CGPoint(x: 512, y: 512)
context.drawRadialGradient(glow, startCenter: center, startRadius: 10,
                           endCenter: center, endRadius: 310, options: [])

context.setStrokeColor(CGColor(gray: 1, alpha: 0.15))
context.setLineWidth(5)
context.addPath(tile)
context.strokePath()
context.setLineWidth(3)
context.strokeEllipse(in: CGRect(x: 348, y: 348, width: 328, height: 328))

context.setStrokeColor(CGColor(red: 0.92, green: 0.94, blue: 1, alpha: 1))
context.setLineWidth(34)
context.setLineCap(.round)
context.setLineJoin(.round)
for dx: CGFloat in [-1, 1] {
    for dy: CGFloat in [-1, 1] {
        let x = center.x + dx * 236
        let y = center.y + dy * 236
        context.move(to: CGPoint(x: x - dx * 91, y: y))
        context.addLine(to: CGPoint(x: x, y: y))
        context.addLine(to: CGPoint(x: x, y: y - dy * 91))
    }
}
context.strokePath()
context.setFillColor(CGColor(red: 0.92, green: 0.97, blue: 1, alpha: 1))
context.fillEllipse(in: CGRect(x: 471, y: 471, width: 82, height: 82))

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
guard CGImageDestinationFinalize(destination) else { fatalError("Could not write the Hush icon") }
