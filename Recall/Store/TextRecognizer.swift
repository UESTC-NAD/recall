import Foundation
import Vision
import CoreGraphics
import ImageIO

/// 把图片上的字认出来。**用系统自带的，不花钱、不联网、不上传。**
///
/// 纸质教辅拍照、课件截图走这条路：先在本地认成文字，
/// 认完的文字**先摆在你眼前**，你扫一眼改掉认错的字，再决定花不花钱去抽知识点。
/// 直接把图发给能看图的模型也能做，但那样贵、慢，而且错了你看不见。
enum TextRecognizer {

    struct Failure: LocalizedError {
        var why: String
        var errorDescription: String? { why }
    }

    static let extensions = ["jpg", "jpeg", "png", "heic", "heif", "tiff", "tif", "gif", "bmp", "webp"]

    static func isImage(_ url: URL) -> Bool {
        extensions.contains(url.pathExtension.lowercased())
    }

    /// 认一张图。按行从上到下、从左到右拼回去。
    static func text(from url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw Failure(why: "这张图打不开：\(url.lastPathComponent)") }
        do {
            return try text(from: image)
        } catch {
            throw Failure(why: "\(url.lastPathComponent)：一个字都没认出来。\n多半是拍糊了、太暗，或者这张图上本来就没有字。")
        }
    }

    /// 认一张已经在内存里的图。扫描件 PDF 拆出来的页面走这条，
    /// 省得为了认一页字先往硬盘上写一个文件再读回来。
    static func text(from image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        // accurate 比 fast 慢几倍，但认印刷体中文差别很大，这一步的成败全看它。
        request.recognitionLevel = .accurate
        // 中文要显式列出来，光给 en 的话中文会被认成一堆奇怪的字母。
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true

        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let pieces = (request.results ?? []).compactMap { observation -> Piece? in
            guard let best = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            // Vision 的坐标原点在左下角，y 越大越靠上 —— 取负数，变成从上往下。
            return Piece(y: -box.midY, x: box.minX, height: box.height, text: best.string)
        }
        guard !pieces.isEmpty else { throw Failure(why: "一个字都没认出来") }
        return rows(pieces).joined(separator: "\n")
    }

    /// 不设成 private 是为了能测 —— 下面那条归行规则说出来容易、写错了也看不出来。
    struct Piece {
        var y: CGFloat
        var x: CGFloat
        var height: CGFloat
        var text: String
    }

    /// 把认出来的碎块拼回一行一行。
    ///
    /// **不能按 y 精确排序。** 「C. 散列码    D. 随机码」这种并排的选项，
    /// Vision 会认成两块，两块的 y 差一丁点 —— 按 y 硬排就可能排成
    /// 「D」在「C」前面，抄进来的原题就乱了。而选项分两列是教辅的标准排版。
    ///
    /// 所以按「高低差得比半个字还小就算同一行」归堆，堆内按左右排。
    static func rows(_ pieces: [Piece]) -> [String] {
        let sorted = pieces.sorted { $0.y < $1.y }
        var lines: [[Piece]] = []
        for piece in sorted {
            if var last = lines.last, let first = last.first,
               abs(piece.y - first.y) < max(first.height, piece.height) * 0.5 {
                last.append(piece)
                lines[lines.count - 1] = last
            } else {
                lines.append([piece])
            }
        }
        return lines.map { line in
            line.sorted { $0.x < $1.x }.map(\.text).joined(separator: "  ")
        }
    }

}
