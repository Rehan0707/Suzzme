import Foundation

/// Automatically bridges LearningBuddyEngine to IntelligenceRouter and SuzzmeCore.
/// Decoupled into this dedicated file so standalone unit tests and isolated check scripts
/// that compile only subsets of engines never fail with missing type errors.
private let _autoRegisterLearningBuddyWithRouter: Void = {
    IntelligenceRouter.learningBuddyHandler = { query in
        await LearningBuddyEngine.shared.handleQuery(query)
    }
    IntelligenceRouter.nextActionsProvider = { query, responseText in
        await LearningBuddyEngine.shared.suggestedNextActions(for: query, responseText: responseText)
    }
    SuzzmeCore.learningBuddyBackgroundLearner = { events, context in
        await LearningBuddyEngine.shared.learn(events: events, contextItems: context)
    }
}()

extension LearningBuddyEngine {
    /// Ensures hooks are registered with IntelligenceRouter and SuzzmeCore.
    static func registerRouterBridge() {
        _ = _autoRegisterLearningBuddyWithRouter
    }
}
