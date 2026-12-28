import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Apple-native Zoom meeting intelligence card.
/// Surfaces pre-meeting briefs, attendee history, Zoom link & passcode,
/// and live meeting status.
struct ZoomMeetingCard: View {
    let brief: ZoomMeetingBrief

    @State private var copiedPasscode = false

    private var meeting: ZoomMeetingDetail { brief.meeting }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            headerRow

            Text(meeting.title)
                .font(.headline)
                .foregroundStyle(SuzzmeTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if !brief.attendeeHighlights.isEmpty {
                attendeesRow
            }

            if !brief.whatToRemember.isEmpty {
                contextSection
            }

            if !brief.pendingAsks.isEmpty {
                pendingAsksSection
            }

            actionButtons
        }
        .padding(SuzzmeTheme.Spacing.medium)
        .suzzmeContentSurface(tint: meeting.isLive ? Color.blue : nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom Meeting Brief: \(meeting.title)")
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: SuzzmeTheme.Spacing.xs) {
            Image(systemName: "video.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.blue)

            Text("Zoom Meeting")
                .font(.caption.weight(.medium))
                .foregroundStyle(SuzzmeTheme.textSecondary)

            if meeting.isLive {
                HStack(spacing: 4) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("Live Now")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.green)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.green.opacity(0.12), in: Capsule())
            }

            Spacer()

            Text(meeting.startTime, format: .dateTime.hour().minute())
                .font(.caption2.weight(.medium))
                .foregroundStyle(SuzzmeTheme.textSecondary)
        }
    }

    // MARK: - Attendees

    private var attendeesRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(brief.attendeeHighlights, id: \.self) { attendee in
                    Text(attendee)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(SuzzmeTheme.surface)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(SuzzmeTheme.separator, lineWidth: 0.5)
                        )
                }
            }
        }
    }

    // MARK: - Pre-Meeting Context

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("What to remember")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(SuzzmeTheme.textTertiary)

            ForEach(brief.whatToRemember, id: \.self) { item in
                HStack(alignment: .top, spacing: 4) {
                    Text("•")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.accent)
                    Text(item)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Pending Asks

    @ViewBuilder private var pendingAsksSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Pending from collaborators")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(SuzzmeTheme.warning)

            ForEach(brief.pendingAsks, id: \.self) { ask in
                HStack(alignment: .top, spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(SuzzmeTheme.warning)
                    Text(ask)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        HStack(spacing: SuzzmeTheme.Spacing.small) {
            if let joinURL = meeting.joinURL {
                Link(destination: joinURL) {
                    Label(meeting.isLive ? "Join Zoom Call" : "Open Zoom Link", systemImage: "arrow.up.right.video.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .tint(Color.blue)
            }

            if let passcode = meeting.passcode {
                Button {
                    copyToClipboard(passcode)
                    copiedPasscode = true
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        copiedPasscode = false
                    }
                } label: {
                    Label(
                        copiedPasscode ? "Passcode Copied" : "Passcode: \(passcode)",
                        systemImage: copiedPasscode ? "checkmark" : "key.fill"
                    )
                    .font(.caption2.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(copiedPasscode ? Color.green : nil)
            }

            Spacer()
        }
        .padding(.top, 2)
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
