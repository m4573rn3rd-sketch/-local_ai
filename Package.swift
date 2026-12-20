// swift-tools-version: 5.9
import PackageDescription

var packageTargets: [Target] = []

#if os(Linux)
packageTargets.append(
    .systemLibrary(
        name: "llama",
        path: "Sources/CllamaLinux"
    )
)
let executableLinkerSettings: [LinkerSetting] = [
    .linkedLibrary("llama"),
    .linkedLibrary("ggml"),
    .unsafeFlags(["-L/usr/local/lib", "-Xlinker", "-rpath", "-Xlinker", "/usr/local/lib"])
]
let executableSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(["-I/usr/local/include"])
]
#else
packageTargets.append(
    .binaryTarget(
        name: "llama",
        path: "Frameworks/llama.xcframework"
    )
)
let executableLinkerSettings: [LinkerSetting] = [
    .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
]
let executableSwiftSettings: [SwiftSetting] = []
#endif

packageTargets.append(
    .executableTarget(
        name: "local-ai",
        dependencies: ["llama"],
        path: "local_ai",
        swiftSettings: executableSwiftSettings,
        linkerSettings: executableLinkerSettings
    )
)

packageTargets.append(
    .testTarget(
        name: "LocalAICoreTests",
        dependencies: ["local-ai"],
        path: "Tests/LocalAILinuxTests",
        swiftSettings: executableSwiftSettings,
        linkerSettings: executableLinkerSettings
    )
)

let package = Package(
    name: "local-ai",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "local-ai", targets: ["local-ai"])
    ],
    targets: packageTargets
)
