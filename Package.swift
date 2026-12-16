// swift-tools-version: 6.0
import PackageDescription
import Foundation

// Swift Build in CLT 6.4 may omit the Testing plugin when emitting the test
// module after a non-test build. Limit the workaround to that toolchain.
#if compiler(>=6.4)
let clt = "/Library/Developer/CommandLineTools"
let macroLibrary = clt + "/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
let cltTesting: [SwiftSetting] =
  FileManager.default.fileExists(atPath: macroLibrary)
  && (ProcessInfo.processInfo.environment["SDKROOT"] ?? clt).hasPrefix(clt)
  && (ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? clt).hasPrefix(clt)
  ? [.unsafeFlags(["-Xfrontend", "-load-plugin-library", "-Xfrontend", macroLibrary])] : []
#else
let cltTesting: [SwiftSetting] = []
#endif

let package = Package(
  name: "KeepAwake", platforms: [.macOS(.v14)],
  products: [
    .library(name: "KeepAwakeCore", targets: ["KeepAwakeCore"]),
    .executable(name: "KeepAwakeApp", targets: ["KeepAwakeApp"]),
    .executable(name: "keepawake-cli", targets: ["keepawake-cli"]),
    .executable(name: "KeepAwakeWatchdog", targets: ["KeepAwakeWatchdog"]),
  ],
  targets: [
    .target(
      name: "KeepAwakeCore",
      linkerSettings: ["IOKit", "CoreGraphics", "ServiceManagement", "Security"].map {
        .linkedFramework($0)
      }),
    .executableTarget(name: "KeepAwakeApp", dependencies: ["KeepAwakeCore"]),
    .executableTarget(name: "keepawake-cli", dependencies: ["KeepAwakeCore"]),
    .executableTarget(name: "KeepAwakeWatchdog"),
    .testTarget(name: "KeepAwakeCoreTests", dependencies: ["KeepAwakeCore"], swiftSettings: cltTesting),
  ], swiftLanguageModes: [.v6])
