#!/usr/bin/env bash
# Usage: scripts/render-theme-samples.sh /absolute/build-root /absolute/new-sample-directory
# Creates a fresh, offscreen comparison using the actual unsigned Debug module.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# != 2 || $1 != /* || $2 != /* ]]; then
  echo 'Pass absolute paths for a build root and a new output directory.' >&2
  exit 2
fi
build_root="$1"
output="$2"
mkdir -p "$build_root"
mkdir "$output"
scratch="$(mktemp -d "$build_root/foil-samples.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export TMPDIR="$scratch"
commit="$(git rev-parse HEAD)"
status=clean
if [[ -n "$(git status --porcelain)" ]]; then status=dirty; fi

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
xcrun swiftc -parse-as-library -warnings-as-errors -D DEBUG -module-cache-path "$build_root/SwiftModuleCache" \
  -I "$products" -F "$products" -Xlinker -rpath -Xlinker "$app/Frameworks" \
  -Xlinker -rpath -Xlinker "$app/MacOS" "$app/MacOS/Foil.debug.dylib" \
  tools/FoilThemeSamples.swift -o "$scratch/ThemeSamples"
"$scratch/ThemeSamples" "$output" "$version" "$build" "$commit" "$status" "$scratch"
