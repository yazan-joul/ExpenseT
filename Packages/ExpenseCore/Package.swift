// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ExpenseCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "ExpenseCore", targets: ["ExpenseCore"]),
    ],
    targets: [
        .target(name: "ExpenseCore"),
        .testTarget(name: "ExpenseCoreTests", dependencies: ["ExpenseCore"]),
    ]
)
