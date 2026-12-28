# Suzzme proactive companion plan

**Recommendation** — Build on Daily Summary so Suzzme can spot a meaningful change, prepare the next step, and bring the result back for review. Start with meeting prep and calendar conflicts on Mac. Add persistent delegation, phone handoff, and optional cloud execution as the same workflow matures.

## What Claude Duet does

Duet reuses the user's Claude memory and connected apps. It delivers a morning brief, checks connected apps periodically, and decides which changes warrant an interruption. The user can hand off a goal by text or voice. A cloud computer continues working when their device is off, and the task list shows the status and results. Duet prepares drafts and requests approval for important actions. Anthropic's December 10 launch update adds standing permissions for narrowly defined actions and the ability to watch or take over its remote browser. This assessment uses Anthropic's published product behavior. [Introduction](https://claude.com/resources/articles/claude-duet) · [December 10 launch update](https://claude.com/resources/articles/claude-duet-waitlist-lifted) · [Safety and controls](https://claude.com/resources/articles/claude-duet-safety-privacy-and-security)

## What transfers to Suzzme

| Duet pattern | Suzzme foundation | Product change |
| --- | --- | --- |
| Morning brief | Daily Summary, Daily Context, day planning, scheduled preparation and spoken readout | Lead with the top decisions and prepared work. Keep the full day available below. |
| Timely check-ins | Proactive classification, overlap detection, dismissed opportunities, time-sensitive delivery | Alert when a fresh change affects the user's next decision. Add snooze, quiet hours, a notification cap, and a short explanation with evidence. |
| Meeting prep and follow-ups | Selected Calendar, Reminders, email and local knowledge, with in-progress reply and meeting intelligence | Turn a preparation opportunity into a saved brief or editable draft. Extract follow-up candidates only from positive evidence of a commitment. |
| One conversation for handoff | Ask Suzzme voice and text, active-session context, Personal Memory | Attach tasks and results to a resumable conversation. Keep task lifetime independent of the chat view or voice session. |
| Background tasks and finished work | Mac Background Tasks shows scheduled briefing status and receipts | Extend that surface into a place to inspect, steer, cancel and open delegated work. Use native result cards and exports for finished work. |
| Preview and approve important actions | Central action policy, Calendar and Reminders execution with verified readback | Convert a saved suggestion into a fresh plan when opened for approval. Add supported provider writes later through the same boundary. |
| Work while devices are off | Mac preparation runs while eligible, and companion code includes delivery of bounded prepared summaries and a cloud agenda fallback | Prove phone delivery first. Add opt-in cloud execution for selected cloud-capable sources only after a separate release gate. The current cloud agenda uses saved text entries. |

Repository references — [Product vision](../Suzzme/PRODUCT_VISION.md) · [Proactive engine](../Suzzme/Suzzme/Core/Proactive/ProactiveIntelligenceEngine.swift) · [Background Tasks](../Suzzme/Suzzme/Features/Background/BackgroundTasksView.swift) · [Action coordinator](../Suzzme/Suzzme/Core/Actions/ActionExecutionCoordinator.swift) · [Companion transfer acceptance](../Suzzme/Validation/CompanionTransferAcceptance.md) · [Cloud agenda migration](../supabase/migrations/20261117130000_cloud_daily_summary.sql)

## The first user experience

1. **Set up once.** Choose the Daily Summary time and authorized sources. Show one sample result using Calendar and Reminders. Offer separate choices for time-sensitive alerts and sharing prepared results with iPhone.
2. **Start the day in Today.** Highlight up to three priorities. Each item says what changed or is due, why it matters, and when the source was checked. A prepared item opens directly into the result. Daily Summary can still read the overview aloud.
3. **Open work that is already prepared.** For a meeting, show its time and attendees where available, two or three grounded points, and links to authorized sources. If Suzzme finds an overlap, show both commitments and up to two candidate times, based on available calendars. Label incomplete coverage and invitee availability explicitly.
4. **Hand off more by voice or text.** “Before my 2 PM call, pull together the last decision and the open questions.” Ask Suzzme returns a task card with its intended result and deadline. If a later step needs input, work that can finish independently remains available for review.
5. **Review the result.** Edit or copy a draft, open the source, snooze a follow-up, or dismiss it. For an event change, see the exact edit and confirm it on the executing device. Show completion only after verified readback.

An example alert is “Your 2 PM client call now overlaps a calendar block. I prepared the call brief and found two openings on your calendar.” The tap opens the evidence, the brief, and the proposed times. Calendar-only setup still supports agendas and conflicts. A meeting with unavailable notes gets a short calendar-based brief with a coverage label.

### Where it lives

