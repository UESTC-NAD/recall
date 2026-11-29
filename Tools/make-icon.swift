// 画 App 图标（用户 2026-10-17 从三个候选里挑了 C：一叠卡片）。A、B 留着备查。
// swiftc -O Tools/make-icon.swift -o /tmp/icon && /tmp/icon C 输出.png 1024 ios（或 mac：带圆角方块和留白）
import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers

// 用法：icon <A|B|C> <输出.png> <像素> <ios|mac>
let args = CommandLine.arguments
let variant = args[1], out = args[2], px = Int(args[3])!, mac = args[4] == "mac"

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
let ink = rgb(0x0b0b13), violet = rgb(0x7c5cff), hot = rgb(0xff3d7f), cyan = rgb(0x3dcfff), gold = rgb(0xffc43d)

let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// 画布一律按 1024 画，再缩放；坐标翻成左上角为原点。
let k = CGFloat(px) / 1024
ctx.scaleBy(x: k, y: k)
ctx.translateBy(x: 0, y: 1024); ctx.scaleBy(x: 1, y: -1)

func grad(_ colors: [CGColor], _ locs: [CGFloat]? = nil) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locs)!
}

// Mac 的图标要自己带圆角方块和留白（系统不替你裁）；iPhone 的铺满，系统自己裁圆角。
var tile = CGRect(x: 0, y: 0, width: 1024, height: 1024)
if mac {
    tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 28, color: rgb(0x000000, 0.45))
    ctx.addPath(shape); ctx.setFillColor(ink); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(shape); ctx.clip()
}
// 之后的图案都画在 0...1024 的方块里，Mac 那边整体缩进 tile。
ctx.translateBy(x: tile.minX, y: tile.minY)
ctx.scaleBy(x: tile.width / 1024, y: tile.height / 1024)

// 底：深墨色，上方透一点紫光。
ctx.setFillColor(ink); ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
ctx.drawRadialGradient(grad([rgb(0x3a2a8a, 0.85), rgb(0x1a1240, 0.5), rgb(0x0b0b13, 0)], [0, 0.45, 1]),
                       startCenter: CGPoint(x: 380, y: 300), startRadius: 0,
                       endCenter: CGPoint(x: 380, y: 300), endRadius: 820, options: [])
ctx.drawRadialGradient(grad([rgb(0xff3d7f, 0.28), rgb(0xff3d7f, 0)]),
                       startCenter: CGPoint(x: 860, y: 900), startRadius: 0,
                       endCenter: CGPoint(x: 860, y: 900), endRadius: 520, options: [])

func glyphPath(_ s: String, size: CGFloat, font name: String) -> CGPath {
    let font = CTFontCreateWithName(name as CFString, size, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
    let path = CGMutablePath()
    for run in CTLineGetGlyphRuns(line) as! [CTRun] {
        let n = CTRunGetGlyphCount(run)
        var g = [CGGlyph](repeating: 0, count: n), p = [CGPoint](repeating: .zero, count: n)
        CTRunGetGlyphs(run, CFRange(location: 0, length: n), &g)
        CTRunGetPositions(run, CFRange(location: 0, length: n), &p)
        let rf = (CFDictionaryGetValue(CTRunGetAttributes(run), Unmanaged.passUnretained(kCTFontAttributeName).toOpaque())).map { unsafeBitCast($0, to: CTFont.self) } ?? font
        for i in 0..<n {
            if let gp = CTFontCreatePathForGlyph(rf, g[i], nil) {
                // 字形是 y 朝上的，翻过来
                var t = CGAffineTransform(translationX: p[i].x, y: 0).scaledBy(x: 1, y: -1)
                path.addPath(gp, transform: t)
                _ = t
            }
        }
    }
    return path
}

func centered(_ p: CGPath, at c: CGPoint) -> CGPath {
    let b = p.boundingBoxOfPath
    var t = CGAffineTransform(translationX: c.x - b.midX, y: c.y - b.midY)
    return p.copy(using: &t)!
}

func neonFill(_ path: CGPath, _ g: CGGradient, from a: CGPoint, to b: CGPoint, glow: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 90, color: glow)
    ctx.addPath(path); ctx.setFillColor(rgb(0x7c5cff)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    ctx.drawLinearGradient(g, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.restoreGState()
}

func sparkle(_ c: CGPoint, _ r: CGFloat, _ color: CGColor) {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: c.x, y: c.y - r))
    p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
    p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
    p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: r * 0.9, color: color)
    ctx.addPath(p); ctx.setFillColor(rgb(0xffffff)); ctx.fillPath()
    ctx.restoreGState()
}

