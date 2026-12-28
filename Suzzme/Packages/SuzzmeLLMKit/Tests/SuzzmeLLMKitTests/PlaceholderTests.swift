import Testing
@testable import SuzzmeLLMKit

@Test func testSmolModelTiers() {
    let tiers = SmolModelTier.allCases
    #expect(tiers.contains(.smol135M))
    #expect(tiers.contains(.smol360M))
    #expect(tiers.contains(.smol17B))

    #expect(SmolModelTier.smol135M.rawValue == "mlx-community/SmolLM2-135M-Instruct")
    #expect(SmolModelTier.smol360M.rawValue == "mlx-community/SmolLM2-360M-Instruct")
    #expect(SmolModelTier.smol17B.rawValue == "mlx-community/SmolLM2-1.7B-Instruct")

    #expect(!SmolModelTier.smol17B.memoryFootprint.isEmpty)
    #expect(!SmolModelTier.smol17B.cacheDirectoryName.isEmpty)
}

@Test func testRunnerInitialState() async {
    let runner = LocalLLMRunner(defaultTier: .smol360M)
    let isLoaded = await runner.isLoaded
    #expect(!isLoaded)
    let progress = await runner.progress
    #expect(progress == 0.0)
    let tier = await runner.tier
    #expect(tier == .smol360M)
    let isDownloading = await runner.isDownloading
    #expect(!isDownloading)
}

@Test func testRunnerTierSwitching() async {
    let runner = LocalLLMRunner(defaultTier: .smol17B)
    await runner.setTier(.smol135M)
    let tier = await runner.tier
    #expect(tier == .smol135M)
}
