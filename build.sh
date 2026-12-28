#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Vorssaint

# Builds Bento, assembles the .app bundle, signs it and (with --install)
# installs it into /Applications.
#
# The bundle is staged in a temporary directory outside ~/Documents: folders synced
# by File Provider gain xattrs (com.apple.provenance etc.) that invalidate codesign.
set -euo pipefail
cd "$(dirname "$0")"

# The icon catalog and the bundle are staged in temp dirs; sweep both however
# the script ends.
ICON_TMP=""
STAGE_TMP=""

cleanup() {
    [[ -n "$ICON_TMP" ]] && rm -rf "$ICON_TMP"
    [[ -n "$STAGE_TMP" ]] && rm -rf "$STAGE_TMP"
    return 0
}
trap cleanup EXIT
# zsh runs the EXIT trap when the script is hung up, but not when it is
# interrupted or terminated; route those through exit so a Ctrl-C partway
# into the build sweeps like any other ending.
trap 'exit 1' INT TERM HUP

# Flags: --dev builds the local-only "Bento (Developer)" variant (its own
# bundle id, so it coexists with the official app); --install puts it in /Applications.
DEV=0
INSTALL=0
TEST=0
TEST_ARGS=()
for arg in "$@"; do
    case "$arg" in
        --dev)     DEV=1 ;;
        --install) INSTALL=1 ;;
        --test)    TEST=1 ;;
        --test-suite=*) TEST=1; TEST_ARGS+=("--suite=${arg#*=}") ;;
        --list-tests) TEST=1; TEST_ARGS+=(--list) ;;
    esac
done

if (( DEV )); then
    APP_NAME="Bento (Developer)"
    EXECUTABLE="BentoDeveloper"
    APP_BUNDLE_ID="com.sachinmitra.bento.dev"
    # Parallel worktrees can each run their own Developer build side by side.
    if [[ -n "${BENTO_DEV_SUFFIX:-}" ]]; then
        APP_NAME="Bento (Dev $BENTO_DEV_SUFFIX)"
        APP_BUNDLE_ID="$APP_BUNDLE_ID.$BENTO_DEV_SUFFIX"
    fi
    # FanControlXPC.swift, which is also compiled into the fan helper, checks the
    # second name. Without it, a Developer build would use the installed Bento's
    # helper. That file stays byte for byte as it was reviewed and tested.
    BUILD_VARIANT_FLAGS=(-D BENTO_DEVELOPMENT -D VORSSAINT_DEVELOPMENT)
    APP_OPTIMIZATION_FLAGS=(-Onone)
    BUILD_CONFIGURATION="debug"
    # Bento: launcher — BENTO_DEV_OPTIMIZE=1 builds the Developer variant at
    # -O, so latency can be measured as a release build would feel.
    if [[ "${BENTO_DEV_OPTIMIZE:-}" == "1" ]]; then
        APP_OPTIMIZATION_FLAGS=(-O)
        BUILD_CONFIGURATION="debug, optimized"
    fi
else
    APP_NAME="Bento"
    EXECUTABLE="Bento"
    APP_BUNDLE_ID="com.sachinmitra.bento"
    BUILD_VARIANT_FLAGS=()
    APP_OPTIMIZATION_FLAGS=(-O)
    BUILD_CONFIGURATION="release"
fi
FAN_HELPER_ID="$APP_BUNDLE_ID.fan-control"
# Now Playing is read through /usr/bin/perl loading this library; see
# Sources/NowPlayingAdapter. Staged under Contents/Frameworks, signed on its own.
NOW_PLAYING_ADAPTER_ID="$APP_BUNDLE_ID.now-playing"
NOW_PLAYING_ADAPTER="libBentoNowPlaying.dylib"
# Bento: agent-sessions. The command Claude Code's hooks run, staged under
# Contents/Helpers and signed on its own.
AGENT_HOOK="bento-agent-hook"
AGENT_HOOK_ID="$APP_BUNDLE_ID.agent-hook"
TARGET="arm64-apple-macosx14.0"
ENTITLEMENTS="Resources/Bento.entitlements"
LEGACY_IDENTITY="Bento Signing"
# Bento: prefer the owner's Apple Development identity when it is installed.
# macOS ties Login Items (helper) approval and Keychain access to a signing
# team; a self-signed identity has none, so every update lost both. Picked by
# certificate hash so two certificates with the same name cannot clash.
APPLE_DEVELOPMENT_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | grep 'Apple Development' | head -1 | awk '{print $2}' || true)"
[[ -n "$APPLE_DEVELOPMENT_IDENTITY" ]] && LEGACY_IDENTITY="$APPLE_DEVELOPMENT_IDENTITY"

developer_id_identity() {
    security find-identity -v -p codesigning 2>/dev/null \
        | grep 'Developer ID Application' \
        | head -1 \
        | sed -E 's/.*"(.*)".*/\1/' || true
}

# A find-identity listing also names certificates codesign then rejects (an
# expired one fails the build with errSecInternalComponent), and -v excludes
# every self-signed one; ask codesign itself with a throwaway copy of /bin/echo.
legacy_identity_installed() {
    local probe signed=1
    # A locked keychain still lists its identities but cannot sign with them,
    # and this one is locked after every reboot; unlock it before asking.
    security unlock-keychain -p bento-signing \
        "$HOME/Library/Keychains/bento-signing.keychain-db" 2>/dev/null || true
    probe="$(mktemp)"
    cp /bin/echo "$probe"
    /usr/bin/codesign --force --strip-disallowed-xattrs --sign "$LEGACY_IDENTITY" "$probe" \
        >/dev/null 2>&1 && signed=0
    rm -f "$probe"
    return $signed
}

# Any build that lands in /Applications needs a stable signature, not just the
# Developer one: macOS ties Accessibility and Screen Recording grants to the
# exact binary hash, so an ad-hoc rebuild orphans them while System Settings
# keeps showing them as granted, and no new prompt ever appears. A plain
# --install strands them under the released bundle id, on the app the user
# actually relies on. When no identity is installed, create the stable local one
# up front instead of falling through to ad-hoc — setup-signing.sh is free,
# offline and idempotent. Gating on the install rather than the variant keeps
# this off CI, where neither ci.yml nor release.yml passes --install.
if (( DEV || INSTALL )) && [[ -z "$(developer_id_identity)" ]] \
    && ! legacy_identity_installed; then
    echo "▸ No signing identity installed; creating the stable local one…"
    if ! ./Tools/setup-signing.sh; then
        echo "  ⚠ Tools/setup-signing.sh failed; signing ad-hoc instead." >&2
        echo "    Accessibility and Screen Recording grants will not survive rebuilds:" >&2
        echo "    System Settings will show them as granted while the app is not trusted." >&2
        echo "    After fixing the identity, clear the stale grant once with:" >&2
        echo "      tccutil reset Accessibility $APP_BUNDLE_ID" >&2
    fi
fi

codesign_with_timestamp_retry() {
    local attempt
    for attempt in 1 2 3; do
        if /usr/bin/codesign "$@"; then
            return 0
        fi
        if (( attempt < 3 )); then
            echo "  Developer ID signing failed; retrying ($((attempt + 1))/3)"
            sleep "$attempt"
        fi
    done
    return 1
}

write_swift_output_file_map() {
    local output_file="$1"
    local object_dir="$2"
    shift 2
    local source artifact

    {
        print -r -- "{"
        print -r -- "  \"\": {"
        print -r -- "    \"swift-dependencies\": \"$object_dir/master.swiftdeps\""
        print -r -- "  }"
        for source in "$@"; do
            artifact="${source//\//__}"
            artifact="${artifact%.swift}"
            print -r -- ","
            print -r -- "  \"$source\": {"
            print -r -- "    \"object\": \"$object_dir/$artifact.o\","
            print -r -- "    \"swift-dependencies\": \"$object_dir/$artifact.swiftdeps\""
            print -r -- "  }"
        done
        print -r -- "}"
    } > "$output_file"
}

