# Suzzme live verification

## Restored interface

The layout, styling, and navigation choices come from the working snapshot taken before the redesign. The restored files include the shared appearance, Mac sidebar, Home, Today, Daily Summary, settings, presence, and welcome screens. The recent calendar conflict checks, model-loading guards, and memory storage safeguards remain in the app.

## Changes verified in the running Mac app

- Google opened the account chooser in Safari, returned to Suzzme, and completed the account sign-in. Profile showed a signed-in account before and after relaunch.
- Home, Today, Daily Summary, Sources, and Settings opened from the original sidebar. Gmail and Google Calendar showed existing access.
- Clicking Home while Profile was open now dismisses Profile and shows the Home composer.
- The deployed account API responded successfully to a read-only request for zero account records.

## Regression checks

| Suite | Passed |
| --- | ---: |
| OAuth SDK | 19 |
| Google integration | 77 |
| Account and companion | 34 |
| Provider adapters | 413 |
| Integration safety | 191 |
| Connector acceptance | 70 |
| Product flows | 41 |
| Rolling summary | 345 |
| Summary follow-up | 26 |

The product-flow checks confirmed that “What do I have today?” includes upcoming appointments and reminders. That answer leaves the stored rolling summary intact. The rolling summary still limits its content to the last twelve hours.

The Google live run covered account sign-in. Each connector’s fresh consent, selected-resource reads, and revocation still require an account-specific acceptance run.

## iPhone simulator

All three UI tests passed on the dedicated Suzzme simulator. They exercised dark-mode mascot setup and onboarding, Today, Daily Summary, Settings, Voice, the Google sign-in entry point, and validation of an empty email login form.

## Physical iPhone 15

Xcode installed the full development-signed app, including the bundled voice assets. The phone rendered onboarding, the sign-in screen, Today, Daily Summary, and Ask Suzzme. Today and Daily Summary showed a briefing received from the Mac, including a Gmail subject from the selected source. The existing Summary and Ask links opened their respective screens on the phone.

The iPhone already had an active session when the companion views were inspected. The live Google account chooser and callback were verified on the Mac. Sign in with Apple is disabled in the current iOS configuration, and Ask reports that on-device model mode is unavailable on this iPhone.

The automatic hardware suite could not start because the free Apple development profile had reached its three-app limit. The suite requires a separate signed XCTest runner on the phone. The hardware results above came from direct launches and screen checks. The simulator ran the complete XCTest suite.

The Mac, iOS simulator, and signed iPhone builds succeeded. `git diff --check` passed.
