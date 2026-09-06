// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "K2RFID",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "K2RFID", targets: ["K2RFID"]),
        .executable(name: "k2diag", targets: ["K2Diag"]),
        .library(name: "K2Core", targets: ["K2Core"]),
    ],
    targets: [
        // C shim isolating PCSC.framework, whose modulemap declares `requires !swift`.
        // PCSC headers are included only from shim.c; the Swift-visible header declares
        // a narrow k2_* API with plain C types. See DECISIONS.md D-003.
        .target(
            name: "CPCSC",
            linkerSettings: [.linkedFramework("PCSC")]
        ),
        // Pure Swift. No SwiftUI/AppKit imports — keeps the whole domain unit-testable.
        .target(
            name: "K2Core",
            dependencies: ["CPCSC"],
            resources: [.process("Resources")]
        ),
        // The UI lives in a library target so it can be tested. A target containing `@main`
        // cannot be a dependency, so the executable below is a two-line shim.
        .target(
            name: "K2AppCore",
            dependencies: ["K2Core"]
        ),
        .executableTarget(
            name: "K2RFID",
            dependencies: ["K2AppCore"]
        ),
        // Headless diagnostic CLI: enumerate readers, dump tags, verify hardware
        // without launching the GUI. Used for hardware-in-the-loop testing.
        .executableTarget(
            name: "K2Diag",
            dependencies: ["K2Core"]
        ),
        // Tests are a plain executable, not a testTarget: this machine has Command Line Tools
        // without Xcode, so XCTest is absent and the bundled Testing.framework is incomplete
        // (missing lib_TestingInterop.dylib). See DECISIONS.md D-007. Run with: swift run K2Tests
        .executableTarget(
            name: "K2Tests",
            dependencies: ["K2Core", "K2AppCore"],
            resources: [.process("Fixtures")],
            swiftSettings: [.define("K2APP_TESTS")]
        ),
    ]
)
