import SwiftUI
import WidgetKit

/// Companion's public Lock Screen presentation. ActivityKit supplies geometry;
/// this card never paints a custom Island or runs a repeating animation.
struct SuzzmeCompanionActivityCard: View {
    let phase: SuzzmeLiveActivityPhase
    var appearance: SuzzmeLiveActivityAppearance = .blue
    var startedAt: Date = .now
    var motionEnabled = true
    var stale = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var luminanceReduced

    private var color: Color { appearance.color(dark: scheme == .dark) }
    private var accessible: Bool { typeSize.isAccessibilitySize }
    private var animates: Bool { motionEnabled && !stale && !reduceMotion && !luminanceReduced }
    private var destination: URL? { phase.destination }
    private var statusTitle: String {
        stale ? "Open Suzzme to continue" : phase.title
    }

    var body: some View {
        if accessible {
            accessibleCard
        } else if phase == .completed && !stale {
            completedCard
        } else {
            activeCard
        }
    }

    private var accessibleCard: some View {
        let status = stale ? "Open Suzzme" : phase.shortStatus
        return Group {
            if let destination {
                Link(destination: destination) {
                    accessibleStatus(status)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(phase.opensSummary ? "Opens Daily Summary" : "Opens Ask Suzzme")
            } else {
                accessibleStatus(status)
            }
        }
        .padding(14)
    }

    private func accessibleStatus(_ status: String) -> some View {
        Text(status)
            .font(.headline)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var completedCard: some View {
        HStack(spacing: 12) {
            SuzzmeCharacterArtwork()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Session complete")
                    .font(.headline)
                Text("Suzzme")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if let destination {
                Link(destination: destination) {
                    Image(systemName: "arrow.up.right")
                        .font(.body.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .tint(color)
                .accessibilityLabel("Open Suzzme")
            }
        }
        .padding(14)
        .accessibilityElement(children: .contain)
    }

    private var activeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                SuzzmeActivityFace(phase: phase, color: color, motionEnabled: animates, stale: stale)
                    .frame(width: 28, height: 28)
                Text("Suzzme").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Spacer(minLength: 8)
                SuzzmeActivitySymbol(phase: phase, stale: stale, color: color, motionEnabled: animates)
            }
            Text(statusTitle)
                .font(.headline).lineLimit(2)
                .contentTransition(animates ? .opacity : .identity)
            if !stale {
                Text(phase.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 8) {
                if !phase.isTerminal && !stale {
                    Text(startedAt, style: .timer)
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel("Session elapsed time")
                } else if !stale {
                    Label("Ready", systemImage: "checkmark")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let destination {
                    Link(destination: destination) {
                        Text(phase.opensSummary ? "Read summary" : phase == .confirmation ? "Review" : "Open Suzzme")
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                }
            }
        }
        .padding(14)
        .foregroundStyle(.primary)
        .animation(animates ? .smooth(duration: 0.25) : nil, value: phase)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suzzme session")
        .accessibilityValue(stale ? "Update needed" : phase.title)
    }

}

struct SuzzmeCompanionEntry: TimelineEntry {
    let date: Date
    let snapshot: SuzzmeCompanionSnapshot?
}

/// WidgetKit owns the standard content margins and refresh schedule. This is a
/// meaningful status snapshot, never a live percentage or microphone meter.
struct SuzzmeCompanionSmallView: View {
    let entry: SuzzmeCompanionEntry
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.widgetRenderingMode) private var renderingMode
    private var phase: SuzzmeLiveActivityPhase? { entry.snapshot?.visiblePhase(at: entry.date) }
    private var color: Color { (entry.snapshot?.appearance ?? .blue).color(dark: scheme == .dark) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                HStack {
                    if renderingMode == .fullColor {
                        SuzzmeCharacterArtwork().frame(width: 36, height: 36)
                    }
                    Spacer(minLength: 8)
                    Image(systemName: phase?.symbol ?? "sun.horizon")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(renderingMode == .fullColor ? color : .primary)
                        .widgetAccentable()
                }
                .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    Text(status).font(.headline).fixedSize()
                    Text(compactStatus)
                        .font(.caption2.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            } else {
                Text(status)
                    .font(.headline)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            if !typeSize.isAccessibilitySize {
                Text(phase?.opensSummary == false ? "Ask Suzzme" : "Daily Summary")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(phase?.destination ?? URL(string: "suzzme://summary"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Suzzme Companion")
        .accessibilityValue(status)
        .accessibilityHint("Opens the related content in Suzzme")
    }

    private var status: String {
        phase?.shortStatus ?? "Open Suzzme to check"
    }

    private var compactStatus: String {
        switch phase {
        case .summaryReady, .urgentReady: "Ready"
        case .confirmation: "Review"
        case .completed: "Done"
        case nil: "Open"
        default: status
        }
    }
}

