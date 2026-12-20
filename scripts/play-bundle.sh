#!/usr/bin/env bash
# Builds the Android App Bundle (.aab) that Google Play takes, signed with the
# Play upload key. scripts/release.sh builds the same bundle for each GitHub
# release; the arm64 APK it builds for sideloading stays on the committed
# debug key.
#
# The upload key lives outside the repo. Make it once, keep a backup of the
# .jks file and its password somewhere safe (a password manager), then point
# android/key.properties at it (that file is gitignored):
#
#   keytool -genkeypair -v -keystore ~/.android-upload-keys/mp3sorter/upload.jks \
#     -alias upload -keyalg RSA -keysize 2048 -validity 10000
#
#   # android/key.properties
#   storeFile=/home/you/.android-upload-keys/mp3sorter/upload.jks
#   storePassword=...
#   keyAlias=upload
#   keyPassword=...
#
# With Play App Signing on (the default for new apps), Google holds the key that
# signs what users install; this one only proves an upload came from you, and
# Play support can reset it if it's lost.
set -euo pipefail
cd "$(dirname "$0")/.."

if [ ! -f android/key.properties ]; then
  echo "!! android/key.properties is missing; see the top of this script." >&2
  exit 1
fi

flutter pub get
flutter analyze
flutter test
flutter build appbundle --release -PplayUpload=true

echo "==> build/app/outputs/bundle/release/app-release.aab"
