import SwiftUI
#if os(macOS)
import AppKit
import UniformTypeIdentifiers
#endif

/// Presentation sheet for Granola AI Meeting Notes source.
struct GranolaSourceSheet: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var meetings: [GranolaMeeting] = []
    @State private var isEnabled = true
    @State private var configuredPath = ""
    @State private var showsImporter = false
    @State private var importMessage: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.large) {
                header
                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
                        explanationCard
                        folderSelectionCard

                        #if os(macOS)
                        InformationSourceControls(source: .granola)
                        #endif

                        meetingsListSection
                    }
                    .padding(.horizontal, SuzzmeTheme.Spacing.large)
                    .padding(.bottom, SuzzmeTheme.Spacing.large)
                }
            }
            .background(SuzzmeTheme.pageBackground)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .task {
                loadState()
            }
        }
        .frame(minWidth: 500, idealWidth: 540, minHeight: 600, idealHeight: 660)
    }

    private var header: some View {
        HStack(spacing: SuzzmeTheme.Spacing.medium) {
            Image("Knowledge-Granola")
                .resizable()
                .scaledToFit()
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                Text("Granola AI Meetings")
                    .font(SuzzmeTheme.Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("Meeting summaries, takeaways, and action items on this device")
                    .font(.subheadline)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            Spacer()
        }
        .padding(.horizontal, SuzzmeTheme.Spacing.large)
        .padding(.top, SuzzmeTheme.Spacing.large)
    }

    private var explanationCard: some View {
        SuzzmeCard {
            Text("Suzzme reads Granola meeting takeaways and next steps locally to ground your Daily Briefing and multi-hop Deep Research answers. Zero server forwarding.")
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
        }
    }

    private var folderSelectionCard: some View {
        SuzzmeCard {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                Text("Source Location").font(.headline)
                Text(configuredPath.isEmpty ? "Using default: ~/Library/Application Support/Granola" : configuredPath)
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .lineLimit(2)

                HStack {
                    #if os(macOS)
                    Button("Choose Custom Folder") {
                        let panel = NSOpenPanel()
                        panel.canChooseFiles = false
                        panel.canChooseDirectories = true
                        panel.allowsMultipleSelection = false
                        panel.prompt = "Select Granola Folder"
                        if panel.runModal() == .OK, let url = panel.url {
                            GranolaSource.configuredFolderURL = url
                            configuredPath = url.path
                            loadState()
                        }
                    }
                    .buttonStyle(.bordered)
                    #endif

                    Button("Import JSON File") {
                        #if os(macOS)
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = [UTType.json]
                        panel.allowsMultipleSelection = false
                        panel.prompt = "Import Meeting JSON"
                        if panel.runModal() == .OK, let url = panel.url {
                            if let data = try? Data(contentsOf: url),
                               let string = String(data: data, encoding: .utf8) {
                                let imported = GranolaSource.parseMeetings(from: string)
                                if !imported.isEmpty {
                                    self.meetings = (imported + self.meetings)
                                    importMessage = "Imported \(imported.count) meeting(s)."
                                } else if let single = GranolaSource.parseSingleMeeting(from: string) {
                                    self.meetings.insert(single, at: 0)
                                    importMessage = "Imported meeting: \(single.title)"
                                } else {
                                    importMessage = "Could not parse meeting JSON."
                                }
                            }
                        }
                        #endif
                    }
                    .buttonStyle(.bordered)
                }

                if let importMessage {
                    Text(importMessage)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                }
            }
        }
    }

    private var meetingsListSection: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            HStack {
                Text("Recent Meeting Notes (\(meetings.count))")
                    .font(.headline)
                Spacer()
            }

            if meetings.isEmpty {
                SuzzmeCard {
                    Text("No local Granola meetings found yet. If Granola is installed or if you have exported meeting files, choose the folder above.")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
            } else {
                ForEach(meetings.prefix(20)) { meeting in
                    meetingRow(meeting)
                }
            }
        }
    }

    private func meetingRow(_ meeting: GranolaMeeting) -> some View {
        SuzzmeCard {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                HStack {
                    Text(meeting.title)
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(meeting.date, format: .dateTime.month().day().hour().minute())
                        .font(.caption2)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }

                if !meeting.participants.isEmpty {
                    Text("Attendees: " + meeting.participants.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                }

                if !meeting.enhancedSummary.isEmpty {
                    Text(meeting.enhancedSummary)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .lineLimit(3)
                } else if !meeting.privateNotes.isEmpty {
                    Text(meeting.privateNotes)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .lineLimit(2)
                }

                if !meeting.actionItems.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Action Items:")
                            .font(.caption2.weight(.medium))
                        ForEach(meeting.actionItems.prefix(3), id: \.self) { item in
                            HStack(alignment: .top, spacing: 4) {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 10))
                                    .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                                Text(item)
                                    .font(.caption2)
                                    .foregroundStyle(SuzzmeTheme.textSecondary)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func loadState() {
        #if os(macOS)
        if let custom = GranolaSource.configuredFolderURL {
            configuredPath = custom.path
        }
        Task {
            let source = GranolaSource()
            let loaded = source.loadLocalMeetings(now: .now)
            if !loaded.isEmpty {
                self.meetings = loaded
            }
            await environment.setupGranolaSource()
        }
        #endif
    }
}
