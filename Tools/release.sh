#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors
#
# Publishes a Bento update. Every installed copy checks
# github.com/SantaDemolisher/bento for new releases and installs one signed by
# the same Apple team, so running this is how a change reaches everyone.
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
    # Three offscreen scrolling suites measure real window geometry and fail
    # while the screen is locked or asleep; anything else stops the release.
    failures="$(grep -E '^  - Tests/' "$LOG" || true)"
    unexpected="$(print -r -- "$failures" | grep -v -E 'Tests/(SwitcherScrollTests|DockPreviewScrollTests|NotchCompactTests)\.swift:' || true)"
    if [[ -n "$failures" && -z "$unexpected" ]] && grep -q "TESTS FAILED" "$LOG"; then
        echo "  ⚠ Only the screen-dependent scrolling tests failed ($(print -r -- "$failures" | wc -l | tr -d ' ')); continuing."
    else
        grep -A12 "TESTS FAILED" "$LOG" || tail -30 "$LOG"
        echo "✗ Tests failed (full log: $LOG). A known timing flake can pass on a second run."
        restore_plist
        exit 1
    fi
fi
echo "▸ Building…"
./build.sh >/dev/null
APP="build/stage/Bento.app"
codesign -v --deep --strict \
    -R='identifier "com.sachinmitra.bento" and anchor apple generic and certificate leaf[subject.OU] = "QGS5WC3XA6"' \
    "$APP" || { echo "✗ The build isn't signed by the Bento team; installed copies would refuse it."; restore_plist; exit 1; }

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
echo "✓ Released Bento $next. Installed copies pick it up within a day, or from Settings › About › Check for Updates."
