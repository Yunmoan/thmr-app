#!/bin/bash
set -euo pipefail

version_args=(
  "--build-name=$IOS_VERSION"
  "--build-number=$IOS_BUILD_NUMBER"
  "--dart-define=THMR_CLIENT_VERSION=$CLIENT_VERSION"
)

if [[ ${1:-} == --testflight ]]; then
  if [[ ${IOS_WIDGET_ENABLED:?} == false ]]; then
    project=ios/Runner.xcodeproj/project.pbxproj
    cp "$project" "$RUNNER_TEMP/Runner.pbxproj"
    trap 'cp "$RUNNER_TEMP/Runner.pbxproj" "$project"' EXIT
    export THMR_APP_ONLY=1
    (cd ios && pod install)
  fi
  flutter build ipa --release --no-pub "${version_args[@]}" \
    --export-options-plist="$RUNNER_TEMP/ios-export-options.plist"
  app=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app
  codesign --verify --deep --strict "$app"
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")" = "$IOS_BUNDLE_ID"
else
  flutter build ios --release --no-codesign --no-pub "${version_args[@]}"
  app=build/ios/iphoneos/Runner.app
fi

plist="$app/Info.plist"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")" = "$IOS_VERSION"
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$plist")" = "$IOS_BUILD_NUMBER"
test "$(/usr/libexec/PlistBuddy -c 'Print ITSAppUsesNonExemptEncryption' "$plist")" = false
if [[ -e "$app/Frameworks/App.framework/flutter_assets/assets/updater" ]]; then
  echo '::error::The iOS app contains desktop updater scripts.'
  exit 1
fi
lipo "$app/Frameworks/Mpv.framework/Mpv" -verify_arch arm64

extension="$app/PlugIns/RadioWidget.appex"
if [[ ${1:-} == --testflight && $IOS_WIDGET_ENABLED == false ]]; then
  test ! -e "$extension"
else
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$extension/Info.plist")" = cn.yunmoan.thmr.RadioWidget
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$extension/Info.plist")" = "$IOS_VERSION"
  test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$extension/Info.plist")" = "$IOS_BUILD_NUMBER"
  lipo "$extension/RadioWidget" -verify_arch arm64
fi
