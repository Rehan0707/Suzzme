import Foundation
import AppIntents

// MARK: - Suzzme Intent Bridge

/// Thread-safe decoupling bridge connecting App Intents to Suzzme's core engines.
/// Handlers are registered at application startup by `AppEnvironment` or `SuzzmeCore`.
@MainActor
public enum SuzzmeIntentBridge {
    public nonisolated(unsafe) static var bootstrapHandler: (@MainActor @Sendable () async -> Void)? = nil
    public nonisolated(unsafe) static var questionHandler: (@MainActor @Sendable (String) async -> String)? = nil
    public nonisolated(unsafe) static var dayPlanHandler: (@MainActor @Sendable () async -> String)? = nil
    public nonisolated(unsafe) static var dailySummaryHandler: (@MainActor @Sendable () async -> String)? = nil
    public nonisolated(unsafe) static var draftReplyHandler: (@MainActor @Sendable (String) async -> String)? = nil
    public nonisolated(unsafe) static var proofreadHandler: (@MainActor @Sendable (String) async -> String)? = nil
    public nonisolated(unsafe) static var zoomMeetingHandler: (@MainActor @Sendable () async -> String)? = nil

    private static func ensureReady() async {
        if questionHandler == nil {
            await bootstrapHandler?()
        }
    }

    public static func handleQuestion(_ question: String) async -> String {
        await ensureReady()
        if let handler = questionHandler {
            return await handler(question)
        }
        return "Suzzme is ready. Open Suzzme to explore your day."
    }

    public static func planMyDay() async -> String {
        await ensureReady()
        if let handler = dayPlanHandler {
            return await handler()
        }
        return "Your daily plan is ready in Suzzme."
    }

    public static func getDailySummary() async -> String {
        await ensureReady()
        if let handler = dailySummaryHandler {
            return await handler()
        }
        return "No daily summary is available right now. Open Suzzme to refresh your sources."
    }

    public static func draftReply(for collaborator: String) async -> String {
        await ensureReady()
        if let handler = draftReplyHandler {
            return await handler(collaborator)
        }
        return "Couldn't find an active thread for \(collaborator). Check Suzzme for recent messages."
    }

    public static func proofread(text: String) async -> String {
        await ensureReady()
        if let handler = proofreadHandler {
            return await handler(text)
        }
        return text
    }

    public static func prepareZoomMeeting() async -> String {
        await ensureReady()
        if let handler = zoomMeetingHandler {
            return await handler()
        }
        return "No upcoming Zoom meetings found on your calendar."
    }
}

// MARK: - Siri App Intents

/// Conversational Q&A grounded in private sources (WhatsApp, Gmail, Calendar, Notes).
/// Siri answers directly with cited facts and communication context.
struct AskSuzzmeIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Suzzme"
    static let description = IntentDescription("Ask Suzzme a question grounded in your personal sources.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Question")
    var question: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = await SuzzmeIntentBridge.handleQuestion(question)
        return .result(dialog: IntentDialog(stringLiteral: answer))
    }
}

/// Day planning intent for Siri and Spotlight.
/// Synthesizes The One Thing priority objective and actionable forward next steps.
struct PlanMyDayIntent: AppIntent {
    static let title: LocalizedStringResource = "Plan My Day"
    static let description = IntentDescription("Plan today's focus objective and next steps with Suzzme.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let plan = await SuzzmeIntentBridge.planMyDay()
        return .result(dialog: IntentDialog(stringLiteral: plan))
    }
}

/// Fetches today's dynamic, time-adjusted daily summary.
struct GetDailySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Daily Summary"
    static let description = IntentDescription("Hear your current Suzzme Daily Summary.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let summary = await SuzzmeIntentBridge.getDailySummary()
        return .result(dialog: IntentDialog(stringLiteral: summary))
    }
}

/// Drafts a contextual, channel-appropriate reply for a collaborator using Learning Buddy.
struct DraftReplyIntent: AppIntent {
    static let title: LocalizedStringResource = "Draft Reply"
    static let description = IntentDescription("Draft a contextual reply for a collaborator with Suzzme.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Collaborator")
    var collaborator: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let draft = await SuzzmeIntentBridge.draftReply(for: collaborator)
        return .result(dialog: IntentDialog(stringLiteral: draft))
    }
}

/// Proofreads text with on-device Apple Intelligence.
struct ProofreadTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Proofread Text"
    static let description = IntentDescription("Proofread text with Suzzme's on-device intelligence.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Text to Proofread")
    var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let proofread = await SuzzmeIntentBridge.proofread(text: text)
        return .result(dialog: IntentDialog(stringLiteral: proofread))
    }
}

/// Prepares for an upcoming or active Zoom meeting.
struct PrepareZoomMeetingIntent: AppIntent {
    static let title: LocalizedStringResource = "Prepare Zoom Meeting"
    static let description = IntentDescription("Prepare for your upcoming or active Zoom meeting.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let brief = await SuzzmeIntentBridge.prepareZoomMeeting()
        return .result(dialog: IntentDialog(stringLiteral: brief))
    }
}
