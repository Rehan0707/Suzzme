// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SuzzmeLLMKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "SuzzmeLLMKit", targets: ["SuzzmeLLMKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", from: "3.33.0"),
        .package(url: "https://github.com/huggingface/swift-huggingface.git", from: "0.9.0"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "SuzzmeLLMKit",
            dependencies: [
                .product(name: "MLXLMCommon", package: "mlx-swift-lm", condition: .when(platforms: [.macOS])),
                .product(name: "MLXLLM", package: "mlx-swift-lm", condition: .when(platforms: [.macOS])),
                .product(name: "MLXHuggingFace", package: "mlx-swift-lm", condition: .when(platforms: [.macOS])),
                .product(name: "HuggingFace", package: "swift-huggingface", condition: .when(platforms: [.macOS])),
                .product(name: "Tokenizers", package: "swift-transformers", condition: .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "SuzzmeLLMKitTests",
            dependencies: ["SuzzmeLLMKit"]
        )
    ]
)
