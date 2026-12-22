#!/bin/zsh
# Builds dist/ePhotoGuide.app and packs it. Without SIGN_IDENTITY the archive is marked "unsigned".
# With SIGN_IDENTITY and NOTARY_PROFILE it is signed, notarized and stapled (see docs/RELEASING.md).
set -euo pipefail
cd "${0:A:h}/.."
APP=dist/ePhotoGuide.app
NAME="ePhotoGuide-$(<VERSION)-macos-arm64"

macos/build.sh
if [[ -n ${SIGN_IDENTITY:-} && -n ${NOTARY_PROFILE:-} ]]; then
  ditto -c -k --keepParent $APP dist/notarize.zip
  xcrun notarytool submit dist/notarize.zip --keychain-profile "$NOTARY_PROFILE" --wait
  rm dist/notarize.zip
  xcrun stapler staple $APP
  spctl --assess --type execute --verbose $APP
else
  NAME+="-unsigned"
fi
rm -f dist/$NAME.zip
ditto -c -k --norsrc --keepParent $APP dist/$NAME.zip
echo "Packed dist/$NAME.zip"
