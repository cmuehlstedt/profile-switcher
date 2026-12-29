// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "ProfileSwitcherNative", platforms: [.macOS(.v13)],
  products: [
    .executable(name: "ProfileSwitcher", targets: ["ProfileSwitcher"]),
    .executable(name: "FixtureEditor", targets: ["FixtureEditor"]),
    .executable(name: "ProfileCrashFixture", targets: ["ProfileCrashFixture"]),
    .library(name: "ProfileCore", targets: ["ProfileCore"]),
  ],
  targets: [
    .target(name: "ProfileCore"),
    .executableTarget(name: "ProfileSwitcher", dependencies: ["ProfileCore"]),
    .executableTarget(name: "FixtureEditor", dependencies: ["ProfileCore"]),
    .executableTarget(name: "ProfileCrashFixture", dependencies: ["ProfileCore"]),
    .testTarget(name: "ProfileCoreTests", dependencies: ["ProfileCore"]),
  ])
