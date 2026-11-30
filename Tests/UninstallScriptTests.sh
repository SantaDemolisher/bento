#!/bin/zsh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Bento contributors

# Runs the real Tools/uninstall.sh against a made-up Mac in a temporary folder.
# Three things keep it away from this one:
# - Its system paths are replaced with the temporary folder, and any that are
#   left stop the test before the script runs.
# - It can only find the stand-in commands below, none of which touch the system.
# - macOS's sandbox only lets it start those stand-ins and a few harmless tools,
#   and blocks writing outside the folder and signaling other processes. That
#   way the real tccutil, defaults, launchctl, osascript and sudo can't run.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
[[ "$work" == /* && -d "$work" ]]
work="${work:A}"
trap 'command rm -rf "$work"' EXIT
mkdir -p "$work/bin"

# $HOME is already the made-up one, so paths that start with it stay.
WORK="$work" perl -pe 's{(?<!HOME)/Applications}{$ENV{WORK}/mac/Applications}g; s{/etc/sudoers\.d}{$ENV{WORK}/mac/sudoers.d}g' \
    Tools/uninstall.sh > "$work/uninstall.zsh"
# Every remaining absolute path must be one that only reads.
leftover="$(grep -v '^[[:space:]]*#' "$work/uninstall.zsh" | sed "s|$work||g" \
    | grep -E '(^|[ "=(])/(Applications|etc|Library|System|Users|private|var|usr|bin|sbin)' \
    | grep -v '/usr/bin/plutil' || true)"
[[ -z "$leftover" ]] || { print -u2 "uninstall.sh still names a real path: $leftover"; exit 1; }
[[ "$(grep -c '^APP="' "$work/uninstall.zsh")" == 1 ]]
grep -qF "APP=\"$work/mac/Applications/Bento.app\"" "$work/uninstall.zsh"

stub() { print -r -- "#!/bin/sh"$'\n'"echo \"$1 \$*\" >> '$work/calls'"$'\n'"$2" > "$work/bin/$1"; chmod +x "$work/bin/$1"; }
empty_plist='<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict/></plist>'
stub pkill 'exit 0'
stub pgrep '[ -e '"'$work/running'"' ]'
stub launchctl "[ -e '$work/helper' ] && exit 0; exit 113"
stub defaults "[ \"\$1\" = export ] && echo '$empty_plist'; exit 0"
stub tccutil 'exit 0'
stub osascript 'exit 0'
stub pmset 'exit 0'
stub sleep 'exit 0'
stub sudo 'exit 1'
ln -s /usr/bin/awk "$work/bin/awk"
# The real rm, only for paths in the made-up Mac.
print -r -- "#!/bin/sh
for item in \"\$@\"; do
    case \"\$item\" in
        *..*) echo \"refused \$item\" >> '$work/calls'; exit 1 ;;
        -*|'$work/mac/'?*) ;;
        *) echo \"refused \$item\" >> '$work/calls'; exit 1 ;;
    esac
done
exec /bin/rm \"\$@\"" > "$work/bin/rm"
chmod +x "$work/bin/rm"

profile="(version 1)(allow default)(deny file-write*)(allow file-write* (subpath \"$work\") (literal \"/dev/null\"))
(deny network*)(deny signal (target others))
(deny process-exec*)
(allow process-exec* (subpath \"$work\")
    (literal \"/bin/zsh\") (literal \"/bin/sh\") (literal \"/bin/bash\") (literal \"/bin/dash\")
    (literal \"/bin/rm\") (literal \"/usr/bin/awk\") (literal \"/usr/bin/plutil\"))"
uuid=01234567-89AB-CDEF-0123-456789ABCDEF

put() { mkdir -p "$work/mac/${1:h}"; print keep > "$work/mac/$1"; }
app() {  # name, bundle ID, executable
    mkdir -p "$work/mac/Applications/$1.app/Contents/MacOS"
    print -r -- "<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>CFBundleIdentifier</key><string>$2</string></dict></plist>" \
        > "$work/mac/Applications/$1.app/Contents/Info.plist"
    print -r -- "#!/bin/sh"$'\n'"echo \"app $3 \$*\" >> '$work/calls'"$'\n'"[ ! -e '$work/helper' ]" \
        > "$work/mac/Applications/$1.app/Contents/MacOS/$3"
    chmod +x "$work/mac/Applications/$1.app/Contents/MacOS/$3"
}
user_data() {  # bundle ID
    put "home/Library/Preferences/$1.plist"
    put "home/Library/Preferences/ByHost/$1.$uuid.plist"
    put "home/Library/Saved Application State/$1.savedState/data"
    put "home/Library/Application Support/$1/data"
    put "home/Library/Caches/$1/data"
    put "home/Library/HTTPStorages/$1/data"
    put "home/Library/HTTPStorages/$1.binarycookies"
}
listing() { (cd "$work/mac" && find . -type f | sort); }
new_mac() {
    /bin/rm -rf "$work/mac" "$work/calls" "$work/running" "$work/helper"
    : > "$work/calls"
    app Bento com.sachinmitra.bento Bento
    user_data com.sachinmitra.bento
    # What has to stay: a Developer build, similar names and the user's files.
    app 'Bento (Developer)' com.sachinmitra.bento.dev BentoDeveloper
    user_data com.sachinmitra.bento.dev
    user_data com.sachinmitra.bento.dev.sep
    user_data com.sachinmitra.bentobox
    put "home/.config/bento/settings.plist"
    put "home/Documents/Bento notes.txt"
    put "sudoers.d/bento-clamshell"
    put "sudoers.d/vorssaint-clamshell"
    put "sudoers.d/vorssaint-utils-clamshell"
    put "sudoers.d/vorss-clamshell"
    put "sudoers.d/unrelated"
}
run() {
    /usr/bin/env -i HOME="$work/mac/home" PATH="$work/bin" TMPPREFIX="$work/zsh" \
        /usr/bin/sandbox-exec -p "$profile" /bin/zsh -f "$work/uninstall.zsh" >"$work/output" 2>&1
}

failures=0
fail() { print -u2 "uninstall.sh: $1"; failures=$((failures + 1)); }
check() { eval "$2" || fail "$1"; }
bento_files() {
    print -rl -- ./Applications/Bento.app/Contents/{Info.plist,MacOS/Bento} \
        "./home/Library/"{"Application Support/com.sachinmitra.bento/data","Caches/com.sachinmitra.bento/data"} \
        "./home/Library/HTTPStorages/"{com.sachinmitra.bento/data,com.sachinmitra.bento.binarycookies} \
        "./home/Library/Preferences/"{com.sachinmitra.bento.plist,ByHost/com.sachinmitra.bento.$uuid.plist} \
        "./home/Library/Saved Application State/com.sachinmitra.bento.savedState/data" | sort
}
expect_removed_exactly_bento() {
    local removed="$(comm -23 <(print -r -- "$before") <(listing))"
    [[ "$removed" == "$(bento_files)" ]] || fail "$1: removed something other than exactly Bento's files: $removed"
    [[ -z "$(comm -13 <(print -r -- "$before") <(listing))" ]] || fail "$1: added files"
    [[ ! -d "$work/mac/Applications/Bento.app" ]] || fail "$1: left the app folder"
    grep -q refused "$work/calls" && fail "$1: tried to remove something outside the test folder" || true
}
removed_rules() { sed -n 's/.*do shell script "rm -f \(.*\)" with administrator.*/\1/p' "$work/calls" | sed "s|$work/mac/sudoers.d/||g"; }

# Before trusting the sandbox, check that it runs, blocks writing outside the
# folder and blocks programs that aren't on its list.
probe="$(mktemp)"
trap 'command rm -rf "$work" "$probe"' EXIT
if /usr/bin/sandbox-exec -p "$profile" /bin/sh -c "echo changed > '$probe'" 2>/dev/null || [[ -s "$probe" ]]; then
    print -u2 'the test sandbox does not block writes, so uninstall.sh was not run'
    exit 1
fi
if ! /usr/bin/sandbox-exec -p "$profile" /bin/sh -c ':' \
    || /usr/bin/sandbox-exec -p "$profile" /bin/sh -c '/usr/bin/true' 2>/dev/null; then
    print -u2 'the test sandbox does not block other programs, so uninstall.sh was not run'
    exit 1
fi

# Without Vorssaint: exactly Bento's files go, along with both rules it saved.
new_mac
before="$(listing)"
run || fail "a normal uninstall failed: $(cat "$work/output")"
expect_removed_exactly_bento 'alone'
check 'offers exactly the rules Bento saved' '[[ "$(removed_rules)" == "bento-clamshell vorssaint-clamshell" ]]'
check 'runs its own app once' '[[ "$(grep "^app " "$work/calls")" == "app Bento --uninstall" ]]'
check 'resets only its own permissions' '[[ "$(grep "^tccutil" "$work/calls")" == "tccutil reset All com.sachinmitra.bento" ]]'
check 'clears only its own preferences' '[[ "$(grep "^defaults delete" "$work/calls")" == "defaults delete com.sachinmitra.bento" ]]'
check 'quits only the app in Applications, by full path' \
    '[[ "$(grep "^pkill" "$work/calls")" == "pkill -f -U $UID ^$work/mac/Applications/Bento[.]app/Contents/MacOS/Bento( |\$)" ]]'
check 'never uses sudo' '! grep -q "^sudo" "$work/calls"'

# Running it again has nothing left to remove and still succeeds.
before="$(listing)"
run || fail "a second uninstall failed: $(cat "$work/output")"
check 'the second uninstall changes nothing' '[[ "$(listing)" == "$before" ]]'

# With Vorssaint, found by its app in either place or only by its data.
for sign in 'app' 'user app' 'data' 'Developer data'; do
    new_mac
    case "$sign" in
        app) app Vorssaint com.vorssaint.utils Vorssaint; user_data com.vorssaint.utils ;;
        'user app') put "home/Applications/Vorssaint.app/Contents/Info.plist" ;;
        data) user_data com.vorssaint.utils ;;
        'Developer data') put "home/Library/Application Support/com.vorssaint.utils.dev/data" ;;
    esac
    before="$(listing)"
    run || fail "an uninstall next to Vorssaint ($sign) failed: $(cat "$work/output")"
    expect_removed_exactly_bento "with Vorssaint ($sign)"
    check "leaves the shared rule name to Vorssaint ($sign)" '[[ "$(removed_rules)" == "bento-clamshell" ]]'
    check "says it kept that rule ($sign)" 'grep -q "Keeping .*vorssaint-clamshell" "$work/output"'
    check "runs no command on Vorssaint ($sign)" '! grep -qi vorssaint "$work/calls"'
