// swift-tools-version: 6.0
import PackageDescription

// Scripts/build_engine.sh puts the engine here
let engine = Context.packageDirectory + "/.build/engine"

let package = Package(
  name: "Kothabol",
  platforms: [.macOS("14.4")],
  targets: [
    .systemLibrary(name: "CTinyASR"),
    .target(name: "CSampleRing"),
    // everything that needs neither a screen nor a permission
    .target(
      name: "KothabolCore", dependencies: ["CTinyASR", "CSampleRing"],
      linkerSettings: [.unsafeFlags(["-L", engine]), .linkedLibrary("sqlite3")]),
    // microphone, other apps' text fields, shortcuts, permissions
    .target(name: "KothabolSystem", dependencies: ["KothabolCore", "CSampleRing"]),
    .executableTarget(name: "Kothabol", dependencies: ["KothabolCore", "KothabolSystem"]),
    .testTarget(name: "KothabolSystemTests", dependencies: ["KothabolSystem"]),
    .testTarget(name: "KothabolCoreTests", dependencies: ["KothabolCore"], resources: [.copy("Fixtures")]),
  ]
)
