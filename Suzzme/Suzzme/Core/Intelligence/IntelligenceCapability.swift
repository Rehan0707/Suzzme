import Foundation

enum IntelligenceCapability: Sendable, Equatable {
    case available
    case localSLMAvailable
    case unsupportedOS
    case unsupportedDevice
    case appleIntelligenceDisabled
    case modelNotReady
    case companionOnly

    var usesFoundationModels: Bool { self == .available || self == .localSLMAvailable }

    var displayDescription: String {
        switch self {
        case .available: "Apple Intelligence is ready on this device."
        case .localSLMAvailable: "On-device SmolLM2 model is active."
        case .unsupportedOS: "This version of the operating system does not include Apple’s on-device language model."
        case .unsupportedDevice: "This device is not eligible for Apple Intelligence."
        case .appleIntelligenceDisabled: "Apple Intelligence is not enabled on this device."
        case .modelNotReady: "The on-device language model is still preparing."
        case .companionOnly: "Your Mac prepares the summary. This iPhone receives and reads it."
        }
    }
}
