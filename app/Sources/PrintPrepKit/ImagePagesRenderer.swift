import CoreGraphics
import Foundation
import ImageIO
import KyoCore

enum ImagePagesRenderer {
    static func render(_ file: URL, kind: String) throws -> (data: Data, pages: Int) {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file as CFURL, options) else { throw PrepareFailure.unreadable }
        let total = CGImageSourceGetCount(source)
        guard total > 0 else { throw PrepareFailure.unreadable }
        let frames = kind == "gif" ? 1 : total

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data) else { throw PrepareFailure.unreadable }
        var defaultBox = CGRect(origin: .zero, size: PageGeometry.a4)
        guard let context = CGContext(consumer: consumer, mediaBox: &defaultBox, nil) else {
            throw PrepareFailure.unreadable
        }

        var written = 0
        for index in 0..<frames {
            let drawn = autoreleasepool { () -> Bool in
                let thumbOptions: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: PageGeometry.maxPixelSize,
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, thumbOptions as CFDictionary) else {
                    return false
                }
                let page = PageGeometry.pageSize(forImageWidth: image.width, height: image.height)
                var box = CGRect(origin: .zero, size: page)
                let pageInfo = [kCGPDFContextMediaBox as String: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
                context.beginPDFPage(pageInfo as CFDictionary)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(box)
                context.interpolationQuality = .high
                context.draw(image, in: PageGeometry.imageRect(imageWidth: image.width, imageHeight: image.height, page: page))
                context.endPDFPage()
                return true
            }
            if drawn { written += 1 } else if index == 0 { throw PrepareFailure.unreadable }
        }
        context.closePDF()
        guard written > 0 else { throw PrepareFailure.empty }
        return (data as Data, written)
    }
}
