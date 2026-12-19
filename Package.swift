// swift-tools-version: 6.0
import PackageDescription

let package = Package(
  name: "VolumeControl", platforms: [.macOS(.v15)],
  products: [
    .library(name: "AudioEngine", targets: ["AudioEngine"]),
    .executable(name: "eq", targets: ["eq"]),
    .executable(name: "VolumeControl", targets: ["VolumeControl"]),
  ],
  targets: [
    .target(name: "DSP", linkerSettings: [.linkedFramework("CoreAudio")]),
    .target(name: "AudioEngine", dependencies: ["DSP"]),
    .executableTarget(
      name: "eq", dependencies: ["AudioEngine"],
      linkerSettings: [
        .unsafeFlags([
          "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker",
          "Info.plist",
        ])
      ]),
    .executableTarget(name: "VolumeControl", dependencies: ["AudioEngine"]),
    .testTarget(name: "PanelTests", dependencies: ["VolumeControl", "AudioEngine"]),
    .testTarget(name: "AudioTests", dependencies: ["AudioEngine", "DSP"]),
  ], cxxLanguageStandard: .cxx17)
