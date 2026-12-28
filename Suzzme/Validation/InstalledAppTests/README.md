# Installed Suzzme smoke tests

This XCTest target exercises the signed Debug app with bundle ID `rehan.Suzzme`. Install the app before running the tests. The runner uses the app's existing Debug launch arguments to open setup and account screens.

- Setup checks the dark mascot picker and the onboarding entry point.
- Companion navigation checks Today, Daily Summary, Settings, and Voice.
- Account checks that Google sign-in is available and the email form rejects empty credentials.

Run the tests from the directory containing this README. Use the identifier of a booted simulator with the Debug app installed.

```sh
xcodebuild -project InstalledAppTests.xcodeproj -scheme InstalledAppTests \
  -destination "platform=iOS Simulator,id=SIMULATOR_ID" -parallel-testing-enabled NO test
```

Hardware runs require a development-signed XCTest runner on the iPhone in addition to Suzzme. On a free Apple development profile, both apps count toward the installed-app limit. The signed runner can be built with `build-for-testing` and installed as an app through Xcode. Xcode also supports running against installed test artifacts through the `UseDestinationArtifacts` option in `xcodebuild.xctestrun`.

An XCTest run does not submit account credentials or change provider permissions. Use a signed app and a real account to verify that Google's account chooser returns to Suzzme and Profile shows a signed-in session.
