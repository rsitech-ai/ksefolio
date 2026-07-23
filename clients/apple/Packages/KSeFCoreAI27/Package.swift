// swift-tools-version: 6.0
// ISOLATION RULE (design section 21.6): this package is never a dependency of
// KSeFKit, the stable Xcode 26 project, or any production target. It gets its
// own next-platform scheme and becomes eligible for production only after the
// final Xcode 27 SDK passes the documented numerical and performance gates.
import PackageDescription

let package = Package(
    name: "KSeFCoreAI27",
    platforms: [
        .iOS("27.0"),
        .macOS("27.0"),
    ],
    products: [
        .library(name: "KSeFCoreAI27", targets: ["KSeFCoreAI27"])
    ],
    targets: [
        .target(name: "KSeFCoreAI27")
    ]
)
