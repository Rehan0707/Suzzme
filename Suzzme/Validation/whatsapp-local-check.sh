#!/bin/zsh
set -eu
cd "${0:A:h}/.."
output=$(mktemp -d)
trap 'rm -rf "$output"' EXIT

xcrun swiftc -swift-version 6 -enable-upcoming-feature NonisolatedNonsendingByDefault -parse-as-library \
  -module-cache-path "$output/cache" -lsqlite3 \
  Suzzme/Core/Context/SuzzmeContextItem.swift Suzzme/Core/Context/SuzzmeContextQuery.swift Suzzme/Core/Models/SuzzmeItem.swift \
  Suzzme/Core/Privacy/PrivacyEngine.swift Suzzme/Core/Information/InformationModels.swift \
  Suzzme/Core/Integrations/SharedAppScreenshot.swift \
  Suzzme/Core/Information/WhatsAppMessageParser.swift Suzzme/Core/Information/WhatsAppAnnouncementEvidence.swift \
  Suzzme/Core/Information/WhatsAppLocalSource.swift Validation/WhatsAppLocalChecks.swift \
  -o "$output/WhatsAppLocalChecks"
"$output/WhatsAppLocalChecks"
