// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Quorum",
    platforms: [.macOS("14.4"), .iOS("26.0")],
    // For the app in `ios`, which is an Xcode project.
    products: [
        .library(name: "QuorumCore", targets: ["QuorumCore"]),
        .library(name: "TranscribeCpp", targets: ["TranscribeCpp"]),
        .library(name: "NeuralSpeech", targets: ["NeuralSpeech"]),
    ],
    targets: [
        .binaryTarget(
            name: "CTranscribe",
            url: "https://github.com/handy-computer/transcribe.cpp/releases/download/v0.6.0/TranscribeCpp.xcframework.zip",
            checksum: "f28118bb9223a5165319fff039af5ba0c8d645b55840ea9644c7d9ca88363ccd"
        ),
        // Swift bindings of the same release, copied unchanged (upstream has no SwiftPM mirror yet).
        .target(
            name: "TranscribeCpp",
            dependencies: ["CTranscribe"],
            path: "Vendor/TranscribeCpp",
            exclude: ["LICENSE", "THIRD-PARTY-LICENSES.md"],
            linkerSettings: [
                .linkedLibrary("c++"), .linkedLibrary("z"),
                .linkedFramework("Accelerate"), .linkedFramework("Metal"), .linkedFramework("MetalKit"),
            ]
        ),
        // Two models on the Neural Engine: the few parts of FluidAudio they need, which as a whole would add 8 MB to the app.
        .target(
            name: "NeuralSpeech", path: "Vendor/FluidAudio", exclude: ["LICENSE", "NOTICE"], swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [.linkedFramework("Accelerate"), .linkedFramework("CoreML"), .linkedFramework("CoreVideo")]
        ),
        .target(name: "QuorumCore", swiftSettings: [.swiftLanguageMode(.v6)]),
        .executableTarget(name: "Quorum", dependencies: ["QuorumCore", "TranscribeCpp", "NeuralSpeech"]),
        .executableTarget(name: "quorum-mcp", dependencies: ["QuorumCore"]),
        .testTarget(name: "QuorumCoreTests", dependencies: ["QuorumCore", "NeuralSpeech"], swiftSettings: [.swiftLanguageMode(.v6)]),
    ],
    swiftLanguageModes: [.v5]
)
