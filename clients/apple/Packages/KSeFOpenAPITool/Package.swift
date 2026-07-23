// swift-tools-version: 6.0
import PackageDescription

/// Pinned CLI host for Apple Swift OpenAPI Generator (design §16 spike).
/// Not linked into app targets; used only by `scripts/generate-swift-openapi.sh`.
let package = Package(
    name: "KSeFOpenAPITool",
    platforms: [
        .macOS("13.0"),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", exact: "1.13.0"),
    ],
    targets: [
        // Empty library so Package.resolved pins the generator without building an app product.
        .target(name: "KSeFOpenAPIToolMarker"),
    ]
)
