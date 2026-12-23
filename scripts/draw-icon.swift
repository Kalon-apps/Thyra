// Draws the app icon: an open door with light behind it.
//   swift scripts/draw-icon.swift DIR.iconset    every size, for iconutil
//   swift scripts/draw-icon.swift FILE.png       one picture of 1024 pixels
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [16, 8, 0].map { CGFloat((hex >> $0) & 0xFF) / 255 } + [1])!
}
func gradient(_ from: UInt32, _ to: UInt32) -> CGGradient {
    CGGradient(colorsSpace: space, colors: [color(from), color(to)] as CFArray, locations: nil)!
}

/// Drawn on Apple's 1024 grid, from the bottom left: the plate is the square from 100 to 924.
func icon(_ pixels: Int) -> CGImage {
    let c = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    func fill(_ path: CGPath, _ g: CGGradient, from: CGPoint, to: CGPoint) {
        c.saveGState()
        c.addPath(path)
        c.clip()
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    fill(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil),
         gradient(0x3B4A7A, 0x1B2140), from: CGPoint(x: 512, y: 924), to: CGPoint(x: 512, y: 100))

    // The opening, an arch full of light.
    let arch = CGMutablePath()
    arch.move(to: CGPoint(x: 312, y: 232))
    arch.addLine(to: CGPoint(x: 312, y: 592))
    arch.addArc(center: CGPoint(x: 512, y: 592), radius: 200, startAngle: .pi, endAngle: 0, clockwise: true)
    arch.addLine(to: CGPoint(x: 712, y: 232))
    arch.closeSubpath()
    fill(arch, gradient(0xFFF1CF, 0xF5A742), from: CGPoint(x: 512, y: 792), to: CGPoint(x: 512, y: 232))

    // The door, hinged on the left and standing open: half of the arch, its near edge lower than the hinge.
    c.saveGState()
    c.addPath(arch)
    c.addRect(CGRect(x: 312, y: 100, width: 200, height: 132))
    c.clip()
    let door = CGMutablePath()
    door.addLines(between: [CGPoint(x: 312, y: 850), CGPoint(x: 312, y: 232), CGPoint(x: 500, y: 172), CGPoint(x: 500, y: 850)])
    door.closeSubpath()
    c.setFillColor(color(0xB5533C))
    c.addPath(door)
    c.fillPath()
    c.restoreGState()
    // Its knob is left out where it would be less than a pixel.
    if pixels >= 64 {
        c.setFillColor(color(0xFFE3A8))
        c.fillEllipse(in: CGRect(x: 440, y: 452, width: 36, height: 36))
    }
    return c.makeImage()!
}

func write(_ image: CGImage, _ url: URL) {
    guard let out = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { fatalError("cannot write \(url.path)") }
    CGImageDestinationAddImage(out, image, nil)
    guard CGImageDestinationFinalize(out) else { fatalError("cannot write \(url.path)") }
}

guard CommandLine.arguments.count == 2 else { fatalError("usage: draw-icon.swift DIR.iconset | FILE.png") }
let target = URL(fileURLWithPath: CommandLine.arguments[1])
if target.pathExtension == "iconset" {
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    for size in [16, 32, 128, 256, 512] {
        write(icon(size), target.appendingPathComponent("icon_\(size)x\(size).png"))
        write(icon(size * 2), target.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
    }
} else {
    write(icon(1024), target)
}
