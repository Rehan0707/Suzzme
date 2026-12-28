#if os(macOS)
import AppKit
import SwiftUI
import Observation

private final class MacMascotFlightPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The mascot flight lifecycle phases across the macOS desktop.
enum MascotFlightPhase: Equatable, Sendable {
    case ready
    case swoopingToTarget(progress: CGFloat)
    case landedAtTarget
    case swoopingBackToNotch(progress: CGFloat)
    case dismissed
}

/// System-wide overlay driving the living on-device mascot screen flight.
/// Swoops out from the MacBook Camera Notch along an organic Bezier flight curve,
/// tilts dynamically into turns, zooms with mid-air squash-and-stretch, pulses a beacon ring,
/// and pops open a frosted glass callout bubble before swooping back into the Notch.
@MainActor
final class MacMascotFlightOverlay {
    static let shared = MacMascotFlightOverlay()

    private var panel: NSPanel?
    private(set) var phase: MascotFlightPhase = .dismissed
    private var flightTask: Task<Void, Never>?
    private var dismissTask: Task<Void, Never>?
    private var sessionToken = UUID()

    var isFlyingOrLanded: Bool {
        switch phase {
        case .swoopingToTarget, .landedAtTarget, .swoopingBackToNotch: true
        case .ready, .dismissed: false
        }
    }

    /// Launches the mascot flight from the Camera Notch to a detected target element.
    func fly(
        to target: CGPoint,
        label: String,
        on screen: NSScreen,
        duration: TimeInterval = 4.0,
        allowsMotion: Bool = true
    ) {
        dismiss(reason: .invalidated, allowsMotion: false)

        let token = UUID()
        sessionToken = token

        let flightPanel = MacMascotFlightPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        flightPanel.setFrame(screen.frame, display: true)
        flightPanel.level = .screenSaver
        flightPanel.isOpaque = false
        flightPanel.backgroundColor = .clear
        flightPanel.hasShadow = false
        flightPanel.ignoresMouseEvents = true
        flightPanel.hidesOnDeactivate = false
        flightPanel.isExcludedFromWindowsMenu = true
        flightPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel = flightPanel

        // Target coordinates in SwiftUI screen viewport
        let localTarget = CGPoint(
            x: target.x - screen.frame.minX,
            y: screen.frame.maxY - target.y
        )
        // Camera notch point at top-center of screen
        let notchPoint = CGPoint(
            x: screen.frame.width / 2.0,
            y: 12.0
        )

        let physics = MacMascotFlightPhysics(start: notchPoint, target: localTarget)
        phase = allowsMotion ? .swoopingToTarget(progress: 0.0) : .landedAtTarget

        flightPanel.contentView = NSHostingView(rootView: MacMascotFlightView(
            physics: physics,
            label: label,
            screenSize: screen.frame.size,
            allowsMotion: allowsMotion,
            onArrived: { [weak self] in
                guard let self, self.sessionToken == token else { return }
                self.phase = .landedAtTarget
            },
            onReturnCompleted: { [weak self] in
                guard let self, self.sessionToken == token else { return }
                self.finishDismissal()
            }
        ))

        flightPanel.orderFrontRegardless()

        // Auto-dismiss after duration
        let holdTime = max(1.0, duration)
        dismissTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(holdTime)) }
            catch { return }
            guard let self, self.sessionToken == token else { return }
            self.dismiss(reason: .completed, allowsMotion: allowsMotion)
        }
    }

    /// Dismisses the flight overlay: swoops back to Notch if completed normally, or instant if invalidated.
    func dismiss(reason: MacGuidanceOverlay.EndReason = .invalidated, allowsMotion: Bool = true) {
        flightTask?.cancel()
        flightTask = nil
        dismissTask?.cancel()
        dismissTask = nil

        let token = sessionToken
        if reason == .completed && allowsMotion && isFlyingOrLanded {
            phase = .swoopingBackToNotch(progress: 0.0)
            // Notify flight view to reverse back to notch
            NotificationCenter.default.post(name: .suzzmeStartMascotReturnFlight, object: nil)
            // Guard watchdog in case return animation is cancelled
            flightTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(0.7)) }
                catch { return }
                guard let self, self.sessionToken == token else { return }
                self.finishDismissal()
            }
        } else {
            finishDismissal()
        }
    }

    private func finishDismissal() {
        sessionToken = UUID()
        phase = .dismissed
        flightTask?.cancel()
        flightTask = nil
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }
}