switch variant {
case "A": // 一个大「记」字，紫到洋红的霓虹
    let p = centered(glyphPath("记", size: 700, font: "PingFangSC-Semibold"), at: CGPoint(x: 512, y: 530))
    neonFill(p, grad([cyan, violet, hot], [0, 0.5, 1]), from: CGPoint(x: 200, y: 200), to: CGPoint(x: 820, y: 860), glow: rgb(0x7c5cff, 0.9))
    sparkle(CGPoint(x: 800, y: 215), 70, gold)

case "B": // 复习曲线：每复习一次拉回顶上，忘得一次比一次慢，最后稳在高处
    let pts: [(CGFloat, CGFloat)] = [(150, 250)]
    _ = pts
    let path = CGMutablePath()
    let reviews: [CGFloat] = [170, 360, 560, 740]
    let drops: [CGFloat] = [420, 270, 150, 50]   // 每段落下去多少
    path.move(to: CGPoint(x: 170, y: 330))
    var dots: [CGPoint] = []
    for i in 0..<reviews.count {
        let x0 = reviews[i], x1 = i + 1 < reviews.count ? reviews[i + 1] : 860
        let top: CGFloat = 330, bottom = top + drops[i]
        // 遗忘：先快后慢地往下掉
        path.addCurve(to: CGPoint(x: x1, y: bottom), control1: CGPoint(x: x0 + (x1 - x0) * 0.12, y: bottom - 10),
                      control2: CGPoint(x: x0 + (x1 - x0) * 0.4, y: bottom), )
        if i + 1 < reviews.count {
            path.addLine(to: CGPoint(x: x1, y: top))   // 复习一次：拉回去
            dots.append(CGPoint(x: x1, y: top))
        }
    }
    let stroke = path.copy(strokingWithWidth: 46, lineCap: .round, lineJoin: .round, miterLimit: 10)
    // 底下一条淡淡的基线
    neonFill(stroke, grad([violet, cyan, gold, hot], [0, 0.4, 0.7, 1]), from: CGPoint(x: 170, y: 0), to: CGPoint(x: 860, y: 0), glow: rgb(0x7c5cff, 0.85))
    let colors = [cyan, gold, hot]
    for (i, d) in dots.enumerated() {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 40, color: colors[i])
        ctx.setFillColor(rgb(0xffffff)); ctx.fillEllipse(in: CGRect(x: d.x - 34, y: d.y - 34, width: 68, height: 68))
        ctx.restoreGState()
    }
    sparkle(CGPoint(x: 860, y: 250), 72, hot)

case "C": // 三张叠着的卡片，最前面一张写着「记」
    func card(_ angle: CGFloat, _ dx: CGFloat, _ fill: CGGradient, _ alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: 512 + dx, y: 540); ctx.rotate(by: angle * .pi / 180)
        let r = CGRect(x: -230, y: -300, width: 460, height: 600)
        let p = CGPath(roundedRect: r, cornerWidth: 70, cornerHeight: 70, transform: nil)
        ctx.setAlpha(alpha)
        ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: 20), blur: 50, color: rgb(0x000000, 0.6))
        ctx.addPath(p); ctx.setFillColor(ink); ctx.fillPath(); ctx.restoreGState()
        ctx.addPath(p); ctx.clip()
        ctx.drawLinearGradient(fill, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.maxX, y: r.maxY), options: [])
        ctx.restoreGState()
    }
    card(-16, -70, grad([rgb(0x3dcfff), rgb(0x2a6fd0)]), 0.85)
    card(9, 60, grad([rgb(0xff3d7f), rgb(0xa02a8a)]), 0.9)
    card(0, 0, grad([rgb(0x8f72ff), rgb(0x5a3ae0)]), 1)
    let p = centered(glyphPath("记", size: 400, font: "PingFangSC-Semibold"), at: CGPoint(x: 512, y: 540))
    ctx.saveGState(); ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 20, color: rgb(0x000000, 0.35))
    ctx.addPath(p); ctx.setFillColor(rgb(0xffffff)); ctx.fillPath(); ctx.restoreGState()
    sparkle(CGPoint(x: 815, y: 205), 62, gold)
default: break
}

let img = ctx.makeImage()!
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil); CGImageDestinationFinalize(dest)
