// swift-tools-version: 5.9
import PackageDescription

// Minimal iOS-only variant of the official sherpa-onnx 2.0.4 Swift package.
// The upstream package also declares macOS binary targets; SwiftPM 27 currently
// fails to extract those macOS xcframeworks (a broken "Resources" symlink), so
// this local package embeds only the iOS static xcframeworks that TingDu needs.
let package = Package(
    name: "sherpa-onnx",
    platforms: [
        .iOS(.v15)
    ],
    products: [
        .library(name: "sherpa-onnx", targets: ["SherpaOnnx"])
    ],
    targets: [
        .binaryTarget(
            name: "SherpaOnnxIOS",
            path: "Frameworks/sherpa-onnx.xcframework"
        ),
        .binaryTarget(
            name: "OnnxruntimeIOS",
            path: "Frameworks/onnxruntime.xcframework"
        ),
        .target(
            name: "SherpaOnnx",
            dependencies: ["SherpaOnnxIOS", "OnnxruntimeIOS"],
            path: "Sources/SherpaOnnx",
            sources: ["SherpaOnnx.swift"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("CoreML")
            ]
        )
    ]
)
