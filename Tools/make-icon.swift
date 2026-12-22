import AppKit
// swift Tools/make-icon.swift <out.iconset>   Draws the app icon: a tape reel mark kept in an archive box.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try! FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
func rgb(_ v: UInt32) -> CGColor { CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath { CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil) }
func draw(_ px: Int) -> Data {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func gradient(_ path: CGPath, _ top: UInt32, _ bottom: UInt32) {
        c.saveGState(); c.addPath(path); c.clip()
        let b = path.boundingBox, g = CGGradient(colorsSpace: nil, colors: [rgb(top), rgb(bottom)] as CFArray, locations: nil)!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: b.maxY), end: CGPoint(x: 0, y: b.minY), options: []); c.restoreGState()
    }
    func shadow(_ blur: CGFloat, _ alpha: CGFloat) { c.setShadow(offset: CGSize(width: 0, height: -blur / 2 * CGFloat(px) / 1024), blur: blur * CGFloat(px) / 1024, color: CGColor(gray: 0, alpha: alpha)) }
    let tile = box(100, 100, 824, 824, 185)
    c.saveGState(); shadow(24, 0.3); c.addPath(tile); c.setFillColor(rgb(0x1D5A54)); c.fillPath(); c.restoreGState()
    gradient(tile, 0x3E9C8F, 0x12403C)
    // The voicemail sign, rising out of the box: two reels on a line
    c.saveGState(); shadow(18, 0.25); c.setStrokeColor(rgb(0xF4F6FA)); c.setLineWidth(46); c.setLineCap(.round)
    c.addEllipse(in: CGRect(x: 262, y: 566, width: 200, height: 200)); c.addEllipse(in: CGRect(x: 562, y: 566, width: 200, height: 200))
    c.move(to: CGPoint(x: 362, y: 566)); c.addLine(to: CGPoint(x: 662, y: 566)); c.strokePath(); c.restoreGState()
    // Box
    c.saveGState(); shadow(30, 0.35); c.addPath(box(230, 220, 564, 300, 44)); c.setFillColor(rgb(0xE9B872)); c.fillPath(); c.restoreGState()
    gradient(box(230, 220, 564, 300, 44), 0xF3C988, 0xD79A4B)
    gradient(box(206, 440, 612, 104, 34), 0xFBDDA8, 0xEDB767)
    c.addPath(box(424, 350, 176, 44, 22)); c.setFillColor(rgb(0x8A5A1F)); c.fillPath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}
for s in [16, 32, 128, 256, 512] { for k in [1, 2] { try! draw(s * k).write(to: out.appendingPathComponent("icon_\(s)x\(s)\(k == 2 ? "@2x" : "").png")) } }
