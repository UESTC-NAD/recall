import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

/// 练里原题配的图。
///
/// 用户 2026-10-16 提的：「如图所示」那种题离开图不成立，Claude 原来只能整道不收。
/// **只给练的原题配图**（用户拍的板）：刷的题是按要点拼的，带图会不会把答案泄出去得另想。
///
/// 图存成数据目录里 `图/` 下的普通文件，题身上只记文件名（`Item.figure`）：
/// - 不塞进 `knowledge.json`：一张图几十 KB，题库会从几百 KB 涨到几十 MB，每次存都整份重写。
/// - 跟着数据目录走：搬到 iCloud 云盘时图一起过去。
///
/// **图从不删**：复制知识点时两道题共用一张，删一个会把另一个的图带走；
/// 待审里丢掉的也不删 —— 一张几十 KB，留着比删错便宜。
enum Figures {

    static func folder(in directory: URL) -> URL {
        directory.appendingPathComponent("图", isDirectory: true)
    }

    static func url(_ name: String, in directory: URL = DataLocation.current) -> URL {
        folder(in: directory).appendingPathComponent(name)
    }

    /// 存一张图，返回文件名。名字是新造的，绝不覆盖别人。
    static func save(_ image: CGImage, in directory: URL) throws -> String {
        let folder = folder(in: directory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString.prefix(12).lowercased() + ".png"
        let target = folder.appendingPathComponent(String(name))
        // PNG 不用 JPEG：图里多是细线和小字，JPEG 会在线条边上糊出一圈毛边。
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageEncoder.Failure(why: "图存不下来")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImageEncoder.Failure(why: "图存不下来") }
        return String(name)
    }

    /// 存一份现成的图片文件（待审里拖进来、粘贴进来的）。长边压到 1600，跟发给模型的一样够看。
    static func save(data: Data, in directory: URL) throws -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: ImageEncoder.maxSide,
              ] as CFDictionary) else {
            throw ImageEncoder.Failure(why: "这不是一张能打开的图")
        }
        return try save(image, in: directory)
    }

    /// 从书页上剪一块。`box` 是 [左, 上, 右, 下]，按整页宽高的比例（0～1）。
    ///
    /// **四周多留一圈边**（`margin`，按页面比例）：Claude 看图估的位置不会分毫不差，
    /// 宁可多带一点旁边的字，也别把图切掉一角 —— 切掉的那一角可能正是题要问的那条线。
    static func crop(page: URL, box: [Double], margin: Double = 0.02) -> CGImage? {
        guard box.count == 4,
              let source = CGImageSourceCreateWithURL(page as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // 有人会写成像素而不是比例 —— 大于 1 的一律当它写错了，不猜。
        guard box.allSatisfy({ (0...1).contains($0) }), box[2] > box[0], box[3] > box[1] else { return nil }
        let width = Double(image.width), height = Double(image.height)
        let left = max(0, box[0] - margin) * width
        let top = max(0, box[1] - margin) * height
        let right = min(1, box[2] + margin) * width
        let bottom = min(1, box[3] + margin) * height
        // 小于页面的 2% 宽或高：多半是框错了，剪出来是一条缝，没法看。
        guard right - left > width * 0.02, bottom - top > height * 0.02 else { return nil }
        return image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top))
    }

    /// 把 Claude 画的 SVG 变成一张普通图片。书上的图印糊了、扫歪了时它自己重画一张。
    ///
    /// 在这儿就变成图片、不留 SVG：显示那头就只有一种东西要摆，iPhone 上也不用另找办法画 SVG。
    /// 只在 Mac 上有（连接器只在 Mac 上跑）。
    static func render(svg: String) -> CGImage? {
        #if canImport(AppKit)
        guard let data = svg.data(using: .utf8), let picture = NSImage(data: data),
              picture.size.width > 0, picture.size.height > 0 else { return nil }
        // 按长边 1200 像素画：SVG 本身没有分辨率，画小了线条发虚。
        let scale = 1200 / max(picture.size.width, picture.size.height)
        let width = Int(picture.size.width * scale), height = Int(picture.size.height * scale)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        // 底色铺白：SVG 多半是透明底，深色界面上黑线会看不见。
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        picture.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
        #else
        return nil
        #endif
    }

    /// 把 Claude 交来的 bundle 里每道原题的 `figure` 变成真的图片文件，原地换成文件名。
    ///
    /// 两种写法：
    /// - `{"page": 3, "box": [左, 上, 右, 下]}`：从那一页剪（`page` 不写就跟知识点的 `page`）
    /// - `{"svg": "<svg …>"}`：它自己画的
    ///
    /// **图没弄成的那道题整道拿掉、报出来**：「如图所示」的题没了图就是一道没法做的题，
    /// 进了练只会让人对着空气发呆。写成字符串的 `figure` 一律当没写 ——
    /// 那是它编的文件名，指不到任何东西 —— 只有 `图/` 里真有的那张才留着（改待审时写回原名）。
    static func attach(to root: inout [String: Any], pages: [URL], directory: URL) -> [String] {
        guard var atoms = root["atoms"] as? [[String: Any]] else { return [] }
        var notes: [String] = []
        for index in atoms.indices {
            guard var items = atoms[index]["items"] as? [[String: Any]] else { continue }
            let atomPage = AIReview.frameNumbers(atoms[index]["page"]).first
            let title = atoms[index]["title"] as? String ?? "?"
            items = items.compactMap { item in
                var item = item
                guard let spec = item["figure"] else { return item }
                item["figure"] = nil
                // 字符串只认一种：待审里已经有的那张图的文件名（改题时原样写回来 = 留着原来那张）。
                // 别的字符串是它编的，指不到任何东西。
                if let name = spec as? String {
                    let known = !name.contains("/") && FileManager.default.fileExists(atPath: url(name, in: directory).path)
                    if known { item["figure"] = name }
                    return item
                }
                guard let spec = spec as? [String: Any] else { return item }
                let label = item["number"].map { "第 \($0) 题" } ?? "有一道题"
                var image: CGImage?
                if let svg = spec["svg"] as? String {
                    image = render(svg: svg)
                } else {
                    let page = AIReview.frameNumbers(spec["page"]).first ?? atomPage ?? (pages.count == 1 ? 1 : 0)
                    let box = (spec["box"] as? [Any])?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
                    if pages.indices.contains(page - 1) { image = crop(page: pages[page - 1], box: box) }
                }
                guard let image, let name = try? save(image, in: directory) else {
                    notes.append("\(title)：\(label)的图没弄成（页码或位置不对，或者画的图打不开），这道题没收")
                    return nil
                }
                item["figure"] = name
                return item
            }
            atoms[index]["items"] = items
        }
        root["atoms"] = atoms
        return notes
    }
}
