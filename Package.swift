// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Hover",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DiveKit", targets: ["DiveKit"]),
        .executable(name: "Hover", targets: ["Hover"]),
        .executable(name: "hover-bench", targets: ["HoverBench"]),
    ],
    targets: [
        // The same as in scripts/sparkle.sh.
        .binaryTarget(
            name: "Sparkle", url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"),
        .target(name: "DiveKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        // SwiftPM takes the `@main` of the Windows app for the one of the Mac, even behind `#if`.
        .executableTarget(name: "Hover", dependencies: ["DiveKit", "Sparkle"], exclude: ["Windows"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "HoverBench", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DiveKitTests", dependencies: ["DiveKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

#if os(Windows)
    // Sources/Windows gives the shared code the Apple modules it imports, over Win32.
    let system = [
        "ole32", "oleaut32", "uiautomationcore", "user32", "dwmapi", "version", "shlwapi", "shell32", "advapi32", "winhttp", "ws2_32", "gdi32", "windowscodecs",
        "windowsapp", "avrt", "crypt32", "mf", "mfplat", "mfreadwrite", "mfuuid", "msdmo", "dmoguids", "wmcodecdspuuid", "sapi", "strmiids", "oleacc",
        "userenv", "elscore", "d2d1", "d3d11", "dcomp", "dwrite", "shcore", "wintrust", "dxguid", "dxgi", "imm32", "comctl32", "comdlg32",
    ]
    let apple = [
        "AppKit", "ApplicationServices", "AudioToolbox", "AVFAudio", "AVFoundation", "CoreAudio", "CoreGraphics", "CoreImage", "CoreMedia", "CoreML",
        "CoreText", "CoreVideo", "Darwin", "ImageIO", "JavaScriptCore", "NaturalLanguage", "Network", "os", "QuartzCore", "ScreenCaptureKit", "Security",
        "simd", "SwiftUI",
        "UniformTypeIdentifiers", "VideoToolbox", "Vision",
    ]
    let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
    package.products = [.library(name: "DiveKit", targets: ["DiveKit"]), .executable(name: "Hover", targets: ["Hover"])]
    package.targets =
        [
            .target(name: "Carbon", path: "Sources/Windows/Carbon"),
            .target(
                name: "CHoverWin", path: "Sources/Windows/CHoverWin", cxxSettings: [.define("UNICODE"), .define("_UNICODE")],
                linkerSettings: system.map { .linkedLibrary($0) }),
            .target(name: "MacCompat", dependencies: ["Carbon", "CHoverWin"], path: "Sources/Windows/MacCompat", swiftSettings: v5),
            .target(
                name: "CryptoKit", path: "Sources/Windows/Apple/CryptoKit", swiftSettings: v5, linkerSettings: [.linkedLibrary("bcrypt")]),
            .target(
                name: "DiveKit", dependencies: ["Carbon", "CHoverWin", "CryptoKit"] + apple.map { .init(stringLiteral: $0) },
                exclude: [
                    "Audio/ParakeetCoreML.swift", "Audio/ParakeetFiles.swift", "Audio/SileroVAD.swift", "Audio/SmartTurn.swift", "Audio/VoiceIO.swift",
                    "Input/AppScript.swift", "Model/MacSeal.swift", "Screen/Camera.swift",
                ], swiftSettings: v5),
            .executableTarget(
                name: "Hover", dependencies: ["CryptoKit", "DiveKit", "HoverSandbox"],
                exclude: [
                    "LinkReview.swift", "MadeTools.swift", "MenuBarIcon.swift", "Setup/LegalPage.swift", "Setup/MenuPage.swift", "Setup/ModelVoicePage.swift",
                    "Setup/OwnServerViews.swift",
                    "Setup/Permissions.swift",
                    "Setup/SetupMotion.swift", "Setup/SetupTheme.swift", "Setup/SetupViews.swift", "Setup/SetupWindow.swift", "UninstallHover.swift",
                    "Updater.swift", "WindowControls.swift", "main.swift",
                ], swiftSettings: v5),
            .executableTarget(
                name: "HoverSandbox", path: "Sources/Windows/HoverSandbox", exclude: ["quickjs"], cSettings: [.define("_CRT_SECURE_NO_WARNINGS")],
                linkerSettings: [.linkedLibrary("advapi32"), .linkedLibrary("ws2_32")]),
            .executableTarget(
                name: "SelfTest", dependencies: ["CryptoKit", "DiveKit", "HoverSandbox"], path: "Tests/SelfTest", swiftSettings: v5,
                linkerSettings: [.linkedLibrary("bcrypt")]),
            .executableTarget(name: "CompatCheck", dependencies: ["CryptoKit", "MacCompat"], path: "Tests/Windows/CompatCheck", swiftSettings: v5),
        ] + apple.map { .target(name: $0, dependencies: ["MacCompat"], path: "Sources/Windows/Apple/" + $0, swiftSettings: v5) }
    package.cxxLanguageStandard = .cxx20
#endif

#if os(Linux)
    // As for Windows, over X11: Sources/Linux holds what differs, and the files of Sources/Windows that name no Windows do the rest.
    let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
    let apple = [
        "AppKit", "ApplicationServices", "AudioToolbox", "AVFAudio", "AVFoundation", "CoreAudio", "CoreGraphics", "CoreImage", "CoreMedia", "CoreML",
        "CoreText", "CoreVideo", "Darwin", "ImageIO", "JavaScriptCore", "NaturalLanguage", "Network", "os", "QuartzCore", "ScreenCaptureKit", "Security",
        "simd", "SwiftUI", "UniformTypeIdentifiers", "VideoToolbox", "Vision",
    ]
    func ask(_ what: String) -> [String] {
        let run = Context.environment["HOVER_PKG_" + what] ?? ""
        return run.split(separator: " ").map(String.init)
    }
    package.products = [
        .library(name: "DiveKit", targets: ["DiveKit"]),
        .executable(name: "Hover", targets: ["Hover"]),
        .executable(name: "hover-run", targets: ["HoverRun"]),
    ]
    let shared = [
        "Accessibility", "AttributedString", "Canvas", "Capture", "Common", "CoreFoundation", "EventTypes", "Images", "Layers", "Monitors", "Pasteboard",
        "Paths", "Reading", "Screens", "Sound", "TextView", "URLSession", "Views", "WindowList",
    ]
    package.targets =
        [
            .target(name: "Carbon", path: "Sources/Windows/Carbon"),
            .target(
                name: "CHoverWin", path: "Sources/Linux/CHover",
                // What is static stays until the end: a thread still at work when the app quits would read it after it is destroyed.
                cxxSettings: [
                    .headerSearchPath("../../Windows/CHoverWin/include"), .unsafeFlags(ask("CFLAGS") + ["-fno-c++-static-destructors"]),
                ],
                linkerSettings: [.unsafeFlags(ask("LIBS")), .linkedLibrary("cld2"), .linkedLibrary("dl")]),
            .target(name: "WinSDK", dependencies: ["CHoverWin"], path: "Sources/Linux/WinSDK", swiftSettings: v5),
            .target(
                name: "MacCompat", dependencies: ["Carbon", "CHoverWin", "WinSDK"], path: "Sources",
                sources: ["Linux/MacCompat"] + shared.map { "Windows/MacCompat/" + $0 + ".swift" }, swiftSettings: v5),
            .target(name: "CryptoKit", dependencies: ["CHoverWin"], path: "Sources/Linux/CryptoKit", swiftSettings: v5),
            .target(
                name: "DiveKit", dependencies: ["Carbon", "CHoverWin", "CryptoKit"] + apple.map { .init(stringLiteral: $0) },
                exclude: [
                    "Audio/ParakeetCoreML.swift", "Audio/ParakeetFiles.swift", "Audio/SileroVAD.swift", "Audio/SmartTurn.swift", "Audio/VoiceIO.swift",
                    "Input/AppScript.swift", "Model/MacSeal.swift", "Screen/Camera.swift",
                ], swiftSettings: v5),
            .executableTarget(
                name: "Hover", dependencies: ["CryptoKit", "DiveKit", "HoverSandbox"],
                exclude: [
                    "LinkReview.swift", "MadeTools.swift", "MenuBarIcon.swift", "Setup/LegalPage.swift", "Setup/MenuPage.swift", "Setup/ModelVoicePage.swift",
                    "Setup/OwnServerViews.swift",
                    "Setup/Permissions.swift",
                    "Setup/SetupMotion.swift", "Setup/SetupTheme.swift", "Setup/SetupViews.swift", "Setup/SetupWindow.swift", "UninstallHover.swift",
                    "Updater.swift", "WindowControls.swift", "main.swift",
                ], swiftSettings: v5),
            .executableTarget(name: "HoverRun", dependencies: ["DiveKit"], path: "Sources/Linux/HoverRun", swiftSettings: v5),
            .executableTarget(name: "HoverSandbox", path: "Sources/Windows/HoverSandbox", exclude: ["quickjs"], linkerSettings: [.linkedLibrary("m")]),
            .executableTarget(name: "SelfTest", dependencies: ["CryptoKit", "DiveKit", "HoverSandbox"], path: "Tests/SelfTest", swiftSettings: v5),
            .executableTarget(name: "CompatCheck", dependencies: ["CryptoKit", "MacCompat"], path: "Tests/Windows/CompatCheck", swiftSettings: v5),
        ] + apple.map { .target(name: $0, dependencies: ["MacCompat"], path: "Sources/Windows/Apple/" + $0, swiftSettings: v5) }
    package.cxxLanguageStandard = .cxx20
#endif
