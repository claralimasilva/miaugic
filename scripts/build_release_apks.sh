#!/usr/bin/env bash
# Call from repository root. No signing credentials required.
set -euo pipefail
out=${1:?output directory required}
shift
mkdir -p -- "$out"
apks=build/app/outputs/flutter-apk

flutter build apk --release --no-pub "$@"
cp "$apks/app-release.apk" "$out/miaugic.apk"

# Flutter's split mode sets AGP ABI filters for the final APK, including
# plugin JNI libraries. Disable Flutter's normal ABI versionCode offsets.
abis=(arm64-v8a armeabi-v7a x86_64)
for abi in "${abis[@]}"; do rm -f -- "$apks/app-$abi-release.apk"; done
GRADLE_OPTS="${GRADLE_OPTS:+$GRADLE_OPTS }-Dorg.gradle.project.force-version-code-ignoring-abi=true" \
  flutter build apk --release --no-pub --split-per-abi "$@"
for abi in "${abis[@]}"; do
  cp "$apks/app-$abi-release.apk" "$out/miaugic-$abi.apk"
done
