import Foundation

public enum JobSelection: Sendable, Equatable {
    case active, completed
}

public enum IPPRequests {
    public static let jobsRequestedAttributes = [
        "job-id", "job-name", "job-state", "job-state-reasons", "job-originating-user-name",
        "job-media-sheets-completed", "job-impressions-completed", "time-at-creation", "time-at-completed",
    ]
    public static let completedJobsLimit = 20

    static let keywordJobOptions: Set<String> = [
        "sides", "media", "media-source", "media-type", "output-bin", "print-color-mode", "job-hold-until",
    ]
    static let integerJobOptions: Set<String> = ["copies", "number-up", "job-priority"]

    public static func operationGroup(printerURI: String, user: String, extra: [IPPAttribute] = []) -> IPPGroup {
        IPPGroup(tag: IPPGroup.operation, attributes: [
            IPPAttribute("attributes-charset", .charset("utf-8")),
            IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
            IPPAttribute("printer-uri", .uri(printerURI)),
            IPPAttribute("requesting-user-name", .name(user)),
        ] + extra)
    }

    public static let cupsGetPrinters: UInt16 = 0x4002
    public static let cupsGetPPD: UInt16 = 0x400F

    public static let printerRequestedAttributes = [
        "printer-name", "device-uri", "printer-state", "printer-state-reasons", "printer-is-accepting-jobs",
        "queued-job-count",
    ]
    public static let queueRequestedAttributes = [
        "printer-name", "device-uri", "printer-is-shared", "printer-is-temporary",
    ]

    public static func cupsGetPrinters(requestID: Int32) -> IPPMessage {
        IPPMessage(code: cupsGetPrinters, requestID: requestID, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [
                IPPAttribute("attributes-charset", .charset("utf-8")),
                IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
                IPPAttribute("requested-attributes", queueRequestedAttributes.map { IPPValue.keyword($0) }),
            ]),
        ])
    }

    public static func cupsGetPPD(requestID: Int32, printerURI: String) -> IPPMessage {
        IPPMessage(code: cupsGetPPD, requestID: requestID, groups: [
            IPPGroup(tag: IPPGroup.operation, attributes: [
                IPPAttribute("attributes-charset", .charset("utf-8")),
                IPPAttribute("attributes-natural-language", .naturalLanguage("en")),
                IPPAttribute("printer-uri", .uri(printerURI)),
            ]),
        ])
    }

    public static func getPrinterAttributes(requestID: Int32, printerURI: String, user: String) -> IPPMessage {
        IPPMessage(code: IPPOperation.getPrinterAttributes, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("requested-attributes", printerRequestedAttributes.map { IPPValue.keyword($0) }),
            ]),
        ])
    }

    public static func getJobs(requestID: Int32, printerURI: String, user: String, which: JobSelection) -> IPPMessage {
        let whichJobs: String
        var limit: [IPPAttribute] = []
        switch which {
        case .active: whichJobs = "not-completed"
        case .completed:
            whichJobs = "completed"
            limit = [IPPAttribute("limit", .integer(Int32(completedJobsLimit)))]
        }
        return IPPMessage(code: IPPOperation.getJobs, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: limit + [
                IPPAttribute("which-jobs", .keyword(whichJobs)),
                IPPAttribute("my-jobs", .boolean(false)),
                IPPAttribute("requested-attributes", jobsRequestedAttributes.map { IPPValue.keyword($0) }),
            ]),
        ])
    }

    public static func cancelJob(requestID: Int32, printerURI: String, user: String, jobID: Int) throws -> IPPMessage {
        guard jobID > 0, jobID <= Int(Int32.max) else { throw IPPError.invalidRequest("job id") }
        return IPPMessage(code: IPPOperation.cancelJob, requestID: requestID, groups: [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("job-id", .integer(Int32(jobID))),
            ]),
        ])
    }

    public static func printJob(requestID: Int32, printerURI: String, user: String, jobName: String, document: Data,
                                options: [String: String]) -> IPPMessage {
        var groups = [
            operationGroup(printerURI: printerURI, user: user, extra: [
                IPPAttribute("job-name", .name(jobName)),
                IPPAttribute("document-format", .mimeMediaType("application/pdf")),
            ]),
        ]
        if !options.isEmpty {
            let attributes = options.keys.sorted().map { key -> IPPAttribute in
                let value = options[key] ?? ""
                if integerJobOptions.contains(key), let number = Int32(value) {
                    return IPPAttribute(key, .integer(number))
                }
                if key == "page-ranges", let ranges = pageRanges(value) { return IPPAttribute(key, ranges) }
                if keywordJobOptions.contains(key) { return IPPAttribute(key, .keyword(value)) }
                return IPPAttribute(key, .name(value))
            }
            groups.append(IPPGroup(tag: IPPGroup.job, attributes: attributes))
        }
        return IPPMessage(code: IPPOperation.printJob, requestID: requestID, groups: groups, payload: document)
    }

    static func pageRanges(_ text: String) -> [IPPValue]? {
        let values = text.split(separator: ",").compactMap { part -> IPPValue? in
            let bounds = part.split(separator: "-").compactMap { Int32($0) }
            switch bounds.count {
            case 1: return .rangeOfInteger(lower: bounds[0], upper: bounds[0])
            case 2: return .rangeOfInteger(lower: bounds[0], upper: bounds[1])
            default: return nil
            }
        }
        return values.isEmpty ? nil : values
    }
}
