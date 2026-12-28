import Foundation

/// A single display in AppKit's global, bottom-left coordinate system.
struct ScreenDisplayGeometry: Sendable, Equatable {
    let displayID: UInt32
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let scaleFactor: Double

    var isValid: Bool {
        displayID != 0 && [x, y, width, height, scaleFactor].allSatisfy(\.isFinite)
            && width > 0 && height > 0 && scaleFactor > 0 && scaleFactor <= 8
    }
}

struct ScreenWindowBounds: Sendable, Equatable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    var isValid: Bool { [x, y, width, height].allSatisfy(\.isFinite) && width > 0 && height > 0 }
}

/// A measured OCR label, normalized to the captured image's top-left origin.
/// These observations are transient request data, never response metadata or memory.
struct ScreenTextRegion: Sendable, Equatable {
    let text: String
    let normalizedX: Double
    let normalizedY: Double
    let normalizedWidth: Double
    let normalizedHeight: Double
    let confidence: Double

    var isValid: Bool {
        let label = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !label.isEmpty && text.count <= 80 && !text.contains(where: \.isNewline)
            && !text.unicodeScalars.contains {
                CharacterSet.controlCharacters.contains($0) && !CharacterSet.whitespaces.contains($0)
            }
            && PrivacyEngine().classify(text).policy != .neverProcess
            && [normalizedX, normalizedY, normalizedWidth, normalizedHeight, confidence].allSatisfy(\.isFinite)
            && (0..<1).contains(normalizedX) && (0..<1).contains(normalizedY)
            && normalizedWidth > 0 && normalizedHeight > 0
            && normalizedX + normalizedWidth <= 1 && normalizedY + normalizedHeight <= 1
            && (0...1).contains(confidence)
    }
}

/// Geometry may accompany a response; screenshot bytes and extracted text may not.
struct ScreenContextMetadata: Sendable, Equatable {
    let requestID: UUID
    let capturedAt: Date
    let display: ScreenDisplayGeometry
    let pixelWidth: Int
    let pixelHeight: Int
    let activeApplicationPID: Int32?
    let windowID: UInt32?
    let windowBounds: ScreenWindowBounds?

    init(requestID: UUID, capturedAt: Date, display: ScreenDisplayGeometry, pixelWidth: Int, pixelHeight: Int,
         activeApplicationPID: Int32?, windowID: UInt32? = nil, windowBounds: ScreenWindowBounds? = nil) {
        self.requestID = requestID; self.capturedAt = capturedAt; self.display = display
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight; self.activeApplicationPID = activeApplicationPID
        self.windowID = windowID; self.windowBounds = windowBounds
    }

    func isCurrent(requestID: UUID, now: Date = .now) -> Bool {
        let age = now.timeIntervalSince(capturedAt)
        return self.requestID == requestID && age.isFinite && age >= 0
            && age <= ScreenContext.maximumAgeSeconds && display.isValid
            && (1...ScreenContext.maximumImageDimension).contains(pixelWidth)
            && (1...ScreenContext.maximumImageDimension).contains(pixelHeight)
            && (windowBounds?.isValid ?? true)
    }
}

/// Intentionally not Codable: screen data belongs only to the current read-only request.
struct ScreenContext: Sendable {
    static let maximumImageBytes = 4 * 1_024 * 1_024
    static let maximumImageDimension = 1_600
    static let maximumAgeSeconds: TimeInterval = 30
    static let maximumRecognizedTextCharacters = 6_000
    static let maximumTextRegions = 512
    static let maximumTextRegionCharacters = 6_000

    let requestID: UUID
    let capturedAt: Date
    let display: ScreenDisplayGeometry
    let image: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let activeApplication: String?
    let activeApplicationPID: Int32?
    let privacyClassification: SuzzmePrivacyDecision
    let accessibilityText: String?
    let recognizedText: String?
    let windowID: UInt32?
    let windowBounds: ScreenWindowBounds?
    let textRegions: [ScreenTextRegion]
    /// False if eligible OCR observations were omitted, invalid, or exceeded a bound.
    /// A partial collection cannot establish that a requested label is unique.
    let textRegionsComplete: Bool

