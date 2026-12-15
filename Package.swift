// swift-tools-version: 6.0
import Foundation
import PackageDescription

// CLT ships Swift Testing outside the system framework search paths.
let developer = "/Library/Developer/CommandLineTools/Library/Developer"
let testPaths: [LinkerSetting] = FileManager.default.fileExists(atPath: developer + "/Frameworks/Testing.framework")
    ? [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", developer + "/Frameworks",
                     "-Xlinker", "-rpath", "-Xlinker", developer + "/usr/lib"])]
    : []

let package = Package(
    name: "Cadence",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Cadence"),
        .testTarget(name: "CadenceTests", dependencies: ["Cadence"], linkerSettings: testPaths)
    ]
)
