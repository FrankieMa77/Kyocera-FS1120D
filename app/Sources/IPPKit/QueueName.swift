import Foundation

public enum QueueName {
    public static func isValid(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        guard (1...127).contains(scalars.count) else { return false }
        func alphanumeric(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 0x30 && scalar.value <= 0x39) || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A) || scalar == "_"
        }
        guard alphanumeric(scalars[0]) else { return false }
        return scalars.dropFirst().allSatisfy { alphanumeric($0) || $0 == "." || $0 == "-" }
    }
}