    init(requestID: UUID, capturedAt: Date, display: ScreenDisplayGeometry, image: Data,
         pixelWidth: Int, pixelHeight: Int, activeApplication: String? = nil,
         activeApplicationPID: Int32? = nil,
         privacyClassification: SuzzmePrivacyDecision = .init(sensitivity: .sensitive, policy: .localOnly,
                                                              reason: "Screen context stays on this device."),
         accessibilityText: String? = nil, recognizedText: String? = nil,
         windowID: UInt32? = nil, windowBounds: ScreenWindowBounds? = nil,
         textRegions: [ScreenTextRegion] = [], textRegionsComplete: Bool = false) {
        self.requestID = requestID
        self.capturedAt = capturedAt
        self.display = display
        self.image = image
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.activeApplication = activeApplication
        self.activeApplicationPID = activeApplicationPID
        self.privacyClassification = privacyClassification
        self.accessibilityText = accessibilityText
        self.recognizedText = recognizedText
        self.windowID = windowID
        self.windowBounds = windowBounds
        self.textRegions = textRegions
        self.textRegionsComplete = textRegionsComplete
    }

    var metadata: ScreenContextMetadata {
        .init(requestID: requestID, capturedAt: capturedAt, display: display,
              pixelWidth: pixelWidth, pixelHeight: pixelHeight, activeApplicationPID: activeApplicationPID,
              windowID: windowID, windowBounds: windowBounds)
    }

    func isCurrent(requestID: UUID, now: Date = .now) -> Bool {
        metadata.isCurrent(requestID: requestID, now: now) && !image.isEmpty
            && image.count <= Self.maximumImageBytes && privacyClassification.policy == .localOnly
            && privacyClassification.sensitivity != .restricted
            && (accessibilityText?.count ?? 0) <= 1_200
            && (recognizedText?.count ?? 0) <= Self.maximumRecognizedTextCharacters
            && hasValidTextRegions
    }

    private var hasValidTextRegions: Bool {
        guard textRegions.count <= Self.maximumTextRegions else { return false }
        var characterCount = 0
        for region in textRegions {
            guard region.isValid else { return false }
            characterCount += region.text.count
            guard characterCount <= Self.maximumTextRegionCharacters else { return false }
        }
        return PrivacyEngine().classify(textRegions.map(\.text).joined(separator: " ")).policy != .neverProcess
    }
}

/// Model or measured OCR coordinates use the captured image's top-left origin, normalized to 0...1.
struct SpatialReference: Sendable, Equatable {
    let requestID: UUID
    let displayID: UInt32
    let normalizedX: Double
    let normalizedY: Double
    let label: String
    let confidence: Double

    func isValid(for context: ScreenContext, requestID: UUID, now: Date = .now) -> Bool {
        context.isCurrent(requestID: requestID, now: now)
            && isValid(for: context.metadata, requestID: requestID, now: now)
    }

    func isValid(for context: ScreenContextMetadata, requestID: UUID, now: Date = .now) -> Bool {
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return self.requestID == requestID && context.isCurrent(requestID: requestID, now: now)
            && displayID == context.display.displayID
            && normalizedX.isFinite && normalizedY.isFinite && confidence.isFinite
            && (0...1).contains(normalizedX) && (0...1).contains(normalizedY)
            && (0.8...1).contains(confidence) && !trimmedLabel.isEmpty && trimmedLabel.count <= 80
            && !label.contains(where: \.isNewline)
            && PrivacyEngine().classify(label).policy != .neverProcess
    }
}

protocol ScreenContextSource: ContextSource {
    func capture(requestID: UUID) async throws -> ScreenContext
    func validate(_ context: ScreenContext) async -> Bool
    func cancel(requestID: UUID?) async
}

extension ScreenContextSource {
    func cancel() async { await cancel(requestID: nil) }
}

enum ScreenContextError: LocalizedError, Sendable {
    case notAuthorized, captureUnavailable, focusChanged, sensitiveContent, cancelled

