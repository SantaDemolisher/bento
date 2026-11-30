#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors
#
# Publishes a Bento update. Every installed copy checks
# github.com/SantaDemolisher/bento for new releases and offers them. People
# click to install, and only a release signed by the same Apple team is
# accepted, so running this is how a change reaches everyone.
#
#   Tools/release.sh                 # next patch version (3.5.0 -> 3.5.1)
#   Tools/release.sh minor           # 3.5.1 -> 3.6.0
#   Tools/release.sh 4.0.0 "Notes"   # an exact version, with release notes
#
# It needs a clean `main`, the Apple Development identity build.sh signs with,
# and `gh` logged in to the account that owns the repository.

set -euo pipefail
cd "${0:A:h}/.."

REPOSITORY="SantaDemolisher/bento"
PLIST="Resources/Info.plist"
BUMP="${1:-patch}"
NOTES="${2:-}"

[[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || { echo "✗ Release from main."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "✗ Commit or stash your changes first."; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "✗ Run 'gh auth login' first."; exit 1; }

current="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
IFS=. read -r major minor patch <<< "$current"
case "$BUMP" in
    patch) next="$major.$minor.$((patch + 1))" ;;
    minor) next="$major.$((minor + 1)).0" ;;
    major) next="$((major + 1)).0.0" ;;
    <->.<->.<->) next="$BUMP" ;;
    *) echo "✗ Use patch, minor, major or a version like 3.6.0."; exit 1 ;;
esac
echo "▸ Bento $current → $next"

/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $next" "$PLIST"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $((build + 1))" "$PLIST"

restore_plist() { git checkout -- "$PLIST" 2>/dev/null || true; }
trap restore_plist ERR

echo "▸ Testing…"
LOG="$(mktemp)"
if ! ./build.sh --test >"$LOG" 2>&1; then
    # Any failure stops the release. Some tests measure real windows, so run
    # this with the screen unlocked and awake.
    grep -A12 "TESTS FAILED" "$LOG" || tail -30 "$LOG"
    echo "✗ Tests failed (full log: $LOG). Check that the screen is unlocked and awake."
    restore_plist
    exit 1
fi
echo "▸ Building…"
./build.sh >/dev/null
APP="build/stage/Bento.app"
codesign -v --deep --strict \
    -R='identifier "com.sachinmitra.bento" and anchor apple generic and certificate leaf[subject.OU] = "QGS5WC3XA6"' \
    "$APP" || { echo "✗ The build isn't signed by the Bento team; installed copies would refuse it."; restore_plist; exit 1; }

# build/Bento is the unstripped output of the link used for this bundle.
macho_uuid() {
    xcrun dwarfdump --uuid "$1" | awk '$1 == "UUID:" { print $2, $3 }'
}
APP_UUID="$(macho_uuid "$APP/Contents/MacOS/Bento")"
SYMBOL_UUID="$(macho_uuid build/Bento)"
if [[ ! "$APP_UUID" =~ '^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12} [(]arm64[)]$' ||
      "$APP_UUID" != "$SYMBOL_UUID" ]]; then
    echo "✗ Missing release symbols or Mach-O UUID mismatch." >&2
    restore_plist
    exit 1
fi

SYMBOL_ROOT="${BENTO_RELEASE_SYMBOLS_DIR:-$HOME/Library/Application Support/Bento/Release Symbols}"
SYMBOL_DIR="$SYMBOL_ROOT/$next/$((build + 1))/${APP_UUID%% *}"
SYMBOL_DIR="${SYMBOL_DIR:A}"
REPO_DIR="${PWD:A}"
BUILD_DIR="$PWD/build"
BUILD_DIR="${BUILD_DIR:A}"
GIT_COMMON_DIR="$(git rev-parse --path-format=absolute --git-common-dir)"
MAIN_REPO_DIR="${GIT_COMMON_DIR:A:h}"
if [[ "$SYMBOL_DIR" == "$REPO_DIR" || "$SYMBOL_DIR" == "$REPO_DIR/"* ||
      "$SYMBOL_DIR" == "$BUILD_DIR" || "$SYMBOL_DIR" == "$BUILD_DIR/"* ||
      "$SYMBOL_DIR" == "$MAIN_REPO_DIR" || "$SYMBOL_DIR" == "$MAIN_REPO_DIR/"* ]]; then
    echo "✗ Keep release symbols outside the Bento repository and build directory." >&2
    restore_plist
    exit 1
fi

(
    # The parent ERR trap restores the plist if archiving fails.
    trap - ERR
    umask 077
    mkdir -p "$SYMBOL_DIR"
    SYMBOL_TMP="$(mktemp "$SYMBOL_DIR/.Bento.XXXXXXXX")"
    trap 'rm -f "$SYMBOL_TMP"' EXIT
    cat build/Bento > "$SYMBOL_TMP"
    [[ "$(macho_uuid "$SYMBOL_TMP")" == "$APP_UUID" ]] ||
        { echo "✗ The archived copy has the wrong Mach-O UUID." >&2; exit 1; }
    # Publish the local copy atomically. A repeat may reuse an identical file.
    SYMBOL_FILE="$SYMBOL_DIR/Bento"
    if [[ ! -e "$SYMBOL_FILE" && ! -L "$SYMBOL_FILE" ]]; then
        ln -h "$SYMBOL_TMP" "$SYMBOL_FILE"
    fi
    [[ -f "$SYMBOL_FILE" && ! -L "$SYMBOL_FILE" ]] && cmp -s "$SYMBOL_TMP" "$SYMBOL_FILE" ||
        { echo "✗ Conflicting release symbols at $SYMBOL_FILE." >&2; exit 1; }
    chmod 600 "$SYMBOL_FILE"
)
echo "▸ Saved release symbols in $SYMBOL_DIR"

IDENTITY="$(security find-identity -v -p codesigning | grep 'Apple Development' | head -1 | awk '{print $2}')"
DIST="build/release"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"; restore_plist' ERR
rm -rf "$DIST" && mkdir -p "$DIST"
ditto "$APP" "$STAGE/Bento.app"
ln -s /Applications "$STAGE/Applications"
DMG="$DIST/Bento-$next.dmg"
hdiutil create -quiet -volname "Bento" -srcfolder "$STAGE" -format UDZO -ov "$DMG"
codesign --force --sign "$IDENTITY" "$DMG"
ditto -c -k --keepParent "$APP" "$DIST/Bento-$next.zip"
rm -rf "$STAGE"

git add "$PLIST"
git commit -q -m "Bento $next"
git tag "v$next"
git push -q origin main "v$next"

[[ -n "$NOTES" ]] || NOTES="$(git log --format='- %s' "v$current..v$next^" 2>/dev/null | head -30 || true)"
[[ -n "$NOTES" ]] || NOTES="Bento $next"
gh release create "v$next" "$DMG" "$DIST/Bento-$next.zip" \
    --repo "$REPOSITORY" --title "Bento $next" --notes "$NOTES"
trap - ERR
echo "✓ Released Bento $next. Installed copies check hourly and offer it; people click to install."
