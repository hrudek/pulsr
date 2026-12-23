// swift-tools-version: 6.0
import Foundation
import PackageDescription

let sources = [
    "Shared",
    "PulsrTests",
]

let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let entries = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
let optionalTestPlist = FileManager.default.fileExists(atPath: root + "/PulsrTests/Info.plist")
    ? ["PulsrTests/Info.plist"]
    : []
let excluded = (entries.filter { path in
    !sources.contains(path) && !sources.contains { $0.hasPrefix(path + "/") }
} + optionalTestPlist).sorted()

let package = Package(
    name: "Pulsr",
    platforms: [.macOS(.v14)],
    targets: [
        .testTarget(
            name: "PulsrTests",
            path: ".",
            exclude: excluded,
            sources: sources
        ),
    ]
)
