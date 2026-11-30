import CoreGraphics
import CoreText
import Foundation
import ImageIO
import KyoCore
import PDFKit
import Testing
import UniformTypeIdentifiers
@testable import PrintPrepKit

enum Fixtures {
    static let directory: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("printprep-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func image(width: Int, height: Int, shade: CGFloat = 0.5) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: shade, green: 0.3, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    @discardableResult
    static func writeImages(_ images: [CGImage], type: UTType, name: String) -> URL {
        let url = directory.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil)!
        for image in images { CGImageDestinationAddImage(destination, image, nil) }
        CGImageDestinationFinalize(destination)
        return url
    }

    static func write(_ data: Data, name: String) -> URL {
        let url = directory.appendingPathComponent(name)
        try? data.write(to: url)
        return url
    }

    static func pdf(pages: Int) -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    static func residentMegabytes() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}

@Suite struct PreparerTests {
    let preparer = DocumentPreparer()

    @Test func pdfPassesThroughUnchanged() async throws {
        let data = Fixtures.pdf(pages: 3)
        let url = Fixtures.write(data, name: "doc.PDF")
        let prepared = try await preparer.prepare(url)
        #expect(prepared.pdf == data)
        #expect(prepared.pageCount == 3)
        #expect(prepared.name == "doc")
    }

    @Test func imagesBecomeA4Pages() async throws {
        let types: [(UTType, String)] = [(.png, "png"), (.jpeg, "jpg"), (.tiff, "tiff"), (.gif, "gif")]
        for (type, ext) in types {
            let url = Fixtures.writeImages([Fixtures.image(width: 400, height: 600)], type: type, name: "pic.\(ext)")
            let prepared = try await preparer.prepare(url)
            let document = try #require(PDFDocument(data: prepared.pdf))
            #expect(prepared.pageCount == 1)
            #expect(document.pageCount == 1)
            let bounds = try #require(document.page(at: 0)).bounds(for: .mediaBox)
            #expect(abs(bounds.width - 595.28) < 0.5)
            #expect(abs(bounds.height - 841.89) < 0.5)
        }
    }

    @Test func landscapeImageGetsLandscapePage() async throws {
        let url = Fixtures.writeImages([Fixtures.image(width: 800, height: 300)], type: .png, name: "wide.png")
        let prepared = try await preparer.prepare(url)
        let bounds = try #require(PDFDocument(data: prepared.pdf)?.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(bounds.width - 841.89) < 0.5)
        #expect(abs(bounds.height - 595.28) < 0.5)
    }

    @Test func multiFrameTiffKeepsAllPagesButGifOnlyFirst() async throws {
        let frames = (0..<4).map { Fixtures.image(width: 200, height: 300, shade: CGFloat($0) / 4) }
        let tiff = Fixtures.writeImages(frames, type: .tiff, name: "multi.tiff")
        #expect(try await preparer.prepare(tiff).pageCount == 4)
        let gif = Fixtures.writeImages(frames, type: .gif, name: "anim.gif")
        #expect(try await preparer.prepare(gif).pageCount == 1)
    }

    @Test func heicWhenEncoderAvailable() async throws {
        let url = Fixtures.writeImages([Fixtures.image(width: 300, height: 400)], type: .heic, name: "pic.heic")
        guard (try? Data(contentsOf: url))?.isEmpty == false else { return }
        #expect(try await preparer.prepare(url).pageCount == 1)
    }

    @Test func textRendersToA4AndPaginates() async throws {
        let short = Fixtures.write(Data("Hello\nWorld".utf8), name: "short.txt")
        let one = try await preparer.prepare(short)
        #expect(one.pageCount == 1)
        let bounds = try #require(PDFDocument(data: one.pdf)?.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(bounds.width - 595.28) < 0.5)

        let longText = (0..<400).map { "Line number \($0)" }.joined(separator: "\n")
        let many = try await preparer.prepare(Fixtures.write(Data(longText.utf8), name: "long.txt"))
        #expect(many.pageCount > 1)
        #expect(PDFDocument(data: many.pdf)?.pageCount == many.pageCount)
    }

    @Test func refusesUnsupportedAndBroken() async throws {
        let zip = Fixtures.write(Data([1, 2, 3]), name: "a.zip")
        await #expect(throws: PrepareFailure.unsupportedType("zip")) { try await preparer.prepare(zip) }
        let noExt = Fixtures.write(Data([1]), name: "readme")
        await #expect(throws: PrepareFailure.unsupportedType("")) { try await preparer.prepare(noExt) }
        let badPDF = Fixtures.write(Data("nope".utf8), name: "bad.pdf")
        await #expect(throws: PrepareFailure.unreadable) { try await preparer.prepare(badPDF) }
        let badPNG = Fixtures.write(Data("nope".utf8), name: "bad.png")
        await #expect(throws: PrepareFailure.unreadable) { try await preparer.prepare(badPNG) }
        let empty = Fixtures.write(Data(), name: "empty.txt")
        await #expect(throws: PrepareFailure.empty) { try await preparer.prepare(empty) }
        let blank = Fixtures.write(Data("  \n ".utf8), name: "blank.txt")
        await #expect(throws: PrepareFailure.empty) { try await preparer.prepare(blank) }
        let missing = Fixtures.directory.appendingPathComponent("missing.pdf")
        await #expect(throws: PrepareFailure.unreadable) { try await preparer.prepare(missing) }
    }

    @Test func fiftyPageImageSetStaysMemoryBounded() async throws {
        let frames = (0..<50).map { Fixtures.image(width: 2000, height: 2800, shade: CGFloat($0 % 10) / 10) }
        let url = Fixtures.writeImages(frames, type: .tiff, name: "set.tiff")
        let before = Fixtures.residentMegabytes()
        let prepared = try await preparer.prepare(url)
        let growth = Fixtures.residentMegabytes() - before
        #expect(prepared.pageCount == 50)
        #expect(PDFDocument(data: prepared.pdf)?.pageCount == 50)
        #expect(growth < 600)
    }

    @Test func leavesNoTemporaryFiles() async throws {
        let tmp = FileManager.default.temporaryDirectory
        let url = Fixtures.writeImages([Fixtures.image(width: 100, height: 100)], type: .png, name: "clean.png")
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [])
        _ = try await preparer.prepare(url)
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [])
        let documentTypes: Set<String> = ["pdf", "png", "jpg", "jpeg", "tif", "tiff", "gif", "heic", "txt"]
        let leftovers = after.subtracting(before).filter { documentTypes.contains(URL(fileURLWithPath: $0).pathExtension.lowercased()) }
        #expect(leftovers.isEmpty)
    }

    @Test func geometryFitsInsideMargins() {
        let rect = PageGeometry.imageRect(imageWidth: 1000, imageHeight: 2000, page: PageGeometry.a4)
        #expect(rect.minX >= PageGeometry.margin - 0.01)
        #expect(rect.maxY <= PageGeometry.a4.height - PageGeometry.margin + 0.01)
        #expect(abs(rect.midX - PageGeometry.a4.width / 2) < 0.01)
    }
}
