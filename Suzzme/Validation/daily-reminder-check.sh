#!/bin/zsh
set -eu
cd "${0:A:h}/.."
reminder_output=$(mktemp -d)
trap 'rm -rf "$reminder_output"' EXIT
print 'import Foundation' > "$reminder_output/Preferences.swift"
sed -n '/^struct ProactivePreferences:/,/^enum ProactiveCandidateKind/{ /^enum ProactiveCandidateKind/d; p; }' Suzzme/Core/Proactive/ProactiveModels.swift >> "$reminder_output/Preferences.swift"
xcrun swiftc -swift-version 6 -parse-as-library -framework UserNotifications "$reminder_output/Preferences.swift" \
 Suzzme/Platform/Shared/ProactiveNotificationDelivery.swift Validation/DailyReminderChecks.swift -o "$reminder_output/Checks"
"$reminder_output/Checks"
