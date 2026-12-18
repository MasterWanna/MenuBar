// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "MenuBar",
  defaultLocalization: "zh-Hans",
  platforms: [.macOS("27.0")],
  products: [.executable(name: "MenuBar", targets: ["MenuBar"])],
  targets: [
    .target(name: "MenuBarCore"),
    .target(name: "MenuBarRuntime"),
    .executableTarget(name: "MenuBar", dependencies: ["MenuBarCore", "MenuBarRuntime"]),
    .testTarget(name: "MenuBarCoreTests", dependencies: ["MenuBarCore"]),
  ]
)
