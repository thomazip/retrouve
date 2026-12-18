// swift-tools-version: 6.0
// App nativo do Retrouve (SwiftUI). Compila só com as ferramentas de linha de comando: ./build.sh
import PackageDescription

let package = Package(
    name: "Retrouve",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Retrouve",
            path: "Sources/Retrouve",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
