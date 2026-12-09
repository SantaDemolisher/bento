// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// Pure helpers for the self-update installer: the shell script, its elevated
/// variant and the result marker it leaves behind.
enum UpdateInstallerSupport {
    /// The script writes a marker before each fallible step and "ok" once done.
    static func installFailureCode(fromMarker marker: String) -> String? {
        let trimmed = marker.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("fail") else { return nil }
        return trimmed
    }

    /// The installer: waits for the app to exit, verifies and mounts the DMG,
    /// stages and verifies the new bundle, swaps it in and relaunches.
    /// Arguments: app path, dmg path, pid to wait for, result marker path,
    /// uid to relaunch as when root, expected version from the release tag.
    static func installerScript() -> String {
        """
        #!/bin/sh
        APP="$1"; DMG="$2"; PID="$3"; RESULT="$4"; ASUSER="$5"; EXPECTED_VERSION="$6"
        SCRIPT="$0"
        # Markers go to a progress file; only a finished run promotes it.
        running_as_root() { [ "$(/usr/bin/id -u)" = "0" ]; }
        note() {
            if running_as_root; then
                [ -n "$ASUSER" ] || return 1
                # Drop privileges so root never follows a symlink the user planted.
                /usr/bin/sudo -n -u "#$ASUSER" /bin/sh -c \
                    '/bin/echo "$1" > "$2.progress"' marker "$1" "$RESULT" 2>/dev/null
                return
            fi
            /bin/echo "$1" > "$RESULT.progress" 2>/dev/null
        }
        finalize() {
            if running_as_root; then
                [ -n "$ASUSER" ] || return 1
                /usr/bin/sudo -n -u "#$ASUSER" /bin/mv -f \
                    "$RESULT.progress" "$RESULT" 2>/dev/null
                return
            fi
            /bin/mv -f "$RESULT.progress" "$RESULT" 2>/dev/null
        }
        cleanup_script() { case "$SCRIPT" in /*) /bin/rm -f "$SCRIPT";; esac; }
        relaunch() {
            if running_as_root; then
                [ -n "$ASUSER" ] || return 1
                /bin/launchctl asuser "$ASUSER" /usr/bin/sudo -n -u "#$ASUSER" /usr/bin/open "$1"
                return
            fi
            /usr/bin/open "$1"
        }
        while kill -0 "$PID" 2>/dev/null; do sleep 0.3; done
        note fail-dmg-verify
        DMG_VERIFY_REQ='anchor apple generic and certificate leaf[subject.OU] = "\(AppInfo.updateSigningTeam)"'
        if ! /usr/bin/codesign -v --strict -R="$DMG_VERIFY_REQ" "$DMG" 2>/dev/null; then
            /bin/rm -f "$DMG"
            finalize
            relaunch "$APP"
            cleanup_script
            exit 1
        fi
        note fail-tempdir
        MNT="$(/usr/bin/mktemp -d)" || { /bin/rm -f "$DMG"; finalize; relaunch "$APP"; cleanup_script; exit 1; }
        note fail-mount
        if ! /usr/bin/hdiutil attach "$DMG" -nobrowse -quiet -mountpoint "$MNT"; then
            /bin/rmdir "$MNT" 2>/dev/null
            /bin/rm -f "$DMG"
            finalize
            relaunch "$APP"
            cleanup_script
            exit 1
        fi
        SRC="$(/usr/bin/find "$MNT" -maxdepth 1 -name '*.app' -print -quit)"
        LAUNCH="$APP"
        INSTALLED=0
        if [ -z "$SRC" ]; then
            note fail-no-app-in-dmg
        else
            # Install under the name the DMG ships, in the same folder.
            DIR="$(/usr/bin/dirname "$APP")"
            NAME="$(/usr/bin/basename "$SRC")"
            DEST="$DIR/$NAME"
            # A renamed copy can sit beside a separate Bento.app, or differ
            # only in case on APFS. Update the running copy in either case.
            if [ "$DEST" != "$APP" ] && { [ -e "$DEST" ] || [ -L "$DEST" ]; }; then
                DEST="$APP"
                NAME="$(/usr/bin/basename "$APP")"
            fi
            # Stage the full copy first so a failed copy never leaves no app.
            # The hidden name keeps Spotlight from listing the staged copy.
            STAGE="$DIR/.$NAME.update-new"
            /bin/rm -rf "$STAGE" "$DEST.update-new"
            note fail-copy
            if /usr/bin/ditto "$SRC" "$STAGE"; then
                # FinderInfo from the DMG breaks strict signature verification.
                /usr/bin/xattr -cr "$STAGE" 2>/dev/null
                note fail-version
                BUNDLE_VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$STAGE/Contents/Info.plist" 2>/dev/null)"
                if [ "$BUNDLE_VERSION" = "$EXPECTED_VERSION" ]; then
                    # Releases are not notarized, so codesign against the team is the gate.
                    VERIFY_REQ='identifier "com.sachinmitra.bento" and anchor apple generic and certificate leaf[subject.OU] = "\(AppInfo.updateSigningTeam)"'
                    note fail-verify
                    if /usr/bin/codesign -v --deep --strict -R="$VERIFY_REQ" "$STAGE" 2>/dev/null; then
                        note fail-swap
                        # Unique per run: a root-owned backup from an elevated
                        # install must never block a later swap.
                        BACKUP="$DEST.update-old.$PID"
                        /bin/rm -rf "$DEST".update-old "$DEST".update-old.* 2>/dev/null
                        if { [ ! -d "$DEST" ] || /bin/mv "$DEST" "$BACKUP"; } \
                            && /bin/mv "$STAGE" "$DEST"; then
                            LAUNCH="$DEST"
                            INSTALLED=1
                            note ok
                            if [ "$(/usr/bin/id -u)" = "0" ] && [ -n "$ASUSER" ]; then
                                /usr/sbin/chown -R "$ASUSER" "$DEST" 2>/dev/null
                            fi
                        else
                            [ -d "$BACKUP" ] && [ ! -d "$DEST" ] && /bin/mv "$BACKUP" "$DEST"
                        fi
                    fi
                fi
            fi
            /bin/rm -rf "$STAGE"
        fi
        /usr/bin/hdiutil detach "$MNT" -quiet 2>/dev/null \
            || /usr/bin/hdiutil detach "$MNT" -force -quiet 2>/dev/null \
            || true
        /bin/rmdir "$MNT" 2>/dev/null
        /bin/rm -f "$DMG"
        finalize
        if relaunch "$LAUNCH"; then
            if [ "$INSTALLED" = 1 ]; then
                /bin/rm -rf "$BACKUP"
                [ "$DEST" != "$APP" ] && /bin/rm -rf "$APP"
            fi
        elif [ "$INSTALLED" = 1 ]; then
            note fail-relaunch
            if [ "$DEST" != "$APP" ]; then
                # The old-named app is still in place.
                /bin/rm -rf "$DEST"
            elif [ -d "$BACKUP" ] && /bin/mv "$DEST" "$STAGE"; then
                if /bin/mv "$BACKUP" "$DEST"; then
                    /bin/rm -rf "$STAGE"
                else
                    /bin/mv "$STAGE" "$DEST"
                fi
            fi
            finalize
            relaunch "$APP"
        fi
        cleanup_script
        """
    }

