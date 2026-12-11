// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "AsterfinMac",
  platforms: [.macOS(.v14)],
  products: [.executable(name: "AsterfinMac", targets: ["AsterfinMac"])],
  targets: [
    .target(name: "AsterfinCore"),
    .executableTarget(name: "AsterfinMac", dependencies: ["AsterfinCore"]),
    .testTarget(name: "AsterfinCoreTests", dependencies: ["AsterfinCore"]),
  ]
)
