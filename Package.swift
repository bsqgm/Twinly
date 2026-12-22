// swift-tools-version: 5.9
import PackageDescription

// 无第三方依赖。命令行和 Xcode 共享同一份源文件、部署目标和测试。
let package = Package(
    name: "Twinly",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Twinly", targets: ["Twinly"])],
    targets: [
        // 将整个目录原样复制，SwiftPM 和独立应用共用同一份界面词表。
        .executableTarget(name: "Twinly", resources: [.copy("Twinly.png"), .copy("Localization")]),
        .testTarget(name: "TwinlyTests", dependencies: ["Twinly"])
    ]
)
