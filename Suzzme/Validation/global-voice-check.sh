#!/bin/zsh
set -eu
cd "${0:A:h}/.."
output=$(mktemp -d)
trap 'rm -rf "$output"' EXIT
# Same-file test extensions can inspect private callback ownership without
# adding testing entry points to the controller that ships in the app.
cat Suzzme/Core/Voice/VoiceSessionController.swift Validation/GlobalVoiceChecks.swift > "$output/VoiceControllerChecks.swift"
xcrun swiftc -disable-sandbox -swift-version 6 -parse-as-library -module-cache-path "$output/ModuleCache" \
 -framework AVFoundation -framework Speech -framework NaturalLanguage \
 Suzzme/Core/Models/SuzzmeAssistantState.swift \
 Suzzme/Core/Voice/VoiceTranscriptFinalizer.swift \
 "$output/VoiceControllerChecks.swift" -o "$output/GlobalVoiceChecks"
"$output/GlobalVoiceChecks"