extension Notification.Name {
    static let suzzmeStartMascotReturnFlight = Notification.Name("suzzmeStartMascotReturnFlight")
}

// MARK: - SwiftUI Flight View

@MainActor
private struct MacMascotFlightView: View {
    let physics: MacMascotFlightPhysics
    let label: String
    let screenSize: CGSize
    let allowsMotion: Bool
    let onArrived: @MainActor () -> Void
    let onReturnCompleted: @MainActor () -> Void

    @AppStorage(InvocationCoordinator.presenceThemeKey) private var storedTheme = SuzzmePresenceTheme.suzzmePurple.rawValue
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    @State private var phase: MascotFlightPhase = .ready
    @State private var flightProgress: CGFloat = 0.0
    @State private var returnProgress: CGFloat = 0.0
    @State private var pulseProgress: CGFloat = 0.0
    @State private var bubbleScale: CGFloat = 0.5
    @State private var animationTask: Task<Void, Never>?

    private var theme: SuzzmePresenceTheme {
        SuzzmePresenceTheme(rawValue: storedTheme) ?? .suzzmePurple
    }

    private var colors: SuzzmePresenceColors {
        SuzzmePresenceColors.mascot(for: colorScheme)
    }

    private var focusColor: Color {
        colorScheme == .dark ? colors.highlight : colors.primary
    }

    private var effectiveAllowsMotion: Bool {
        allowsMotion && !reduceMotion
    }

    var body: some View {
        ZStack {
            // Invisible hit-test shield
            Color.clear

            // 1. Target Beacon Focus Ring (pulsing at destination)
            if shouldShowTargetRing {
                targetBeaconRing
            }

            // 2. Luminous Stardust Ghost Particle Trail
            if effectiveAllowsMotion && isSwooping {
                particleTrail
            }

            // 3. Living Flying Mascot Face
            mascotFaceView

            // 4. Frosted Glass Speech Callout Bubble
            if shouldShowBubble {
                calloutBubbleView
            }
        }
        .frame(width: screenSize.width, height: screenSize.height)
        .allowsHitTesting(false)
        .onAppear {
            startFlightSequence()
        }
        .onReceive(NotificationCenter.default.publisher(for: .suzzmeStartMascotReturnFlight)) { _ in
            startReturnSequence()
        }
        .onDisappear {
            animationTask?.cancel()
            animationTask = nil
        }
    }

    // MARK: - Subviews

    private var isSwooping: Bool {
        switch phase {
        case .swoopingToTarget, .swoopingBackToNotch: true
        default: false
        }
    }

    private var shouldShowTargetRing: Bool {
        switch phase {
        case .landedAtTarget: true
        case .swoopingToTarget(let p): p >= 0.7
        case .swoopingBackToNotch(let p): p <= 0.3
        default: !effectiveAllowsMotion
        }
    }

    private var shouldShowBubble: Bool {
        switch phase {
        case .landedAtTarget: true
        case .swoopingBackToNotch(let p): p <= 0.15
        default: !effectiveAllowsMotion
        }
    }

    private var currentMascotPosition: CGPoint {
        switch phase {
        case .ready:
            return physics.cgPosition(at: 0.0)
        case .swoopingToTarget(let p):
            return physics.cgPosition(at: Double(p))
        case .landedAtTarget:
            // Sits gracefully beside the target element
            return landingPosition
        case .swoopingBackToNotch(let p):
            let rev = physics.reversed()
            return rev.cgPosition(at: Double(p))
        case .dismissed:
            return physics.cgPosition(at: 0.0)
        }
    }