    /// Single-quotes a string for POSIX sh.
    static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The admin command: the installer travels inline (no file another
    /// process could rewrite before root runs it) in its own session.
    static func elevatedInstallCommand(appPath: String,
                                       dmgPath: String,
                                       pid: Int32,
                                       resultPath: String,
                                       uid: uid_t,
                                       expectedVersion: String) -> String {
        let script = shellSingleQuoted(installerScript())
        let args = [appPath, dmgPath, "\(pid)", resultPath, "\(uid)", expectedVersion]
            .map(shellSingleQuoted)
            .joined(separator: " ")
        return DetachedProcess.detachedShellCommand(
            quotedArgv: "/bin/sh -c \(script) bento-installer \(args)")
    }

    /// A copy or swap failure is what missing write permission looks like.
    static func shouldForceAdminInstall(afterFailureCode code: String?) -> Bool {
        code == "fail-copy" || code == "fail-swap"
    }

    /// Publishes progress once per whole percent.
    static func progressStepAdvanced(from current: Double?, to fraction: Double) -> Bool {
        guard let current else { return true }
        return Int(fraction * 100) > Int(current * 100)
    }

    /// Stops a response that never ends.
    static let downloadCeilingBytes: Int64 = 200 * 1024 * 1024

    /// The advertised size when sane, otherwise the ceiling.
    static func downloadByteLimit(expectedBytes: Int64?,
                                  ceiling: Int64 = downloadCeilingBytes) -> Int64 {
        guard let expectedBytes, expectedBytes > 0, expectedBytes <= ceiling else {
            return ceiling
        }
        return expectedBytes
    }

    /// Refuses bodies that cannot be the asset; the signature check still decides.
    static func downloadIsUsable(status: Int,
                                 receivedBytes: Int64,
                                 expectedBytes: Int64?,
                                 ceiling: Int64 = downloadCeilingBytes) -> Bool {
        guard status == 200, receivedBytes > 0, receivedBytes <= ceiling else { return false }
        guard let expectedBytes, expectedBytes > 0 else { return true }
        return receivedBytes == expectedBytes
    }

    /// Translocated, or on a read-only volume such as the mounted DMG.
    static func runsFromImmutableLocation(appPath: String,
                                          volumeIsReadOnly: (String) -> Bool) -> Bool {
        appPath.contains("/AppTranslocation/") || volumeIsReadOnly(appPath)
    }
}
