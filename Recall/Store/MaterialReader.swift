import Foundation
import PDFKit
import CoreGraphics
import CoreText

/// 把一个文件读成能喂给模型的东西：字，外加（扫描件才有的）一页一张图。
///
/// **扫描件 PDF 不是读不出来，是得先拆成图。** 纸质教辅扫出来的就是这种：
/// 整页其实是一张照片，里面一个可复制的字都没有。
/// 让人「自己导成图片再选进来」是把 App 该干的活推给人 —— 所以这儿自己拆。
enum MaterialReader {

    struct Failure: LocalizedError {
        var why: String
        var errorDescription: String? { why }
    }

    /// 读出来的东西。
    struct Read {
        var text: String = ""
        /// 能发给「看图的模型」的图。图片文件本身算一张，扫描件 PDF 拆成一页一张。
        /// **有字的 PDF 和纯文本没有图** —— 它们的字本来就是准的，再发图纯属烧钱。
        var images: [URL] = []
        /// 需要当场告诉人的一句话（比如「页数太多只认了前 50 页」）。
        var note: String = ""
        /// 字是从 PDF **自带的文字层**里取的，没经过本机识别。
        /// 界面要据此给一个「改用本机认字」的退路 —— 自带的文字层经常是错的。
        var fromTextLayer = false
        /// 自带的文字层**明显是坏的**（不是「可能不准」，是当场验得出来的坏）。
        /// 界面据此**直接改成发图**，不再把那堆坏字摆出来让人误以为没事。
        var textLayerIsJunk = false
        /// 每张图上**有没有他标的线**，跟 `images` 一一对应。
        /// `true` / `false` 是从 PDF 的批注里数出来的，是准的；
        /// `nil` = 不知道（拍的照片 —— 纸上的记号笔只有模型看得见）。
        ///
        /// 「刷只收标过的」就靠这个：这一页标没标，**软件自己数**，
        /// 不交给模型去猜 —— 它猜「这一页没标记」猜错了，你标的那几处就一声不响地没了。
        var marks: [Bool?] = []
        /// 每张图的「带框版」：软件把他的每一处标记框出来、编好号。没标记的页是 nil。
        /// 只在「按标记收」时发它 —— 模型自己挑、本机认字，用的都是不带框的那张。
        var framed: [URL?] = []
        /// 每张图上框了哪几处，编号就是下标 + 1。发给模型时要说「第几处是手写」。
        var regions: [[MarkRegion]] = []
        /// 每张图是原文件的第几页（从 1 数），跟 `images` 一一对应。指定了 `pages` 时不一定从 1 开始。
        var pageNumbers: [Int] = []
    }

    /// 一次最多拆多少页。翻一本两百页的书要认好几分钟，
    /// 到那份上该分次导，不是干等着。
    static let maxPages = 50
    /// 拆出来的页面长边多少像素。2200 大约相当于 200 DPI 扫的 A4 ——
    /// 认字要看得清笔画，太小了「未」和「末」就分不出来。
    static let pageLongSide: CGFloat = 2200

    /// 能读的类型。选文件的时候拿它当过滤条件。
    static let extensions = ["pdf", "txt", "md", "markdown", "html", "htm", "json", "csv", "rtf"]
        + TextRecognizer.extensions

