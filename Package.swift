// swift-tools-version: 5.9
import PackageDescription

// SwiftPM 和磁盘映像使用同一份锁定的 Sparkle 二进制。命令行模式不启用安装。
let package = Package(
    name: "Twinly",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "Twinly", targets: ["Twinly"])],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"
        ),
        // 将整个目录原样复制，SwiftPM 和独立应用共用同一份界面词表。
        .executableTarget(name: "Twinly", dependencies: ["Sparkle"],
                          resources: [.copy("Twinly.png"), .copy("Localization")]),
        .testTarget(name: "TwinlyTests", dependencies: ["Twinly"])
    ]
)
