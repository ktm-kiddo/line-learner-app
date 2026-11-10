// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "LineLearner",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [
        .executable(name: "LineLearner", targets: ["LineLearner"]),
        .library(name: "LineLearnerCore", targets: ["LineLearnerCore"]),
        .library(name: "LineLearnerMobile", targets: ["LineLearnerMobile"]),
    ],
    targets: [
        // Pure, UI-free logic: model, parser, matcher, rehearsal planning. Fully unit-tested.
        .target(name: "LineLearnerCore"),
        // Struct layouts of the sherpa-onnx speech library, which runs local models such as Kokoro.
        // Only the layouts: the library itself is downloaded when the user adds a local voice model.
        .target(name: "CSherpaOnnx"),
        // The macOS SwiftUI app. Main-actor by default; heavy work lives in actors/services.
        .executableTarget(
            name: "LineLearner",
            dependencies: ["LineLearnerCore", "CSherpaOnnx"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The iPhone app, minus its thin Xcode shell (Mobile/): plays scripts shared from the Mac.
        // It also builds for macOS, so it can be compiled and tested without the iOS SDK.
        .target(
            name: "LineLearnerMobile",
            dependencies: ["LineLearnerCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "LineLearnerCoreTests", dependencies: ["LineLearnerCore"]),
        .testTarget(name: "LineLearnerMobileTests", dependencies: ["LineLearnerMobile", "LineLearnerCore"]),
    ]
)
