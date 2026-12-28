import Foundation
import Contacts
import NaturalLanguage

@main
struct ZoomAndSiriChecks {
    static func main() async {
        print("Running Suzzme Zoom Meeting AI & Siri App Intents Checks...")
        var passed = 0
        var failed = 0

        func check(_ condition: Bool, _ name: String) {
            if condition {
                passed += 1
                print("PASS \(name)")
            } else {
                failed += 1
                print("FAIL \(name)")
            }
        }

        let zoomEngine = ZoomMeetingIntelligenceEngine()

        // 1. Link & Credential Parsing
        let sampleURL = "Join Zoom Meeting\nhttps://us02web.zoom.us/j/9876543210?pwd=testPasscode123\nMeeting ID: 987 654 3210"
        let creds = zoomEngine.extractZoomCredentials(from: sampleURL)
        check(creds.url?.absoluteString == "https://us02web.zoom.us/j/9876543210?pwd=testPasscode123", "Extracts exact Zoom join URL")
        check(creds.meetingID == "9876543210", "Extracts clean Zoom meeting ID")
        check(creds.passcode == "testPasscode123", "Extracts passcode from query parameter")

        let bodyTextWithPass = "Zoom link: https://zoom.us/j/1122334455\nPasscode: SecurePass99\nTopic: Sprint Review"
        let creds2 = zoomEngine.extractZoomCredentials(from: bodyTextWithPass)
        check(creds2.meetingID == "1122334455", "Extracts meeting ID from standard zoom.us link")
        check(creds2.passcode == "SecurePass99", "Extracts passcode from text body")

        // 2. Ingesting Events & Next Meeting
        let now = Date.now
        let calendarEvent = InformationEvent(
            id: UUID(),
            source: .calendar,
            externalID: "cal-zoom-1",
            kind: .eventUpdate,
            title: "Q4 Roadmap Sync",
            location: "https://zoom.us/j/5566778899?pwd=roadmapPassword",
            entities: ["Alex"],
            sourceUpdatedAt: now,
            observedAt: now,
            effectiveAt: now.addingTimeInterval(900), // in 15 mins
            effectiveUntil: now.addingTimeInterval(2700),
            expiresAt: now.addingTimeInterval(86400),
            sensitivity: .personal,
            fingerprint: "cal-zoom-1-fp",
            objectState: .active,
            supersedes: nil,
            isSuperseded: false,
            normalizationVersion: 1
        )

        let normalEvent = InformationEvent(
            id: UUID(),
            source: .calendar,
            externalID: "cal-normal-1",
            kind: .eventUpdate,
            title: "Coffee with friend",
            location: "Downtown Cafe",
            entities: [],
            sourceUpdatedAt: now,
            observedAt: now,
            effectiveAt: now.addingTimeInterval(3600),
            effectiveUntil: now.addingTimeInterval(5400),
            expiresAt: now.addingTimeInterval(86400),
            sensitivity: .personal,
            fingerprint: "cal-normal-1-fp",
            objectState: .active,
            supersedes: nil,
            isSuperseded: false,
            normalizationVersion: 1
        )

        let ingested = await zoomEngine.ingest(events: [calendarEvent, normalEvent], now: now)
        check(ingested.count == 1, "Ingests Zoom calendar event and filters out non-Zoom events")
        check(ingested.first?.title == "Q4 Roadmap Sync", "Preserves meeting title")
        check(ingested.first?.isUpcomingSoon == true, "Detects meeting is starting within 30 minutes")

        let nextMeeting = await zoomEngine.nextMeeting(now: now)
        check(nextMeeting?.title == "Q4 Roadmap Sync", "nextMeeting identifies upcoming Zoom call")

        // 3. Pre-Meeting Briefing with Correlated Insights
        let alexInsight = LearnedSourceInsight(
            source: .whatsapp,
            sourceTitle: "Alex WhatsApp Thread",
            collaborator: "Alex",
            topic: "Architecture refactoring",
            pendingAsk: "send the revised API schema",
            communicationStyle: "casual and direct",
            howToRespondGuidance: "Keep reply concise.",
            confidence: 0.95,
            timestamp: now
        )

        if let next = nextMeeting {
            let brief = await zoomEngine.prepareBriefing(for: next, insights: [alexInsight])
            check(brief.meeting.title == "Q4 Roadmap Sync", "Brief references correct meeting")
            check(brief.attendeeHighlights.contains(where: { $0.contains("Alex") }), "Highlights attendee Alex")
            check(brief.whatToRemember.contains(where: { $0.contains("Architecture refactoring") }), "Correlates prior WhatsApp topic for attendee")
            check(brief.pendingAsks.contains(where: { $0.contains("revised API schema") }), "Surfaces pending ask for the Zoom meeting")
        }

        // 4. Post-Meeting Action Item Extraction
        let sampleNotes = """
        Discussed Q4 milestones with Alex.
        I will send the finalized schema document by end of day.
        Alex to review the security architecture before Friday.
        Team agreed on GraphQL migration.
        """

        let extractedActions = await zoomEngine.extractActionItems(from: sampleNotes, meetingTitle: "Q4 Roadmap Sync", now: now)
        check(extractedActions.count >= 2, "Extracts action items from meeting notes")
        let userAction = extractedActions.first { $0.isUserCommitment }
        check(userAction != nil, "Identifies user commitment ('I will send...')")
        check(userAction?.actionText.contains("finalized schema") == true, "Captures exact user commitment text")

        let forwardPlans = zoomEngine.forwardActionPlans(from: extractedActions)
        check(forwardPlans.count == extractedActions.count, "Converts Zoom action items to LearningBuddy forward action plans")
        check(forwardPlans.first?.category == .createReminder || forwardPlans.first?.category == .followUp, "Assigns actionable category to forward plan")

        // 5. SuzzmeIntentBridge Tests
        await MainActor.run {
            SuzzmeIntentBridge.questionHandler = { q in "Answer to: \(q)" }
            SuzzmeIntentBridge.dayPlanHandler = { "The One Thing: Ship App Intents." }
            SuzzmeIntentBridge.dailySummaryHandler = { "Good evening. All clear today." }
            SuzzmeIntentBridge.draftReplyHandler = { c in "Draft for \(c): Done." }
            SuzzmeIntentBridge.proofreadHandler = { t in "Proofread: \(t)" }
            SuzzmeIntentBridge.zoomMeetingHandler = { "Zoom meeting: Q4 Roadmap Sync in 15m." }
        }

        let qAnswer = await SuzzmeIntentBridge.handleQuestion("What's next?")
        check(qAnswer == "Answer to: What's next?", "Intent bridge routes question to handler")

        let dayPlan = await SuzzmeIntentBridge.planMyDay()
        check(dayPlan.contains("The One Thing"), "Intent bridge routes day planning")

        let summary = await SuzzmeIntentBridge.getDailySummary()
        check(summary.contains("Good evening"), "Intent bridge routes daily summary")

        let reply = await SuzzmeIntentBridge.draftReply(for: "Alex")
        check(reply.contains("Draft for Alex"), "Intent bridge routes reply drafting")

        let proof = await SuzzmeIntentBridge.proofread(text: "Helo wrld")
        check(proof.contains("Proofread"), "Intent bridge routes proofreading")

        let zoomSiri = await SuzzmeIntentBridge.prepareZoomMeeting()
        check(zoomSiri.contains("Q4 Roadmap Sync"), "Intent bridge routes Zoom meeting preparation")

        // 7. Intent Bridge Fallbacks
        await MainActor.run {
            SuzzmeIntentBridge.questionHandler = nil
            SuzzmeIntentBridge.zoomMeetingHandler = nil
        }
        let fallbackQ = await SuzzmeIntentBridge.handleQuestion("Hello")
        check(fallbackQ.contains("Suzzme is ready"), "Intent bridge falls back gracefully when handler is unset")

        let fallbackZoom = await SuzzmeIntentBridge.prepareZoomMeeting()
        check(fallbackZoom.contains("No upcoming Zoom meetings"), "Zoom bridge falls back gracefully when handler is unset")

        print("Finished Suzzme Zoom Meeting AI & Siri App Intents Checks.")
        print("Passed: \(passed), Failed: \(failed)")
        if failed > 0 {
            exit(1)
        }
    }
}
