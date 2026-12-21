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

let package = Package(
    name: "PentaxUtilityWindows",
    products: [
        .executable(name: "RunTests", targets: ["RunTests"]),
    ],
    targets: [
        // From the Mac app, unchanged.
        .target(name: "PTPKit", path: "upstream/Sources/PTPKit"),
        .target(name: "ImageKit", dependencies: ["CryptoKit"], path: "upstream/Sources/ImageKit"),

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

        // The Mac app's tests, run as a program: `swift run RunTests`.
        .executableTarget(
            name: "RunTests",
            dependencies: ["PTPKit", "ImageKit", "ToolKit"],
            path: "upstream/Tests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
