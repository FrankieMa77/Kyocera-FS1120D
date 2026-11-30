import CoreGraphics
import CoreText
import Foundation
import KyoCore

enum TextPagesRenderer {
    static func render(_ file: URL) throws -> (data: Data, pages: Int) {
        let text = try decode(file)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw PrepareFailure.empty }

        let font = CTFontCreateWithName("Menlo" as CFString, 10, nil)
        let attributed = NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)

        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data) else { throw PrepareFailure.unreadable }
        var box = CGRect(origin: .zero, size: PageGeometry.a4)
        guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { throw PrepareFailure.unreadable }

        let area = box.insetBy(dx: PageGeometry.textMargin, dy: PageGeometry.textMargin)
        let path = CGPath(rect: area, transform: nil)
        let length = attributed.length
        var location = 0
        var pages = 0
        while location < length {
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: location, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            guard visible.length > 0 else { break }
            context.beginPDFPage(nil)
            CTFrameDraw(frame, context)
            context.endPDFPage()
            pages += 1
            location += visible.length
        }
        context.closePDF()
        guard pages > 0 else { throw PrepareFailure.empty }
        return (data as Data, pages)
    }

    static func decode(_ file: URL) throws -> String {
        guard let raw = try? Data(contentsOf: file) else { throw PrepareFailure.unreadable }
        if raw.isEmpty { throw PrepareFailure.empty }
        if let utf8 = String(data: raw, encoding: .utf8) { return utf8 }
        if let utf16 = String(data: raw, encoding: .utf16) { return utf16 }
        guard let latin = String(data: raw, encoding: .isoLatin1) else { throw PrepareFailure.unreadable }
        return latin
    }
}
