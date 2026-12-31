#!/usr/bin/env bash
# Usage: scripts/render-theme-samples.sh /absolute/build-root /absolute/new-sample-directory [finish [appearance]]
# Creates a fresh, offscreen comparison using the actual unsigned Debug module.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -lt 2 || $# -gt 4 || $1 != /* || $2 != /* ]]; then
  echo 'Pass absolute paths for a build root and a new output directory.' >&2
  exit 2
fi
build_root="$1"
output="$2"
finish="${3:-all}"
appearance="${4:-all}"
case "$finish" in
  all|ink|brushed|folded|chrome|system) ;;
  *) echo 'Expected all, ink, brushed, folded, chrome or system.' >&2; exit 2 ;;
esac
case "$appearance" in
  all|light|dark) ;;
  *) echo 'Expected all, light or dark.' >&2; exit 2 ;;
esac
mkdir -p "$build_root"
mkdir "$output"
scratch="$(mktemp -d "$build_root/foil-samples.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch"
commit="$(git rev-parse HEAD)"
tree_status="$(git status --porcelain)"
status=clean
if [[ -n "$tree_status" ]]; then status=dirty; fi

xcodebuild -quiet -project Foil.xcodeproj -scheme Foil -configuration Debug \
  -destination 'generic/platform=macOS' -jobs 3 -derivedDataPath "$build_root/DerivedData" \
  -clonedSourcePackagesDirPath "$build_root/SourcePackages" -packageCachePath "$build_root/PackageCache" \
  -onlyUsePackageVersionsFromResolvedFile -skipPackageUpdates \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= COMPILER_INDEX_STORE_ENABLE=NO \
  ONLY_ACTIVE_ARCH=YES ARCHS="$(uname -m)" OTHER_SWIFT_FLAGS=-warnings-as-errors build

products="$build_root/DerivedData/Build/Products/Debug"
app="$products/Foil.app/Contents"
version="$(plutil -extract CFBundleShortVersionString raw -o - "$app/Info.plist")"
build="$(plutil -extract CFBundleVersion raw -o - "$app/Info.plist")"
# Supply only the two version fields read by the expanded menu's footer.
# The runner must never inherit Foil's bundle identifier or preferences domain.
plutil -create xml1 "$scratch/version.plist"
plutil -insert CFBundleShortVersionString -string "$version" "$scratch/version.plist"
plutil -insert CFBundleVersion -string "$build" "$scratch/version.plist"
xcrun swiftc -parse-as-library -warnings-as-errors -D DEBUG -module-cache-path "$build_root/SwiftModuleCache" \
  -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$app/Frameworks" \
  -Xlinker -rpath -Xlinker "$app/MacOS" "$app/MacOS/Foil.debug.dylib" \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$scratch/version.plist" \
  tools/FoilThemeSamples.swift -o "$scratch/ThemeSamples"
# Compilation reads the app and sample sources at different times. Refuse
# to attribute the resulting images to a revision that changed mid-build.
compiled_commit="$(git rev-parse HEAD)"
compiled_status="$(git status --porcelain)"
if [[ "$commit" != "$compiled_commit" || "$tree_status" != "$compiled_status" ]]; then
  echo 'Source checkout changed during compilation. Run again from a stable checkout.' >&2
  exit 1
fi
"$scratch/ThemeSamples" "$output" "$version" "$build" "$commit" "$status" "$scratch" "$finish" "$appearance"
