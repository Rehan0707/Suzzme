#!/usr/bin/env python3
"""Test the exact shipping grounded-summary method with a counted model double."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
source = (root / 'Suzzme/Core/Intelligence/SuzzmeUnderstandingPipeline.swift').read_text()
start = source.index('    func summarizeGroundedFacts(')
opening = source.index('{', start)
end, depth = opening + 1, 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
method = source[start:end]
fields = source[source.index('    private struct CachedSummary'):source.index('\n    init(', source.index('    private struct CachedSummary'))]
fixture = r'''
import Foundation
import CryptoKit
struct SuzzmeGroundedSummary: Sendable { let text: String; let usedOnDeviceModel: Bool }
enum SuzzmeIntelligenceError: Error { case emptyInput, invalidOutput }
struct Capability: Sendable { var usesFoundationModels = true }
actor Model {
    var calls = 0
    var fails = false
    func capability() -> Capability { Capability() }
    func setFailure(_ value: Bool) { fails = value }
    func summarize(text: String) throws -> String {
        calls += 1
        if fails { throw SuzzmeIntelligenceError.invalidOutput }
        return "Summary: " + text
    }
}
actor Pipeline {
    let primary: Model
    init(_ model: Model) { primary = model }
__FIELDS__
__METHOD__
    func cacheCount() -> Int { groundedSummaries.count }
    func expire() {
        groundedSummaries = groundedSummaries.mapValues { CachedSummary(value: $0.value, createdAt: .distantPast) }
    }
}
@main struct Checks {
    static func main() async throws {
        let model = Model(); let pipeline = Pipeline(model)
        let first = try await pipeline.summarizeGroundedFacts("Bring a calculator.")
        let repeatResult = try await pipeline.summarizeGroundedFacts(" Bring a calculator. ")
        let once = await model.calls
        precondition(once == 1 && first.text == repeatResult.text)
        _ = try await pipeline.summarizeGroundedFacts("Bring a notebook.")
        let changed = await model.calls; precondition(changed == 2)
        await pipeline.expire()
        _ = try await pipeline.summarizeGroundedFacts("Bring a calculator.")
        let expired = await model.calls; precondition(expired == 3)
        await model.setFailure(true)
        _ = try await pipeline.summarizeGroundedFacts("Temporary failure")
        _ = try await pipeline.summarizeGroundedFacts("Temporary failure")
        let failed = await model.calls; precondition(failed == 5, "Failures must be retried")
        await model.setFailure(false)
        for i in 0..<70 { _ = try await pipeline.summarizeGroundedFacts("Message \(i)") }
        let bounded = await pipeline.cacheCount(); precondition(bounded <= 64)
        print("Grounded summary cache: 5 checks passed")
    }
}
'''.replace('__FIELDS__', fields).replace('__METHOD__', method)
with tempfile.TemporaryDirectory(prefix='SuzzmeSummaryCache-') as folder:
    path = Path(folder)
    (path / 'Checks.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', str(path / 'Checks.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
