#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Auralis"
ARCH="$(uname -m)"
VERSION="${1:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")}"
GITHUB_REPO="${GITHUB_REPO:-NonBytes/auralis}"

DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/${APP_NAME}.app"
ZIP_NAME="${APP_NAME}-${VERSION}-${ARCH}.zip"
DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
ZIP_PATH="$DIST_DIR/$ZIP_NAME"
DMG_PATH="$DIST_DIR/$DMG_NAME"
CASK_PATH="$ROOT_DIR/Casks/auralis.rb"

echo "============================================================"
echo "  Packaging ${APP_NAME} v${VERSION} (${ARCH}) for GitHub + Homebrew"
echo "============================================================"

# 1. Build signed .app bundle
VERSION="$VERSION" GITHUB_REPO="$GITHUB_REPO" "$ROOT_DIR/scripts/build-app.sh"

# 2. Verify code signature
codesign -vv "$APP_DIR"

# 3. Create Homebrew-compatible ZIP (ditto preserves bundle signature & xattrs)
rm -f "$ZIP_PATH" "$DMG_PATH" "$DIST_DIR/SHA256SUMS.txt"
echo "→ Creating $ZIP_NAME..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

# 4. Create drag-to-Applications DMG
echo "→ Creating $DMG_NAME..."
DMG_STAGE="$(mktemp -d)"
trap 'rm -rf "$DMG_STAGE"' EXIT
cp -R "$APP_DIR" "$DMG_STAGE/${APP_NAME}.app"
ln -s /Applications "$DMG_STAGE/Applications"
hdiutil create \
  -volname "${APP_NAME} ${VERSION}" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

# 5. Compute SHA-256 checksums
ZIP_SHA="$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')"
DMG_SHA="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
(
  cd "$DIST_DIR"
  shasum -a 256 "$ZIP_NAME" "$DMG_NAME" > SHA256SUMS.txt
)

# 6. Update Casks/auralis.rb with exact version + zip sha256
if [[ -f "$CASK_PATH" ]]; then
  echo "→ Updating Casks/auralis.rb (version=${VERSION}, sha256=${ZIP_SHA})..."
  sed -i '' -E "s/^  version \".*\"/  version \"${VERSION}\"/" "$CASK_PATH"
  sed -i '' -E "s/^  sha256 .*/  sha256 \"${ZIP_SHA}\"/" "$CASK_PATH"
fi

echo ""
echo "✓ Release artifacts ready in $DIST_DIR:"
cat "$DIST_DIR/SHA256SUMS.txt"
echo ""
echo "Next steps to publish:"
echo "  1. git add VERSION Casks/auralis.rb && git commit -m \"Release v${VERSION}\""
echo "  2. git tag v${VERSION} && git push origin main --tags"
echo "  3. gh release create v${VERSION} \"$ZIP_PATH\" \"$DMG_PATH\" \"$DIST_DIR/SHA256SUMS.txt\" --title \"Auralis v${VERSION}\" --generate-notes"
echo ""
echo "Users can then install via Homebrew:"
echo "  brew tap ${GITHUB_REPO} https://github.com/${GITHUB_REPO}"
echo "  brew trust --cask nonbytes/auralis/auralis"
echo "  brew install --cask auralis"