    private var landingPosition: CGPoint {
        let target = physics.targetPoint.cgPoint
        // Place mascot to the right of element unless near right edge
        let offsetX: CGFloat = target.x > screenSize.width - 120 ? -42 : 42
        let offsetY: CGFloat = target.y > screenSize.height - 80 ? -36 : -24
        return CGPoint(
            x: max(24, min(screenSize.width - 24, target.x + offsetX)),
            y: max(24, min(screenSize.height - 24, target.y + offsetY))
        )
    }

    private var currentTiltAngle: Double {
        guard effectiveAllowsMotion else { return 0.0 }
        switch phase {
        case .swoopingToTarget(let p):
            return physics.tangentAngle(at: Double(p))
        case .swoopingBackToNotch(let p):
            let rev = physics.reversed()
            return rev.tangentAngle(at: Double(p))
        default:
            return 0.0
        }
    }

    private var currentScale: CGFloat {
        guard effectiveAllowsMotion else { return 1.0 }
        switch phase {
        case .swoopingToTarget(let p):
            return CGFloat(physics.scale(at: Double(p)))
        case .swoopingBackToNotch(let p):
            let rev = physics.reversed()
            return CGFloat(rev.scale(at: Double(p)))
        default:
            return 1.0
        }
    }

    private var mascotFaceView: some View {
        ZStack {
            // Ambient presence glow
            Circle()
                .fill(colors.glow.opacity(0.42))
                .frame(width: 48, height: 48)
                .blur(radius: 8)

            // Mascot Face
            SuzzmeFace(
                state: phase == .landedAtTarget ? .acting : .understanding,
                color: focusColor,
                lineWidth: SuzzmeTheme.hairline * 2,
                animation: .gentle
            )
            .frame(width: 40, height: 40)
        }
        .scaleEffect(currentScale)
        .rotationEffect(.degrees(currentTiltAngle))
        .position(currentMascotPosition)
    }

    private var particleTrail: some View {
        let activeProgress: CGFloat = {
            switch phase {
            case .swoopingToTarget(let p): return p
            case .swoopingBackToNotch(let p): return p
            default: return 0.0
            }
        }()
        let activePhysics = {
            switch phase {
            case .swoopingBackToNotch: return physics.reversed()
            default: return physics
            }
        }()

        return ZStack {
            if activeProgress > 0.06 {
                Circle()
                    .fill(focusColor.opacity(0.38))
                    .frame(width: 22, height: 22)
                    .blur(radius: 4)
                    .position(activePhysics.cgPosition(at: Double(max(0, activeProgress - 0.05))))

                Circle()
                    .fill(colors.secondary.opacity(0.24))
                    .frame(width: 16, height: 16)
                    .blur(radius: 5)
                    .position(activePhysics.cgPosition(at: Double(max(0, activeProgress - 0.10))))

                Circle()
                    .fill(colors.glow.opacity(0.12))
                    .frame(width: 10, height: 10)
                    .blur(radius: 6)
                    .position(activePhysics.cgPosition(at: Double(max(0, activeProgress - 0.15))))
            }
        }
    }

    private var targetBeaconRing: some View {
        let target = physics.targetPoint.cgPoint
        return ZStack {
            // Outer expanding ripple pulse
            if effectiveAllowsMotion && !reduceTransparency && contrast != .increased {
                Circle()
                    .stroke(colors.glow.opacity(0.55), lineWidth: SuzzmeTheme.hairline * 2.5)
                    .scaleEffect(1.0 + pulseProgress * 0.7)
                    .opacity(Double(1.0 - pulseProgress))
            }

            // High contrast base ring
            Circle()
                .stroke(SuzzmeTheme.backgroundPrimary.opacity(0.95), lineWidth: contrast == .increased ? 6 : 5)

            // Vibrant focus gradient ring
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [focusColor, colors.secondary, focusColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: contrast == .increased ? 4 : 3
                )
        }
        .frame(width: 32, height: 32)
        .position(target)
    }

