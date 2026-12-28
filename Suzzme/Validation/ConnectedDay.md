# Connected day engineering report

## Implementation checklist

- [x] Trace registration, authorization, retrieval, normalization, memory, routing, delivery and native views.
- [x] Restore missing source registrations and restrict Messages ingestion to selected chats.
- [x] Add bounded Gmail pagination and recheck labels. Classify direction and possible conversation actions locally.
- [x] Rank follow-ups, correct meeting alignment and group prepared items on both platforms.
- [x] Explain source health, add reply review and protect insertion when focus changes.
- [x] Exercise fixture suites and render the isolated timeline in narrow dark and wide light layouts.
- [ ] Verify live accounts, hardware, Accessibility insertion, full app navigation and sync delivery.

## What changed

AppEnvironment now registers selected Google and Composio resources through IntegrationInformationSource alongside the existing gateway. It also registers watched links, Mac local knowledge and iOS user-shared text. These adapters already existed in the repository but were absent from the working app's registry. No new credentials, provider application, server, background worker or persistent database were introduced. Enabling a provider still depends on its existing connection and selection controls. A partial connected-resource snapshot no longer implies that other records were deleted.

| Source | Route and limits |
| --- | --- |
| Messages | A Mac with permitted local access can read selected chats. With no selection, the reader handles explicit imports only. Chat-list metadata no longer produces simulated new activity. A bounded page cannot prove deletion. |
| WhatsApp | Selected Mac conversations use the existing local reader. Direction comes from the stored message flag. Later outgoing rows suppress new request hints in the inspected window. This cannot prove that work was completed or a particular question answered. |
| Gmail | Existing Google grant and chosen inbox labels. Up to three list pages, 30 references and four optional body requests within the existing refresh budget. Metadata and full reads recheck labels. The important-email model filter requires important or urgent priority and confidence of at least 0.6. A header can still appear without a body summary. |
| Apple Mail, Notes, Granola | Existing Mac mailbox, local note and meeting readers. Opening the source list no longer enables Mail, Notes or Messages. |
| Calendar and Reminders | Existing EventKit permission and change paths. No new mutation authority. |
| Other connected resources | Existing Google selection, gateway and Composio routes depend on account scope and configured resources. Examples include selected Calendar and Drive data, GitHub issues, Notion resources, Slack channel content, Outlook email and Todoist tasks. No dedicated Outlook Calendar route was added. |
| Local knowledge and watched pages | Existing analyzed excerpts from authorized documents and separately configured watched URLs. No new scan of arbitrary user files. |

Apple's [delivered notification API](https://developer.apple.com/documentation/usernotifications/unusernotificationcenter/getdeliverednotifications%28completionhandler%3A%29) covers the calling app's notifications. Suzzme uses authorized readers, selected resources and shared content. It does not inspect Notification Center storage or read other apps' notifications on iOS. [EventKit changes](https://developer.apple.com/documentation/eventkit/ekeventstorechangednotification) are a separate source-specific signal.

## Intelligence and presentation

The existing InformationStore carries bounded observations and the existing proactive engine ranks possible requests, commitments and meeting proposals. Heuristics can miss paraphrases or misread quoted text. They create review suggestions without confirming tasks or changing calendars. The One Thing now excludes routine informational items, treats communications separately from due dates and compares project labels against upcoming meeting titles. The grouping heuristic uses the first explicit project label or ticket key in bounded text. It keeps the contributing sources visible and creates no durable memory relationship.

The Mac summary and companion Summary page provide a chronological disclosure and possible cross-source groups. They cover prepared items with available times, not a full calendar-day archive. The existing rolling summary window remains. Companion answers distinguish saved email, message and commitment questions, disclose reply uncertainty and preserve source names. New optional fields allow older snapshots to decode. No raw thread or new attachment payload is required.

Knowledge Sources shows enabled source health, limits and last successful checks. Magic Reply adds preferences, a context preview, editable review, regeneration and explicit copy or insert. Focus and context are checked again before insertion. A posted paste event cannot establish that the receiving app accepted it. There is no send operation. Tone and length are model instructions and fallback text can vary.