- **Mac Today and Daily Summary** surface the priorities and ready items. **Background Tasks** expands to show running work, work waiting for input, and completed results. Task detail holds the source links, result versions, and execution receipt.
- **Ask Suzzme** opens the same task from text or voice. The Mac notch and menu bar provide a compact status and an open action, using existing Presence and Assistant State.
- **iPhone Today** gains a “Needs you” section once signed-device delivery passes. Stage one supports viewing an explicitly shared result and opening it from a generic push. Phone delegation and approvals require account-scoped commands and validation on the executing device. Current summary Live Activity behavior remains the system entry point for existing summary sessions.

## Implementation

### Durable preparation

Keep the existing information and briefing pipeline. Feed eligible `ProactiveIntelligenceEngine` opportunities and explicit Ask Suzzme requests into a typed preparation queue. The first recipes produce a meeting brief, conflict options, or a reply draft. Each declares the authorized inputs it may read, output type, expiry and time/size budget. Use existing local model routing, grounded evidence and deterministic fallbacks. A result records its source coverage and captured revisions. Begin with in-app result cards and Markdown export where useful.

Persist a local task with a stable ID, request origin, goal, recipe, deadline, execution location, source scope and versions, state, and result references. Use `queued`, `running`, `waiting for device`, `needs input`, `ready for review`, `completed`, `failed` and `cancelled` states as appropriate. “Draft ready” means preparation succeeded. An external effect has its own action receipt. Keep sanitized transition history and user-visible error reasons. Reuse the Mac scheduler lifecycle for UI-close, sleep, resume and cancellation behavior. Resume eligible read-only preparation from durable checkpoints. Deduplicate by opportunity or request identity and input revision, discarding late results after cancellation or source revocation.

### Attention and memory

Begin with overlap before a near-term commitment, a confirmed schedule change, or an explicit commitment nearing its due time. Rank by deadline, freshness, user-selected importance and whether the user can act. Start with one routine brief daily and a proposed cap of two proactive interruptions per day, with other items collected in Today. Respect quiet hours, system notification settings, relevance feedback, expiry and stable fingerprints. Material changes can update an existing card. Use “Helpful,” “Snooze” and “Show less like this” to tune local preferences. Lightweight history can reopen a prior task. Store lasting preferences through Personal Memory with the existing inspect, correct and delete controls.

### Permissions and execution

Model output can propose work. The execution boundary validates the recipe, account, source grants, recipient or target, and permitted action. Source text contributes evidence and has no authority to grant access or trigger external writes. Credentials stay behind the provider adapter. Logs and lock-screen alerts use minimal metadata. Recheck authorization before retrieving, publishing or committing, and expire derived work when the relevant source is revoked. Keep source-scoped drafts and evidence on the Mac by default.

For Calendar and Reminders, turn a saved candidate into a fresh resolved action via `SuzzmeActionExecutionCoordinator` when the user opens it. The coordinator currently keeps one pending action for an active request and expires plans after five minutes. The saved task therefore carries no executable approval. Bind confirmation to the exact resolved action and version. Before executing delayed or cross-device writes, add durable receipts and reconcile uncertain outcomes against the provider before retrying. If the event, target or recipient changes, show a fresh preview. Initially use editable drafts with copy or an app handoff. Later, an in-app Send action requires separate write authorization, a preview of account, recipients and final text, and a verified result.

### Mac and cloud execution

Run the first recipes on an awake Mac with Suzzme running. Show “Waiting for your Mac” when execution needs its local sources and the device is unavailable. Reuse the account and delivery infrastructure for explicitly shared, bounded result previews. Publish opaque task IDs and versions with the display data. Verify authorization again when the phone opens a result. Test account switch, revocation, stale cache and push deduplication on signed devices before enabling the feature publicly.

For optional cloud execution, start with a read-only cloud calendar workflow that prepares a brief using a separately enabled provider connection. A hosted worker uses durable claims, bounded retries, per-account limits and an account-scoped connector. Checkpoint the run across worker restarts and publish results through the same task model. Clearly disclose which provider data is processed and retained, show where the run executes, and make it easy to pause and revoke. Mac-only sources such as selected local files, EventKit and explicitly shared screen context stay with Mac execution. Design the cloud runner after measuring demand for off-device completion and verifying the applicable provider grants.

## Release sequence

