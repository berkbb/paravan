// SPDX-License-Identifier: GPL-3.0-only
// Paravan uygulama simgesini (AppIcon.icns) çizer: koyu lacivert-mor cam gövde üzerinde beyaz kalkan ve kalkanın
// önünden geçen ağ bağlantıları; mor (giden) ve mavi (gelen) vurgu noktaları.
// Kullanım: swift Scripts/make_icon.swift Resources/AppIcon.icns [--preview önizleme.png]
import AppKit

let arguments = Array(CommandLine.arguments.dropFirst())
let outputPath = arguments.first ?? "Resources/AppIcon.icns"
let previewPath = arguments.firstIndex(of: "--preview").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
func roundedRect(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}
func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: locations)!
}

/// Kalkan yolu: üstte düz, altta sivrilen klasik biçim.
func shieldPath(center: CGPoint, width: CGFloat, height: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let top = center.y + height / 2, bottom = center.y - height / 2
    let left = center.x - width / 2, right = center.x + width / 2
    path.move(to: CGPoint(x: left, y: top - height * 0.08))
    path.addQuadCurve(to: CGPoint(x: center.x, y: top), control: CGPoint(x: center.x - width * 0.25, y: top + height * 0.02))
    path.addQuadCurve(to: CGPoint(x: right, y: top - height * 0.08), control: CGPoint(x: center.x + width * 0.25, y: top + height * 0.02))
    path.addLine(to: CGPoint(x: right, y: center.y - height * 0.05))
    path.addCurve(to: CGPoint(x: center.x, y: bottom), control1: CGPoint(x: right, y: bottom + height * 0.3), control2: CGPoint(x: center.x + width * 0.3, y: bottom + height * 0.08))
    path.addCurve(to: CGPoint(x: left, y: center.y - height * 0.05), control1: CGPoint(x: center.x - width * 0.3, y: bottom + height * 0.08), control2: CGPoint(x: left, y: bottom + height * 0.3))
    path.closeSubpath()
    return path
}

func drawIcon(in ctx: CGContext) {
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = roundedRect(body, 186)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: rgb(0x000000, 0.35))
    ctx.addPath(squircle)
    ctx.setFillColor(rgb(0x1B1A3A))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0x4C3FA8), rgb(0x2B2F6B), rgb(0x12304F)], [0, 0.55, 1]),
                           start: CGPoint(x: 160, y: 924), end: CGPoint(x: 864, y: 100), options: [])
    ctx.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.30), rgb(0xFFFFFF, 0)], [0, 1]),
                           start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 560), options: [])

    // Arka plandaki ağ hatları: soldan sağa kavisler, kalkanın arkasından geçer.
    ctx.setLineCap(.round)
    for (index, offset) in [-150, -60, 40, 130].enumerated() {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 120, y: 512 + CGFloat(offset)))
        path.addCurve(to: CGPoint(x: 904, y: 512 - CGFloat(offset) * 0.6), control1: CGPoint(x: 380, y: 512 + CGFloat(offset) * 1.6), control2: CGPoint(x: 640, y: 512 - CGFloat(offset) * 1.4))
        ctx.addPath(path)
        ctx.setStrokeColor(rgb(index % 2 == 0 ? 0xC77DFF : 0x5EA2FF, 0.35))
        ctx.setLineWidth(14)
        ctx.strokePath()
    }
    ctx.restoreGState()

    // Kalkan: beyaz dolgu, hafif gölge.
    let shield = shieldPath(center: CGPoint(x: 512, y: 500), width: 440, height: 520)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.35))
    ctx.addPath(shield)
    ctx.setFillColor(rgb(0xFFFFFF))
    ctx.fillPath()
    ctx.restoreGState()

    // Kalkanın içinde bölünmüş çubuklar: üstte mor (gönderilen), altta mavi (alınan).
    ctx.saveGState()
    ctx.addPath(shield)
    ctx.clip()
    let heights: [CGFloat] = [70, 120, 90, 160, 110, 140, 80]
    let barWidth: CGFloat = 36
    let totalWidth = CGFloat(heights.count) * barWidth + CGFloat(heights.count - 1) * 16
    var x = 512 - totalWidth / 2
    for height in heights {
        ctx.setFillColor(rgb(0x9B4DE0))
        ctx.addPath(roundedRect(CGRect(x: x, y: 512, width: barWidth, height: height), 10))
        ctx.fillPath()
        ctx.setFillColor(rgb(0x3D7BFF))
        ctx.addPath(roundedRect(CGRect(x: x, y: 512 - height * 0.75, width: barWidth, height: height * 0.75), 10))
        ctx.fillPath()
        x += barWidth + 16
    }
    ctx.setStrokeColor(rgb(0x1B1A3A, 0.25))
    ctx.setLineWidth(4)
    ctx.move(to: CGPoint(x: 300, y: 512))
    ctx.addLine(to: CGPoint(x: 724, y: 512))
    ctx.strokePath()
    ctx.restoreGState()

    // Kalkan kenarı.
    ctx.addPath(shield)
    ctx.setStrokeColor(rgb(0xFFFFFF, 0.9))
    ctx.setLineWidth(10)
    ctx.strokePath()
}

func png(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    let ctx = context.cgContext
    ctx.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    drawIcon(in: ctx)
    context.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let fileManager = FileManager.default
let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Paravan-\(UUID().uuidString).iconset", isDirectory: true)
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: iconset) }

let variants: [(Int, String)] = [
    (16, "16x16"), (32, "16x16@2x"), (32, "32x32"), (64, "32x32@2x"),
    (128, "128x128"), (256, "128x128@2x"), (256, "256x256"), (512, "256x256@2x"),
    (512, "512x512"), (1024, "512x512@2x"),
]
for (size, name) in variants {
    try png(size: size).write(to: iconset.appendingPathComponent("icon_\(name).png"))
}
let outURL = URL(fileURLWithPath: outputPath)
try fileManager.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", outputPath]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else {
    FileHandle.standardError.write("iconutil başarısız oldu\n".data(using: .utf8)!)
    exit(1)
}
if let previewPath { try png(size: 512).write(to: URL(fileURLWithPath: previewPath)) }
print("Simge oluşturuldu: \(outputPath)")
