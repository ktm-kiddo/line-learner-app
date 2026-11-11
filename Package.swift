// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "LineLearner",
    platforms: [.macOS(.v26), .iOS(.v26), .watchOS(.v26)],
    products: [
        .executable(name: "LineLearner", targets: ["LineLearner"]),
        .library(name: "LineLearnerCore", targets: ["LineLearnerCore"]),
        .library(name: "LineLearnerMobile", targets: ["LineLearnerMobile"]),
        .library(name: "LineLearnerWatch", targets: ["LineLearnerWatch"]),
    ],
    targets: [
        // Pure, UI-free logic: model, parser, matcher, rehearsal planning. Fully unit-tested.
        .target(name: "LineLearnerCore"),
        // sherpa-onnx (Apache-2.0) and ONNX Runtime (MIT), the engine that runs Kokoro, as static
        // libraries built by their projects and linked into the apps: only Kokoro's voices
        // (data, not code) are downloaded. Pinned by checksum.
        .binaryTarget(
            name: "SherpaOnnxMacOS",
            url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/sherpa-onnx-v1.13.8-macos-static.xcframework.zip",
            checksum: "93f7a064abe99e0d6185a88c5b36ce18c4bff35cd0d5e4e81f81151de8e3e7e5"
        ),
        .binaryTarget(
            name: "SherpaOnnxIOS",
            url: "https://github.com/k2-fsa/sherpa-onnx/releases/download/xcframework/sherpa-onnx-v1.13.8-ios-static.xcframework.zip",
            checksum: "6b8e769cb153343270fdccbe92e3b3db0d1c421d67fa0989ab01fdf5b2fcf2de"
        ),
        .binaryTarget(
            name: "OnnxruntimeMacOS",
            url: "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-macos-static-xcframework-1.28.2.xcframework.zip",
            checksum: "cb0b0bec912c77229517c463e28a3fac9674c521f9599919efff1ef2b42f3da0"
        ),
        .binaryTarget(
            name: "OnnxruntimeIOS",
            url: "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip",
            checksum: "2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599"
        ),
        .target(name: "CBZip2", linkerSettings: [.linkedLibrary("bz2")]),
        // Kokoro, the voices of both apps: the engine, and downloading its voices. Not on the watch,
        // which plays what the iPhone made.
        .target(
            name: "KokoroVoice",
            dependencies: [
                "LineLearnerCore", "CBZip2",
                .target(name: "SherpaOnnxMacOS", condition: .when(platforms: [.macOS])),
                .target(name: "OnnxruntimeMacOS", condition: .when(platforms: [.macOS])),
                .target(name: "SherpaOnnxIOS", condition: .when(platforms: [.iOS])),
                .target(name: "OnnxruntimeIOS", condition: .when(platforms: [.iOS])),
            ],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("CoreML"), .linkedFramework("Accelerate"),
            ]
        ),
        // The macOS SwiftUI app. Main-actor by default; heavy work lives in actors/services.
        // `LL_APP_STORE=1` builds it for the Mac App Store: no private API (no Siri voices).
        .executableTarget(
            name: "LineLearner",
            dependencies: ["LineLearnerCore", "KokoroVoice"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
                + (Context.environment["LL_APP_STORE"] == "1" ? [.define("APP_STORE")] : [])
        ),
        // The iPhone app, minus its thin Xcode shell (Mobile/): plays scripts shared from the Mac.
        // It also builds for macOS, so it can be compiled and tested without the iOS SDK.
        // Its rehearsal engine (not its screens) builds for watchOS too: the watch app runs it.
        .target(
            name: "LineLearnerMobile",
            dependencies: ["LineLearnerCore", .target(name: "KokoroVoice", condition: .when(platforms: [.iOS, .macOS]))],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        // The Apple Watch app, minus its shell (Mobile/Watch/): the iPhone's scripts, rehearsed on
        // the watch itself or as cue cards, and a remote control for the rehearsal on the phone.
        // Builds for macOS too, for its tests.
        .target(
            name: "LineLearnerWatch",
            dependencies: ["LineLearnerCore", "LineLearnerMobile"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "LineLearnerCoreTests", dependencies: ["LineLearnerCore"]),
        .testTarget(name: "KokoroVoiceTests", dependencies: ["KokoroVoice", "LineLearnerCore"]),
        .testTarget(name: "LineLearnerMobileTests", dependencies: ["LineLearnerMobile", "LineLearnerCore"]),
        .testTarget(name: "LineLearnerWatchTests", dependencies: ["LineLearnerWatch", "LineLearnerCore"]),
    ]
)
