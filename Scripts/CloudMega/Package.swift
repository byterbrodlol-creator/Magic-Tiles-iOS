// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CloudMega",
    platforms: [.iOS(.v16)],
    products: [.library(name: "CloudMega", type: .dynamic, targets: ["CloudMega"])],
    dependencies: [
        .package(url: "https://github.com/meganz/sdk.git", revision: "6b382d59be1034037ff7db03b0f3b75633af1c05")
    ],
    targets: [.target(name: "CloudMega", dependencies: [.product(name: "MEGASdk", package: "sdk")])]
)
