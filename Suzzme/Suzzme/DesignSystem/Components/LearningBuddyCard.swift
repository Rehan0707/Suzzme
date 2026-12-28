import SwiftUI
#if os(macOS)
import AppKit
#endif

/// Apple-native Learning Buddy card representing "Understands how things work"
/// and "Plans the further things" learned from messages and productivity sources.
struct LearningBuddyCard: View {
    let insights: [LearnedSourceInsight]
    let plans: [LearningBuddyActionPlan]
    var onSelectPlan: ((LearningBuddyActionPlan) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var copiedPlanID: UUID? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            header

            if !insights.isEmpty {
                learnedInsightsSubView
            }

            if !plans.isEmpty {
                actionPlansSubView
            }
        }
        .padding(SuzzmeTheme.Spacing.medium)
        .suzzmeContentSurface(tint: SuzzmeTheme.intelligencePrimary.opacity(0.12))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Learning Buddy recommendations and forward planning")
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .center, spacing: SuzzmeTheme.Spacing.small) {
            Image(systemName: "sparkles")
                .font(.headline)
                .foregroundStyle(SuzzmeTheme.accent)

            VStack(alignment: .leading, spacing: 2) {
                Text("Learning Buddy")
                    .font(.headline.weight(.semibold))
                Text("Learned from your messages & sources · Planning ahead")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }

            Spacer()

            Text("\(plans.count) next steps")
                .font(.caption2.weight(.medium))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(SuzzmeTheme.accent.opacity(0.15))
                .foregroundStyle(SuzzmeTheme.accent)
                .clipShape(Capsule())
        }
    }

    // MARK: - Learned Insights ("Understands how things work")

    @ViewBuilder private var learnedInsightsSubView: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            Text("Active threads & collaborators")
                .font(.caption.weight(.medium))
                .foregroundStyle(SuzzmeTheme.textSecondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SuzzmeTheme.Spacing.xs) {
                    ForEach(Array(insights.prefix(6))) { insight in
                        HStack(spacing: 6) {
                            sourceIcon(for: insight.source)
                                .font(.caption2)
                            if let collaborator = insight.collaborator {
                                Text(collaborator)
                                    .font(.caption.weight(.medium))
                                Text("·")
                                    .font(.caption2)
                                    .foregroundStyle(SuzzmeTheme.textSecondary)
                            }
                            Text(insight.topic)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, SuzzmeTheme.Spacing.small)
                        .padding(.vertical, 6)
                        .background(SuzzmeTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(SuzzmeTheme.separator, lineWidth: 0.5)
                        )
                    }
                }
            }
        }
    }

    // MARK: - Action Plans ("Plans the further things")

    @ViewBuilder private var actionPlansSubView: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            Text("Planned next steps")
                .font(.caption.weight(.medium))
                .foregroundStyle(SuzzmeTheme.textSecondary)

            ForEach(Array(plans.prefix(3))) { plan in
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                    HStack(alignment: .top) {
                        Image(systemName: plan.category.symbol)
                            .font(.subheadline)
                            .foregroundStyle(categoryColor(for: plan.category))
                            .frame(width: 20)

                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(plan.title)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)

                                Spacer()

                                if plan.priority == .urgent {
                                    Text("Urgent")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.red.opacity(0.15))
                                        .foregroundStyle(Color.red)
                                        .clipShape(Capsule())
                                } else {
                                    Text("~\(plan.estimatedMinutes)m")
                                        .font(.caption2)
                                        .foregroundStyle(SuzzmeTheme.textSecondary)
                                }
                            }

                            Text(plan.detail)
                                .font(.caption)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                                .lineLimit(2)
                        }
                    }

                    // Action Controls
                    HStack(spacing: SuzzmeTheme.Spacing.small) {
                        Button {
                            onSelectPlan?(plan)
                        } label: {
                            Label("Ask Suzzme", systemImage: "bubble.left.and.bubble.right.fill")
                                .font(.caption2.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        if let draft = plan.suggestedResponse {
                            Button {
                                copyToClipboard(draft)
                                copiedPlanID = plan.id
                                Task {
                                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                                    if copiedPlanID == plan.id { copiedPlanID = nil }
                                }
                            } label: {
                                Label(
                                    copiedPlanID == plan.id ? "Copied!" : "Copy reply draft",
                                    systemImage: copiedPlanID == plan.id ? "checkmark" : "doc.on.doc"
                                )
                                .font(.caption2.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .tint(copiedPlanID == plan.id ? Color.green : (nil as Color?))
                        }

                        Spacer()
                    }
                    .padding(.top, 2)
                }
                .padding(SuzzmeTheme.Spacing.small)
                .background(SuzzmeTheme.surface.opacity(0.8))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(SuzzmeTheme.separator, lineWidth: 0.5)
                )
            }
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private func sourceIcon(for source: InformationSourceID) -> some View {
        switch source {
        case .whatsapp:
            Image(systemName: "message.fill")
                .foregroundStyle(Color.green)
        case .messages:
            Image(systemName: "bubble.left.fill")
                .foregroundStyle(Color.blue)
        case .gmail, .mail:
            Image(systemName: "envelope.fill")
                .foregroundStyle(Color.red)
        case .granola:
            Image(systemName: "waveform.badge.mic")
                .foregroundStyle(Color.purple)
        case .notes:
            Image(systemName: "note.text")
                .foregroundStyle(Color.yellow)
        case .calendar:
            Image(systemName: "calendar")
                .foregroundStyle(Color.orange)
        case .reminders:
            Image(systemName: "checklist")
                .foregroundStyle(Color.blue)
        default:
            Image(systemName: "tray.full.fill")
                .foregroundStyle(SuzzmeTheme.textSecondary)
        }
    }

    private func categoryColor(for category: LearningBuddyActionCategory) -> Color {
        switch category {
        case .replyMessage: .blue
        case .followUp: .purple
        case .reviewDocument: .orange
        case .calendarBlock: .indigo
        case .createReminder: .green
        }
    }

    private func copyToClipboard(_ text: String) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #elseif os(iOS)
        UIPasteboard.general.string = text
        #endif
    }
}
