#!/bin/zsh
set -eu
cd "${0:A:h}/.."
output=$(mktemp -d)
trap 'rm -rf "$output"' EXIT

xcrun swiftc -disable-sandbox -swift-version 6 -enable-upcoming-feature NonisolatedNonsendingByDefault -module-cache-path "$output/cache" -parse-as-library \
  -framework SwiftData -framework SwiftUI -framework EventKit -framework AVFoundation -framework Speech -framework Contacts -framework NaturalLanguage -framework AppIntents \
  Suzzme/Core/Models/SuzzmeItem.swift \
  Suzzme/Core/Context/SuzzmeContextQuery.swift \
  Suzzme/Core/Context/SuzzmeContextItem.swift \
  Suzzme/Core/Connectors/AppleContextSources.swift \
  Suzzme/Core/Connectors/AppleContextPermissions.swift \
  Suzzme/Core/Connectors/ContactNameResolver.swift \
  Suzzme/Core/Privacy/PrivacyEngine.swift \
  Suzzme/Core/Privacy/CrossDevicePolicy.swift \
  Suzzme/Core/LongTermMemory/LongTermMemoryModels.swift \
  Suzzme/Core/LongTermMemory/LongTermMemoryStore.swift \
  Suzzme/Core/Information/InformationModels.swift \
  Suzzme/Core/Proactive/ProactiveModels.swift \
  Suzzme/Core/Intelligence/LearningBuddyEngine.swift \
  Suzzme/Core/Intelligence/ZoomMeetingIntelligenceEngine.swift \
  Suzzme/Intents/SuzzmeAppIntents.swift \
  Validation/ZoomAndSiriChecks.swift \
  -o "$output/ZoomAndSiriChecks"

"$output/ZoomAndSiriChecks"
