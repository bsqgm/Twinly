// swift-tools-version: 5.9
import PackageDescription

// 无第三方依赖。命令行和 Xcode 共享同一份源文件、部署目标和测试。
let package = Package(
    name: "Twinly",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Twinly", targets: ["Twinly"])],
    targets: [
        .executableTarget(name: "Twinly", resources: [.copy("Twinly.png")]),
        .testTarget(name: "TwinlyTests", dependencies: ["Twinly"])
    ]
)
