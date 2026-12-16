// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CloudMega",
    platforms: [.iOS(.v16)],
    products: [.library(name: "CloudMega", type: .dynamic, targets: ["CloudMega"])],
    dependencies: [
        // 10.19.0 uses the iOS curl ABI supplied by the official package.
        .package(url: "https://github.com/meganz/sdk.git", revision: "8775533fe50255723c45ab8abf4e14285a592d51")
    ],
    targets: [.target(name: "CloudMega", dependencies: [.product(name: "MEGASdk", package: "sdk")])]
)
