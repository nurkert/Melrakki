// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-or-later
import PackageDescription

let package = Package(
  name: "app_player",
  platforms: [.iOS("15.0"), .macOS("12.0")],
  products: [.library(name: "app-player", targets: ["app_player"])],
  dependencies: [.package(name: "FlutterFramework", path: "../FlutterFramework")],
  targets: [
    .target(
      name: "app_player",
      dependencies: [.product(name: "FlutterFramework", package: "FlutterFramework")])
  ]
)
