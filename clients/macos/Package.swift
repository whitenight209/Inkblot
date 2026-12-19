// swift-tools-version: 5.9
import PackageDescription
let package = Package(name:"Inkblot", platforms:[.macOS(.v14)], targets:[
    .executableTarget(name:"Inkblot", swiftSettings:[.enableUpcomingFeature("BareSlashRegexLiterals")]),
    .testTarget(name:"InkblotTests", dependencies:["Inkblot"])
])
