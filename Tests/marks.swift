import Foundation
import PDFKit
import AppKit
import CoreGraphics
import ImageIO

/// 做一份一页的 PDF，按需加一道黄色高亮 / 一个链接，走真的 `MaterialReader.read`，
/// 看拆出来的图上那道高亮在不在、这一页记成了标没标。
///
/// 走真的拆页代码，不另写一套模拟的 —— 要验的正是「拆页那一步会不会把批注丢掉」。
func markedPDFProbe(highlight: Bool, link: Bool = false) -> (marks: [Bool?], yellow: Bool, framed: Bool) {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("Recall-标记-\(UUID().uuidString.prefix(6))")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let blank = folder.appendingPathComponent("白纸.pdf")
    let file = folder.appendingPathComponent("标过.pdf")

    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let context = CGContext(blank as CFURL, mediaBox: &box, nil) else { return ([], false, false) }
    context.beginPDFPage(nil)
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(box)
    context.endPDFPage()
    context.closePDF()

    let spot = CGRect(x: 100, y: 400, width: 300, height: 30)
    guard let document = PDFDocument(url: blank), let page = document.page(at: 0) else { return ([], false, false) }
    if highlight {
        let mark = PDFAnnotation(bounds: spot, forType: .highlight, withProperties: nil)
        mark.color = NSColor(red: 1, green: 0.85, blue: 0, alpha: 0.5)
        page.addAnnotation(mark)
    }
    if link {
        let jump = PDFAnnotation(bounds: spot, forType: .link, withProperties: nil)
        jump.url = URL(string: "https://example.com")
        page.addAnnotation(jump)
    }
    document.write(to: file)

    guard let read = try? MaterialReader.read(from: file), let image = read.images.first,
          let source = CGImageSourceCreateWithURL(image as CFURL, nil),
          let picture = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return ([], false, false) }

    // 在高亮正中间取一个点的颜色。图是从上往下数的，PDF 是从下往上数的。
    let scale = CGFloat(picture.height) / box.height
    let x = Int(spot.midX * scale)
    let y = Int((box.height - spot.midY) * scale)
    var pixel = [UInt8](repeating: 0, count: 4)
    guard let probe = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return (read.marks, false, false) }
    probe.draw(picture, in: CGRect(x: -x, y: -(picture.height - 1 - y),
                                   width: picture.width, height: picture.height))
    // 黄 = 红绿都高、蓝明显低。白纸三个都高。
    let yellow = Int(pixel[0]) > 180 && Int(pixel[1]) > 150 && Int(pixel[2]) < Int(pixel[0]) - 60
    return (read.marks, yellow, read.framed.first.map { $0 != nil } ?? false)
}


/// 仿 GoodNotes 那种导出：标记不留成批注，跟页面一起写进 PDF。
/// 手搓几种页面，看 `hasInkOver` 认不认得出「照片上面叠了一笔」。
enum InkShape {
    /// 一张横着的书页照片（占整页 57%，跟用户那份一样），上面什么都没画。
    case scan
    /// 照片上面标了一道荧光笔。
    case scanWithInk
    /// 先铺白底再贴照片 —— 扫描件常这么干，白底不能算标记。
    case whiteThenScan
    /// 原生的电子文档：满页线条色块，没有照片。分不出哪笔是人画的，一律不算。
    case digital
    /// 照片 + 荧光笔被打包成一整块再贴上页面。只看最外层会漏掉。
    case wrappedWithInk
    case wrapped
    /// 系统「标记」涂过的电子文档（iPhone / iPad「文件」里拿荧光笔涂的）：没有照片，
    /// 字在前，荧光笔一道描在最后 —— 半透明 + 正片叠底 + 粗。
    case digitalMarkup
    /// 电子文档自己的粗线（表格线、分隔条）：不透明，不算。
    case digitalThickLine
    /// 电子文档自己的半透明底色块（代码块、引用框那种）：是填色不是描边，不算。
    case digitalTintedBlock
    /// 半透明的粗描边，但没有正片叠底：不是荧光笔的样子，不算。
    case digitalTranslucentStroke
}

func inkProbe(_ shape: InkShape) -> Bool {
    let file = FileManager.default.temporaryDirectory
        .appendingPathComponent("Recall-标记-\(UUID().uuidString.prefix(6)).pdf")
    defer { try? FileManager.default.removeItem(at: file) }
    var box = CGRect(x: 0, y: 0, width: 612, height: 792)
    guard let context = CGContext(file as CFURL, mediaBox: &box, nil),
          let photo = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
    photo.setFillColor(gray: 0.9, alpha: 1)
    photo.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
    guard let picture = photo.makeImage() else { return false }
    let spread = CGRect(x: 0, y: 173, width: 612, height: 445)

    func ink() {
        context.setStrokeColor(red: 1, green: 0.85, blue: 0.1, alpha: 0.45)
        context.setLineWidth(12)
        context.move(to: CGPoint(x: 330, y: 560))
        context.addLine(to: CGPoint(x: 520, y: 560))
        context.strokePath()
    }

    context.beginPDFPage(nil)
    switch shape {
    case .scan:
        context.draw(picture, in: spread)
    case .scanWithInk:
        context.draw(picture, in: spread)
        ink()
    case .whiteThenScan:
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(box)
        context.draw(picture, in: spread)
    case .digital:
        context.setFillColor(red: 0.2, green: 0.6, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 40, y: 700, width: 200, height: 40))
        context.setStrokeColor(gray: 0, alpha: 1)
        context.stroke(CGRect(x: 40, y: 100, width: 500, height: 500))
    case .digitalMarkup, .digitalThickLine, .digitalTintedBlock, .digitalTranslucentStroke:
        context.setFillColor(gray: 0, alpha: 1)
        for row in 0..<20 { context.fill(CGRect(x: 72, y: 700 - CGFloat(row) * 24, width: 460, height: 10)) }
        context.saveGState()
        switch shape {
        case .digitalMarkup, .digitalTranslucentStroke:
            if shape == .digitalMarkup { context.setBlendMode(.multiply) }
            context.setAlpha(0.5)
            context.setStrokeColor(red: 1, green: 1, blue: 0, alpha: 1)
            context.setLineWidth(13)
            context.move(to: CGPoint(x: 330, y: 560))
            context.addLine(to: CGPoint(x: 520, y: 560))
            context.strokePath()
        case .digitalThickLine:
            context.setStrokeColor(gray: 0.3, alpha: 1)
            context.setLineWidth(6)
            context.move(to: CGPoint(x: 72, y: 300))
            context.addLine(to: CGPoint(x: 540, y: 300))
            context.strokePath()
        default:
            context.setBlendMode(.multiply)
            context.setAlpha(0.5)
            context.setFillColor(red: 0.9, green: 0.9, blue: 0.5, alpha: 1)
            context.fill(CGRect(x: 72, y: 200, width: 460, height: 80))
        }
        context.restoreGState()
    case .wrappedWithInk, .wrapped:
        // 透明图层在 PDF 里写出来就是「打包成一整块再贴上去」
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.draw(picture, in: spread)
        if shape == .wrappedWithInk { ink() }
        context.endTransparencyLayer()
    }
    context.endPDFPage()
    context.closePDF()

    guard let document = CGPDFDocument(file as CFURL), let page = document.page(at: 1) else { return false }
    return MaterialReader.hasInkOver(page)
}
