// swift-tools-version:6.0
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]

// Reads GitHub and the agents' own files, links them, and holds what a panel shows. Builds on macOS, Linux and Windows.
var targets: [Target] = []
var coreDependencies: [Target.Dependency] = []
var testDependencies: [Target.Dependency] = ["PRBarCore"]
var testExcludes: [String] = []

#if os(macOS)
// The menu bar app.
targets.append(.executableTarget(name: "PRBar", dependencies: ["PRBarCore"], path: "Sources/PRBar", swiftSettings: settings))
testDependencies.append("PRBar")
#else
// The command line version. Not built on macOS, where the app has `--dump` itself, and where a file
// system that ignores case would put `prbar` and `PRBar` in the same place.
targets.append(.executableTarget(name: "prbar", dependencies: ["PRBarCore"], path: "Sources/PRBarCLI", swiftSettings: settings))
testExcludes.append("Mac")

// macOS has its own SQLite module.
coreDependencies.append("CSQLite")
testDependencies.append("CSQLite")
#if os(Windows)
// The SQLite that comes with Windows 10 and later.
targets.append(.systemLibrary(name: "CSQLite", path: "Sources/CSQLiteWindows"))
#else
targets.append(.systemLibrary(name: "CSQLite", path: "Sources/CSQLite", pkgConfig: "sqlite3",
                              providers: [.apt(["libsqlite3-dev"]), .yum(["sqlite-devel"])]))
#endif
#endif

targets += [
    .target(name: "PRBarCore", dependencies: coreDependencies, path: "Sources/PRBarCore", swiftSettings: settings),
    .testTarget(name: "PRBarTests", dependencies: testDependencies, path: "Tests/PRBarTests",
                exclude: testExcludes, swiftSettings: settings),
]

let package = Package(name: "PRBar", platforms: [.macOS(.v15)], targets: targets)