done

# These must stop before anything is deleted.
expect_untouched() {
    before="$(listing)"
    if run; then fail "$1: reported success"; fi
    [[ "$(listing)" == "$before" ]] || fail "$1: removed something"
    grep -qE '^(tccutil|osascript|defaults delete|refused)' "$work/calls" && fail "$1: ran a removal command" || true
}
new_mac
app Bento com.example.otherbento Bento
expect_untouched 'a different app called Bento'
check 'never quits or runs a different app called Bento' '[[ ! -s "$work/calls" ]]'
new_mac
/bin/rm "$work/mac/Applications/Bento.app/Contents/Info.plist"
expect_untouched 'an app that cannot be identified'
new_mac
: > "$work/running"
expect_untouched 'Bento still running'
check 'does not detach a running app' '! grep -q "^app " "$work/calls"'
new_mac
: > "$work/helper"
expect_untouched 'a fan helper that cannot be removed'

# An app already moved to the Trash: the rest of its data still goes.
new_mac
/bin/rm -rf "$work/mac/Applications/Bento.app"
run || fail "an uninstall after the app was trashed failed: $(cat "$work/output")"
check 'an app trashed by hand does not stop the cleanup' \
    '[[ ! -e "$work/mac/home/Library/Application Support/com.sachinmitra.bento" && -e "$work/mac/home/Library/Application Support/com.sachinmitra.bento.dev/data" ]]'

(( failures == 0 )) || exit 1
print 'UNINSTALL SCRIPT TESTS OK'
