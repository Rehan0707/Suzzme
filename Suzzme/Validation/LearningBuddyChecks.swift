import Foundation
import Contacts

@main
enum LearningBuddyChecks {
    static func main() async {
        print("Running Suzzme Learning Buddy Behavioral Checks...")
        var passed = 0
        var failed = 0

        func assert(_ condition: Bool, _ name: String) {
            if condition {
                print("PASS \(name)")
                passed += 1
            } else {
                print("FAIL \(name)")
                failed += 1
            }
        }

        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("learning_buddy_test_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let engine = LearningBuddyEngine(storageURL: tempURL)
        let now = Date()

        // 1. Initial State
        let initialInsights = await engine.currentInsights()
        let initialPlans = await engine.currentActionPlans()
        assert(initialInsights.isEmpty, "Initial state has empty insights")
        assert(initialPlans.isEmpty, "Initial state has empty action plans")

        // 2. Learning from WhatsApp
        let whatsappEvent = InformationEvent(
            id: UUID(),
            source: .whatsapp,
            externalID: "wa:12345",
            kind: .generalUpdate,
            title: "Alex: Can you please review the investor deck before tomorrow?",
            location: "",
            entities: ["Alex"],
            sourceUpdatedAt: now.addingTimeInterval(-1800),
            observedAt: now,
            effectiveAt: nil,
            effectiveUntil: nil,
            expiresAt: now.addingTimeInterval(86400),
            sensitivity: .personal,
            fingerprint: "wa-deck-1",
            objectState: .active,
            supersedes: nil,
            isSuperseded: false,
            normalizationVersion: 1
        )

        let learnedAfterWA = await engine.learn(events: [whatsappEvent], now: now)
        assert(learnedAfterWA.count == 1, "Learned 1 insight from WhatsApp")
        let waInsight = learnedAfterWA.first!
        assert(waInsight.collaborator == "Alex", "Resolved collaborator Alex from WhatsApp")
        assert(waInsight.pendingAsk != nil, "Identified pending ask in WhatsApp message")
        assert(waInsight.source == .whatsapp, "Attributed source as WhatsApp")
        assert(waInsight.howToRespondGuidance.contains("WhatsApp"), "Formulated how to respond guidance for WhatsApp")

        // 3. Learning from Gmail (with low-priority filter)
        let spamEvent = InformationEvent(
            id: UUID(),
            source: .gmail,
            externalID: "gmail:newsletter",
            kind: .emailUpdate,
            title: "Weekly digest and newsletter for developers",
            location: "",
            entities: ["newsletter@example.com"],
            sourceUpdatedAt: now.addingTimeInterval(-3600),
            observedAt: now,
            effectiveAt: nil,
            effectiveUntil: nil,
            expiresAt: now.addingTimeInterval(86400),
            sensitivity: .personal,
            fingerprint: "gmail-spam-1",
            objectState: .active,
            supersedes: nil,
            isSuperseded: false,
            normalizationVersion: 1
        )

        let realEmailEvent = InformationEvent(
            id: UUID(),
            source: .gmail,
            externalID: "gmail:sarah-q3",
            kind: .emailUpdate,
            title: "Q3 Financials review · Please send updated numbers",
            location: "",
            entities: ["Sarah"],
            sourceUpdatedAt: now.addingTimeInterval(-2400),
            observedAt: now,
            effectiveAt: nil,
            effectiveUntil: nil,
            expiresAt: now.addingTimeInterval(86400),
            sensitivity: .personal,
            fingerprint: "gmail-sarah-1",
            objectState: .active,
            supersedes: nil,
            isSuperseded: false,
            normalizationVersion: 1
        )

        let learnedAfterEmail = await engine.learn(events: [whatsappEvent, spamEvent, realEmailEvent], now: now)
        assert(learnedAfterEmail.count == 2, "Bulk newsletter was excluded, real email admitted")
        let gmailInsight = learnedAfterEmail.first(where: { $0.source == .gmail })!
        assert(gmailInsight.collaborator == "Sarah", "Resolved collaborator Sarah from Gmail")
        assert(gmailInsight.howToRespondGuidance.contains("Gmail"), "Formulated how to respond guidance for Gmail")

        // 4. Learning from Granola Meeting Notes
        let granolaEvent = InformationEvent(
            id: UUID(),
            source: .granola,
            externalID: "granola:design-sync",
            kind: .eventUpdate,
            title: "Product Design Sync",
            location: "Finalize mobile companion UI specs by Friday",
            entities: ["David", "meeting", "granola"],
            sourceUpdatedAt: now.addingTimeInterval(-7200),
            observedAt: now,
            effectiveAt: now.addingTimeInterval(-7200),
            effectiveUntil: now.addingTimeInterval(-3600),
            expiresAt: now.addingTimeInterval(86400),
            sensitivity: .personal,
            fingerprint: "granola-sync-1",
            objectState: .active,
            supersedes: nil,
            isSuperseded: false,
            normalizationVersion: 1
        )

        let learnedAfterGranola = await engine.learn(events: [whatsappEvent, realEmailEvent, granolaEvent], now: now)
        assert(learnedAfterGranola.count == 3, "Granola meeting insight admitted")
        let granolaInsight = learnedAfterGranola.first(where: { $0.source == .granola })!
        assert(granolaInsight.topic == "Product Design Sync", "Granola meeting topic extracted")
        assert(granolaInsight.howToRespondGuidance.contains("meeting"), "Granola response guidance grounded in meeting context")

        // 5. Forward Planning ("plans the further things")
        let plans = await engine.currentActionPlans()
        assert(!plans.isEmpty, "Plans further things from learned insights")
        assert(plans.contains { $0.category == .replyMessage && $0.collaborator == "Alex" }, "Generated reply action plan for Alex")
        assert(plans.contains { $0.category == .replyMessage && $0.collaborator == "Sarah" }, "Generated reply action plan for Sarah")

        let alexPlan = plans.first { $0.collaborator == "Alex" }!
        assert(alexPlan.suggestedResponse != nil, "Pre-filled suggested response for Alex")
        assert(alexPlan.suggestedResponse!.contains("Alex"), "Suggested response addresses Alex naturally")

        // 6. Query Identification
        assert(await engine.isLearningBuddyQuery("What should I do next?"), "Recognized 'What should I do next?' query")
        assert(await engine.isLearningBuddyQuery("Plan the further things"), "Recognized 'Plan the further things' query")
        assert(await engine.isLearningBuddyQuery("What are my next steps?"), "Recognized 'What are my next steps?' query")
        assert(await engine.isLearningBuddyQuery("How should I respond to Alex?"), "Recognized 'How should I respond to Alex?' query")
        assert(await engine.isLearningBuddyQuery("What did Sarah ask for?"), "Recognized 'What did Sarah ask for?' query")
        assert(!(await engine.isLearningBuddyQuery("What is the weather today?")), "Excluded unrelated question")

        // 7. Source-Grounded Reply Advice ("how to respond according to the sources")
        if let alexReply = await engine.handleQuery("How should I respond to Alex?") {
            assert(alexReply.text.contains("Alex"), "Response mentions Alex")
            assert(alexReply.text.contains("WhatsApp"), "Response cites WhatsApp source provenance")
            assert(alexReply.text.contains("guidance"), "Response provides communication guidance")
            assert(!alexReply.nextActions.isEmpty, "Provides next action buttons for Alex response")
        } else {
            assert(false, "Failed to handle 'How should I respond to Alex?'")
        }

        // 8. Forward Planning Query Handling ("plans the further things")
        if let planResult = await engine.handleQuery("What should I do next?") {
            assert(planResult.text.contains("Alex") || planResult.text.contains("Sarah"), "Forward plan lists active collaborator tasks")
            assert(!planResult.nextActions.isEmpty, "Forward plan provides 1-tap next action pills")
        } else {
            assert(false, "Failed to handle 'What should I do next?'")
        }

        // 9. Context Prompt for Model Ingestion
        let contextPrompt = await engine.contextPrompt(for: "general context")
        assert(contextPrompt.contains("WhatsApp"), "Context prompt includes WhatsApp source knowledge")
        assert(contextPrompt.contains("Sarah"), "Context prompt includes collaborator Sarah")
        assert(contextPrompt.contains("Granola"), "Context prompt includes Granola meeting knowledge")

        // 10. Suggested Next Actions Generation
        let actions = await engine.suggestedNextActions(for: "Tell me about today", responseText: "Here's your day")
        assert(actions.count >= 1, "Generated suggested next action pills")
        assert(actions.allSatisfy { $0.count <= 40 }, "All next actions are under 40 characters for button display")

        print("Finished Suzzme Learning Buddy Behavioral Checks.")
        print("Passed: \(passed), Failed: \(failed)")
        if failed > 0 {
            exit(1)
        }
    }
}