    private var calloutBubbleView: some View {
        let target = physics.targetPoint.cgPoint
        let bubbleX = max(90, min(screenSize.width - 90, target.x))
        let bubbleY: CGFloat = target.y > 70 ? target.y - 44 : target.y + 44

        return HStack(spacing: SuzzmeTheme.Spacing.xs) {
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(focusColor)

            Text(calloutText)
                .font(.system(.caption, design: .default).weight(.semibold))
                .foregroundStyle(SuzzmeTheme.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, SuzzmeTheme.Spacing.small)
        .padding(.vertical, SuzzmeTheme.Spacing.xs)
        .suzzmeGlassControlSurface(
            cornerRadius: SuzzmeTheme.Radius.largeSurface,
            tint: focusColor.opacity(0.12)
        )
        .overlay {
            Capsule()
                .stroke(focusColor.opacity(contrast == .increased ? 1.0 : 0.45), lineWidth: SuzzmeTheme.hairline)
        }
        .scaleEffect(bubbleScale)
        .position(x: bubbleX, y: bubbleY)
    }

    private var calloutText: String {
        let clean = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.isEmpty { return "Right here!" }
        return clean
    }

    // MARK: - Flight Animation Loop

    private func startFlightSequence() {
        guard effectiveAllowsMotion else {
            phase = .landedAtTarget
            bubbleScale = 1.0
            onArrived()
            return
        }

        let totalDuration = physics.duration
        let fps: Double = 60.0
        let frameInterval = UInt64(1_000_000_000.0 / fps)
        let totalFrames = max(1, Int(totalDuration * fps))

        phase = .swoopingToTarget(progress: 0.0)

        animationTask?.cancel()
        animationTask = Task { @MainActor in
            for currentFrame in 1...totalFrames {
                try? await Task.sleep(nanoseconds: frameInterval)
                if Task.isCancelled { return }

                let rawProgress = CGFloat(currentFrame) / CGFloat(totalFrames)

                // Smoothstep Hermite easing: 3t² - 2t³
                let t = rawProgress * rawProgress * (3.0 - 2.0 * rawProgress)

                if currentFrame >= totalFrames {
                    self.animationTask = nil
                    self.phase = .landedAtTarget
                    self.flightProgress = 1.0
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.65)) {
                        self.bubbleScale = 1.0
                    }
                    withAnimation(.easeOut(duration: 0.8).repeatForever(autoreverses: false)) {
                        self.pulseProgress = 1.0
                    }
                    self.onArrived()
                } else {
                    self.flightProgress = t
                    self.phase = .swoopingToTarget(progress: t)
                }
            }
        }
    }

    private func startReturnSequence() {
        guard effectiveAllowsMotion else {
            onReturnCompleted()
            return
        }

        animationTask?.cancel()
        animationTask = nil

        withAnimation(.easeOut(duration: 0.15)) {
            self.bubbleScale = 0.2
        }

        let totalDuration: Double = 0.45
        let fps: Double = 60.0
        let frameInterval = UInt64(1_000_000_000.0 / fps)
        let totalFrames = max(1, Int(totalDuration * fps))

        phase = .swoopingBackToNotch(progress: 0.0)

        animationTask = Task { @MainActor in
            for currentFrame in 1...totalFrames {
                try? await Task.sleep(nanoseconds: frameInterval)
                if Task.isCancelled { return }

                let rawProgress = CGFloat(currentFrame) / CGFloat(totalFrames)
                let t = rawProgress * rawProgress * (3.0 - 2.0 * rawProgress)

                if currentFrame >= totalFrames {
                    self.animationTask = nil
                    self.returnProgress = 1.0
                    self.phase = .dismissed
                    self.onReturnCompleted()
                } else {
                    self.returnProgress = t
                    self.phase = .swoopingBackToNotch(progress: t)
                }
            }
        }
    }
}
#endif