| Phase | Deliverable | Exit condition |
| --- | --- | --- |
| **1. Proactive Mac MVP** | Calendar and Reminders. Meet-ready brief, conflict card, sources and freshness, a local prepared result, and exact confirmation for supported calendar edits. | A user gets the prepared result through Today, opens it with evidence, and verifies an approved change. A moved or cancelled event retires the old result. |
| **2. Delegation and useful drafts** | Durable task queue, Ask Suzzme handoff, richer Background Tasks, one-off or scheduled preparation recipes, and editable follow-up drafts. Pilot selected email only with the appropriate source grant. | A task survives view closure and can resume after an interruption. A new reply, stale permission or changed due date invalidates its old draft. |
| **3. Mac-to-iPhone handoff** | Same-account viewing and generic pushes for ready work or decisions. Add phone-origin requests and approvals after the command path is verified. | On signed devices, results arrive once, stale and offline states are accurate, revocation propagates, and any approval is checked on the executing device. |
| **4. Optional work while Mac is off** | One opt-in cloud calendar recipe with budget controls and explicit execution location. Expand to selected Google, Slack or Notion use cases based on demand and provider acceptance. | A test run completes while the Mac is off and survives a worker restart. Revocation stops new access, retires queued work, and prevents late publication. |

Remote browser control, broad app automation, publishing, and transactions sit outside this roadmap. Prioritize connector-backed workflows and prepared artifacts through the first four phases.

### First sprint

1. Build a synthetic day with an afternoon meeting, a conflicting calendar event, a reminder deadline, an update that moves the meeting, and one unavailable source.
2. Wire the existing preparation and conflict opportunities to a bounded `MeetingBrief` and conflict proposal. Persist one result per opportunity revision and expose change, expiry and source details.
3. Render the result in Today. Use the current action coordinator for a freshly resolved Calendar edit, and reuse the Background Tasks receipt pattern for visibility.
4. Exercise the whole path on a signed Mac. Cover unchanged refresh, time zone and recurring-event changes, missing permissions, restart, wake, dismissal, approval expiry, and a double tap on confirmation. Keep paid integrations and live OAuth outside this first slice.

### Pilot measures

- **Usefulness** — Track the share of prepared cards opened, kept, copied or approved. Ask pilot users which item saved them preparation time.
- **Interruption quality** — Review “Helpful,” snooze and dismissal rates for alerts. Aim for at least 75% of rated alerts to be helpful during the pilot. Treat the target and daily cap as starting settings.
- **Correctness** — Audit that times and participant claims have authorized evidence, that changed inputs retire old drafts, and that restart and retry do not duplicate effects. Zero unauthorized or duplicate writes in acceptance runs is a release gate.
- **Reliability and cost** — Measure on-time preparation on eligible devices, failure reasons, off-device demand and cost per completed cloud recipe. Keep personal content out of analytics.

The plan is based on Anthropic's published materials and a read of the current Suzzme checkout, which includes changes in progress. It assumes a Mac-first first release using Calendar and Reminders. The existing iPhone delivery and provider acceptance records set the verification gates for later phases.

## Implementation progress

Mac Today and Background Tasks show prepared calendar briefs and overlaps. Briefs use event details and up to three explicitly labeled agenda or preparation points from Calendar notes. Open-time suggestions use the checked calendars between 9 AM and 6 PM. Suzzme resolves the exact event for approval, then checks the target and the proposed slot again before saving.

Ask Suzzme queues today's meeting briefs by title, start time, or “next meeting.” The queue is stored locally and resumes when the Mac is available. Background Tasks and the original Ask Suzzme response show each result. Time-Sensitive Help sends generic local notifications that open Today, with a starting limit of two alerts per day from 8 AM to 10 PM in the configured summary time zone.

Ask Suzzme can also queue a follow-up by exact Gmail subject. The draft worker searches the selected inbox for messages from the past seven days, reads one matching message under existing Gmail content consent, and generates an editable draft locally. Background Tasks opens drafts for editing and copying. An inbox update, review, or copy can recheck the thread revision using the read-only Gmail thread API. A changed thread retires the previous draft. Drafts expire after two days. [Gmail thread API](https://developers.google.com/workspace/gmail/api/reference/rest/v1/users.threads/get)

Mac Settings now has a separate opt-in to share up to three Calendar reviews with the same account on iPhone. Today shows titles, times, and when the Mac checked Calendar. Saved reviews expire after two hours or when their events begin or end, depending on the review. The database and worker fixtures verify account isolation, alert deduplication, lease revalidation, and cancellation. Notifications carry a generic prompt that opens Today. [Apple notification payload guidance](https://developer.apple.com/documentation/usernotifications/generating-a-remote-notification)

Background Tasks can schedule a meeting brief every day or on weekdays. Users set the time and can enter an event title or leave it blank for the next meeting. The scheduler uses the Mac’s local time zone, catches up on the current day after wake or relaunch, and saves each task and its daily receipt together. Turning the schedule off pauses future work.

Phone-originated requests and approvals and off-device preparation remain open. The prepared-review migration and worker require deployment before live alerts can be verified. Signed-device Calendar approval, live Gmail acceptance, and same-account companion delivery remain acceptance gates.