    var errorDescription: String? {
        switch self {
        case .notAuthorized: "Allow Screen Recording in System Settings to ask about your screen."
        case .captureUnavailable: "I couldn't read the current screen. Try again."
        case .focusChanged: "The screen changed while I was looking. Ask again on the screen you want help with."
        case .sensitiveContent: "I can't read a screen that contains passwords or other secret information."
        case .cancelled: "Screen context was cancelled."
        }
    }
}

/// Pure mathematical model for Suzzme's on-device screen flight.
/// Computes organic parabolic Bezier flight curves, banking tilts, and squash-and-stretch scale dynamics.
struct MacMascotFlightPhysics: Sendable, Equatable {
    struct Point: Sendable, Equatable {
        let x: Double
        let y: Double
        init(x: Double, y: Double) { self.x = x; self.y = y }
    }

    let startPoint: Point
    let targetPoint: Point
    let controlPoint: Point
    let distance: Double
    let duration: Double

    init(start: Point, target: Point) {
        self.startPoint = start
        self.targetPoint = target
        let dx = target.x - start.x
        let dy = target.y - start.y
        let dist = hypot(dx, dy)
        self.distance = dist

        let midX = (start.x + target.x) / 2.0
        let midY = (start.y + target.y) / 2.0

        let nx = dist > 0.001 ? -dy / dist : 0.0
        let arcHeight = min(220.0, max(60.0, dist * 0.22))
        let ctrlX = midX + nx * arcHeight * 0.35
        let ctrlY = max(16.0, midY - arcHeight * 0.65)
        self.controlPoint = Point(x: ctrlX, y: ctrlY)

        self.duration = min(0.75, max(0.45, (dist / 1400.0) * 0.75))
    }

    /// Evaluates quadratic Bezier position B(t) for t in [0, 1].
    func position(at t: Double) -> Point {
        let clamped = max(0.0, min(1.0, t))
        let u = 1.0 - clamped
        let x = u * u * startPoint.x + 2.0 * u * clamped * controlPoint.x + clamped * clamped * targetPoint.x
        let y = u * u * startPoint.y + 2.0 * u * clamped * controlPoint.y + clamped * clamped * targetPoint.y
        return Point(x: x, y: y)
    }

    /// Evaluates tangent derivative B'(t) and returns the rotation banking angle in degrees.
    /// Bounded between -35° and +35°.
    func tangentAngle(at t: Double) -> Double {
        let clamped = max(0.0, min(1.0, t))
        let u = 1.0 - clamped
        let dx = 2.0 * u * (controlPoint.x - startPoint.x) + 2.0 * clamped * (targetPoint.x - controlPoint.x)
        let dy = 2.0 * u * (controlPoint.y - startPoint.y) + 2.0 * clamped * (targetPoint.y - controlPoint.y)
        guard hypot(dx, dy) > 0.001 else { return 0.0 }
        let angle = atan2(dy, dx) * 180.0 / .pi
        let banked = angle * 0.32
        return max(-35.0, min(35.0, banked))
    }

    /// Mid-air squash & stretch scale factor: 1.0 -> 1.35 at midpoint -> 1.0 at arrival.
    func scale(at t: Double) -> Double {
        let clamped = max(0.0, min(1.0, t))
        return 1.0 + 0.35 * sin(clamped * .pi)
    }

    /// Reverse flight physics for returning to the Camera Notch.
    func reversed() -> MacMascotFlightPhysics {
        MacMascotFlightPhysics(start: targetPoint, target: startPoint)
    }
}

#if canImport(CoreGraphics)
import CoreGraphics

extension MacMascotFlightPhysics.Point {
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
    init(_ cgPoint: CGPoint) { self.init(x: Double(cgPoint.x), y: Double(cgPoint.y)) }
}

extension MacMascotFlightPhysics {
    init(start: CGPoint, target: CGPoint) {
        self.init(start: Point(start), target: Point(target))
    }

    func cgPosition(at t: Double) -> CGPoint {
        position(at: t).cgPoint
    }
}
#endif
