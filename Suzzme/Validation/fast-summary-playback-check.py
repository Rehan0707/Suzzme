#!/usr/bin/env python3
"""Exercise the shipping playback method against deterministic source/voice doubles."""
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
source = (root / 'Suzzme/App/AppEnvironment.swift').read_text()
start = source.index('    func speakCurrentBriefing() async {')
brace = source.index('{', start)
depth, end = 1, brace + 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1
method = source[start:end]
fixture = r'''
import Foundation
struct ProactiveLimits { static let briefingFreshness: TimeInterval = 3600 }
enum DeliveryState { case ready, stale }
struct Edition { var nextDelivery: Date }
struct Briefing {
    var edition: Edition?
    var deliveryState = DeliveryState.ready
    var narration = "A prepared summary."
    var createdAt = Date.now
    var id = UUID()
}
struct Snapshot { var briefing: Briefing? }
@MainActor final class Voice {
    var sessionID = UUID()
    var hasPendingOrPlayingSpeech = false
    var spoken: [String] = []
    var stops = 0
    func stopSpeech() { stops += 1; hasPendingOrPlayingSpeech = false }
    func speakBriefing(_ text: String, id: UUID?) { spoken.append(text); hasPendingOrPlayingSpeech = true }
}
@MainActor final class Environment {
    let voice = Voice()
    var activeAssistantRequestID: UUID?
    var isRefreshingSummaryForPlayback = false
    var playbackSummaryRefresh: Task<Void, Never>?
    var proactiveSnapshot: Snapshot? = Snapshot(briefing: Briefing())
    var isPreparingBriefing = false
    var refreshes = 0
    var presentationOwned = true
    func ownsSummaryPresentation(requestID: UUID?, voiceSessionID: UUID) -> Bool { presentationOwned && voice.sessionID == voiceSessionID }
    func prepareProactiveBriefing(showActivity: Bool = false, refresh: Bool = false) async {
        refreshes += 1
        try? await Task.sleep(for: .milliseconds(100))
        proactiveSnapshot = Snapshot(briefing: Briefing(narration: "Updated summary."))
    }
__METHOD__
}
@main @MainActor struct Checks {
    static func main() async {
        let cached = Environment()
        await cached.speakCurrentBriefing()
        precondition(cached.voice.spoken == ["A prepared summary."] && cached.refreshes == 0,
            "Cached playback must start without awaiting source work")
        try? await Task.sleep(for: .milliseconds(150))
        precondition(cached.refreshes == 1 && cached.proactiveSnapshot?.briefing?.narration == "Updated summary.")
        precondition(cached.voice.spoken.count == 1, "Background refresh must not restart speech")
        await cached.speakCurrentBriefing()
        precondition(cached.voice.stops == 1, "The second tap stops playback")
        let missing = Environment(); missing.proactiveSnapshot = nil
        await missing.speakCurrentBriefing()
        precondition(missing.refreshes == 1 && missing.voice.spoken == ["Updated summary."])
        let stale = Environment(); stale.proactiveSnapshot?.briefing?.deliveryState = .stale
        await stale.speakCurrentBriefing()
        precondition(stale.voice.spoken == ["Updated summary."], "Stale summaries must not use the fast path")
        let retired = Environment(); retired.presentationOwned = false
        await retired.speakCurrentBriefing()
        precondition(retired.voice.spoken.isEmpty && retired.refreshes == 0)
        print("Fast summary playback: 7 checks passed")
    }
}
'''.replace('__METHOD__', method)
with tempfile.TemporaryDirectory(prefix='SuzzmeFastPlayback-') as folder:
    path = Path(folder)
    (path / 'Checks.swift').write_text(fixture)
    subprocess.run(['xcrun', 'swiftc', '-swift-version', '6', '-parse-as-library', str(path / 'Checks.swift'), '-o', str(path / 'checks')], check=True)
    subprocess.run([str(path / 'checks')], check=True)
