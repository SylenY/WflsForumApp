#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

name=武外茶馆
mkdir -p Build
stage=$(mktemp -d "$PWD/Build/Package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"

xcodebuild -quiet -scheme TeaHouse -configuration Release -derivedDataPath Build \
  -destination 'platform=macOS,arch=arm64' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build
xcodebuild -quiet -scheme TeaHouse -configuration Release -derivedDataPath Build \
  -destination 'generic/platform=iOS' -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build

mac="$stage/$name.app"
ios="$stage/Payload/$name.app"
ditto "Build/Build/Products/Release/$name.app" "$mac"
ditto "Build/Build/Products/Release-iphoneos/$name.app" "$ios"
codesign --verify --strict --deep "$mac"
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$ios/Info.plist")
if codesign -dv "$ios/$executable" 2>/dev/null; then
  codesign --remove-signature "$ios/$executable"
fi
test ! -e "$ios/_CodeSignature"
test ! -e "$ios/embedded.mobileprovision"
if codesign -dv "$ios/$executable" 2>/dev/null; then
  printf 'iOS executable still has a signature\n' >&2
  exit 1
fi
xcrun vtool -show-build "$ios/$executable" | grep -E '^[[:space:]]*platform IOS$'
xcrun lipo -archs "$ios/$executable" | grep -Fx arm64

python3 - "$stage" "$name" <<'PYZIP'
from pathlib import Path
import sys
from zipfile import ZIP_DEFLATED, ZipFile

stage = Path(sys.argv[1])
name = sys.argv[2]
package = stage / f"{name}.ipa"
with ZipFile(package, "w", compression=ZIP_DEFLATED, compresslevel=6) as archive:
    for member in sorted((stage / "Payload").rglob("*")):
        archive.write(member, member.relative_to(stage).as_posix())
with ZipFile(package) as archive:
    bad_entry = archive.testzip()
    if bad_entry or f"Payload/{name}.app/Info.plist" not in archive.namelist():
        sys.exit(f"Invalid IPA archive ({bad_entry})")
PYZIP

for product in "$name.app" "$name.ipa"; do
  if [[ -e "$product" || -L "$product" ]]; then
    backup=$(mktemp -d "$PWD/Build/PreviousRelease.XXXXXX")
    mv "$product" "$backup/"
  fi
  mv "$stage/$product" "$product"
done
printf 'Packaged %s.app and %s.ipa\n' "$name" "$name"
