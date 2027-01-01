// swift-tools-version: 5.9
import Foundation
import PackageDescription

let core = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  .appendingPathComponent("../../core/target").standardizedFileURL.path
let include = SwiftSetting.unsafeFlags(["-I" + core + "/generated"])
let package = Package(name:"Inkblot", platforms:[.macOS(.v14)], targets:[
    .executableTarget(name:"Inkblot", swiftSettings:[include, .enableUpcomingFeature("BareSlashRegexLiterals")],
        linkerSettings:[.unsafeFlags([core + "/release/libinkcore.a"])]),
    .testTarget(name:"InkblotTests", dependencies:["Inkblot"], swiftSettings:[include])
])
