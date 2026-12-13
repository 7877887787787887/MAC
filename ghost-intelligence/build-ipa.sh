#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
xcodegen generate
xcodebuild -project GhostIntelligence.xcodeproj -scheme GhostIntelligence -configuration Release -sdk iphoneos -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
app=build/Build/Products/Release-iphoneos/GhostIntelligence.app
test -f "$app/GhostIntelligence"
/usr/bin/plutil -lint "$app/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print :UILaunchStoryboardName' "$app/Info.plist")" = LaunchScreen
find "$app" -name LaunchScreen.storyboardc -type d | grep -q .
echo "Verified native launch storyboard and Info.plist configuration"
mkdir -p output
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
cp -R "$app" "$stage/Payload/"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
out="$PWD/output/GhostIntelligence-$version-unsigned.ipa"
(cd "$stage" && zip -qry "$out" Payload)
unzip -tq "$out"
echo "$out"

