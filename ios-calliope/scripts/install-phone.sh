#!/bin/sh
# Builds the iPhone app and installs it over the copy already on a connected phone, keeping its data.
#
# The copy on the phone was first signed with the team's wildcard profile, whose App ID prefix (77RP6FCMA6)
# predates the explicit App ID Xcode now creates (prefix P53TP5M578). iOS refuses an update whose
# application-identifier differs, so this signs with the wildcard profile, without iCloud, until the
# explicit App ID uses the old prefix (see README, "Sync").
#
#   scripts/install-phone.sh <device name or UDID>
set -eu
DEVICE="${1:?device name or UDID}"
cd "$(dirname "$0")/.."
PROFILE=$(grep -la "iOS Team Provisioning Profile: \*" ~/Library/Developer/Xcode/UserData/Provisioning\ Profiles/*.mobileprovision | head -1)
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
xcodebuild -scheme Calliope -destination 'generic/platform=iOS' -derivedDataPath build/dd-wild CODE_SIGNING_ALLOWED=NO build -quiet
APP=build/dd-wild/Build/Products/Debug-iphoneos/Calliope.app
cp "$PROFILE" "$APP/embedded.mobileprovision"
cat > build/wild.entitlements <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>application-identifier</key><string>77RP6FCMA6.com.lot23.calliope</string>
<key>com.apple.developer.team-identifier</key><string>P53TP5M578</string>
<key>get-task-allow</key><true/>
<key>keychain-access-groups</key><array><string>77RP6FCMA6.com.lot23.calliope</string></array>
</dict></plist>
PLIST
for f in "$APP"/*.dylib; do codesign --force --sign "$IDENTITY" "$f"; done
codesign --force --sign "$IDENTITY" --entitlements build/wild.entitlements "$APP"
xcrun devicectl device install app --device "$DEVICE" "$APP"
