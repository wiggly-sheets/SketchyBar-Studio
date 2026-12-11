// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "SketchyBarStudio",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SketchyBarStudio", targets: ["SketchyBarStudio"])
    ],
    targets: [
        .target(
            name: "CSketchyBar",
            path: "Sources/CSketchyBar",
            exclude: [
                "LICENSE.md",
                "MODIFICATIONS.md",
                "UPSTREAM.md"
            ],
            publicHeadersPath: "include",
            cSettings: [
                // The flags of the upstream makefile. The visibility flag
                // keeps the vendored symbols inside the target; the public
                // header marks its own exports with a default visibility.
                // The modules are off because the Darwin module declares
                // `struct group`, which the vendored group.h defines too.
                .unsafeFlags([
                    "-std=c99",
                    "-fvisibility=hidden",
                    "-fno-common",
                    "-fno-modules"
                ]),
                .headerSearchPath("shim"),
                .headerSearchPath("src"),
                .headerSearchPath("preview")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreVideo")
            ]
        ),
        // The test-only accessors of the preview core. They read the
        // vendored model, so they build outside CSketchyBar: the app
        // target never compiles them and no test symbol ships in the
        // app. The header search paths reach the vendored headers of
        // CSketchyBar, and the flag set matches that target.
        .target(
            name: "CSketchyBarTestSupport",
            dependencies: ["CSketchyBar"],
            path: "Sources/CSketchyBarTestSupport",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags([
                    "-std=c99",
                    "-fvisibility=hidden",
                    "-fno-common",
                    "-fno-modules"
                ]),
                .headerSearchPath("../CSketchyBar/include"),
                .headerSearchPath("../CSketchyBar/src"),
                .headerSearchPath("../CSketchyBar/preview"),
                .headerSearchPath("../CSketchyBar/shim")
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreVideo")
            ]
        ),
        .target(
            name: "CLua",
            path: "Sources/CLua",
            exclude: [
                "LICENSE",
                "MODIFICATIONS.md",
                "UPSTREAM.md"
            ],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("lua"),
                // The vendored sources of Lua are not changed, so the
                // warning of the upstream about tmpnam stays quiet here.
                .unsafeFlags(["-Wno-deprecated-declarations"])
            ]
        ),
        .executableTarget(
            name: "SketchyBarStudio",
            dependencies: ["CSketchyBar", "CLua"],
            path: "Sources/SketchyBarStudio"
        ),
        .testTarget(
            name: "SketchyBarStudioTests",
            dependencies: ["SketchyBarStudio", "CSketchyBar", "CSketchyBarTestSupport", "CLua"],
            path: "Tests/SketchyBarStudioTests",
            // The golden image of the render is a file of the sources: the
            // test reads it from the tree, so it is not a resource of the
            // bundle.
            exclude: ["Fixtures"]
        )
    ]
)
