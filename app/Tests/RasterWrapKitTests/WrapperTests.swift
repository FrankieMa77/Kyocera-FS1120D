import Foundation
import Testing
@testable import RasterWrapKit

final class Harness: @unchecked Sendable {
    let directory: URL
    let outputURL: URL
    let errorURL: URL
    let inputURL: URL
    let childURL: URL
    var outputFD: Int32 = -1
    var errorFD: Int32 = -1
    var inputFD: Int32 = -1
    var backRead: Int32 = -1
    var backWrite: Int32 = -1

    init(childBody: String, stdin: String = "RASTER") throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        outputURL = directory.appendingPathComponent("out")
        errorURL = directory.appendingPathComponent("err")
        inputURL = directory.appendingPathComponent("in")
        childURL = directory.appendingPathComponent("child.sh")
        try stdin.write(to: inputURL, atomically: true, encoding: .utf8)
        try ("#!/bin/sh\n" + childBody + "\n").write(to: childURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: childURL.path)
        outputFD = open(outputURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        errorFD = open(errorURL.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        inputFD = open(inputURL.path, O_RDONLY)
        var fds: [Int32] = [0, 0]
        pipe(&fds)
        backRead = fds[0]
        backWrite = fds[1]
    }

    func configuration(silent: TimeInterval = 0.3, limit: TimeInterval = 5) -> WrapperConfiguration {
        WrapperConfiguration(childPath: childURL.path, input: inputFD, output: outputFD, error: errorFD,
                             back: backRead, silentBudget: silent, jobEndLimit: limit)
    }

    func feed(_ text: String) {
        let bytes = Array(text.utf8)
        _ = bytes.withUnsafeBytes { write(backWrite, $0.baseAddress, $0.count) }
    }

    var output: String { (try? String(contentsOf: outputURL, encoding: .utf8)) ?? "" }
    var errors: String { (try? String(contentsOf: errorURL, encoding: .utf8)) ?? "" }

    func close() {
        for fd in [outputFD, errorFD, inputFD, backRead, backWrite] { Foundation.close(fd) }
        try? FileManager.default.removeItem(at: directory)
    }
}

let uel = "\u{1B}%-12345X"

func header(_ id: String, eco: Bool = false) -> String {
    uel + "@PJL JOB NAME=\"kyo-\(id)\"\r\n@PJL USTATUS JOB=ON\r\n@PJL USTATUS DEVICE=ON\r\n"
        + (eco ? "@PJL SET ECOPRINT=ON\r\n" : "") + "@PJL ENTER LANGUAGE=PCL\r\n"
}

func trailer(_ id: String) -> String {
    uel + "@PJL EOJ NAME=\"kyo-\(id)\"\r\n@PJL USTATUS DEVICE=OFF\r\n@PJL USTATUS JOB=OFF\r\n" + uel
}

func deviceEvent(code: Int, display: String) -> String {
    "@PJL USTATUS DEVICE\r\nCODE=\(code)\r\nDISPLAY=\"\(display)\"\r\nONLINE=TRUE\r\n\u{0C}"
}

func jobEnd(_ name: String) -> String {
    "@PJL USTATUS JOB END\r\nNAME=\"\(name)\"\r\n\u{0C}"
}

func arguments(job: String = "42", options: String = "", file: String? = nil) -> [String] {
    ["rastertokyo", job, "user", "title", "1", options] + (file.map { [$0] } ?? [])
}

@Suite struct WrapperTests {
    @Test func byteOrderIsHeaderChildOutputTrailer() throws {
        let harness = try Harness(childBody: "printf 'ARGS:%s|' \"$*\"; cat")
        defer { harness.close() }
        let code = Wrapper(configuration: harness.configuration()).run(arguments: arguments())
        #expect(code == 0)
        #expect(harness.output == header("42") + "ARGS:42 user title 1 |RASTER" + trailer("42"))
    }

    @Test func fileArgumentIsUsedAsInput() throws {
        let harness = try Harness(childBody: "cat", stdin: "IGNORED")
        defer { harness.close() }
        let file = harness.directory.appendingPathComponent("job.ras")
        try "FROMFILE".write(to: file, atomically: true, encoding: .utf8)
        _ = Wrapper(configuration: harness.configuration()).run(arguments: arguments(file: file.path))
        #expect(harness.output == header("42") + "FROMFILE" + trailer("42"))
    }

    @Test func ecoPrintOnAddsSetLine() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        _ = Wrapper(configuration: harness.configuration()).run(arguments: arguments(options: "Foo=Bar KyoEcoPrint=On media=A4"))
        #expect(harness.output.hasPrefix(header("42", eco: true)))
        #expect(harness.output.contains("@PJL SET ECOPRINT=ON\r\n@PJL ENTER LANGUAGE=PCL"))
    }

