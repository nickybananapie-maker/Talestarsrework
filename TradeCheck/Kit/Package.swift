// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TradeCheckKit",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "TradeCheckKit", targets: ["TradeCheckKit"])],
    targets: [
        .target(name: "TradeCheckKit"),
        .testTarget(name: "TradeCheckKitTests", dependencies: ["TradeCheckKit"]),
    ]
)
