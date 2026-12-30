// swift Icon.swift <destination.icns>
import AppKit

private func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
            green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

private func draw(_ size: Int) -> Data {
    let pixels = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: pixels)!
    let g = NSGraphicsContext.current!.cgContext
    let scale = CGFloat(size) / 1024
    g.scaleBy(x: scale, y: scale)

    // Continuous-corner tile, in a 1024 pt Cartesian coordinate space.
    let tile = NSBezierPath()
    tile.move(to: .init(x: 512, y: 924))
    for turn in 0..<4 {
        var transform = AffineTransform()
        transform.translate(x: 512, y: 512)
        transform.rotate(byDegrees: -90 * CGFloat(turn))
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
            transform.transform(NSPoint(x: x - 512, y: y - 512))
        }
        tile.line(to: p(631, 924))
        tile.curve(to: p(924, 631), controlPoint1: p(853, 924), controlPoint2: p(924, 853))
        tile.line(to: p(924, 512))
    }
    tile.close()
    func cast(_ path: NSBezierPath, _ offset: CGFloat, _ blur: CGFloat, _ alpha: CGFloat) {
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: offset), blur: max(1, blur * scale),
                    color: color(0x05091B, alpha).cgColor)
        color(0x0C1534).setFill()
        path.fill()
        g.restoreGState()
    }
    cast(tile, -13 * scale, 22, 0.28)
    NSGradient(colors: [color(0x080E27), color(0x152051), color(0x344199)])!.draw(in: tile, angle: 67)
    g.saveGState()
    tile.addClip()
    func glow(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ tint: Int, _ opacity: CGFloat) {
        let center = NSPoint(x: x, y: y)
        NSGradient(starting: color(tint, opacity), ending: color(tint, 0))!
            .draw(fromCenter: center, radius: 0, toCenter: center, radius: radius, options: [])
    }
    glow(200, 1018, 680, 0x88AAFF, 0.44)
    glow(810, 590, 510, 0x6751EE, 0.29)
    glow(255, 300, 340, 0x04B6CC, 0.18)
    color(0xDEE8FF, 0.24).setStroke()
    tile.lineWidth = 8
    tile.stroke()
    g.restoreGState()

    // The rear and near halves of the mandoo pass behind and in front of the bubble.
    let tiny = size < 48
    let ringWidth: CGFloat = tiny ? 45 : 32
    func mandoo(front: Bool) -> NSBezierPath {
        let radius: CGFloat = 344
        let h: CGFloat = front ? -137 : 137
        var t = AffineTransform()
        t.translate(x: 512, y: 512)
        t.rotate(byDegrees: 24)
        let path = NSBezierPath()
        path.move(to: .init(x: -radius, y: 0))
        path.curve(to: .init(x: 0, y: h),
                   controlPoint1: .init(x: -radius, y: 0.5523 * h),
                   controlPoint2: .init(x: -radius * 0.5523, y: h))
        path.curve(to: .init(x: radius, y: 0),
                   controlPoint1: .init(x: radius * 0.5523, y: h),
                   controlPoint2: .init(x: radius, y: 0.5523 * h))
        path.transform(using: t)
        path.lineWidth = ringWidth
        path.lineCapStyle = .round
        return path
    }
    let rear = mandoo(front: false)
    color(0x6BA3FB).setStroke()
    rear.stroke()

    let bubble = NSBezierPath()
    bubble.move(to: .init(x: 512, y: 750))
    bubble.curve(to: .init(x: 743, y: 534), controlPoint1: .init(x: 651, y: 750), controlPoint2: .init(x: 743, y: 659))
    bubble.curve(to: .init(x: 675, y: 379), controlPoint1: .init(x: 743, y: 477), controlPoint2: .init(x: 720, y: 419))
    bubble.curve(to: .init(x: 709, y: 276), controlPoint1: .init(x: 675, y: 344), controlPoint2: .init(x: 696, y: 302))
    bubble.curve(to: .init(x: 692, y: 256), controlPoint1: .init(x: 717, y: 261), controlPoint2: .init(x: 709, y: 253))
    bubble.curve(to: .init(x: 552, y: 317), controlPoint1: .init(x: 633, y: 265), controlPoint2: .init(x: 593, y: 284))
    bubble.curve(to: .init(x: 281, y: 534), controlPoint1: .init(x: 395, y: 297), controlPoint2: .init(x: 281, y: 399))
    bubble.curve(to: .init(x: 512, y: 750), controlPoint1: .init(x: 281, y: 661), controlPoint2: .init(x: 378, y: 750))
    bubble.close()
    cast(bubble, -16 * scale, 34, 0.50)
    NSGradient(colors: [color(0x89C5FF), color(0xEAF9FF), color(0xFFFFFF)])!.draw(in: bubble, angle: 112)

    func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
    for column in -1...1 {
        color(0x182859).setFill()
        disc(493 + CGFloat(column) * (tiny ? 103 : 97), 555, tiny ? 32 : 29).fill()
    }
    let near = mandoo(front: true)
    g.saveGState()
    bubble.addClip()
    near.lineWidth = ringWidth + (tiny ? 34 : 30)
    color(0x17285C).setStroke()
    near.stroke()
    g.restoreGState()
    near.lineWidth = ringWidth
    color(0x57F1DD).setStroke()
    near.stroke()
    let satellite = disc(767, 692, tiny ? 50 : 44)
    satellite.lineWidth = 21
    color(0x263277).setStroke()
    satellite.stroke()
    NSGradient(starting: color(0x50E5EF), ending: color(0xEFFFFE))!.draw(in: satellite, angle: 103)
    return pixels.representation(using: .png, properties: [:])!
}

private func chunk(_ kind: String, _ data: Data) -> Data {
    let length = UInt32(data.count + 8).bigEndian
    return Data(kind.utf8) + withUnsafeBytes(of: length) { Data($0) } + data
}

precondition(CommandLine.arguments.count == 2, "swift Icon.swift <destination.icns>")
var body = Data()
// At 1x the small icon slots expect planar RGB with a separate alpha mask.
// Emit literal runs of at most 128 pixels for each channel.
for (type, mask, side) in [("is32", "s8mk", 16), ("il32", "l8mk", 32)] {
    let image = NSBitmapImageRep(data: draw(side))!
    var channels = Array(repeating: Data(), count: 4)
    for y in 0..<side {
        for x in 0..<side {
            let c = image.colorAt(x: x, y: y)!.usingColorSpace(.sRGB)!
            for (i, value) in [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].enumerated() {
                channels[i].append(UInt8(clamping: Int((255 * value).rounded())))
            }
        }
    }
    var rgb = Data()
    for channel in channels.prefix(3) {
        for start in stride(from: 0, to: channel.count, by: 128) {
            let length = min(128, channel.count - start)
            rgb.append(UInt8(length - 1))
            rgb.append(channel[start..<(start + length)])
        }
    }
    body.append(chunk(type, rgb))
    body.append(chunk(mask, channels[3]))
}
for (type, side) in [("ic07", 128), ("ic08", 256), ("ic09", 512),
                     ("ic10", 1024), ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)] {
    body.append(autoreleasepool { chunk(type, draw(side)) })
}
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
try chunk("icns", body).write(to: destination, options: .atomic)
