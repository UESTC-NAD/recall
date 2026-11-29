import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// 把照片压小、编码成模型认的格式。
///
/// **压小是必须的，不是优化**：手机拍的一张照片动辄四千像素宽，
/// 原样发过去又慢又大（多数家按面积折算 token，而且都有大小上限）。
/// DeepSeek 反正会在服务端缩到约 1300×1300 再看、一张封顶约 1000 token，长边 1600 刚好不浪费。
/// 印刷体文字在长边 1600 像素上已经足够清楚了。
enum ImageEncoder {

    struct Failure: LocalizedError {
        var why: String
        var errorDescription: String? { why }
    }

    static let maxSide: CGFloat = 1600

    struct Encoded {
        var base64: String
        var mediaType: String
        /// 压完多大，界面上告诉用户这次大概要花多少。
        var bytes: Int
    }

    static func encode(_ url: URL) throws -> Encoded {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw Failure(why: "这张图打不开：\(url.lastPathComponent)")
        }
        // 一步到位：让 ImageIO 直接解出缩略图，不用先解全图再缩，省内存也快。
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,   // 照片的方向信息要跟着转，不然是躺着的
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure(why: "这张图解不开：\(url.lastPathComponent)")
        }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure(why: "压不了这张图：\(url.lastPathComponent)")
        }
        // 0.75：文字照片在这个质量上看不出区别，体积能小一半。
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw Failure(why: "压不了这张图：\(url.lastPathComponent)")
        }
        return Encoded(base64: (data as Data).base64EncodedString(), mediaType: "image/jpeg", bytes: data.length)
    }

    /// 把一张已经在内存里的图写成 JPEG 文件。扫描件 PDF 拆页用。
    ///
    /// 拆出来的页面得**落成真文件**：勾了「直接发图给模型」之后，
    /// 发图那条路是按文件路径走的（`encode(_:)`），不落盘就接不上。
    static func write(_ image: CGImage, to url: URL, quality: Double = 0.85) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure(why: "写不了这张图：\(url.lastPathComponent)")
        }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw Failure(why: "写不了这张图：\(url.lastPathComponent)")
        }
    }
}
