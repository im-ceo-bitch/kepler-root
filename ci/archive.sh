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
case "${PLATFORM:-}" in ios|macos|both) ;; *) echo 'Invalid PLATFORM' >&2; exit 1;; esac
# Always generate the correct project. Never silently archive the non-Lab iOS app.
if [[ "$PLATFORM" == ios || "$PLATFORM" == both ]]; then
  python3 ci/verify.py --prepare-ios
  test -f OSLab/Generated/SpyderLabKit.framework/SpyderLabKit || { echo 'OS Lab framework missing after preparation; refusing standard iOS archive' >&2; exit 1; }
  # Set the reserved release build on the unsigned staging copy before embedding.
  python3 ci/verify_ios_package.py stamp OSLab/Generated/SpyderLabKit.framework --build "$BUILD_NUMBER"
  if [[ "$PLATFORM" == ios ]]; then
    xcodegen generate --spec project-ios.yml
  else
    xcodegen generate --spec project-lab.yml
  fi
else
  xcodegen generate --spec project.yml
fi
test -z "$(git status --porcelain --untracked-files=no)" || { echo 'SDK preparation modified tracked inputs' >&2; exit 1; }
for target in ios macos; do
  [[ "$PLATFORM" == both || "$PLATFORM" == "$target" ]] || continue
  if [[ "$target" == ios ]]; then
    scheme=SpyderRootIOS; destination='generic/platform=iOS'; number="$BUILD_NUMBER"
    extra=("SUPPORTS_MACCATALYST=NO")
  else
    scheme=SpyderRootMac; destination='generic/platform=macOS'; number=$((BUILD_NUMBER + 1))
    extra=("ARCHS=x86_64 arm64" "ONLY_ACTIVE_ARCH=NO")
  fi
  # Archive to a new path, retaining the native Xcode result bundle on failure.
  archive="$RUNNER_TEMP/Root-$target.xcarchive"
  result="$RUNNER_TEMP/Root-$target.xcresult"
  rm -rf "$archive" "$result"
  xcodebuild -project SpyderRoot.xcodeproj -scheme "$scheme" -configuration Release \
    -destination "$destination" -archivePath "$archive" -resultBundlePath "$result" \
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
    lab="$app/Frameworks/SpyderLabKit.framework/SpyderLabKit"
    test -f "$lab" || { echo 'OS Lab missing from iOS archive' >&2; exit 1; }
    xcrun lipo "$app/SpyderRoot" -verify_arch arm64
    xcrun lipo "$lab" -verify_arch arm64
    otool -L "$app/SpyderRoot" | grep -F '@rpath/SpyderLabKit.framework/SpyderLabKit'
    # Static Qt must be self-contained; only Apple system dylibs may be external.
    python3 ci/verify_lab_binary.py "$lab"
    mkdir -p "$archive/dSYMs"
    rm -rf "$archive/dSYMs/SpyderLabKit.framework.dSYM"
    ditto OSLab/Generated/SpyderLabKit.framework.dSYM "$archive/dSYMs/SpyderLabKit.framework.dSYM"
    python3 ci/verify_ios_package.py archive "$archive" --build "$number"
  fi
  if [[ "$target" == macos ]]; then
    xcrun lipo "$app/Contents/MacOS/SpyderRoot" -verify_arch x86_64 arm64
    # Crucial: a fully *unsigned* Mac archive loses its sandbox during cloud export.
    # Add an ad-hoc signature with the real entitlements to the archive. Xcode's
    # App Store Connect export then replaces this with distribution signing.
    codesign --force --sign - --options runtime \
      --entitlements Config/macOS.entitlements "$app"
    python3 ci/verify_macos_signature.py "$app"
  fi
  echo "Compiled and archived $target build $number." >> "$GITHUB_STEP_SUMMARY"
done
