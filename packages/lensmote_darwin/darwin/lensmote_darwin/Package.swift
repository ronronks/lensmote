// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "lensmote_darwin",
  platforms: [.iOS("16.0"), .macOS("12.0")],
  products: [.library(name: "lensmote-darwin", targets: ["lensmote_darwin"])],
  targets: [.target(name: "lensmote_darwin")]
)