## Audit and scope

Inspected AppEnvironment, SuzzmeCore, IntelligenceRouter, SuzzmeUnderstandingPipeline, InformationEngine, InformationStore, source registry, Apple and provider adapters, long-term memory, DailyBriefingBuilder, DayPlannerEngine, ProactiveIntelligenceEngine, voice, companion transfer and summary projections, platform navigation, settings, native design tokens and validation harnesses. The live summary uses the proactive pipeline. The legacy builder, inference routing, memory persistence, scheduler and voice architecture remain in place.

The attachment contained text only. Styling follows the existing Suzzme components. This is a targeted integration and summary pass. Separate evening recap and completed-work history, comprehensive thread resolution, universal action receipts, broader memory controls, full Home, Sidekick, Ask, Settings and widget redesigns, and end-to-end accessibility review remain open. Existing local database readers depend on permissions and third-party schemas. No provider or device has production acceptance from these checks.

## Files touched in this pass

Paths are relative to Suzzme/Suzzme unless indicated. The workspace contained extensive prior edits and untracked files.

- App/AppEnvironment.swift, App/CompanionSummaryStore.swift
- Core/Information/AppleMessagesSource.swift, GmailInformationSource.swift, InformationModels.swift, WhatsAppLocalSource.swift, WhatsAppMessageParser.swift
- Core/Integrations/IntegrationInformationSource.swift
- Core/Intelligence/DayPlannerEngine.swift, SuzzmeUnderstandingPipeline.swift
- Core/Proactive/ProactiveIntelligenceEngine.swift
- Features/Briefing/BriefingView.swift, Features/Sources/SourcesView.swift
- Platform/iOS/MobileCompanionView.swift, Platform/macOS/MagicReplyController.swift, Platform/macOS/MacGlobalInvocationSettings.swift
- Suzzme/Validation (repository root) — ConnectedDay.md, ConnectorAcceptanceChecks.swift, Step10Checks.swift, WhatsAppLocalChecks.swift, apple-native-sources-check.sh, product-flow-check.sh, global-shortcut-check.sh, step10-check.sh

## Verification

The following suites passed with synthetic inputs, temporary stores or mocked transports. The Step 9 count includes the primary run and five persistence phases. The Step 10 count includes two new companion answer checks. The shortcut wrapper now requires the 38 checks its reducer actually runs, up from a stale 29. The Apple native and product-flow build lists include the shared text adapter used by Messages.

| Suite | Result |
| --- | --- |
| Step 6 / Step 7 | 74 / 90 passed |
| Step 8 | 255 passed, including 79 core checks |
| Step 9 | 133 + 2 + 4 + 6 + 7 + 5 passed |
| Step 10 | 345 passed |
| Provider reads / integration core / Google | 413 / 23 / 77 passed |
| Connector acceptance / Apple native | 70 / 34 passed |
| WhatsApp local | Passed SQLite, caption, PDF, direction, time and project fixtures |
| Local knowledge | 51 passed |
| Companion intelligence / Live Activity | 41 / 65 passed |
| Scheduled briefing / global shortcut reducer | 31 / 38 passed |

The first companion intelligence run failed the ordinary-mail exclusion assertion. Restoring the priority guard resolved it. Compiler cache permissions and concurrent edits interrupted several earlier attempts. The table uses completed reruns. The timeline preview was a standalone macOS SwiftUI render with synthetic entries, disclosures forced open, and the surrounding surface simplified. It was checked at 345 points in dark mode and 600 points in light mode. This does not verify an iPhone simulator session, VoiceOver, a real account, push delivery, or keyboard event injection.

Final unsigned Debug builds of the Suzzme scheme succeeded for generic macOS and generic iOS Simulator with Xcode 27.2. The simulator linker reported ambiguous target addresses in dependency objects including AppCheckCore.o. No release signing or physical-device launch was performed. The repository whitespace check passed.
