#!/bin/sh
# Builds the iPhone app (automatic signing, iCloud on) and installs it over the copy on a connected,
# unlocked phone, keeping its data. Backs up the phone's library.json first (read-only).
#
#   scripts/install-phone.sh <device name or UDID>
set -eu
DEVICE="${1:?device name or UDID}"
cd "$(dirname "$0")/.."
B="build/phone-backup-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$B"
xcrun devicectl device copy from --device "$DEVICE" --domain-type appDataContainer --domain-identifier com.lot23.calliope \
  --source "Library/Application Support/Calliope/library.json" --destination "$B/library.json" >/dev/null \
  || { echo "Couldn't back up the phone (locked, asleep or not connected?). Not installing."; exit 1; }
xcodebuild -scheme Calliope -destination 'generic/platform=iOS' -derivedDataPath build/dd-dev -allowProvisioningUpdates build | tail -1
xcrun devicectl device install app --device "$DEVICE" build/dd-dev/Build/Products/Debug-iphoneos/Calliope.app
