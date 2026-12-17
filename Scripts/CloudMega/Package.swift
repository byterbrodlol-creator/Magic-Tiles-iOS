// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CloudMega",
    platforms: [.iOS(.v16)],
    products: [.library(name: "CloudMega", type: .dynamic, targets: ["CloudMega"])],
    dependencies: [
        // 10.3.1 uses public iOS ICU C headers and the bundled curl ABI.
        .package(url: "https://github.com/meganz/sdk.git", revision: "1c13b13cb90c77f61e38d228b73a4a6fa8df67ca")
    ],
    targets: [.target(name: "CloudMega", dependencies: [.product(name: "MEGASdk", package: "sdk")])]
)
