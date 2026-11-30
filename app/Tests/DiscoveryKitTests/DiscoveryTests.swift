import KyoCore
import Testing
@testable import DiscoveryKit

private struct FakeResolver: ServiceResolver {
    var targets: [String: String]
    func target(for service: DiscoveredService) async -> String? { targets[service.name] }
}

@Suite struct MappingTests {
    @Test func matchesModelInTy() {
        #expect(PdlDatastreamMapping.matches(txt: ["ty": "Kyocera FS-1120D"]))
        #expect(PdlDatastreamMapping.matches(txt: ["ty": "fs-1120d"]))
        #expect(!PdlDatastreamMapping.matches(txt: ["ty": "Example Other Printer"]))
        #expect(!PdlDatastreamMapping.matches(txt: [:]))
        #expect(!PdlDatastreamMapping.matches(txt: ["note": "FS-1120D"]))
    }

    @Test func hostLabelStripsRootDotAndLowercases() {
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "Card-Example.local.") == "card-example.local")
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "card-example.local") == "card-example.local")
    }

    @Test func hostLabelRejectsUnusableTargets() {
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: nil) == nil)
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "") == nil)
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "example.com.") == nil)
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "FS-1120D@card-example (20)") == nil)
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "[fe80::1]") == nil)
        #expect(PdlDatastreamMapping.hostLabel(fromTarget: "fe80::1%en0") == nil)
    }

    @Test func endpointUsesTargetAndPort9100() {
        let endpoint = PdlDatastreamMapping.endpoint(txt: ["ty": "FS-1120D", "port": "9101"], target: "card-example.local.")
        #expect(endpoint == PrinterEndpoint(host: "card-example.local", port: 9100))
        #expect(endpoint?.deviceURI == "socket://card-example.local:9100")
    }

    @Test func endpointNeedsMatchAndTarget() {
        #expect(PdlDatastreamMapping.endpoint(txt: ["ty": "Other"], target: "card-example.local.") == nil)
        #expect(PdlDatastreamMapping.endpoint(txt: ["ty": "FS-1120D"], target: nil) == nil)
    }

    @Test func linkLocalIPv6Detection() {
        #expect(PdlDatastreamMapping.isLinkLocalIPv6("fe80::1"))
        #expect(PdlDatastreamMapping.isLinkLocalIPv6("[FE80::abcd%en0]"))
        #expect(PdlDatastreamMapping.isLinkLocalIPv6("febf::1"))
        #expect(!PdlDatastreamMapping.isLinkLocalIPv6("fec0::1"))
        #expect(!PdlDatastreamMapping.isLinkLocalIPv6("2001:db8::1"))
        #expect(!PdlDatastreamMapping.isLinkLocalIPv6("192.0.2.10"))
    }

    @Test func ipv4Formatting() {
        #expect(PdlDatastreamMapping.addressString(ipv4: [192, 0, 2, 10]) == "192.0.2.10")
        #expect(PdlDatastreamMapping.addressString(ipv4: [1, 2, 3]) == nil)
    }
}

@Suite struct ManualHostTests {
    @Test func acceptsLocalNameAndIPv4() throws {
        #expect(try ManualHost.endpoint(host: "card-example.local") == PrinterEndpoint(host: "card-example.local"))
        #expect(try ManualHost.endpoint(host: "  192.0.2.10 ").deviceURI == "socket://192.0.2.10:9100")
        #expect(try ManualHost.endpoint(host: "Card-Example.LOCAL.").host == "card-example.local")
    }

    @Test func rejectsEverythingElse() {
        let bad = ["example.com", "card example.local", "192.0.2", "192.0.2.256", "192.0.2.10:9100", "[fe80::1]", "fe80::1",
                   "-card.local", ".local", "card_x.local", "socket://card.local", "card.local;rm", "1.2.3.4.5"]
        for host in bad {
            #expect(throws: ManualHostFailure.invalidHost) { try ManualHost.endpoint(host: host) }
        }
    }

    @Test func emptyIsDistinct() {
        #expect(throws: ManualHostFailure.emptyHost) { try ManualHost.endpoint(host: "   ") }
        #expect(!ManualHost.isValid(""))
        #expect(ManualHost.isValid("192.0.2.10"))
    }
}

@Suite struct ResolutionTests {
    private func service(_ name: String, ty: String = "Kyocera FS-1120D") -> DiscoveredService {
        DiscoveredService(name: name, type: "_pdl-datastream._tcp", domain: "local.", txt: ["ty": ty])
    }

    @Test func usesSRVTargetNeverInstanceName() async {
        let resolver = FakeResolver(targets: ["FS-1120D@card-example (20)": "card-example.local."])
        let found = await DiscoveryResolution.endpoints(from: [service("FS-1120D@card-example (20)")], resolver: resolver)
        #expect(found == [PrinterEndpoint(host: "card-example.local")])
    }

    @Test func instanceRenamesCollapseToOneEndpoint() async {
        let resolver = FakeResolver(targets: ["FS-1120D@card-example (19)": "card-example.local.", "FS-1120D@card-example (20)": "card-example.local."])
        let found = await DiscoveryResolution.endpoints(from: [service("FS-1120D@card-example (19)"), service("FS-1120D@card-example (20)")], resolver: resolver)
        #expect(found.count == 1)
    }

    @Test func foreignPrintersAndUnresolvedAreSkipped() async {
        let resolver = FakeResolver(targets: ["other": "other.local.", "lost": ""])
        let found = await DiscoveryResolution.endpoints(
            from: [service("other", ty: "Example Other Printer"), service("lost"), service("unknown")], resolver: resolver)
        #expect(found.isEmpty)
    }
}
