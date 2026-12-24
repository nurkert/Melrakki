// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-or-later
import PackageDescription

let package = Package(
  name: "playback_prototype",
  platforms: [.iOS("15.0"), .macOS("12.0")],
  products: [.library(name: "playback-prototype", targets: ["playback_prototype"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "playback_prototype",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")])
  ]
)
