#!/bin/bash
set -euo pipefail
python3 - <<'PY'
import os,urllib.parse
url=os.environ.get('SPYDER_ROOT_SERVER_URL','')
if url:
 u=urllib.parse.urlsplit(url)
 if u.scheme!='https' or not u.hostname or u.username or u.password or u.path not in ('','/') or u.query or u.fragment:
  raise SystemExit('SPYDER_ROOT_SERVER_URL must be an HTTPS origin')
PY
commit="$(git rev-parse --verify HEAD)"
[[ "$commit" =~ ^[0-9a-f]{40}$ ]]
test -z "$(git status --porcelain --untracked-files=no)" || { echo 'Tracked build inputs differ from Git HEAD' >&2; exit 1; }
for target in ios macos; do
  [[ "$PLATFORM" == both || "$PLATFORM" == "$target" ]] || continue
  if [[ "$target" == ios ]]; then
    scheme=SpyderRootIOS; destination='generic/platform=iOS'; number="$BUILD_NUMBER"
    extra=("SUPPORTS_MACCATALYST=NO")
    test -f OSLab/Generated/SpyderLabKit.framework/SpyderLabKit || { echo '::error::Run OSLab/prepare-ci.sh before archiving iOS'; exit 1; }
  else
    scheme=SpyderRootMac; destination='generic/platform=macOS'; number=$((BUILD_NUMBER + 1))
    extra=("ARCHS=x86_64 arm64" "ONLY_ACTIVE_ARCH=NO")
  fi
  xcodebuild -project SpyderRoot.xcodeproj -scheme "$scheme" -configuration Release \
    -destination "$destination" -archivePath "$RUNNER_TEMP/Root-$target.xcarchive" \
    -derivedDataPath "$RUNNER_TEMP/Derived-$target" -jobs 2 \
    CURRENT_PROJECT_VERSION="$number" SPYDER_GIT_COMMIT="$commit" SPYDER_ROOT_SERVER_URL="${SPYDER_ROOT_SERVER_URL:-}" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO 'CODE_SIGN_IDENTITY=' "${extra[@]}" archive
  app="$RUNNER_TEMP/Root-$target.xcarchive/Products/Applications/SpyderRoot.app"
  test -d "$app"
  if [[ "$target" == ios ]]; then plist="$app/Info.plist"; else plist="$app/Contents/Info.plist"; fi
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = com.spyder.root
  test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")" = "$number"
  test "$(/usr/libexec/PlistBuddy -c 'Print :SpyderGitCommit' "$plist")" = "$commit"
  if [[ "$target" == ios ]]; then
    framework="$app/Frameworks/SpyderLabKit.framework/SpyderLabKit"
    test -f "$framework" || { echo '::error::OS Lab framework missing in iOS archive'; exit 1; }
    lipo -verify_arch arm64 "$framework"
    nm -gU "$framework" > "$RUNNER_TEMP/root-lab-exports.txt"
    grep -Eq '[[:space:]]_SpyderLabPresent$' "$RUNNER_TEMP/root-lab-exports.txt" || { echo '::error::OS Lab native entry point missing'; exit 1; }
  fi
  if [[ "$target" == macos ]]; then
    lipo "$app/Contents/MacOS/SpyderRoot" -verify_arch x86_64 arm64
    # Crucial: a fully *unsigned* Mac archive loses its sandbox during cloud export.
    # Add an ad-hoc signature with the real entitlements to the archive. Xcode's
    # App Store Connect export then replaces this with distribution signing.
    codesign --force --sign - --options runtime \
      --entitlements Config/macOS.entitlements "$app"
    python3 ci/verify_macos_signature.py "$app"
  fi
  echo "Compiled and archived $target build $number." >> "$GITHUB_STEP_SUMMARY"
done
