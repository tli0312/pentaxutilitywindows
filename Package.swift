// swift-tools-version:5.9
//
// PentaxUtility for Windows: the Swift engine. The camera protocol, the
// tethering loop and the measuring code build straight from the Mac app's
// sources in upstream/ (copied at a release tag by scripts/sync-upstream.sh);
// the targets under Sources/ are the Windows parts. The WinUI 3 app in App/
// calls the engine through PentaxCore.dll.

import PackageDescription

// The runner's Visual Studio STL can be newer than the clang that ships with
// Swift; its version check is only a guard, so it is switched off.
let stlMismatch: CXXSetting = .define("_ALLOW_COMPILER_AND_STL_VERSION_MISMATCH")

let libRawSettings: [CXXSetting] = [
    stlMismatch,
    .define("LIBRAW_NODLL"),
    .define("_CRT_SECURE_NO_WARNINGS"),
    .define("NOMINMAX"),
]

let testable: [SwiftSetting] = [.unsafeFlags(["-enable-testing"])]

let package = Package(
    name: "PentaxUtilityWindows",
    products: [
        .library(name: "PentaxCore", type: .dynamic, targets: ["PentaxCore"]),
        .executable(name: "RunTests", targets: ["RunTests"]),
        .executable(name: "pentaxcli", targets: ["pentaxcli"]),
    ],
    targets: [
        // From the Mac app, unchanged. The Mac app's tests reach inside these
        // two with @testable, so they are built for testing in release too.
        .target(name: "PTPKit", path: "upstream/Sources/PTPKit", swiftSettings: testable),
        .target(name: "ImageKit", dependencies: ["CryptoKit"], path: "upstream/Sources/ImageKit", swiftSettings: testable),

        // Apple's CryptoKit doesn't exist on Windows. This module of the same
        // name has the HMAC-SHA256 that ImageKit's body IDs use.
        .target(name: "CryptoKit", path: "Sources/CryptoKitShim"),

        // LibRaw 0.22.3 (LGPL 2.1), unchanged, behind the Mac app's C bridge.
        .target(
            name: "LibRawBridge",
            path: "upstream/ThirdParty",
            exclude: [
                "LibRaw/src/Makefile",
                "LibRaw/src/postprocessing/postprocessing_ph.cpp",
                "LibRaw/src/preprocessing/preprocessing_ph.cpp",
                "LibRaw/src/write/write_ph.cpp",
            ],
            sources: ["LibRaw/src", "LibRawBridge/LibRawBridge.cpp"],
            publicHeadersPath: "LibRawBridge/include",
            cxxSettings: libRawSettings + [
                .headerSearchPath("LibRaw"),
                .unsafeFlags(["-w"]),
            ],
            linkerSettings: [.linkedLibrary("ws2_32", .when(platforms: [.windows]))]
        ),

        // JPEG and PNG decoding (stb_image) and RAW rendering through LibRaw,
        // standing in for ImageIO and Core Image.
        .target(
            name: "ImagingBridge",
            dependencies: ["LibRawBridge"],
            path: "Sources/ImagingBridge",
            exclude: ["stb"],
            publicHeadersPath: "include",
            cxxSettings: libRawSettings + [
                .headerSearchPath("../../upstream/ThirdParty/LibRaw"),
                .headerSearchPath("."),
                .unsafeFlags(["-w"]),
            ]
        ),

        // The Mac's ToolKit files that build as they are (Upstream/, copied by
        // the sync script), plus Windows versions of PhotoPixels.
        .target(
            name: "ToolKit",
            dependencies: ["PTPKit", "ImageKit", "ImagingBridge"],
            path: "Sources/ToolKit",
            exclude: ["Upstream/README.md"]
        ),

        // Raw PTP through Windows Portable Devices (C++ and COM).
        .target(
            name: "WPDBridge",
            path: "Sources/WPDBridge",
            publicHeadersPath: "include",
            cxxSettings: [stlMismatch, .define("UNICODE"), .define("_UNICODE"), .define("NOMINMAX")],
            linkerSettings: [
                .linkedLibrary("PortableDeviceGUIDs", .when(platforms: [.windows])),
                .linkedLibrary("ole32", .when(platforms: [.windows])),
                .linkedLibrary("oleaut32", .when(platforms: [.windows])),
                .linkedLibrary("setupapi", .when(platforms: [.windows])),
            ]
        ),

        // Finding and opening the camera on Windows, the WPD transport and
        // the log: the Windows counterpart of the Mac's CameraKit.
        .target(name: "CameraKitWin", dependencies: ["PTPKit", "WPDBridge"], path: "Sources/CameraKitWin"),

        // The app's state and the tools' work, ported from the Mac app's
        // CameraSession and tool models, published to the WinUI app as JSON.
        .target(
            name: "AppCore",
            dependencies: ["PTPKit", "ImageKit", "ToolKit", "CameraKitWin", "ImagingBridge", "LibRawBridge"],
            path: "Sources/AppCore"
        ),

        // PentaxCore.dll: the C functions the WinUI app calls.
        .target(name: "PentaxCore", dependencies: ["AppCore"], path: "Sources/PentaxCore"),

        // A command-line tool on the same engine, for testing with a camera
        // without the app: `pentaxcli`.
        .executableTarget(name: "pentaxcli", dependencies: ["AppCore", "CameraKitWin", "PTPKit", "ToolKit", "ImageKit", "ImagingBridge", "LibRawBridge"], path: "Sources/pentaxcli"),

        // The Mac app's tests, run as a program: `swift run RunTests`.
        .executableTarget(
            name: "RunTests",
            dependencies: ["PTPKit", "ImageKit", "ToolKit"],
            path: "upstream/Tests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
