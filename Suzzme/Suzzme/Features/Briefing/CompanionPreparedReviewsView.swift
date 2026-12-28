import SwiftUI

struct CompanionPreparedReviewsView: View {
    let summary: CompanionSummary
    let showsCachedNotice: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let reviews = summary.visiblePreparedReviews(at: timeline.date)
            if !reviews.isEmpty {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
                    SuzzmeSectionHeader(title: "Needs you")
                    if showsCachedNotice {
                        Label("Showing reviews saved on this iPhone", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    ForEach(reviews) { review in
                        SuzzmeCard {
                            DisclosureGroup {
                                preparedReviewDetails(review)
                                    .padding(.top, SuzzmeTheme.Spacing.small)
                            } label: {
                                Label(review.kind == .calendarOverlap ? "Schedule overlap" : (review.events.first?.title ?? "Meeting brief"),
                                      systemImage: review.kind == .calendarOverlap ? "calendar.badge.exclamationmark" : "calendar.badge.clock")
                                    .font(.headline)
                                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget, alignment: .leading)
                            }
                        }
                    }
                }
                .environment(\.timeZone, TimeZone(identifier: summary.timeZoneIdentifier) ?? .current)
            }
        }
    }

    private func preparedReviewDetails(_ review: CompanionPreparedReview) -> some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            ForEach(Array(review.events.enumerated()), id: \.offset) { _, event in
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                    if review.kind == .calendarOverlap { Text(event.title).font(.subheadline.weight(.semibold)) }
                    Text("\(event.start, format: .dateTime.hour().minute()) – \(event.end, format: .dateTime.hour().minute())")
                        .font(.subheadline)
                }
            }
            Text("Calendar checked at \(review.checkedAt, format: .dateTime.hour().minute())")
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
            Text(review.kind == .calendarOverlap ? "Open Today on your Mac to review a schedule change." : "Full meeting details are available in Today on your Mac.")
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
