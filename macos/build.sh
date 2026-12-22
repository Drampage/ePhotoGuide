#!/bin/zsh
# Builds dist/ePhotoGuide.app. Command Line Tools are enough, full Xcode is not required.
# Run ../scripts/fetch-models.sh macos first.
#
# Environment: SIGN_IDENTITY  "Developer ID Application: …" (default: ad-hoc, not for distribution)
#              BUNDLE_ID, OUT  override the bundle identifier and the output path
set -euo pipefail
cd "${0:A:h}"

VERSION=$(<../VERSION)
BUNDLE_ID=${BUNDLE_ID:-local.ephotoguide}
APP=${OUT:-../dist/ePhotoGuide.app}
IDENTITY=${SIGN_IDENTITY:--}
RES="$APP/Contents/Resources"

# The prefix map keeps local folder names out of the released binary.
FLAGS=(-c release -Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
swift build --quiet --product ePhotoGuide $FLAGS
BIN="$(swift build $FLAGS --show-bin-path)/ePhotoGuide"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES/Model" "$RES/Demo"
cp "$BIN" "$APP/Contents/MacOS/"
strip -S -x "$APP/Contents/MacOS/ePhotoGuide"
cp ../demo-media/*.(jpg|mp4) "$RES/Demo/"
cp -R ../LICENSE ../THIRD-PARTY-NOTICES.md ../licenses "$RES/"
cp ../models/macos/tokenizer.json "$RES/Model/"
for name in ImageEncoder TextEncoder; do
  "$BIN" --compile-model "../models/macos/$name.mlpackage" "$RES/Model/$name.mlmodelc"
done

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>ePhotoGuide</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>ePhotoGuide</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPhotoLibraryUsageDescription</key><string>ePhotoGuide reads your photos and videos to search them on this Mac. It does not change them or send them anywhere.</string>
</dict></plist>
PLIST
mkdir -p "$RES/en.lproj" "$RES/ru.lproj"
echo '"CFBundleDisplayName" = "ePhotoGuide";' > "$RES/en.lproj/InfoPlist.strings"
cat > "$RES/ru.lproj/InfoPlist.strings" <<'STRINGS'
"CFBundleDisplayName" = "ePhotoGuide";
"NSPhotoLibraryUsageDescription" = "ePhotoGuide читает фото и видео, чтобы искать по ним на этом Mac. Приложение их не изменяет и никуда не отправляет.";
STRINGS

if [[ $IDENTITY == - ]]; then
  codesign --force --sign - "$APP" 2>/dev/null
  echo "Built $APP (ad-hoc signature: for testing, not a finished installer)"
else
  codesign --force --options runtime --timestamp --entitlements ePhotoGuide.entitlements --sign "$IDENTITY" "$APP"
  echo "Built $APP (signed, still has to be notarized)"
fi