finalize_installed_bundle_after_child() {
    local bundle="$1"
    local helper="$bundle/Contents/Library/LaunchServices/$FAN_HELPER_ID"
    local adapter="$bundle/Contents/Frameworks/$NOW_PLAYING_ADAPTER"
    local agent_hook="$bundle/Contents/Helpers/$AGENT_HOOK"
    local devid
    devid="$(developer_id_identity)"

    echo "▸ Finalizing installed signature…"
    sleep 3
    if [[ -n "$devid" ]]; then
        [[ -f "$helper" ]] && codesign_with_timestamp_retry --force --strip-disallowed-xattrs \
            --options runtime --timestamp --identifier "$FAN_HELPER_ID" --sign "$devid" "$helper"
        [[ -f "$adapter" ]] && codesign_with_timestamp_retry --force --strip-disallowed-xattrs \
            --options runtime --timestamp --identifier "$NOW_PLAYING_ADAPTER_ID" --sign "$devid" "$adapter"
        [[ -f "$agent_hook" ]] && codesign_with_timestamp_retry --force --strip-disallowed-xattrs \
            --options runtime --timestamp --identifier "$AGENT_HOOK_ID" --sign "$devid" "$agent_hook"
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --entitlements "$ENTITLEMENTS" --sign "$devid" "$bundle"
    elif legacy_identity_installed; then
        [[ -f "$helper" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$FAN_HELPER_ID" --sign "$LEGACY_IDENTITY" "$helper"
        [[ -f "$adapter" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$NOW_PLAYING_ADAPTER_ID" --sign "$LEGACY_IDENTITY" "$adapter"
        [[ -f "$agent_hook" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$AGENT_HOOK_ID" --sign "$LEGACY_IDENTITY" "$agent_hook"
        /usr/bin/codesign --force --strip-disallowed-xattrs --sign "$LEGACY_IDENTITY" "$bundle"
    else
        [[ -f "$helper" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$FAN_HELPER_ID" --sign - "$helper"
        [[ -f "$adapter" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$NOW_PLAYING_ADAPTER_ID" --sign - "$adapter"
        [[ -f "$agent_hook" ]] && /usr/bin/codesign --force --strip-disallowed-xattrs \
            --identifier "$AGENT_HOOK_ID" --sign - "$agent_hook"
        /usr/bin/codesign --force --strip-disallowed-xattrs --sign - "$bundle"
    fi
    [[ -f "$helper" ]] && /usr/bin/codesign --verify --strict "$helper"
    [[ -f "$adapter" ]] && /usr/bin/codesign --verify --strict "$adapter"
    [[ -f "$agent_hook" ]] && /usr/bin/codesign --verify --strict "$agent_hook"
    /usr/bin/codesign --verify --deep --strict "$bundle"
    echo "✓ Signature ready: $bundle"
}

if (( INSTALL && ! TEST )) && [[ "${BENTO_INSTALL_CHILD:-0}" != "1" ]]; then
    BENTO_INSTALL_CHILD=1 "$0" "$@"
    child_status=$?
    if (( child_status != 0 )); then
        exit "$child_status"
    fi
    finalize_installed_bundle_after_child "/Applications/$APP_NAME.app"
    exit 0
fi

# Prefer the macOS 26 SDK when present: the 27 SDK turns SwiftUI property wrappers
# into macros (SwiftUIMacros plugin) that the Command Line Tools cannot load yet.
PINNED_SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
if [[ -n "${DEVELOPER_DIR:-}" ]]; then
    SDK="$(xcrun --show-sdk-path)"
elif [[ -d "$PINNED_SDK" ]]; then
    SDK="$PINNED_SDK"
else
    SDK="$(xcrun --show-sdk-path)"
fi
SDK_COMPAT_FLAGS=()
VM_STATISTICS_COMPAT_FLAGS=(-I Sources/VMStatisticsCompat)
HID_EVENT_SYSTEM_FLAGS=(-I Sources/HIDEventSystem)
CORE_AUDIO_TAP_FLAGS=(-I Sources/CoreAudioTapCompat)
GIF_CODEC_FLAGS=(-I Sources/RecorderGIFCodec)
ARCHIVE_COMPAT_FLAGS=(-I Sources/ArchiveCompat)
GIF_CODEC_OBJECT_DIR=build/objects/recorder-gif-codec
if (( TEST )); then
    GIF_CODEC_OBJECT_DIR=build/objects/tests/recorder-gif-codec
fi
GIF_CODEC_OBJECTS=("$GIF_CODEC_OBJECT_DIR/RecorderGIFCodec.o" "$GIF_CODEC_OBJECT_DIR/cgif_raw.o")
if [[ "$SDK" == "$PINNED_SDK" ]]; then
    # Swift 6.4 can read the SDK 26 interfaces when given their compiler version.
    SDK_COMPAT_FLAGS=(-Xfrontend -interface-compiler-version -Xfrontend 6.3.2)
fi

# The defaults migrations under test need a real UserDefaults suite, and every
# suite leaves an empty plist in ~/Library/Preferences. The tests already clear
# the domains, but cfprefsd writes the emptied file back out around the time the
# process that owned it exits, so only a caller that outlives the run can remove
# them. `PreferenceNamespaceTests` scans every compiled Swift test file against
# these namespaces, which keeps this sweep complete without a second list.
discard_test_preferences() {
    local preferences="${1:-$HOME/Library/Preferences}" name attempt
    local survivors=0 quiet_passes=0
    # cfprefsd can recreate an emptied domain after the first removal. Require
    # two quiet checks, but keep a hard limit so persistent failures still fail CI.
    for attempt in {1..10}; do
        for name in "vorss.tests." "com.sachinmitra.bento.tests."; do
            rm -f "$preferences"/$name*.plist(N)
        done
        rm -f "$preferences/metrics-tests.plist"
        sleep 0.2
        survivors=$(find "$preferences" -maxdepth 1 \
            \( -name "vorss.tests.*.plist" -o -name "com.sachinmitra.bento.tests.*.plist" \
               -o -name "metrics-tests.plist" \) 2>/dev/null | wc -l | tr -d ' ')
        if [[ "$survivors" == "0" ]]; then
            quiet_passes=$((quiet_passes + 1))
            if (( quiet_passes == 2 )); then return 0; fi
        else
            quiet_passes=0
        fi
    done
    echo "✗ test preferences did not settle in $preferences ($survivors remaining)" >&2
    return 1
}

# Standalone automated tests: pure contracts plus isolated disk, subprocess,
# keyboard-data and media fixtures. No application windows or device capture.
mkdir -p "$GIF_CODEC_OBJECT_DIR"
xcrun clang -O3 -std=c99 -target "$TARGET" -isysroot "$SDK" \
    -c Sources/RecorderGIFCodec/RecorderGIFCodec.c -o "$GIF_CODEC_OBJECTS[1]"
xcrun clang -O3 -std=c99 -target "$TARGET" -isysroot "$SDK" \
    -c Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.c -o "$GIF_CODEC_OBJECTS[2]"

if (( TEST )); then
    python3 Tests/generate_sources.py
    TEST_OBJECT_DIR="build/objects/tests"
    mkdir -p "$TEST_OBJECT_DIR"
    TEST_SOURCES=(
        Sources/Bento/Services/FileTools/BrowserRules.swift
        Sources/Bento/Services/FileTools/FileArchive.swift
        Sources/Bento/Services/FileTools/FileToolProcess.swift
        Sources/Bento/Services/FileTools/OCRTableLayout.swift
        Sources/Bento/Services/FileTools/RecallClient.swift
        Sources/Bento/Services/Media/MediaSupport.swift
        Sources/Bento/Core/QuitProtectionSupport.swift
        Sources/Bento/Core/QuitProtectionStrings.swift
        Sources/Bento/Core/Defaults.swift
        Sources/Bento/Core/NotchStrings.swift
        Sources/Bento/Core/NotchEditorStrings.swift
        Sources/Bento/UI/Settings/NotchSettingsTabRow.swift
        Sources/Bento/Core/NotchActivityStrings.swift
        Sources/Bento/Core/FocusSettingsStrings.swift
        Sources/Bento/Services/Focus/FocusRules.swift
        Sources/Bento/Services/Focus/FocusHistory.swift
        Sources/Bento/Services/Focus/FocusHardBlockSupport.swift
        Sources/Bento/Services/Notch/NotchTimerSupport.swift
        Sources/Bento/Services/Notch/NotchAppFullscreen.swift
        Sources/Bento/Services/Notch/NotchTimerAlert.swift
        Sources/Bento/UI/Notch/NotchIslandAlert.swift
        Sources/Bento/Services/Notch/NotchAccessorySupport.swift
        Sources/Bento/Services/Notch/NotchAccessoryConnectionMonitor.swift
        Sources/Bento/Services/QuickTools/CameraPreviewSupport.swift
        Sources/Bento/Core/NotchMusicExtrasStrings.swift
        Sources/Bento/Core/NotchClipboardSizeStrings.swift
        Sources/Bento/Services/Notch/NotchLyricsSupport.swift
        Sources/Bento/Services/Notch/NotchQueueSupport.swift
        Sources/Bento/Services/Notch/NotchPreferredPlayer.swift
        Sources/Bento/Core/NotchFilesStrings.swift
        Sources/Bento/Core/NotchWatchStrings.swift
        Sources/Bento/Services/Notch/NotchWatchSupport.swift
        Sources/Bento/Core/NotchMascotStrings.swift
        Sources/Bento/Services/Notch/NotchMascotSupport.swift
        Sources/Bento/Services/CommandBar/CommandBarDropletMotion.swift
        Sources/Bento/Services/Notch/NotchFileToolsSupport.swift
        Sources/Bento/Services/Notch/NotchDownloadSupport.swift
        Sources/Bento/Services/Notch/NotchDownloadProgressObserver.swift
        Sources/Bento/Core/NotchCalendarStrings.swift
        Sources/Bento/Core/NotchNotificationStrings.swift
        Sources/Bento/Core/NotchGestureStrings.swift
        Sources/Bento/Core/NotchAgentStrings.swift
        Sources/Bento/Core/CodexAccountStrings.swift
        Sources/Bento/Core/ClaudeAccountStrings.swift
        Sources/Bento/Services/Notch/NotchAgentSupport.swift
        Sources/Bento/Core/NotchLockScreenStrings.swift
        Sources/Bento/Services/Notch/NotchLockScreenSupport.swift
        Sources/Bento/Services/AgentUsage/AgentUsageModels.swift
        Sources/Bento/Services/AgentUsage/AgentPricing.swift
        Sources/Bento/Services/AgentUsage/AgentLogObject.swift
        Sources/Bento/Services/AgentUsage/AgentLogParser.swift
        Sources/Bento/Services/AgentUsage/Harness/AgentHarnessReader.swift
        Sources/Bento/Services/AgentUsage/Harness/ClaudeReader.swift
        Sources/Bento/Services/AgentUsage/Harness/CodexReader.swift
        Sources/Bento/Services/AgentUsage/Harness/OpenCodeReader.swift
        Sources/Bento/Services/AgentUsage/Harness/CopilotReader.swift
        Sources/Bento/Services/AgentUsage/Harness/CursorReader.swift
        Sources/Bento/Services/AgentUsage/Harness/GeminiReader.swift
        Sources/Bento/Services/AgentUsage/Harness/CursorTranscriptAccess.swift
        Sources/Bento/Services/AgentUsage/AgentUsageSummary.swift
        Sources/Bento/Services/AgentUsage/AgentUsageStore.swift
        Sources/Bento/Services/AgentUsage/AgentUsageArchive.swift
        Sources/Bento/Services/AgentUsage/AgentClaudeAppUsage.swift
        Sources/Bento/Services/AgentUsage/AgentCLIConversation.swift
        Sources/Bento/Services/AgentUsage/AgentClaudeServer.swift
        Sources/Bento/Services/AgentUsage/ClaudeAccountProfile.swift
        Sources/Bento/Services/AgentUsage/AgentCodexServer.swift
        Sources/Bento/Services/AgentUsage/CodexAccountLimits.swift
        Sources/Bento/Services/AgentUsage/CodexProfileLimitsService.swift
        Sources/Bento/Services/AgentUsage/AgentOpenCodeReader.swift
        Sources/Bento/Services/Notch/NotchGestureSupport.swift
        Sources/Bento/Services/Notch/NotchSectionPaging.swift
        Sources/Bento/Services/Notch/NotchSliderEditing.swift
        Sources/Bento/Services/Notch/NotchNotificationSupport.swift
        Sources/Bento/Services/Notch/NotchNotificationReaderCore.swift
        Sources/Bento/Services/Notch/NotchCalendarSupport.swift
        Sources/Bento/Services/Notch/NotchKeepAwakeSupport.swift
        Sources/Bento/Services/Notch/NotchSupport.swift
        Sources/Bento/Services/Notch/NotchMenuBarSpace.swift
        Sources/Bento/Services/Notch/NotchAudioLevelSupport.swift
        Sources/Bento/Services/Notch/NotchVolumeKeyGate.swift
        Sources/Bento/Services/Notch/NotchMusicSupport.swift
        Sources/Bento/UI/Notch/NotchDecorativeClock.swift
        Sources/Bento/Services/Notch/NotchBrowserArtworkSupport.swift
        Sources/Bento/UI/Notch/NotchEqualizerBars.swift
        Sources/Bento/UI/Notch/NotchScrollEdgeFade.swift
        Sources/Bento/UI/Notch/NotchAgentComponents.swift
        Sources/Bento/UI/Notch/NotchAgentAnimationView.swift
        Sources/Bento/UI/WindowVisibilityReader.swift
        Sources/Bento/Services/Notch/NotchMusicAutomationSupport.swift
        Sources/Bento/Services/Notch/NotchMusicAutomation.swift
        Sources/Bento/Services/Notch/NotchPlaybackSource.swift
        Sources/Bento/Services/Notch/NotchPlaybackCommand.swift
        Sources/Bento/Services/Notch/NotchMusicCommandWriter.swift
        Sources/Bento/Core/FeatureCatalog.swift
        Sources/Bento/Core/FeaturePresets.swift
        Sources/Bento/Core/FeatureHubStrings.swift
        Sources/Bento/Core/ConnectionPanelStrings.swift
        Sources/Bento/Core/MixerScreenSharingStrings.swift
        Sources/Bento/Core/ShortcutSettingsStrings.swift
        Sources/Bento/Core/SwitcherShortcutStrings.swift
        Sources/Bento/Core/SettingsBackupSupport.swift
        Sources/Bento/Core/BackupStrings.swift
        Sources/Bento/Core/SnippetStrings.swift
        Sources/Bento/Core/AlertSoundStrings.swift
        Sources/Bento/Core/BrightnessStrings.swift
        Sources/Bento/Core/MediaImageStrings.swift
        Sources/Bento/Core/QuickToggleStrings.swift
        Sources/Bento/Core/ScreenshotStrings.swift
        Sources/Bento/Core/RecentCaptureStrings.swift
        Sources/Bento/Core/RecorderStrings.swift
        Sources/Bento/Core/CameraPreviewStrings.swift
        Sources/Bento/Core/WallpaperStrings.swift
        Sources/Bento/Services/Wallpaper/WallpaperSupport.swift
        Sources/Bento/UI/MenuPanel/WallpaperThumbnailView.swift
        Sources/Bento/Core/ScratchpadStrings.swift
        Sources/Bento/Core/FinderRenameStrings.swift
        Sources/Bento/Core/CommandBarStrings.swift
        Sources/Bento/Core/FeedbackStrings.swift
        Sources/Bento/Core/RadialMenuStrings.swift
        Sources/Bento/Core/MenuBarAppearanceStrings.swift
        Sources/Bento/Core/AppAppearance.swift
        Sources/Bento/Core/AppearanceStrings.swift
        Sources/Bento/Core/GeneralSettingsStrings.swift
        Sources/Bento/Core/SettingsPageStrings.swift
        Sources/Bento/Core/BatteryTimeStrings.swift
        Sources/Bento/Core/ChargingSettingsStrings.swift
        Sources/Bento/Core/CPUCoreStrings.swift
        Sources/Bento/Core/MonitorLayoutStrings.swift
        Sources/Bento/Core/KeepAwakeStrings.swift
        Sources/Bento/Core/BluetoothSleepStrings.swift
        Sources/Bento/Core/PermissionGuideStrings.swift
        Sources/Bento/Core/FanControlStrings.swift
        Sources/Bento/Core/ConnectedDevicesStrings.swift
        Sources/Bento/Services/FanControl/FanControlSupport.swift
        Sources/Bento/Services/FanControl/FanControlResumeSupport.swift
        Sources/Bento/Services/Snippets/TextSnippetSupport.swift
        Sources/Bento/Services/RadialMenu/RadialMenuSupport.swift
        Sources/Bento/Services/QuickTools/ScratchpadSupport.swift
        Sources/Bento/Services/QuickTools/ScratchpadLine.swift
        Sources/Bento/Services/QuickTools/ScratchpadEditing.swift
        Sources/Bento/Services/QuickTools/ScratchpadInlineText.swift
        Sources/Bento/UI/Scratchpad/MarkdownTheme.swift
        Sources/Bento/UI/Scratchpad/MarkdownTextView.swift
        Sources/Bento/Services/QuickTools/ScratchpadStore.swift
        Sources/Bento/Services/KillProcess/KillProcessSupport.swift
        Sources/Bento/Services/Recorder/RecorderSupport.swift
        Sources/Bento/Services/Recorder/RecorderSampleTiming.swift
        Sources/Bento/Services/Recorder/RecorderWriter.swift
        Sources/Bento/Services/Recorder/RecorderCaptureEngine.swift
        Sources/Bento/Core/RecorderExportStrings.swift
        Sources/Bento/Core/RecorderExportFormatStrings.swift
        Sources/Bento/Services/Recorder/RecorderComposer.swift
        Sources/Bento/Services/Recorder/RecorderComposerPlan.swift
        Sources/Bento/Services/Recorder/RecorderCursorSprite.swift
        Sources/Bento/Services/Recorder/RecorderTextRenderer.swift
        Sources/Bento/Services/Recorder/RecorderImageRenderer.swift
        Sources/Bento/Services/Recorder/RecorderExporter.swift
        Sources/Bento/Services/Recorder/RecorderGIFClipboard.swift
        Sources/Bento/Services/Recorder/RecorderGIFWriter.swift
        Sources/Bento/Services/Recorder/RecorderFastGIFWriter.swift
        Sources/Bento/Services/Recorder/RecorderGIFWorkspace.swift
        Sources/Bento/Services/Recorder/RecorderComposition.swift
        Sources/Bento/Services/PrivateFileStore.swift
        Sources/Bento/Services/Recorder/RecorderTakeStore.swift
        Sources/Bento/Services/Recorder/RecorderPresetImageStore.swift
        Sources/Bento/Services/Recorder/RecorderMotion.swift
        Sources/Bento/Services/Recorder/RecorderPointerTrack.swift
        Sources/Bento/Services/Recorder/RecorderTypingTrack.swift
        Sources/Bento/Services/Recorder/RecorderTimeline.swift
        Sources/Bento/Services/Recorder/RecorderTextOverlay.swift
        Sources/Bento/Services/Recorder/RecorderImageOverlay.swift
        Sources/Bento/Services/Recorder/RecorderBlurRegion.swift
        Sources/Bento/Services/Recorder/RecorderEditDocument.swift
        Sources/Bento/Core/AppInfo.swift
        Sources/Bento/Core/GlobalShortcut.swift
        Sources/Bento/Core/SymbolicHotKeys.swift
        Sources/Bento/Services/SystemShortcutTakeoverSupport.swift
        Sources/Bento/Core/Localization.swift
        Sources/Bento/Core/FeatureStrings.swift
        Sources/Bento/Core/KillProcessStrings.swift
        Sources/Bento/Core/PortManagerStrings.swift
        Sources/Bento/Core/WhatsAppDownloadStrings.swift
        Sources/Bento/Core/WhatsAppOrganizerStrings.swift
        Sources/Bento/Core/ReleaseNotes.swift
        Sources/Bento/Core/WhatsNewStrings.swift
        Sources/Bento/Core/URLCleaning.swift
        Sources/Bento/Services/URLCleanerLinkMetadata.swift
        Sources/Bento/Services/GeneralPasteboardAccess.swift
        Sources/Bento/Services/Clipboard/ClipboardHistoryWrite.swift
        Sources/Bento/Services/Audio/AirPlayRouteManager.swift
        Sources/Bento/Services/Audio/MixerRoutingSupport.swift
        Sources/Bento/Services/Audio/MusicLaunchSupport.swift
        Sources/Bento/Services/Bluetooth/BluetoothSleepSupport.swift
        Sources/Bento/Services/Bluetooth/BluetoothPanelDevice.swift
        Sources/Bento/UI/MenuPanel/MixerPercentNativeTextField.swift
        Sources/Bento/UI/MenuPanel/MixerAppDragSource.swift
        Sources/Bento/Services/Audio/BoostLimiter.swift
        Sources/Bento/Services/Audio/MixerRender.swift
        Sources/Bento/Services/Audio/MixerEqualizer.swift
        Sources/Bento/Services/Audio/PreciseVolumeRollerSupport.swift
        Sources/Bento/Services/DockPreview/DockPreviewSupport.swift
        Sources/Bento/Services/DockPreview/DockAutohideHold.swift
        Sources/Bento/Services/SpacesOrder/SpacesOrderHold.swift
        Sources/Bento/Services/Homebrew/HomebrewSupport.swift
        Sources/Bento/Services/Homebrew/HomebrewEnvironment.swift
        Sources/Bento/Services/Homebrew/HomebrewManager.swift
        Sources/Bento/UI/MenuPanel/PanelHomebrewFilterPicker.swift
        Sources/Bento/UI/HomebrewOperationStatusView.swift
        Sources/Bento/Services/AppUpdates/AppUpdatesSupport.swift
        Sources/Bento/Services/AppUpdates/AppUpdateFeedSupport.swift
        Sources/Bento/Core/AppUpdateStrings.swift
        Sources/Bento/Core/DiskImageInstallerStrings.swift
        Sources/Bento/Services/DiskImageInstaller/DiskImageInstallerSupport.swift
        Sources/Bento/UI/NonModalAlert.swift
        Sources/Bento/Services/Clipboard/ClipboardHistorySupport.swift
        Sources/Bento/Core/ColorValue.swift
        Sources/Bento/Services/Clipboard/ClipboardAutoClearSupport.swift
        Sources/Bento/Services/AutoQuit/AutoQuitSupport.swift
        Sources/Bento/Core/AutoQuitDockAppsStrings.swift
        Sources/Bento/Services/Shelf/ShelfSupport.swift
        Sources/Bento/Services/Shelf/ShelfFilePromiseTransfer.swift
        Sources/Bento/Core/ShelfPromiseDeliveryStrings.swift
        Sources/Bento/Services/Finder/FinderRenameSupport.swift
        Sources/Bento/Services/Update/UpdateInstallerSupport.swift
        Sources/Bento/Services/Update/UpdateServiceSupport.swift
        Sources/Bento/Services/InstalledApps.swift
        Sources/Bento/Services/LaunchAtLoginSupport.swift
        Sources/Bento/UI/Settings/SettingsSearchSupport.swift
        Sources/Bento/UI/Settings/SettingsSidebarSupport.swift
        Sources/Bento/UI/Settings/FeatureVisibilitySupport.swift
        Sources/Bento/UI/Settings/SettingsWindow.swift
        Sources/Bento/Core/SettingsNavigationStrings.swift
        Sources/Bento/App/MenuBarSpacingSupport.swift
        Sources/Bento/App/MenuBarAllowanceSupport.swift
        Sources/Bento/App/ReopenRequestSupport.swift
        Sources/Bento/App/StatusItemAnchorSupport.swift
        Sources/Bento/Services/DockClick/DockClickSupport.swift
        Sources/Bento/Services/Finder/CutPasteProgressSupport.swift
        Sources/Bento/Services/Finder/CutPastePrivilegeSupport.swift
        Sources/Bento/Services/Finder/FinderPasteImageSupport.swift
        Sources/Bento/Services/MiddleClick/MiddleClickSupport.swift
        Sources/Bento/Services/MouseNavigation/MouseNavigationSupport.swift
        Sources/Bento/Services/MouseNavigation/MouseNavigationKeys.swift
        Sources/Bento/Services/MouseButtons/MouseButtonShortcutSupport.swift
        Sources/Bento/Services/MouseButtons/MouseSpacesGestureSupport.swift
        Sources/Bento/Services/MouseClickDebounce/MouseClickDebounceSupport.swift
        Sources/Bento/Services/MouseExceptions/MouseAppExceptionSupport.swift
        Sources/Bento/Services/MouseExceptions/MouseAppExceptions.swift
        Sources/Bento/Services/WindowServerSupport.swift
        Sources/Bento/Services/WindowMaximizerSupport.swift
        Sources/Bento/Core/MouseButtonStrings.swift
        Sources/Bento/Core/MouseClickDebounceStrings.swift
        Sources/Bento/Core/MouseExceptionStrings.swift
        Sources/Bento/Core/ClipboardIgnoredAppsStrings.swift
        Sources/Bento/Core/ClipboardRetentionStrings.swift
        Sources/Bento/Core/WindowLayoutIgnoredAppsStrings.swift
        Sources/Bento/Services/WindowLayout/WindowLayoutIgnoredApps.swift
        Sources/Bento/Core/WindowPreviewExclusionStrings.swift
        Sources/Bento/Core/WindowMaximizerExclusionStrings.swift
        Sources/Bento/Core/DiskExclusionStrings.swift
        Sources/Bento/Core/SwitcherAppRulesStrings.swift
        Sources/Bento/Services/QuickTools/QuickToolsSupport.swift
        Sources/Bento/Services/CommandBar/CommandBarSupport.swift
        Sources/Bento/Services/CommandBar/CommandBarListLayout.swift
        Sources/Bento/Services/CommandBar/CommandBarRecentSearches.swift
        Sources/Bento/Services/CommandBar/CommandBarPreferences.swift
        Sources/Bento/Services/CommandBar/CommandBarUnitCatalog.swift
        Sources/Bento/Services/CommandBar/CommandBarExpressions.swift
        Sources/Bento/Services/CommandBar/CommandBarCalculator.swift
        Sources/Bento/Services/CommandBar/CommandBarColors.swift
        Sources/Bento/Services/CommandBar/CommandBarEmoji.swift
        Sources/Bento/Services/CommandBar/CommandBarLinks.swift
        Sources/Bento/Services/CommandBar/CommandBarDates.swift
        Sources/Bento/Services/CommandBar/CommandBarRowShortcuts.swift
        Sources/Bento/Services/CommandBar/CommandBarSystemSettingsSupport.swift
        Sources/Bento/Services/CommandBar/CommandBarFileSearchSupport.swift
        Sources/Bento/Services/CommandBar/CommandBarQueryMemory.swift
        Sources/Bento/Services/SpotlightNamesSupport.swift
        Sources/Bento/Services/QuickTools/MicMuteSupport.swift
        Sources/Bento/Services/QuickTools/QuickTogglesSupport.swift
        Sources/Bento/Services/QuickTools/ScreenshotCapturePolicy.swift
        Sources/Bento/Services/QuickTools/ScreenshotSupport.swift
        Sources/Bento/Services/QuickTools/ScreenshotCanvasSupport.swift
        Sources/Bento/Services/QuickTools/ScreenshotImageImport.swift
        Sources/Bento/Services/Media/MediaImageProcessing.swift
        Sources/Bento/Services/QuickTools/ScreenshotImageFile.swift
        Sources/Bento/UI/Settings/ScreenCaptureToolPicker.swift
        Sources/Bento/UI/Settings/MonitorToken.swift
        Sources/Bento/Services/QuickTools/ScreenshotRenderer.swift
        Sources/Bento/Services/QuickTools/ScreenshotImageLayerRendering.swift
        Sources/Bento/Services/QuickTools/RecentCaptureStore.swift
        Sources/Bento/Services/QuickTools/WindowActivationPolicy.swift
        Sources/Bento/Services/KeyboardDebounce/KeyboardDebounceSupport.swift
        Sources/Bento/Services/SuperKey/SuperKeySupport.swift
        Sources/Bento/Services/SuperKey/SuperKeyMappingGuard.swift
        Sources/Bento/Core/SuperKeyStrings.swift
        Sources/Bento/Core/InputSourceSelection.swift
        Sources/Bento/Services/SessionActivity.swift
        Sources/Bento/Services/SessionActivitySupport.swift
        Sources/Bento/Services/EventTimestamp.swift
        Sources/Bento/Services/OwnKeyEvent.swift
        Sources/Bento/Services/ScrollWheelSupport.swift
        Sources/Bento/Services/HorizontalWheelScrolling.swift
        Sources/Bento/Services/SmoothScrollSupport.swift
        Sources/Bento/Services/MouseAcceleration/MouseAccelerationSupport.swift
        Sources/Bento/Services/FocusFollowsMouse/FocusFollowsMouseSupport.swift
        Sources/Bento/Services/AssistiveKeyboard.swift
        Sources/Bento/Services/Switcher/SwitcherModels.swift
        Sources/Bento/Services/Switcher/WindowServerCaptureQueue.swift
        Sources/Bento/Services/Switcher/SwitcherSupport.swift
        Sources/Bento/Services/Switcher/SwitcherExclusiveFullscreenWatch.swift
        Sources/Bento/Services/Switcher/SpaceHopSupport.swift
        Sources/Bento/Services/Switcher/WindowUseOrder.swift
        Sources/Bento/Services/Switcher/WindowEnumeratorAccessibilityPrefetch.swift
        Sources/Bento/Services/Metrics/MetricFormat.swift
        Sources/Bento/Services/Metrics/VMStatisticsDecoder.swift
        Sources/Bento/Services/KeepAwakeAutomationSupport.swift
        Sources/Bento/Services/SudoersSupport.swift
        Sources/Bento/Services/Metrics/BatteryTimeSupport.swift
        Sources/Bento/Services/Metrics/BatteryPowerSupport.swift
        Sources/Bento/Services/BoundedProcessRunner.swift
        Sources/Bento/Services/DetachedProcess.swift
        Sources/Bento/Services/ShellSupport.swift
        Sources/Bento/Services/PortManager/PortManagerSupport.swift
        Sources/Bento/Services/Metrics/NetworkProcessSupport.swift
        Sources/Bento/Services/Metrics/NetworkSampler.swift
        Sources/Bento/Services/Metrics/NetworkAddressService.swift
        Sources/Bento/Services/Metrics/SpeedTest.swift
        Sources/Bento/Services/Metrics/PeripheralBatterySampler.swift
        Sources/Bento/Services/Metrics/PeripheralBatterySupport.swift
        Sources/Bento/Services/Metrics/DiskSupport.swift
        Sources/Bento/Services/Metrics/MonitorSamplingPolicy.swift
        Sources/Bento/Services/Metrics/USBDeviceSampler.swift
        Sources/Bento/Services/Metrics/CPUCoreSampler.swift
        Sources/Bento/Services/Metrics/MaxCapacityProbe.swift
        Sources/Bento/Services/Metrics/TemperatureSensorSelector.swift
        Sources/Bento/Services/Metrics/SustainedAlertGate.swift
        Sources/Bento/Services/WindowLayout/WindowLayoutSupport.swift
        Sources/Bento/Services/WindowLayout/WindowStageManagerSupport.swift
        Sources/Bento/Core/WindowStageManagerStrings.swift
        Sources/Bento/Core/WindowEdgeSnapRestoreStrings.swift
        Sources/Bento/Services/WindowLayout/WindowGestureSupport.swift
        Sources/Bento/Core/WindowDirectionalStrings.swift
        Sources/Bento/Core/PointerDisplayStrings.swift
        Sources/Bento/Core/GraphScaleStrings.swift
        Sources/Bento/Core/NotchLowBatteryStrings.swift
        Sources/Bento/Services/CleaningMode/CleaningUnlockCounter.swift
        Sources/Bento/Services/CleaningMode/CleaningMouseReleaseGate.swift
        Sources/Bento/Services/Display/ExtraBrightnessSupport.swift
        Sources/Bento/Services/Display/BrightnessSupport.swift
        Sources/Bento/Services/Display/DisplayModeSupport.swift
        Sources/Bento/Services/Home/HomeRoutine.swift
        Sources/Bento/Services/Home/HueBridge.swift
        Sources/Bento/Services/Home/HomeDockLight.swift
        Sources/Bento/Services/Home/HomeMouseLight.swift
        Sources/Bento/Services/Home/HomeAutomation.swift
        Sources/Bento/Services/Home/HomeCues.swift
        Sources/Bento/Services/AutoClicker/AutoClickerConfiguration.swift
        Sources/Bento/Services/Display/MonitorVolumeKeySettings.swift
        Sources/Bento/Services/Cleaner/CleanerSupport.swift
        Sources/Bento/Services/Cleaner/CleanerPolicy.swift
        Sources/Bento/Services/Cleaner/CleanerSchedule.swift
        Sources/Bento/Services/Uninstall/UninstallerSupport.swift
        Sources/Bento/Services/ManagedDownloads/WhatsAppDownloadSupport.swift
        Sources/Bento/Core/SecureInputSupport.swift
        Sources/FanControlHelper/PowerControlTransaction.swift
        Sources/FanControlHelper/PowerHardware.swift
        Sources/FanControlHelper/MacOSChargeLimit.swift
        Sources/Bento/Services/Power/PowerSchedule.swift
        Sources/Bento/Services/Power/ChargingPreferences.swift
        Sources/Bento/Services/SystemMonitor/SMCClient.swift
        Sources/Bento/Services/Power/BatteryTelemetry.swift
        Sources/Bento/Services/Power/ExternalSMCController.swift
        Sources/Bento/Services/Power/PowerControlIPC.swift
        Sources/Bento/Services/Power/ChargePolicy.swift
        Sources/Bento/Services/Power/CalibrationMachine.swift
        Sources/Bento/Services/Power/HelperRegistration.swift
        # Bento: menubar
        Sources/Bento/Core/MenuBarStrings.swift
        Sources/Bento/Services/MenuBar/MenuBarLayoutSupport.swift
        Sources/Bento/Services/MenuBar/MenuBarRevealPolicy.swift
        Sources/Bento/Services/MenuBar/ClockCalendarSupport.swift
        Sources/Bento/Services/Setup/SetupChecklistSupport.swift
        Sources/Bento/Services/MenuBar/QuickEventParser.swift
        Sources/Bento/Services/MenuBar/WeatherSupport.swift
        # Bento: launcher
        Sources/Bento/Core/LauncherStrings.swift
        Sources/Bento/Services/Launcher/LauncherFuzzy.swift
        Sources/Bento/Services/Launcher/LauncherMetrics.swift
        Sources/Bento/Services/Launcher/LauncherSupport.swift
        Sources/Bento/Services/Launcher/LauncherWording.swift
        Sources/Bento/Services/Launcher/LauncherProvider.swift
        Sources/Bento/Services/Launcher/LauncherAnswerParsing.swift
        Sources/Bento/Services/Launcher/LauncherScriptCommandParser.swift
        Sources/Bento/Services/Launcher/LauncherAIWire.swift
        Sources/Bento/Services/Launcher/LauncherBrowserData.swift
        Sources/Bento/Services/Launcher/LauncherMarkdown.swift
        # Bento: refine
        Sources/Bento/Services/Panel/PanelOverviewSupport.swift
        # Bento: aiusage
        Sources/Bento/Services/AgentUsage/AgentUsageBreakdown.swift
        Sources/Bento/Services/AgentUsage/AgentUsagePin.swift
        # Bento: pin
        Sources/Bento/Services/MenuBar/MenuBarPinSupport.swift
        Sources/Bento/Services/MenuBar/WeatherPlacement.swift
        # Bento: shortcuts
        Sources/Bento/Core/GlobalShortcutClaims.swift
        # Bento: focus-fix
        Sources/Bento/Services/Focus/FocusDNDOwnership.swift
        Sources/Bento/Services/KeepAwakeCoordination.swift
        # Bento: bugs/home
        Sources/Bento/Services/Home/HomeGalaxyKeyboard.swift
        # Bento: onboarding
        Sources/Bento/Core/OnboardingStartingPoints.swift
        Sources/Bento/Core/OnboardingStrings.swift
        # Bento: menubar
        Sources/Bento/Core/DuplicateMenuBarReview.swift
        # Bento: reporting
        Sources/Bento/Services/SystemInfo.swift
        Sources/Bento/Services/WiFi/WiFiDiagnostics.swift
        # Bento: menuclick
        Sources/Bento/App/MenuBarTitleHitTest.swift
        # Bento: site-search
        Sources/Bento/Services/Launcher/LauncherSiteSearch.swift
        # Bento: agent-sessions
        Sources/Bento/Core/AgentSessionStrings.swift
        Sources/Bento/Services/AgentSessions/AgentHookEvent.swift
        Sources/Bento/Services/AgentSessions/AgentSessionAction.swift
        Sources/Bento/Services/AgentSessions/AgentSessionTracker.swift
        Sources/Bento/Services/AgentSessions/AgentSessionList.swift
        Sources/Bento/Services/AgentSessions/AgentSessionLayout.swift
        Sources/Bento/Services/AgentSessions/AgentJumpPlan.swift
        Sources/Bento/Services/AgentSessions/OrderedJSON.swift
        Sources/Bento/Services/AgentSessions/AgentHookInstaller.swift
        Sources/Bento/Services/AgentSessions/AgentHookServer.swift
        # Bento: agent-source-app
        Sources/Bento/Services/AgentSessions/AgentSourceApp.swift
        Tests/*.swift
        build/generated-tests/*.swift
    )
    TEST_OUTPUT_FILE_MAP="$TEST_OBJECT_DIR/output-file-map.json"
    write_swift_output_file_map "$TEST_OUTPUT_FILE_MAP" "$TEST_OBJECT_DIR" "${TEST_SOURCES[@]}"
    echo "▸ Building & running tests against $(basename "$SDK")…"
    swiftc -Onone -incremental -enable-batch-mode -j "$(sysctl -n hw.logicalcpu)" \
        -module-name BentoTests -output-file-map "$TEST_OUTPUT_FILE_MAP" \
        -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" \
        "${VM_STATISTICS_COMPAT_FLAGS[@]}" "${CORE_AUDIO_TAP_FLAGS[@]}" "${GIF_CODEC_FLAGS[@]}" "${ARCHIVE_COMPAT_FLAGS[@]}" \
        "${TEST_SOURCES[@]}" "${GIF_CODEC_OBJECTS[@]}" -o build/metrics-tests
    test_status=0
    ./build/metrics-tests "${TEST_ARGS[@]}" || test_status=$?
    if (( ${#TEST_ARGS} == 0 )); then
        ./Tests/PreferenceCleanupTests.sh || test_status=1
        ./Tests/DeveloperInstallIsolationTests.sh || test_status=1
    fi
    discard_test_preferences || test_status=1
    exit $test_status
fi

echo "▸ Compiling ($BUILD_CONFIGURATION) against $(basename "$SDK")…"
APP_SOURCES=(Sources/Bento/**/*.swift)
if (( ! DEV )); then
    # A release starts from an empty build directory, so nothing an earlier
    # build left behind (an old icon catalog, a staged bundle) can reach it.
    # Only the compiler's incremental records stay: they rebuild whatever
    # changed since, and a fresh checkout has none.
    find build -mindepth 1 -maxdepth 1 ! -name objects -exec rm -rf {} + 2>/dev/null || true
fi
APP_OBJECT_DIR="build/objects/$EXECUTABLE"
mkdir -p build "$APP_OBJECT_DIR"
APP_OUTPUT_FILE_MAP="$APP_OBJECT_DIR/output-file-map.json"
write_swift_output_file_map "$APP_OUTPUT_FILE_MAP" "$APP_OBJECT_DIR" "${APP_SOURCES[@]}"
# Without -j the driver compiles one file at a time, and without batch mode
# each file's compiler parses the whole module again: a clean release took a
# quarter of an hour. Batches share that work and run on every core, and the
# optimization stays per file, as before.
swiftc "${APP_OPTIMIZATION_FLAGS[@]}" -incremental -enable-batch-mode -j "$(sysctl -n hw.logicalcpu)" \
    -output-file-map "$APP_OUTPUT_FILE_MAP" \
    -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" "${VM_STATISTICS_COMPAT_FLAGS[@]}" "${HID_EVENT_SYSTEM_FLAGS[@]}" \
    "${CORE_AUDIO_TAP_FLAGS[@]}" "${GIF_CODEC_FLAGS[@]}" "${ARCHIVE_COMPAT_FLAGS[@]}" \
    "${BUILD_VARIANT_FLAGS[@]}" \
    "${APP_SOURCES[@]}" "${GIF_CODEC_OBJECTS[@]}" -o "build/$EXECUTABLE"
xcrun dyld_info -imports "build/$EXECUTABLE" | awk -f Tests/AudioTapImports.awk

echo "▸ Compiling protected SMC helper…"
swiftc -O -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" "${BUILD_VARIANT_FLAGS[@]}" \
    Sources/Bento/Services/FanControl/FanControlSupport.swift \
    Sources/Bento/Services/FanControl/FanControlXPC.swift \
    Sources/Bento/Services/SystemMonitor/SMCClient.swift \
    Sources/Bento/Services/Metrics/TemperatureSensorSelector.swift \
    Sources/Bento/Services/FanControl/FanControlHardware.swift \
    Sources/Bento/Services/Power/ExternalSMCController.swift \
    Sources/Bento/Services/Power/PowerControlIPC.swift \
    Sources/Bento/Services/Power/BatteryTelemetry.swift \
    Sources/FanControlHelper/MacOSChargeLimit.swift \
    Sources/FanControlHelper/PowerHardware.swift \
    Sources/FanControlHelper/PowerControlTransaction.swift \
    Sources/FanControlHelper/PowerControlLease.swift \
    Sources/FanControlHelper/PowerControlEndpoint.swift \
    Sources/Bento/Services/Focus/FocusRules.swift \
    Sources/Bento/Services/Focus/FocusHardBlockSupport.swift \
    Sources/FanControlHelper/FocusHostsController.swift \
    Sources/FanControlHelper/main.swift \
    -o "build/$FAN_HELPER_ID"
"build/$FAN_HELPER_ID" --selftest

echo "▸ Compiling Now Playing adapter…"
swiftc -O -target "$TARGET" -sdk "$SDK" "${SDK_COMPAT_FLAGS[@]}" -emit-library \
    -module-name BentoNowPlaying \
    Sources/NowPlayingAdapter/NowPlayingAdapter.swift \
    Sources/NowPlayingAdapter/NowPlayingQueue.swift \
    Sources/NowPlayingAdapter/NowPlayingSelection.swift \
    Sources/Bento/Services/Notch/NotchPlaybackSource.swift \
    Sources/Bento/Services/Notch/NotchPlaybackCommand.swift \
    -o "build/$NOW_PLAYING_ADAPTER"

# Bento: agent-sessions. Plain C, so a hook starts in about a millisecond.
echo "▸ Compiling agent hook…"
xcrun clang -O2 -Wall -Wextra -Werror -std=c11 -target "$TARGET" -isysroot "$SDK" \
    Sources/AgentHook/main.c -o "build/$AGENT_HOOK"

echo "▸ Generating app icon…"
# Use the same pinned SDK as the app build: the default MacOSX.sdk may be 27,
# whose Command Line Tools copy is missing Foundation headers MakeIcon needs.
swift -sdk "$SDK" Tools/MakeIcon.swift build/AppIcon.iconset
xattr -c -r build/AppIcon.iconset build/AppIcon.icns build/MenuBarIcon.png build/MenuBarIcon@2x.png build/BrandMark.png 2>/dev/null || true
ACTOOL_BIN="$(xcrun --find actool 2>/dev/null || true)"
rm -f build/Assets.car
ICON_TMP="$(mktemp -d)"
ADAPTIVE_SKIP=""
if [[ ! -d "Resources/Brand/AppIcon.icon" ]]; then
    ADAPTIVE_SKIP="no Icon Composer source (Bento ships AppIcon.icns only)"
elif [[ -z "$ACTOOL_BIN" ]]; then
    ADAPTIVE_SKIP="actool not found (adaptive icons need Xcode 26+)"
else
    echo "▸ Compiling adaptive icon catalog…"
    # actool crashes on File Provider-synced paths, so compile a local copy.
    ditto "Resources/Brand/AppIcon.icon" "$ICON_TMP/AppIcon.icon"
    # Xcode 27 beta actool requires the --compile target directory to already exist.
    mkdir -p "$ICON_TMP/catalog"
    if "$ACTOOL_BIN" "$ICON_TMP/AppIcon.icon" \
            --compile "$ICON_TMP/catalog" \
            --app-icon AppIcon \
            --platform macosx \
            --target-device mac \
            --minimum-deployment-target 14.0 \
            --enable-on-demand-resources NO \
            --output-partial-info-plist "$ICON_TMP/partial-info.plist" \
            >"$ICON_TMP/actool.log" 2>&1 && [[ -s "$ICON_TMP/catalog/Assets.car" ]]; then
        mv "$ICON_TMP/catalog/Assets.car" build/Assets.car
    else
        ADAPTIVE_SKIP="actool could not compile the catalog"
    fi
fi
if [[ -n "$ADAPTIVE_SKIP" ]]; then
    cp "$ICON_TMP/actool.log" build/actool-failure.log 2>/dev/null || true
    echo "  adaptive icon skipped: $ADAPTIVE_SKIP (Dock falls back to AppIcon.icns)"
fi
echo "▸ Assembling and signing bundle…"
STAGE_TMP="$(mktemp -d)"
STAGE="$STAGE_TMP/$APP_NAME.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources" \
    "$STAGE/Contents/Library/LaunchDaemons" "$STAGE/Contents/Library/LaunchServices"
cp "build/$EXECUTABLE" "$STAGE/Contents/MacOS/$EXECUTABLE"
if (( ! DEV )); then
    # Symbols are more than half of the executable and it doesn't need them to
    # run. build/$EXECUTABLE keeps them, and release.sh saves that copy. Strip
    # before signing.
    /usr/bin/strip -x "$STAGE/Contents/MacOS/$EXECUTABLE"
fi
cp "build/$FAN_HELPER_ID" "$STAGE/Contents/Library/LaunchServices/$FAN_HELPER_ID"
mkdir -p "$STAGE/Contents/Frameworks"
cp "build/$NOW_PLAYING_ADAPTER" "$STAGE/Contents/Frameworks/$NOW_PLAYING_ADAPTER"
mkdir -p "$STAGE/Contents/Helpers"
cp "build/$AGENT_HOOK" "$STAGE/Contents/Helpers/$AGENT_HOOK"
cp -R Resources/FileTools "$STAGE/Contents/Resources/"
cp Resources/now-playing.pl "$STAGE/Contents/Resources/now-playing.pl"
cp Resources/agent-prices.json "$STAGE/Contents/Resources/agent-prices.json"
cp Resources/com.sachinmitra.bento.fan-control.plist \
    "$STAGE/Contents/Library/LaunchDaemons/$FAN_HELPER_ID.plist"
cp Resources/Info.plist "$STAGE/Contents/Info.plist"
cp CHANGELOG.md "$STAGE/Contents/Resources/CHANGELOG.md"
for lproj in Resources/*.lproj(N); do
    cp -R "$lproj" "$STAGE/Contents/Resources/"
done
if (( DEV )); then
    # A distinct identity so the Developer build installs and runs next to the
    # official app, with its own permissions, preferences and login item.
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $APP_BUNDLE_ID" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleName $APP_NAME" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $APP_NAME" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $EXECUTABLE" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :NSServices:0:NSPortName $APP_NAME" "$STAGE/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :NSServices:1:NSPortName $APP_NAME" "$STAGE/Contents/Info.plist"
    FAN_PLIST="$STAGE/Contents/Library/LaunchDaemons/$FAN_HELPER_ID.plist"
    /usr/libexec/PlistBuddy -c "Set :Label $FAN_HELPER_ID" "$FAN_PLIST"
    /usr/libexec/PlistBuddy -c "Set :BundleProgram Contents/Library/LaunchServices/$FAN_HELPER_ID" "$FAN_PLIST"
    /usr/libexec/PlistBuddy -c "Delete :MachServices:com.sachinmitra.bento.fan-control" "$FAN_PLIST"
    /usr/libexec/PlistBuddy -c "Add :MachServices:$FAN_HELPER_ID bool true" "$FAN_PLIST"
    # Stamp the source commit + build time so the running dev app shows (in About)
    # exactly which code it was compiled from. Lets you verify it matches HEAD before
    # testing, instead of unknowingly running a stale build. Dev-only; never shipped.
    SHA="$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
    [[ -n "$(git status --porcelain 2>/dev/null)" ]] && SHA="$SHA-dirty"
    /usr/libexec/PlistBuddy -c "Add :BentoBuildCommit string '$SHA · $(date '+%Y-%m-%d %H:%M')'" "$STAGE/Contents/Info.plist"
    echo "  stamped dev build: $SHA"
fi
# Saved AI usage history stays good while the code that reads logs is the same, comments aside.
USAGE_READER="$(
    export LC_ALL=C
    cd Sources/Bento/Services/AgentUsage
    cat AgentLog*.swift AgentOpenCodeReader.swift AgentUsage{Archive,Models,Store}.swift Harness/*.swift \
        | grep -vE '^ *(//|$)' | /usr/bin/shasum -a 256 | cut -c1-16
)"
# 3.7.1 counts exactly as this code does, so its history is kept under its own stamp.
[[ "$USAGE_READER" == cce05e9fd2b81a10 ]] && USAGE_READER="3.7.1-131"
/usr/libexec/PlistBuddy -c "Add :BentoUsageReader string '$USAGE_READER'" "$STAGE/Contents/Info.plist"
FAN_HELPER_VERSION="$(
    export LC_ALL=C
    /usr/bin/shasum -a 256 \
        "$STAGE/Contents/Library/LaunchServices/$FAN_HELPER_ID" \
        "$STAGE/Contents/Library/LaunchDaemons/$FAN_HELPER_ID.plist" \
        | /usr/bin/awk '{print $1}' | /usr/bin/shasum -a 256 \
        | /usr/bin/awk '{print $1}'
)"
/usr/libexec/PlistBuddy -c "Add :BentoFanControlHelperVersion string '$FAN_HELPER_VERSION'" \
    "$STAGE/Contents/Info.plist"
printf 'APPL????' > "$STAGE/Contents/PkgInfo"
cp build/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"
cp Sources/RecorderGIFCodec/vendor/cgif/LICENSE "$STAGE/Contents/Resources/cgif-LICENSE.txt"
cp build/MenuBarIcon.png build/MenuBarIcon@2x.png build/BrandMark.png "$STAGE/Contents/Resources/"
if [[ -f build/Assets.car ]]; then
    cp build/Assets.car "$STAGE/Contents/Resources/Assets.car"
fi
if [[ -d Resources/Images ]]; then
    mkdir -p "$STAGE/Contents/Resources/Images"
    cp Resources/Images/* "$STAGE/Contents/Resources/Images/"
fi
xattr -c -r "$STAGE" 2>/dev/null || true

# Signing, in order of preference:
#   1. Developer ID Application — the real, Apple-issued identity used for
#      notarized releases. Signed with the hardened runtime (required for
#      notarization), the app's entitlements and a secure timestamp. Gives a
#      stable, team-based designated requirement, so permissions persist across
#      updates AND Gatekeeper shows no "unverified developer" warning.
#   2. "Bento Signing" — the legacy stable self-signed identity, kept
#      as a fallback so contributors without a Developer ID still get a constant
#      designated requirement across their local builds.
#   3. Ad-hoc — fresh clone with no identity at all.
DEVID="$(developer_id_identity)"
codesign_app() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --entitlements "$ENTITLEMENTS" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --sign - "$target"
    fi
}

codesign_fan_helper() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --identifier "$FAN_HELPER_ID" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --identifier "$FAN_HELPER_ID" \
            --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --identifier "$FAN_HELPER_ID" --sign - "$target"
    fi
}

codesign_agent_hook() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --identifier "$AGENT_HOOK_ID" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --identifier "$AGENT_HOOK_ID" \
            --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --identifier "$AGENT_HOOK_ID" --sign - "$target"
    fi
}

codesign_now_playing_adapter() {
    local target="$1"
    if [[ -n "$DEVID" ]]; then
        codesign_with_timestamp_retry --force --strip-disallowed-xattrs --options runtime --timestamp \
            --identifier "$NOW_PLAYING_ADAPTER_ID" --sign "$DEVID" "$target"
    elif legacy_identity_installed; then
        codesign --force --strip-disallowed-xattrs --identifier "$NOW_PLAYING_ADAPTER_ID" \
            --sign "$LEGACY_IDENTITY" "$target"
    else
        codesign --force --strip-disallowed-xattrs --identifier "$NOW_PLAYING_ADAPTER_ID" --sign - "$target"
    fi
}

sign_bundle() {
    local bundle="$1"
    local executable="$bundle/Contents/MacOS/$EXECUTABLE"
    local helper="$bundle/Contents/Library/LaunchServices/$FAN_HELPER_ID"
    local adapter="$bundle/Contents/Frameworks/$NOW_PLAYING_ADAPTER"
    local agent_hook="$bundle/Contents/Helpers/$AGENT_HOOK"

    if [[ -n "$DEVID" ]]; then
        echo "  signing with Developer ID (hardened runtime): $DEVID"
    elif legacy_identity_installed; then
        echo "  signing with legacy self-signed identity: $LEGACY_IDENTITY"
    else
        echo "  signing ad-hoc (no identity installed — run Tools/setup-signing.sh)"
    fi
    [[ -f "$helper" ]] && codesign_fan_helper "$helper"
    [[ -f "$adapter" ]] && codesign_now_playing_adapter "$adapter"
    [[ -f "$agent_hook" ]] && codesign_agent_hook "$agent_hook"
    codesign_app "$bundle"

    # If local filesystem metadata invalidates the first signature, sign once
    # more. The installed Developer bundle is signed again after the final copy.
    if ! codesign --verify --deep --strict "$bundle" >/dev/null 2>&1; then
        echo "  re-signing after filesystem metadata settled"
        xattr -c -r "$bundle" 2>/dev/null || true
        [[ -f "$helper" ]] && codesign_fan_helper "$helper"
        [[ -f "$adapter" ]] && codesign_now_playing_adapter "$adapter"
        [[ -f "$agent_hook" ]] && codesign_agent_hook "$agent_hook"
        codesign_app "$bundle"
    fi
    [[ -f "$executable" ]] && codesign --verify --strict "$executable"
    [[ -f "$helper" ]] && codesign --verify --strict "$helper"
    [[ -f "$adapter" ]] && codesign --verify --strict "$adapter"
    [[ -f "$agent_hook" ]] && codesign --verify --strict "$agent_hook"
    codesign --verify --deep --strict "$bundle"
}

sign_installed_bundle() {
    local bundle="$1"
    wait_for_install_metadata "$bundle"
    sign_bundle "$bundle"
}

sign_bundle "$STAGE"

process_is_running() {
    local proc="$1"
    if (( ${#proc} > 15 )); then
        pgrep -f "/Contents/MacOS/$proc" >/dev/null 2>&1
    else
        pgrep -x "$proc" >/dev/null 2>&1
    fi
}

stop_process() {
    local proc="$1"
    if (( ${#proc} > 15 )); then
        pkill -f "/Contents/MacOS/$proc" 2>/dev/null || true
    else
        pkill -x "$proc" 2>/dev/null || true
    fi
    for _ in {1..50}; do
        if ! process_is_running "$proc"; then
            return 0
        fi
        sleep 0.1
    done
    echo "✗ $proc is still running — quit it and retry" >&2
    return 1
}

wait_for_install_metadata() {
    local bundle="$1"
    local missing
    for _ in {1..50}; do
        missing=0
        while IFS= read -r file; do
            if ! xattr -p com.apple.provenance "$file" >/dev/null 2>&1; then
                missing=1
                break
            fi
        done < <(find "$bundle/Contents" -type f ! -path "*/_CodeSignature/*")
        if (( missing == 0 )); then
            return 0
        fi
        sleep 0.1
    done
}

# Installed development builds only need the copy in /Applications. Retaining
# another app in each checkout pollutes application search with stale builds.
if (( DEV )); then
    for old_bundle in "build/stage/$APP_NAME.app" "build/stage.noindex/$APP_NAME.app"; do
        if [[ -d "$old_bundle" ]]; then
            /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
                -u "$PWD/$old_bundle" >/dev/null 2>&1 || true
            rm -rf "$old_bundle"
        fi
    done
fi

if (( !DEV || !INSTALL )); then
    STAGE_DIRECTORY="build/stage"
    (( DEV )) && STAGE_DIRECTORY="build/stage.noindex"
    mkdir -p "$STAGE_DIRECTORY"
    BUILD_STAGE="$STAGE_DIRECTORY/$APP_NAME.app"
    rm -rf "$BUILD_STAGE"
    ditto --noextattr --noqtn "$STAGE" "$BUILD_STAGE"
    xattr -c -r "$BUILD_STAGE" 2>/dev/null || true
    if ! codesign --verify --deep --strict "$BUILD_STAGE" >/dev/null 2>&1; then
        if xattr -lr "$BUILD_STAGE" 2>/dev/null | grep -Eq 'com\.apple\.(FinderInfo|ResourceFork|provenance|fileprovider)'; then
            echo "  staging copy has local filesystem metadata; temp bundle was verified"
        else
            codesign --verify --deep --strict "$BUILD_STAGE"
        fi
    fi
    echo "✓ Bundle ready: $BUILD_STAGE"
fi

if (( INSTALL )); then
    echo "▸ Installing into /Applications…"
    stop_process "$EXECUTABLE"
    # An install replaces only its own bundle. The Developer build and the
    # official app stay side by side, and no other app is touched.
    INSTALL_DEST="/Applications/$APP_NAME.app"
    rm -rf "$INSTALL_DEST"
    ditto --noextattr --noqtn "$STAGE" "$INSTALL_DEST"
    sign_installed_bundle "$INSTALL_DEST"
    echo "✓ Installed: $INSTALL_DEST"
fi