    /// 自带的文字层是不是**明显坏了**。
    ///
    /// 信号很硬：扫描 App（夸克、WPS 那类）把自己认的结果塞回 PDF 时，
    /// 经常用**康熙部首**和**兼容汉字**去顶替长得像的正字 ——
    /// 「口」写成「⼝」、「目」写成「⽬」、「心」写成「⼼」。
    /// 这几个区段的字**只在字典里当部首用**，正经文档一辈子不会出现一个。
    /// 实测用户那份《660 选择题》的扫描 PDF，一页里有二十多个。
    ///
    /// 光靠「有没有文字层」分不出好坏（导出的 PDF 也有文字层，而且是准的），
    /// 这一条才分得出来。分不出来的代价是实打实的：那堆坏字会被原样摆进输入框，
    /// 看着像模像样，人不会逐字回去跟书对 —— 然后模型拿着乱码**把题编出来**。
    ///
    /// 门槛设 3 个：偶然撞上一个不算，成片出现才算。
    static func looksBroken(_ text: String) -> Bool {
        var count = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2E80...0x2EFF,   // CJK 部首补充
                 0x2F00...0x2FDF,   // 康熙部首
                 0xF900...0xFAFF:   // CJK 兼容汉字
                count += 1
                if count >= 3 { return true }
            default: break
            }
        }
        return false
    }

    /// 只要字的时候用这个。
    static func text(from url: URL) throws -> String { try read(from: url).text }

    /// - Parameter pages: 只拆这几页（从 1 数）。**给了就不受 `maxPages` 管** —— Claude 那边一次只要几页，
    ///   原来是整份先拆前 50 页再挑，第 51 页以后它永远看不到：2026-10-20 一份 64 页的 PDF，
    ///   它要第 60 页被悄悄退回第 1～6 页，还以为这份书只有 50 页。不给 = 软件里抽题那条路，照旧拆前 50 页。
    static func read(from url: URL, pages wanted: [Int]? = nil) throws -> Read {
        // 图片交给系统自带的文字识别 —— 本地认，不花钱、不上传。
        if TextRecognizer.isImage(url) {
            return Read(text: try TextRecognizer.text(from: url), images: [url], marks: [nil],
                        framed: [nil], regions: [[]])
        }

        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        switch url.pathExtension.lowercased() {
        case "pdf":
            guard let document = PDFDocument(url: url) else {
                throw Failure(why: "这个 PDF 打不开：\(url.lastPathComponent)")
            }
            var text = ""
            for index in 0..<document.pageCount {
                text += document.page(at: index)?.string ?? ""
                text += "\n"
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

            // **不管有没有字层，一律拆页。**
            // 「有文字层」不等于「文字层是对的」：扫描 App 塞进去的 OCR 层经常错得离谱
            // （「高等数学」变成「葛每歆学」），PDF 字体编码坏掉时更是整页乱码。
            // 拆图不花钱，但它是这两种情况唯一的出路 —— 不拆就连选都没得选。
            let pages: [URL]
            let marks: [Bool?]
            let framed: [URL?]
            let regions: [[MarkRegion]]
            let numbers: [Int]
            do {
                let drawn = try rasterize(url, pages: wanted)
                numbers = drawn.map(\.number)
                pages = drawn.map(\.url)
                marks = drawn.map(\.marked)
                framed = drawn.map(\.framed)
                regions = drawn.map(\.regions)
            } catch {
                if !trimmed.isEmpty { return Read(text: trimmed, fromTextLayer: true) }
                throw error
            }

            if !trimmed.isEmpty {
                let junk = looksBroken(trimmed)
                return Read(text: trimmed, images: pages,
                            note: junk
                                ? "这个 PDF 自带的文字层是坏的（认出来的是「⼝」「⽬」这类"
                                    + "只在字典里当部首用的字，正常文档不会有）。已经替你改成直接发图。"
                                : "这个 PDF 自带文字层，上面的字是从里面取的。"
                                    + "要是看着不对（乱码、缺字、公式散架），按「改用本机认字」重来。",
                            fromTextLayer: true, textLayerIsJunk: junk, marks: marks,
                            framed: framed, regions: regions, pageNumbers: numbers)
            }

            // 没字层 = 纯扫描件。本机认字。
            var pieces: [String] = []
            for page in pages {
                if let piece = try? TextRecognizer.text(from: page), !piece.isEmpty {
                    pieces.append(piece)
                }
            }
            var note = "这是扫描件，拆成了 \(pages.count) 页图。"
            if wanted == nil, document.pageCount > maxPages {
                note += "（一共 \(document.pageCount) 页，这次只认了前 \(maxPages) 页）"
            }
            if pieces.isEmpty {
                // **认不出字也把图留着。** 页面图已经拆好了，
                // 勾上「直接把图发给模型」这份材料还救得回来 —— 这时候抛错等于把它扔了。
                note += "一个字都没认出来，多半扫得太糊。勾上「直接把图发给模型」还能救。"
            }
            return Read(text: pieces.joined(separator: "\n\n"), images: pages, note: note, marks: marks,
                        framed: framed, regions: regions, pageNumbers: numbers)
        case "html", "htm":
            return Read(text: stripTags(try string(url)))
        default:
            return Read(text: try string(url))
        }
    }

    // MARK: - 扫描件拆页

    /// 一页画成一张 JPEG，落在临时目录里。
    ///
    /// 拆出来的图有两个去处：本机认字（不花钱），
    /// 以及勾了「直接发图」时发给能看图的模型 —— 数学卷子那种满是公式的，
    /// 本机认字只认字不认结构，一个分式会被拍扁成一行，那就得走后者。
    ///
    /// **标记要一起画进去。** 在 iPad 上标的高亮是**单独一层批注**，盖在书页上面，
    /// 不是书页本身 —— 图片型 PDF 也一样。`drawPDFPage` 只画书页，
    /// 原来拆出来的图上一道标记都没有：拿一份加了两道黄线的高数 PDF 实测过，
    /// 拆完干干净净。模型根本不知道他标过什么。
    private static func rasterize(_ url: URL, pages wanted: [Int]? = nil) throws
        -> [(number: Int, url: URL, marked: Bool, framed: URL?, regions: [MarkRegion])] {
        guard let document = CGPDFDocument(url as CFURL) else {
            throw Failure(why: "这个 PDF 拆不开：\(url.lastPathComponent)")
        }
        let numbers = wanted.map { $0.filter { (1...max(document.numberOfPages, 1)).contains($0) } }
            ?? Array(1...max(min(document.numberOfPages, maxPages), 1))
        guard document.numberOfPages > 0, !numbers.isEmpty else { throw Failure(why: "这个 PDF 一页都没有") }

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Recall-页面-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // 批注只有 PDFKit 那一套读得到。打不开也不拦着 —— 书页照拆，只是看不见标记。
        let annotated = PDFDocument(url: url)
        var made: [(number: Int, url: URL, marked: Bool, framed: URL?, regions: [MarkRegion])] = []
        for number in numbers {
            guard let page = document.page(at: number) else { continue }
            let box = page.getBoxRect(.cropBox)
            // 页面自己带着旋转角度（手机扫的经常是躺着的）。转了 90 度的，宽高要换过来。
            let turned = page.rotationAngle % 180 != 0
            let size = turned ? CGSize(width: box.height, height: box.width) : box.size
            guard size.width > 1, size.height > 1 else { continue }

            let scale = min(pageLongSide / max(size.width, size.height), 4)
            let width = Int((size.width * scale).rounded())
            let height = Int((size.height * scale).rounded())
            guard width > 0, height > 0,
                  let context = CGContext(data: nil, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { continue }

            // **底色必须铺白。** PDF 页面本身是透明的，不铺的话认字那一步
            // 看到的是黑底，一个字都认不出来。
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.concatenate(page.getDrawingTransform(.cropBox,
                                                        rect: CGRect(origin: .zero, size: size),
                                                        rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            // 批注跟书页是同一套坐标，接着画就落在原位。
            let marks = annotated?.page(at: number - 1).map(Self.marks(on:)) ?? []
            for mark in marks { mark.draw(with: .cropBox, in: context) }
            // 标记有两种存法，两种都得认：单独一层批注（上面那几行），
            // 或者 GoodNotes 那样**跟页面一起导出**（下面这句）。
            let ink = inkOver(page)
            let marked = !marks.isEmpty || ink.inked

            guard let image = context.makeImage() else { continue }
            // 名字里的页码补零：发图那边按文件名排序，「页-10」不能排到「页-2」前面。
            let file = folder.appendingPathComponent(String(format: "页-%03d.jpg", number))
            try ImageEncoder.write(image, to: file)

            // **再存一张带框的**：把每一处标记框出来、编上号。模型最大的毛病是看不准标在哪儿 ——
            // 这件事代码知道得一清二楚（每一笔的位置都在文件里），别让它在整页上找。
            var regions = Self.regions(from: ink.strokes, pageWidth: size.width)
            regions += marks.map { annotation in
                let written = ["FreeText", "Text"].contains(annotation.type ?? "")
                return MarkRegion(box: annotation.bounds, kind: written ? .handwriting : .highlight)
            }
            var framed: URL?
            if !regions.isEmpty {
                drawFrames(regions, in: context)
                if let boxed = context.makeImage() {
                    let copy = folder.appendingPathComponent(String(format: "页-%03d-框.jpg", number))
                    try ImageEncoder.write(boxed, to: copy)
                    framed = copy
                }
            }
            made.append((number, file, marked, framed, regions))
        }
        guard !made.isEmpty else { throw Failure(why: "这个 PDF 一页都画不出来：\(url.lastPathComponent)") }
        return made
    }

    /// 在页面上把每一处标记框出来、左上角写上编号。页面坐标，接着书页那套变换画。
    ///
    /// 手写的框是虚线 —— 发给模型时还会用字说「第几处是手写」，
    /// 虚线是给看图的人（和模型）多一道区分。
    static func drawFrames(_ regions: [MarkRegion], in context: CGContext) {
        let red = CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1)
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, 10, nil)
        context.saveGState()
        context.setStrokeColor(red)
        context.setLineWidth(1.2)
        for (index, region) in regions.enumerated() {
            context.setLineDash(phase: 0, lengths: region.kind == .handwriting ? [4, 2.5] : [])
            for part in region.parts { context.stroke(part.insetBy(dx: -2.5, dy: -2.5)) }
            // 编号只写一次，写在最上面那块上。
            let box = (region.parts.max { $0.maxY < $1.maxY } ?? region.box).insetBy(dx: -2.5, dy: -2.5)
            let label = NSAttributedString(string: "\(index + 1)", attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): red,
            ])
            let line = CTLineCreateWithAttributedString(label)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            // 编号贴在框的左上角外面，底下铺一块白，免得跟书上的字混在一起。
            let origin = CGPoint(x: box.minX, y: box.maxY + 1.5)
            context.setFillColor(CGColor(gray: 1, alpha: 0.85))
            context.fill(CGRect(x: origin.x - 1, y: origin.y - 1,
                                width: bounds.width + 2, height: bounds.height + 2))
            context.textPosition = origin
            CTLineDraw(line, context)
        }
        context.restoreGState()
    }

    /// 这一页上他留下的记号：高亮、下划线、手画的圈和线、贴的便签。
    ///
    /// **不去分辨是哪一种。** 各家 App 存的方式不一样 —— 有的一道高亮存一条，
    /// 有的把整页的手写合成一条 —— 所以只问「这一页有没有」，不数「有几处」，
    /// 数出来的数也不可信。看清标的是哪几个字，是模型看图的活。
    ///
    /// 不算的只有三种：链接（PDF 自带的目录跳转）、表单控件、批注的弹出框 ——
    /// 那些不是人标的。
    static func marks(on page: PDFPage) -> [PDFAnnotation] {
        page.annotations.filter { annotation in
            guard annotation.shouldDisplay else { return false }
            switch annotation.type ?? "" {
            case "Link", "Widget", "Popup": return false
            default: return true
            }
        }
    }

    /// 这一页的书页照片**上面**，还画没画别的东西。
    ///
    /// 这是 GoodNotes 那种导出方式：标记不留成单独一层批注，而是跟页面一起写进 PDF。
    /// 看着是合成一张了，**文件里其实还是两样东西** —— 一张整页的照片，
    /// 外加叠在它上面的一笔一笔。用户那份图片型高数 PDF，每一页里面只有：
    /// 一张整页照片 + 一层看不见的字（扫描 App 塞的认字结果），**别的一笔都没画**。
    /// 所以「照片画完之后还有没有东西被画上去」就是一个不用模型的硬判据。
    ///
    /// 只认这一种形状：
    /// - **先得有一张铺满大半页的照片**（或者包着它的一个整页块）。没有的话这一页是
    ///   原生的电子文档，满页都是线条和字，分不出哪笔是人画的 —— 那种只能靠批注那条路，
    ///   **唯一的例外是系统「标记」的荧光笔**（半透明 + 正片叠底 + 粗描边，见 `painted`）
    /// - 照片**之前**画的不算：扫描件常先铺一层白底再贴照片
    /// - 字不算：那层看不见的认字结果全是字
    /// - 照片之后的描边、填色、渐变、再贴一张图，都算
    ///
    /// **整页块要钻进去看**：有的导出会把「照片 + 笔迹」整个包成一块再贴上页面，
    /// 只看最外层的话就只看见「贴了一块」，里面画了什么看不见。
    static func hasInkOver(_ page: CGPDFPage) -> Bool { inkOver(page).inked }

    /// 同一趟扫描，把「照片上面画了什么」一笔一笔交出来。
    static func inkOver(_ page: CGPDFPage) -> (inked: Bool, strokes: [InkStroke]) {
        let box = page.getBoxRect(.cropBox)
        let area = abs(box.width * box.height)
        guard area > 1 else { return (false, []) }
        let stream = CGPDFContentStreamCreateWithPage(page)
        let state = InkScan(pageArea: area)
        state.run(stream)
        return (state.inked, state.strokes)
    }

    /// 把一笔一笔合成「一处一处」的标记，按从上到下、从左到右排好。
    ///
    /// **荧光笔跨行是一行一笔**，得合回去：上下挨着、左右有重叠的算同一处；
    /// 还有一种「这一行划到行尾、下一行从行首接着划」的，左右不重叠也得接上 ——
    /// 书上一句话常常这么断行（「……偶 / 函数的图形关于 y 轴对称」）。
    /// **手写是一堆小笔画**，挨得近的都算同一段批注。荧光笔和手写各合各的，
    /// 不然页边一段批注会把旁边那行荧光笔吞进去，两种东西就分不开了。
    ///
    /// 钢笔画的只有一两笔、又扁又长的，是**用笔划的线**（下划线），不是写的字。
    static func regions(from strokes: [InkStroke], pageWidth: CGFloat) -> [MarkRegion] {
        let highlights = strokes.filter(\.isHighlighter)
        let pen = strokes.filter { !$0.isHighlighter }

        func cluster(_ boxes: [CGRect], joined: (CGRect, CGRect) -> Bool) -> [[CGRect]] {
            var parent = Array(boxes.indices)
            func root(_ i: Int) -> Int { parent[i] == i ? i : root(parent[i]) }
            for i in boxes.indices {
                for j in boxes.indices where j > i && joined(boxes[i], boxes[j]) {
                    parent[root(j)] = root(i)
                }
            }
            return Dictionary(grouping: boxes.indices, by: root).values.map { $0.map { boxes[$0] } }
        }

        let lineGap: CGFloat = 12
        // 先把**同一行里**叠着的几笔合成一块（来回涂了两遍的那种）。
        // **不同行绝不合成一块**：两行的荧光笔长短不一，合成一个大方框就会把
        // 短的那行旁边没标的字一起圈进去（实测把「事实上，若 ∃M>0……」圈进了
        // 「其一」「其二」那一框）。框得贴着荧光笔，才不会替他多标。
        let blocks = cluster(highlights.map(\.box)) { a, b in
            let overlap = min(a.maxY, b.maxY) - max(a.minY, b.minY)
            let gap = max(a.minX, b.minX) - min(a.maxX, b.maxX)
            return overlap >= min(a.height, b.height) * 0.5 && gap <= 6
        }.map { group in group.dropFirst().reduce(group[0]) { $0.union($1) } }
        // 再把几块**编成同一处**（共用一个编号，但各框各的）：上下挨着、左右重叠的；
        // 或者「行尾接行首」—— 上面那块划到了右边，下面那块从左边开始，两行挨着。
        let marked = cluster(blocks) { a, b in
            if a.insetBy(dx: -4, dy: -4).intersects(b.insetBy(dx: -4, dy: -4)) { return true }
            let (upper, lower) = a.midY > b.midY ? (a, b) : (b, a)
            // 两行之间的空当跟着荧光笔的粗细放宽：笔越粗，行距多半越大。
            // GoodNotes 的荧光笔 8.8 宽，还是 12；系统「标记」那份 C Primer 笔宽 13、
            // 两行之间空出 13 多 —— 卡死 12 的话一句话被拆成两个编号（实测第 11 页拆了四处）。
            let gap = max(lineGap, min(a.height, b.height) * 1.3)
            return upper.minY - lower.maxY < gap && upper.minY > lower.minY
                && upper.maxX > pageWidth * 0.72 && lower.minX < pageWidth * 0.28
        }
        let written = cluster(pen.map(\.box)) { a, b in
            a.insetBy(dx: -10, dy: -10).intersects(b.insetBy(dx: -10, dy: -10))
        }

        var regions = marked.map { group in
            MarkRegion(parts: group.sorted { $0.maxY > $1.maxY }, kind: .highlight)
        }
        for group in written {
            let box = group.dropFirst().reduce(group[0]) { $0.union($1) }
            let underline = group.count <= 2 && box.width > box.height * 4
            regions.append(MarkRegion(box: box, kind: underline ? .highlight : .handwriting))
        }
        // 阅读顺序：PDF 的 y 朝上，所以上面的 y 大。同一行（差不到半行）的按左右排。
        return regions.sorted { a, b in
            abs(a.box.maxY - b.box.maxY) > 8 ? a.box.maxY > b.box.maxY : a.box.minX < b.box.minX
        }
    }

    private static func string(_ url: URL) throws -> String {
        if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        // 国内的老文件常是 GBK。
        let gbk = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: String.Encoding(rawValue: gbk)) {
            return text
        }
        throw Failure(why: "这个文件的编码认不出来，另存成 UTF-8 再试")
    }

    /// 粗暴地扒掉标签。够用就行 —— 模型要的是字，不是结构。
    ///
    /// script 和 style 整段扔掉，不然一堆 JS 代码会当成正文喂进去，
    /// 白花钱还干扰它。
    static func stripTags(_ html: String) -> String {
        var text = html
        for tag in ["script", "style"] {
            text = text.replacingOccurrences(
                of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>",
                with: " ", options: [.regularExpression, .caseInsensitive])
        }
        // 块级标签换成换行，保住段落感。
        text = text.replacingOccurrences(
            of: "</(p|div|li|tr|h[1-6]|section|article)>",
            with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<br[^>]*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        // 常见转义字符还原。
        for (from, to) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        return text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}


/// 照片上面的一笔。页面坐标（PDF 那套，原点在左下）。
struct InkStroke: Equatable {
    var box: CGRect
    /// 落到页面上的线宽。填色的笔画是 0。
    var width: CGFloat
    /// 半透明 —— 荧光笔的标志。
    var translucent: Bool

    /// 荧光笔（或者别的粗笔、半透明笔）。GoodNotes 导出里实测：荧光笔线宽 8.8、半透明，
    /// 钢笔线宽 0.7、不透明，一眼分得开。
    var isHighlighter: Bool { translucent || width >= 3 }
}

/// 一处标记：挨在一起的几笔合成的一处。发给模型之前，软件在图上把它框出来、编上号。
///
/// **一处可以有好几块**（`parts`），每块单独框、共用一个编号。一句话从行尾划到下一行行首时，
/// 两截要算一处，可要是框成一个大方框，就会把两截中间那些**没标的字**一起圈进去 ——
/// 实测第一版就把「例如 y=c, y=x²… 等为偶函数」圈进了「偶函数的图形关于 y 轴对称」那一框，
/// 而那句恰恰是模型最爱多收的。框得贴着荧光笔，才不会替他多标。
struct MarkRegion: Equatable {
    enum Kind: Equatable {
        /// 荧光笔、下划线、圈 —— 标的是书上的字。
        case highlight
        /// 他自己写的字。
        case handwriting
    }
    var parts: [CGRect]
    var kind: Kind

    init(parts: [CGRect], kind: Kind) {
        self.parts = parts
        self.kind = kind
    }

    init(box: CGRect, kind: Kind) {
        self.init(parts: [box], kind: kind)
    }

    /// 整处的外框。排顺序、判断挨不挨着用它。
    var box: CGRect { parts.dropFirst().reduce(parts[0]) { $0.union($1) } }
}

/// `hasInkOver` 的扫描状态。放在类里是因为 CoreGraphics 的回调只能带一个裸指针。
private final class InkScan {
    let pageArea: CGFloat
    /// 画图状态的栈：`q` 压一层、`Q` 弹一层。
    /// 变换要它是为了算「这张图贴上去有多大」—— 图本身是 1×1，大小全在变换里；
    /// 线宽和透明度要它是为了分出荧光笔和钢笔。
    private struct State {
        var ctm: CGAffineTransform
        var lineWidth: CGFloat = 1
        var strokeAlpha: CGFloat = 1
        var fillAlpha: CGFloat = 1
        /// 混合方式是不是「正片叠底」（`/BM /Multiply`）—— 荧光笔压在字上还看得清字，靠的就是它。
        var multiply = false
    }
    private var states: [State]
    private var state: State {
        get { states[states.count - 1] }
        set { states[states.count - 1] = newValue }
    }
    /// 正在描的路径，已经换算到页面坐标。
    private var path: [CGPoint] = []
    /// 书页照片贴上去了没有。之后画的才算标记。
    private var background = false
    private(set) var inked = false
    /// 照片之后的每一笔。
    private(set) var strokes: [InkStroke] = []
    /// 钻进去看整页块时最多钻几层。防着一个块套自己、套到天荒地老。
    private let depth: Int

    init(pageArea: CGFloat, ctm: CGAffineTransform = .identity, depth: Int = 0) {
        self.pageArea = pageArea
        self.states = [State(ctm: ctm)]
        self.depth = depth
    }

    func run(_ stream: CGPDFContentStreamRef) {
        guard let table = CGPDFOperatorTableCreate() else { return }
        func on(_ name: String, _ callback: CGPDFOperatorCallback) {
            CGPDFOperatorTableSetCallback(table, name, callback)
        }
        on("q") { _, info in let scan = InkScan.from(info); scan.states.append(scan.state) }
        on("Q") { _, info in
            let scan = InkScan.from(info)
            if scan.states.count > 1 { scan.states.removeLast() }
        }
        on("cm") { scanner, info in
            let n = InkScan.pop(scanner, 6)
            let scan = InkScan.from(info)
            let matrix = CGAffineTransform(a: n[0], b: n[1], c: n[2], d: n[3], tx: n[4], ty: n[5])
            scan.state.ctm = matrix.concatenating(scan.state.ctm)
        }
        on("w") { scanner, info in InkScan.from(info).state.lineWidth = InkScan.pop(scanner, 1)[0] }
        on("gs") { scanner, info in InkScan.from(info).graphicsState(scanner) }
        // 描路径：只记点，落色的时候才算一笔。
        on("m") { scanner, info in InkScan.from(info).add(InkScan.pop(scanner, 2)) }
        on("l") { scanner, info in InkScan.from(info).add(InkScan.pop(scanner, 2)) }
        on("c") { scanner, info in InkScan.from(info).add(InkScan.pop(scanner, 6)) }
        on("v") { scanner, info in InkScan.from(info).add(InkScan.pop(scanner, 4)) }
        on("y") { scanner, info in InkScan.from(info).add(InkScan.pop(scanner, 4)) }
        on("re") { scanner, info in
            let r = InkScan.pop(scanner, 4)
            InkScan.from(info).add([r[0], r[1], r[0] + r[2], r[1] + r[3]])
        }
        // 只描不落色（`n`，裁剪用）：路径作废，不算一笔。
        on("n") { _, info in InkScan.from(info).path = [] }
        // 真把颜料落到纸上的那几个。
        for stroke in ["S", "s"] {
            on(stroke) { _, info in InkScan.from(info).painted(stroke: true) }
        }
        for fill in ["f", "F", "f*"] {
            on(fill) { _, info in InkScan.from(info).painted(stroke: false) }
        }
        for both in ["B", "B*", "b", "b*"] {
            on(both) { _, info in InkScan.from(info).painted(stroke: true) }
        }
        for other in ["sh", "BI"] {
            on(other) { _, info in let scan = InkScan.from(info); if scan.background { scan.inked = true } }
        }
        on("Do") { scanner, info in InkScan.from(info).place(scanner) }

        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(self).toOpaque())
        CGPDFScannerScan(scanner)
    }

    private static func from(_ info: UnsafeMutableRawPointer?) -> InkScan {
        Unmanaged<InkScan>.fromOpaque(info!).takeUnretainedValue()
    }

    /// 从操作数栈上取 n 个数。栈顶是最后一个，所以倒着取。
    private static func pop(_ scanner: CGPDFScannerRef, _ count: Int) -> [CGFloat] {
        var numbers = [CGPDFReal](repeating: 0, count: count)
        for index in (0..<count).reversed() { _ = CGPDFScannerPopNumber(scanner, &numbers[index]) }
        return numbers
    }

    private func add(_ coordinates: [CGFloat]) {
        for index in stride(from: 0, to: coordinates.count - 1, by: 2) {
            path.append(CGPoint(x: coordinates[index], y: coordinates[index + 1]).applying(state.ctm))
        }
    }

    /// 透明度写在外挂的一张表里（`/GS0 gs`），得去资源里翻。
    private func graphicsState(_ scanner: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name,
              let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "ExtGState", name)
        else { return }
        var dict: CGPDFDictionaryRef?
        guard CGPDFObjectGetValue(object, .dictionary, &dict), let dict else { return }
        var value: CGPDFReal = 1
        if CGPDFDictionaryGetNumber(dict, "CA", &value) { state.strokeAlpha = value }
        if CGPDFDictionaryGetNumber(dict, "ca", &value) { state.fillAlpha = value }
        if CGPDFDictionaryGetNumber(dict, "LW", &value) { state.lineWidth = value }
        // 混合方式可以是一个名字，也可以是一串名字（取第一个认得的）。
        var blend: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dict, "BM", &blend), let blend {
            state.multiply = String(cString: blend) == "Multiply"
        } else {
            var list: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(dict, "BM", &list), let list, CGPDFArrayGetCount(list) > 0,
               CGPDFArrayGetName(list, 0, &blend), let blend {
                state.multiply = String(cString: blend) == "Multiply"
            }
        }
    }

    private func painted(stroke: Bool) {
        defer { path = [] }
        guard !path.isEmpty else { return }
        let scale = sqrt(abs(state.ctm.a * state.ctm.d - state.ctm.b * state.ctm.c))
        let width = stroke ? state.lineWidth * scale : 0
        // 没有书页照片垫底的页面，只认一种笔：**半透明、正片叠底、粗**的描边 ——
        // 系统自带的「标记」（iPhone / iPad 上在「文件」里拿荧光笔涂一份电子文档）导出来就是这样：
        // 字照常写在前面，荧光笔一道一道描在最后，透明度一半、混合方式正片叠底、线宽十几。
        // 用户 2026-10-16 那份《C Primer Plus》就是这么来的，原来整份判成「一处没标」。
        // 电子文档自己的线条（表格线、下划线、底色块）不透明、不叠底，或者是填色不是描边，
        // 三样凑齐的只有荧光笔。钢笔写的字不透明，跟文档自己的线分不开，这条路不认。
        let markup = stroke && state.multiply && state.strokeAlpha < 0.95 && width >= 3
        guard background || markup else { return }
        inked = true
        let xs = path.map(\.x), ys = path.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
            .insetBy(dx: -width / 2, dy: -width / 2)
        strokes.append(InkStroke(box: box, width: width,
                                 translucent: (stroke ? state.strokeAlpha : state.fillAlpha) < 0.95))
    }

    /// 贴一张图或者一整块。
    private func place(_ scanner: CGPDFScannerRef) {
        var name: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &name), let name,
              let object = CGPDFContentStreamGetResource(CGPDFScannerGetContentStream(scanner), "XObject", name)
        else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
              let dict = CGPDFStreamGetDictionary(stream) else { return }
        var subtype: UnsafePointer<CChar>?
        _ = CGPDFDictionaryGetName(dict, "Subtype", &subtype)
        let kind = subtype.map { String(cString: $0) } ?? ""
        let current = state.ctm

        // 照片之后又贴了一张图 / 一块：那是叠上去的东西。
        if background { inked = true; return }

        switch kind {
        case "Image":
            // 图本身是 1×1 的，贴上去多大全看变换。
            if covered(CGRect(x: 0, y: 0, width: 1, height: 1).applying(current)) { background = true }
        case "Form":
            var bbox: CGPDFArrayRef?
            var rect = CGRect.zero
            if CGPDFDictionaryGetArray(dict, "BBox", &bbox), let bbox, CGPDFArrayGetCount(bbox) == 4 {
                var v = [CGPDFReal](repeating: 0, count: 4)
                for index in 0..<4 { _ = CGPDFArrayGetNumber(bbox, index, &v[index]) }
                rect = CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
            }
            guard covered(rect.applying(current)) else { return }
            // 钻进去：块里面要是「照片 + 画在上面的」，这一页就是标过的。
            if depth < 4 {
                var resources: CGPDFDictionaryRef?
                _ = CGPDFDictionaryGetDictionary(dict, "Resources", &resources)
                let inner = CGPDFContentStreamCreateWithStream(
                    stream, resources ?? dict, CGPDFScannerGetContentStream(scanner))
                let nested = InkScan(pageArea: pageArea, ctm: current, depth: depth + 1)
                nested.run(inner)
                if nested.inked { inked = true }
                strokes += nested.strokes
            }
            background = true
        default:
            break
        }
    }

    /// 铺得够大才算书页照片。角落里一个小图标不算。
    ///
    /// **门槛是三成，不是一半**：用户那份资料是横着拍的对开书页、放在竖着的 PDF 页里，
    /// 上下全是白边，照片只占整页的 57%。按一半算差一点就认不出来 ——
    /// 而认不出来的代价是这一页判成「一处没标」、他标的东西整页被扔掉。
    /// 反过来误认的代价只是模型多看一眼、发现没标记。两边不对称，宁可放宽。
    private func covered(_ rect: CGRect) -> Bool {
        abs(rect.width * rect.height) >= pageArea * 0.3
    }
}
