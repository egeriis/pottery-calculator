// swift-tools-version:5.9
// The calculator, the design format, the local library and the sync logic. No UI and no
// networking, so it builds and tests on Linux too.
import PackageDescription

let package = Package(
  name: "PotteryKit",
  platforms: [.iOS(.v17), .macOS(.v14)],
  products: [.library(name: "PotteryKit", targets: ["PotteryKit"])],
  targets: [
    .target(name: "PotteryKit"),
    .testTarget(name: "PotteryKitTests", dependencies: ["PotteryKit"]),
  ]
)
