# Mac to iPhone Daily Summary acceptance

## Evidence from 10 November 2026

This record distinguishes local checks from live-device acceptance. No real
same-account transfer has been accepted in this session.

| Check | Result | Scope |
| --- | --- | --- |
| `zsh Validation/account-companion-check.sh` | 34 passed | Isolated transport sessions, ownership, removal ordering, bounded requests, and playback policy; no live account/network |
| `zsh Validation/companion-delivery-check.sh` | 39 passed | Push delivery fixtures |
| `CompanionDeliveryDatabaseChecks.mjs` with isolated PGlite | 21 passed | Repository migrations, account isolation, preferences, device ownership, delivery jobs, and cleanup; not deployed database acceptance |
| Simulator runtime | Blocked | CoreSimulator service connection invalid; repeated interaction capture could not connect |
| Physical runtime | Pending | Xcode lists `iphone 15`, but interaction-session discovery rejects that target and exposes only simulators |

The compile-blocking `InformationSourceID.notes` case in
`InformationInspectionView.symbol(for:)` was added so the app can proceed to
build validation. A successful build alone does not accept the transfer.

## Follow-up on 11 November 2026

- Fixed iOS compilation by guarding the Mac-only Messages and Notes database
  paths and WhatsApp connection references. The iPhone WhatsApp section now
  explains that source setup belongs on the Mac.
- Xcode builds succeeded for both `iphone 15` (40.628 seconds) and `My Mac`
  (33.611 seconds) after these fixes. Building does not install, launch, or prove
  delivery on either device.
- Xcode's latest completed Mac build succeeded. Its build log includes development
  signing of the app. The missing Notes switch case no longer blocks that build.
- Xcode lists the physical `iphone 15` as an eligible iOS 27.2 destination.
- Device Interaction explicitly reports that this installation supports simulators
  only; it cannot observe the physical iPhone or Mac UI.
- `xcrun devicectl --timeout 15 list devices` timed out without a device identifier.
- On a later retry, Xcode listed simulators again and a workspace interaction
  session opened on iPhone 18 Pro (iOS 27.2). Its simulator build succeeded with
  no errors. Runtime launch and transfer acceptance are separate from this build.
- That retry still could not observe the app: install/run and a single
  screen/hierarchy capture both failed with "The device simulator cannot be
  connected." The session closed successfully. No account restoration, prepared
  summary, or transfer was observed.
- Live account identity, payload equality, offline/stale presentation, sharing
  removal, logout, and account switching still require device observation. The
  user was asked to report the phone's Summary state and preparation time without
  sharing credentials or personal summary content.

## Existing implementation checked

- `CompanionSummaryStore.publish` reads back the payload through the authenticated
  load path and compares it with the serialized publication before reporting success.
- `CompanionSummaryTransport` scopes operations to one UID and bypasses HTTP caches.
- `AppEnvironment.loadCompanionSummary` rejects retired request/account results and
  preserves the existing summary when a refresh fails.
- Account clearing removes the previous account's local summary cache and presentation.
- Sharing removal queues behind pending uploads to prevent an upload restoring a
  summary after sharing is disabled.

These are code observations, not evidence of physical-device behavior.

## Live acceptance procedure

Use signed Mac and iPhone builds and a dedicated test account where possible.
Keep tokens, credentials, and personal summary contents out of evidence logs.

1. Sign into the same account on both devices. Confirm the account locally.
2. On Mac, enable summary sharing and prepare a fresh Daily Summary using selected
   sources. Confirm publishing succeeds. Use the prepared time, not upload time,
   when comparing payloads.
3. On iPhone, refresh Summary. Compare generated time (accounting for display time
   zone), narration, the bounded published items, source labels, and limitations.
   The phone payload contains at most 12 items; it is not a copy of every Mac record.
4. Disconnect iPhone networking after a successful receive. Verify the cached
   summary remains readable and a failed refresh is clearly reported. Restore
   networking and verify refresh recovery.
5. With an older prepared summary, verify stale labeling. Do not change the device
   clock to manufacture this result.
6. Disable sharing on Mac, then refresh iPhone while online. Verify the published
   summary and cached history disappear. An offline phone cannot observe revocation
   until it reconnects.
7. Re-enable sharing and prepare a fresh result. Sign out on iPhone and verify its
   previous summary is no longer visible, including saved-day views and presence.
8. Sign into a different test account and verify no prior account content appears.
   Switch back and verify only that account's shared result is loaded.

Record build versions, platforms, prepared time, pass/fail for each step, and
sanitized failure descriptions. Mark acceptance complete only after the required
signed-device checks pass.

## Prepared Calendar reviews

The companion transport fixture, prepared-review projection tests, isolated
database tests, and push worker fixtures cover expiry, account ownership,
duplicate notifications, disabled settings, and withdrawal of a claimed job.
Physical-device transfer and Apple push delivery remain pending.

1. Use the same dedicated test account on a signed Mac and iPhone. Enable
   summary sharing on the Mac and confirm that iPhone Today has no review cards.
2. Enable **Share Calendar reviews with iPhone** on the Mac. Prepare an upcoming
   meeting and an overlap, then refresh iPhone Today. Compare event titles,
   times, and the Calendar check time. Open a card and verify that it directs
   Calendar changes to Today on the Mac.
3. In an environment with the prepared-review migration and worker, enable
   Time-Sensitive Help and iPhone alerts. Queue one meeting brief. Verify that
   repeated Mac refreshes produce one generic notification for its revision.
   Tap it with a previous day selected and verify that it opens current Today.
4. Disconnect the iPhone and verify that current saved reviews are labeled.
   Verify that expired reviews disappear. Restore networking and refresh.
5. Turn Calendar review sharing off on the Mac. Refresh on iPhone and check
   that the cards disappear, Daily Summary can still sync, and no queued alert
   arrives. Then switch accounts and verify that the previous cards stay hidden.
