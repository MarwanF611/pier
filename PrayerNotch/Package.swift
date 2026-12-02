// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PrayerNotch",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Prayer time calculation: the astronomical algorithms behind many prayer apps, MIT licensed.
        .package(url: "https://github.com/batoulapps/adhan-swift", exact: "1.5.0"),
    ],
    targets: [
        .executableTarget(
            name: "PrayerNotch",
            dependencies: [.product(name: "Adhan", package: "adhan-swift")],
            linkerSettings: [.linkedFramework("ServiceManagement"), .linkedFramework("CoreLocation")]
        ),
        .testTarget(name: "PrayerNotchTests", dependencies: ["PrayerNotch"]),
    ],
    swiftLanguageModes: [.v5]
)
