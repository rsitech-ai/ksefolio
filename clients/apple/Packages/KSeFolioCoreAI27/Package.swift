// swift-tools-version: 6.0
// ISOLATION RULE (Plan 06 / design §21.6): this package is never a dependency of
// KSeFKit, the stable Xcode 26 project.yml, or production app targets.
// Link only via the optional project-coreai27.yml fragment after final Xcode 27
// passes documented gates. Until then sources compile as stubs via canImport(CoreAI).
import PackageDescription

let package = Package(
    name: "KSeFolioCoreAI27",
    platforms: [
        .iOS("26.0"),
        .macOS("26.0"),
    ],
    products: [
        .library(name: "KSeFolioCoreAI27", targets: ["KSeFolioCoreAI27"])
    ],
    targets: [
        .target(name: "KSeFolioCoreAI27"),
        .testTarget(
            name: "KSeFolioCoreAI27Tests",
            dependencies: ["KSeFolioCoreAI27"]
        ),
    ]
)
