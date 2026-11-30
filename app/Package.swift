// swift-tools-version: 6.2
import PackageDescription

let libraries: [(name: String, dependencies: [Target.Dependency])] = [
    ("KyoCore", []),
    ("IPPKit", ["KyoCore"]),
    ("KyoPJLKit", ["KyoCore"]),
    ("PrintPrepKit", ["KyoCore"]),
    ("DiscoveryKit", ["KyoCore"]),
    ("PrinterFeature", ["KyoCore"]),
    ("RasterWrapKit", ["KyoCore", "KyoPJLKit"]),
    ("SNMPKit", ["KyoCore"]),
    ("SetupKit", ["KyoCore"]),
    ("SetupFeature", ["KyoCore", "SetupKit"]),
]

let executables: [(name: String, dependencies: [Target.Dependency])] = [
    ("rastertokyo", ["RasterWrapKit", "KyoPJLKit", "KyoCore"]),
    ("KyoDeskApp", ["KyoCore", "IPPKit", "KyoPJLKit", "PrintPrepKit", "DiscoveryKit", "PrinterFeature", "SNMPKit", "SetupKit", "SetupFeature"]),
    ("kyodesk-cli", ["KyoCore", "IPPKit", "KyoPJLKit", "PrintPrepKit", "DiscoveryKit", "SNMPKit", "SetupKit"]),
]

var targets: [Target] = []

for (name, dependencies) in libraries {
    targets.append(.target(name: name, dependencies: dependencies))
    targets.append(.testTarget(name: "\(name)Tests", dependencies: [.target(name: name)] + dependencies))
}

for (name, dependencies) in executables {
    targets.append(.executableTarget(name: name, dependencies: dependencies))
}

targets.append(
    .testTarget(name: "KyoDeskAppTests", dependencies: ["KyoDeskApp", "KyoCore", "IPPKit", "PrinterFeature", "SetupKit", "SetupFeature"])
)
targets.append(
    .testTarget(name: "kyodesk-cliTests", dependencies: ["kyodesk-cli", "KyoCore", "IPPKit", "KyoPJLKit", "SetupKit"])
)

let package = Package(
    name: "KyoDesk",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "KyoDeskApp", targets: ["KyoDeskApp"]),
        .executable(name: "kyodesk-cli", targets: ["kyodesk-cli"]),
    ],
    targets: targets,
    swiftLanguageModes: [.v6]
)
