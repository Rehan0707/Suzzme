import SwiftUI

/// Displays interactive provenance citation cards underneath an assistant response.
/// Follows Suzzme's Apple-native design foundation: restrained glass cards,
/// semantic system tokens, high contrast support, VoiceOver labels, and 44pt touch targets.
struct SuzzmeCitationProvenanceView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorSchemeContrast) private var contrast
    let citations: [DeepResearchCitation]
    @State private var selectedCitation: DeepResearchCitation?

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            Label("Verified Evidence (\(citations.count))", systemImage: "quote.opening")
                .font(.caption.weight(.semibold))
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .accessibilityAddTraits(.isHeader)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SuzzmeTheme.Spacing.small) {
                    ForEach(citations) { citation in
                        citationCard(for: citation)
                    }
                }
                .padding(.vertical, SuzzmeTheme.Spacing.xxs)
            }
        }
        .sheet(item: $selectedCitation) { citation in
            SuzzmeCitationDetailSheet(citation: citation)
        }
    }

    private func citationCard(for citation: DeepResearchCitation) -> some View {
        Button {
            selectedCitation = citation
        } label: {
            HStack(spacing: SuzzmeTheme.Spacing.xs) {
                Text("[\(citation.id)]")
                    .font(.caption.weight(.bold).monospaced())
                    .foregroundStyle(SuzzmeTheme.intelligencePrimary)

                Image(systemName: citation.sourceType.symbol)
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)

                VStack(alignment: .leading, spacing: 1) {
                    Text(citation.sourceTitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SuzzmeTheme.textPrimary)
                        .lineLimit(1)
                    Text(citation.sourceType.rawValue)
                        .font(.caption2)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            .padding(.horizontal, SuzzmeTheme.Spacing.small)
            .padding(.vertical, SuzzmeTheme.Spacing.xs)
            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            .suzzmeGlassControlSurface(cornerRadius: SuzzmeTheme.Radius.control)
            .overlay {
                RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous)
                    .strokeBorder(
                        contrast == .increased ? SuzzmeTheme.textSecondary : SuzzmeTheme.separator,
                        lineWidth: SuzzmeTheme.hairline
                    )
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Citation \(citation.id), \(citation.sourceType.rawValue): \(citation.sourceTitle)")
        .accessibilityHint("Double tap to inspect verified excerpt.")
        .accessibilityIdentifier("suzzme-citation-\(citation.id)")
    }
}

/// Sheet showing the complete, verified grounded excerpt for a citation.
struct SuzzmeCitationDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let citation: DeepResearchCitation

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
                    HStack(spacing: SuzzmeTheme.Spacing.small) {
                        Label(citation.sourceType.rawValue, systemImage: citation.sourceType.symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                            .padding(.horizontal, SuzzmeTheme.Spacing.small)
                            .padding(.vertical, SuzzmeTheme.Spacing.xxs)
                            .background(SuzzmeTheme.intelligencePrimary.opacity(0.10), in: Capsule())

                        Text("Citation [\(citation.id)]")
                            .font(.caption.monospaced().weight(.medium))
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }

                    Text(citation.sourceTitle)
                        .font(SuzzmeTheme.Typography.title)
                        .foregroundStyle(SuzzmeTheme.textPrimary)

                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                        Text("Grounded Excerpt")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(SuzzmeTheme.textSecondary)

                        Text(citation.excerpt)
                            .font(.body)
                            .foregroundStyle(SuzzmeTheme.textPrimary)
                            .lineSpacing(SuzzmeTheme.Spacing.xxs)
                            .textSelection(.enabled)
                            .padding(SuzzmeTheme.Spacing.medium)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .suzzmeContentSurface(cornerRadius: SuzzmeTheme.Radius.card)
                    }

                    HStack(spacing: SuzzmeTheme.Spacing.xs) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                        Text("Verified on-device. Personal data remains local and private.")
                            .font(.caption)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    .padding(.top, SuzzmeTheme.Spacing.small)

                    Spacer(minLength: SuzzmeTheme.Spacing.large)
                }
                .padding(SuzzmeTheme.Spacing.large)
                .frame(maxWidth: SuzzmeTheme.Layout.readingWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("Source Evidence")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SuzzmeTheme.intelligencePrimary)
                }
            }
        }
    }
}
