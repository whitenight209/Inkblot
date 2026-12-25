#!/bin/bash
# Build both clients locally. Only --publish NOTES.md changes GitHub.
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -ne 0 && ( $# -ne 2 || $1 != --publish || ! -s ${2:-} ) ]]; then
  echo "Usage: $0 [--publish NOTES.md]" >&2
  exit 2
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
keys="$HOME/.inkblot/android-release"
signer="$ANDROID_HOME/build-tools/36.0.0/apksigner"
if [[ $# -gt 0 ]]; then
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit changes first" >&2; exit 1; }
  commit=$(git rev-parse HEAD)
  gh auth status >/dev/null
fi
# Generate the shared bindings once before parallel client builds.
core/build.sh
(cd clients/macos && INKBLOT_CORE_READY=1 ./build.sh) &
mac_job=$!
(cd clients/android && ./gradlew -PbindingsReady assembleRelease testReleaseUnitTest lintRelease) &
android_job=$!
failed=0
wait "$mac_job" || failed=1
wait "$android_job" || failed=1
[[ $failed -eq 0 ]] || exit 1
app="$PWD/clients/macos/dist/Inkblot.app"
mac=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")
dir="$PWD/clients/android/app/build/outputs/apk/release"
android=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["elements"][0]["versionName"])' "$dir/output-metadata.json")
out="$PWD/release/mac-$mac-android-$android"
mkdir -p "$out"
zip="$out/Inkblot-$mac-macOS-arm64.zip"
apk="$out/Inkblot-$android-Android.apk"
ditto -c -k --keepParent "$app" "$zip"
(cd clients/macos
 swift Tools/SignUpdate.swift "$HOME/.inkblot/inkblot-update.key" "$zip"
 INKBLOT_UPDATE_TEST_ZIP="$zip" INKBLOT_UPDATE_TEST_VERSION="$mac" swift test --filter 'UpdateTests|CoreTests|SyncTests|PublicationTests')
"$signer" sign --ks "$keys/inkblot.p12" --ks-key-alias inkblot --ks-pass "file:$keys/password" \
  --v4-signing-enabled false --out "$apk" "$dir/app-release-unsigned.apk"
"$signer" verify "$apk"
files=("$zip" "$zip.sig" "$apk")
(cd "$out"
 shasum -a 256 "${files[@]##*/}" > SHA256SUMS
 shasum -a 256 -c SHA256SUMS)
files+=("$out/SHA256SUMS")
echo "$out"
[[ $# -gt 0 ]] || exit 0

# Verify both draft inventories before either updater can see a release.
tags=("android-v$android" "v$mac")
for tag in "${tags[@]}"; do
  gh release create "$tag" --draft --target "$commit" --notes-file "$2" \
    --title "Inkblot • macOS $mac / Android $android ($tag)" "${files[@]}"
  gh release view "$tag" --json assets,isDraft | python3 -c '
import hashlib,json,pathlib,sys
release = json.load(sys.stdin)
expected = {p.name: "sha256:" + hashlib.sha256(p.read_bytes()).hexdigest()
            for p in map(pathlib.Path, sys.argv[1:])}
actual = {a["name"]: a["digest"] for a in release["assets"]}
if not release["isDraft"] or actual != expected:
    sys.exit("Draft asset verification failed")
' "${files[@]}"
done
gh release edit "android-v$android" --draft=false --latest=false
gh release edit "v$mac" --draft=false --latest=true