    @Test func ecoPrintOffOrAbsentOmitsSetLine() throws {
        for options in ["", "KyoEcoPrint=Off", "KyoEcoPrintX=On"] {
            let harness = try Harness(childBody: "cat")
            defer { harness.close() }
            _ = Wrapper(configuration: harness.configuration()).run(arguments: arguments(options: options))
            #expect(!harness.output.contains("ECOPRINT"))
            #expect(harness.output.hasPrefix(header("42")))
        }
    }

    @Test func childExitCodeIsPropagated() throws {
        let harness = try Harness(childBody: "cat >/dev/null; exit 3")
        defer { harness.close() }
        let code = Wrapper(configuration: harness.configuration()).run(arguments: arguments())
        #expect(code == 3)
        #expect(harness.output.hasSuffix(trailer("42")))
    }

    @Test func missingChildFailsWithError() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        var configuration = harness.configuration()
        configuration.childPath = harness.directory.appendingPathComponent("absent").path
        let code = Wrapper(configuration: configuration).run(arguments: arguments())
        #expect(code != 0)
        #expect(harness.output.isEmpty)
        #expect(harness.errors.hasPrefix("ERROR:"))
    }

    @Test func silentBackChannelExitsFast() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        let start = Date()
        let code = Wrapper(configuration: harness.configuration(silent: 0.3, limit: 30)).run(arguments: arguments())
        let elapsed = Date().timeIntervalSince(start)
        #expect(code == 0)
        #expect(elapsed < 3)
        #expect(!harness.errors.contains("WARNING"))
    }

    @Test func invalidBackDescriptorExitsAtOnce() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        var configuration = harness.configuration(silent: 30, limit: 30)
        configuration.back = 999
        let start = Date()
        _ = Wrapper(configuration: configuration).run(arguments: arguments())
        #expect(Date().timeIntervalSince(start) < 3)
    }

    @Test func waitsForMatchingJobEnd() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        harness.feed(deviceEvent(code: 10001, display: "Ready"))
        let feeder = Thread {
            usleep(300_000)
            harness.feed(jobEnd("kyo-7"))
            usleep(400_000)
            harness.feed(jobEnd("kyo-42"))
        }
        let start = Date()
        feeder.start()
        let code = Wrapper(configuration: harness.configuration(silent: 0.2, limit: 10)).run(arguments: arguments())
        let elapsed = Date().timeIntervalSince(start)
        #expect(code == 0)
        #expect(elapsed >= 0.65)
        #expect(elapsed < 5)
        #expect(!harness.errors.contains("WARNING"))
    }

    @Test func jobEndLimitProducesWarningAndExitsZero() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        harness.feed(deviceEvent(code: 10001, display: "Ready"))
        let code = Wrapper(configuration: harness.configuration(silent: 0.2, limit: 0.5)).run(arguments: arguments())
        #expect(code == 0)
        #expect(harness.errors.contains("WARNING: "))
    }

    @Test func statusMappingEmitsStateAndInfoLines() throws {
        let harness = try Harness(childBody: "cat")
        defer { harness.close() }
        harness.feed(deviceEvent(code: 41002, display: "Load paper"))
        harness.feed(deviceEvent(code: 41002, display: "Load paper"))
        harness.feed(deviceEvent(code: 10001, display: "Ready"))
        harness.feed(jobEnd("kyo-42"))
        _ = Wrapper(configuration: harness.configuration()).run(arguments: arguments())
        let lines = harness.errors.split(separator: "\n").map(String.init)
        #expect(lines == [
            "STATE: +media-empty-error",
            "STATE: -media-jam-error,cover-open",
            "INFO: Load paper",
            "STATE: -media-empty-error,media-jam-error,cover-open,toner-low-warning,toner-empty-error",
            "INFO: Ready",
        ])
    }

    @Test func sigtermIsForwardedAndUelWritten() async throws {
        let harness = try Harness(
            childBody: "trap 'echo got >&2; exit 7' TERM\necho started > \"$0.marker\"\nwhile :; do sleep 0.05; done",
            stdin: "")
        defer { harness.close() }
        let wrapper = Wrapper(configuration: harness.configuration(silent: 5, limit: 30))
        let marker = harness.childURL.path + ".marker"
        let result = Task.detached { wrapper.run(arguments: arguments()) }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: marker) {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        #expect(FileManager.default.fileExists(atPath: marker))
        wrapper.requestTermination()
        let code = await result.value
        #expect(code == 7)
        #expect(harness.errors.contains("got"))
        #expect(harness.output == header("42") + uel)
    }
}
