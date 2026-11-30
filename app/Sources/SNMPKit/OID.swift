import Foundation

public struct OID: Sendable, Hashable, Comparable, CustomStringConvertible {
    public let components: [Int]

    public init(_ components: [Int]) {
        self.components = components
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return nil }
        var values: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else { return nil }
            values.append(value)
        }
        guard OID.isEncodable(values) else { return nil }
        components = values
    }

    static func isEncodable(_ values: [Int]) -> Bool {
        guard values.count >= 2, values[0] <= 2 else { return false }
        return values[0] == 2 || values[1] < 40
    }

    public var description: String { components.map(String.init).joined(separator: ".") }

    public func appending(_ more: Int...) -> OID { OID(components + more) }

    public func hasPrefix(_ prefix: OID) -> Bool {
        components.count >= prefix.components.count && Array(components.prefix(prefix.components.count)) == prefix.components
    }

    public static func < (lhs: OID, rhs: OID) -> Bool {
        lhs.components.lexicographicallyPrecedes(rhs.components)
    }
}
