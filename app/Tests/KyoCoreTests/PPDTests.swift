import Testing
@testable import KyoCore

private let samplePPD = """
*PPD-Adobe: "4.3"
*NickName: "Example Printer, host raster"
*cupsVersion: 2.3
*cupsFilter: "application/vnd.cups-raster 50 rastertohp"
*OpenUI *PageSize/Media Size: PickOne
*DefaultPageSize: A4
*PageSize Letter/US Letter: "x"
*PageSize A4/A4: "x"
*ru.PageSize A4/А4: ""
*ru.Translation PageSize/Размер: ""
*CloseUI: *PageSize
*OpenUI *PageRegion/Media Size: PickOne
*DefaultPageRegion: A4
*PageRegion A4/A4: "x"
*CloseUI: *PageRegion
*OpenUI *Duplex/2-Sided Printing: PickOne
*DefaultDuplex: None
*Duplex None/Off: "x"
*Duplex DuplexNoTumble/Long Edge: "x"
*CloseUI: *Duplex
"""

@Suite struct PPDTests {
    @Test func parsesOptionsDefaultsAndTranslations() throws {
        let document = try PPDDocument.parse(samplePPD)
        #expect(document.options.map(\.keyword) == ["PageSize", "Duplex"])
        #expect(document.defaults == ["PageSize": "A4", "Duplex": "None"])
        #expect(document.option("PageSize")?.translations["ru"] == "Размер")
        #expect(document.option("PageSize")?.choice("A4")?.translations["ru"] == "А4")
        #expect(document.validates(option: "Duplex", choice: "DuplexNoTumble"))
        #expect(!document.validates(option: "Duplex", choice: "Bogus"))
    }

    @Test func rejectsNonPPD() {
        #expect(throws: PPDError.notAPPD) { try PPDDocument.parse("hello") }
    }

    @Test func nickNameIsRead() {
        #expect(PPDRewrite.nickName(samplePPD) == "Example Printer, host raster")
    }
}
