#!/bin/sh
# DSperate launch wrapper for Leaf.
#
# In the content pak this is `scripts/run.sh` (the `type: "path"` core target
# declared in pak.json); in Leaf's own copy it is `launch.sh` at the package
# root. Leaf/Jawaka execs it with one absolute content path:
#
#     run.sh /path/to/game.nds
#
# Everything the emulator needs at runtime is resolved here and passed
# explicitly, so nothing is inferred from the working directory. Paths come
# from the public runtime contract (docs/runtime-paths.md); the only fallbacks
# below are for a direct/manual launch outside the launcher.
#
# Game identity is the ROM's path relative to the selected source's
# Roms/NDS plus the selected source slot. Saves, states and per-game settings
# are kept in per-game directories keyed on that identity, so two same-named
# ROMs in different folders do not share progress. A path-based key means
# renaming or moving a ROM starts a new identity; that is deliberate.
#
set -u

# standalone-ra-account-v1. Jawaka exports this child-only account snapshot to
# an authorized DSperate launch and to nothing else. Copy it into shell
# variables and unset it before anything runs: every helper below (awk, tr,
# sha256sum, du, sed) inherits this process's environment, and the password has
# no business in any of them. It is re-exported immediately before the emulator
# exec, and never logged, never echoed, never put in argv.
umrk_ra_set_version="${UMRK_RA_ACCOUNT_VERSION+1}"
umrk_ra_set_state="${UMRK_RA_ACCOUNT_STATE+1}"
umrk_ra_set_username="${UMRK_RA_ACCOUNT_USERNAME+1}"
umrk_ra_set_password="${UMRK_RA_ACCOUNT_PASSWORD+1}"
umrk_ra_set_revision="${UMRK_RA_ACCOUNT_REVISION+1}"
umrk_ra_version="${UMRK_RA_ACCOUNT_VERSION-}"
umrk_ra_state="${UMRK_RA_ACCOUNT_STATE-}"
umrk_ra_username="${UMRK_RA_ACCOUNT_USERNAME-}"
umrk_ra_password="${UMRK_RA_ACCOUNT_PASSWORD-}"
umrk_ra_revision="${UMRK_RA_ACCOUNT_REVISION-}"
unset UMRK_RA_ACCOUNT_VERSION UMRK_RA_ACCOUNT_STATE UMRK_RA_ACCOUNT_USERNAME \
    UMRK_RA_ACCOUNT_PASSWORD UMRK_RA_ACCOUNT_REVISION
# RetroArch's per-launch credential pair has no business in a standalone
# emulator's launch at all; the producer scrubs it. If an inherited one leaked
# through anyway, no helper here may see it either. Only its presence is passed
# on (as an empty value), so the emulator still refuses the handoff as the
# contract requires, without ever receiving that password.
umrk_ra_stale_username="${JAWAKA_CHEEVOS_USERNAME+1}"
umrk_ra_stale_password="${JAWAKA_CHEEVOS_PASSWORD+1}"
unset JAWAKA_CHEEVOS_USERNAME JAWAKA_CHEEVOS_PASSWORD

restore_ra_account_snapshot() {
    [ -n "$umrk_ra_set_version" ] && export UMRK_RA_ACCOUNT_VERSION="$umrk_ra_version"
    [ -n "$umrk_ra_set_state" ] && export UMRK_RA_ACCOUNT_STATE="$umrk_ra_state"
    [ -n "$umrk_ra_set_username" ] && export UMRK_RA_ACCOUNT_USERNAME="$umrk_ra_username"
    [ -n "$umrk_ra_set_password" ] && export UMRK_RA_ACCOUNT_PASSWORD="$umrk_ra_password"
    [ -n "$umrk_ra_set_revision" ] && export UMRK_RA_ACCOUNT_REVISION="$umrk_ra_revision"
    [ -n "$umrk_ra_stale_username" ] && export JAWAKA_CHEEVOS_USERNAME=
    [ -n "$umrk_ra_stale_password" ] && export JAWAKA_CHEEVOS_PASSWORD=
    return 0
}

# Resolved only now: dirname is a helper process too.
SCRIPT_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
if [ -f "$SCRIPT_DIR/bin/dsperate" ]; then
    ROOT_DIR="$SCRIPT_DIR"
else
    ROOT_DIR="$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)"
fi

# --- runtime environment -----------------------------------------------------
# Source the launcher's exported environment when it is present, without
# overwriting per-launch bindings Jawaka already made for the selected source.
if [ -n "${UMRK_ENV_FILE:-}" ] && [ -f "$UMRK_ENV_FILE" ]; then
    . "$UMRK_ENV_FILE"
elif [ -n "${SDCARD_PATH:-}" ] && [ -n "${PLATFORM:-}" ] &&
     [ -f "$SDCARD_PATH/.system/leaf/platforms/$PLATFORM/launcher/env.sh" ]; then
    . "$SDCARD_PATH/.system/leaf/platforms/$PLATFORM/launcher/env.sh"
fi
# How many windows there are, and where, is decided below. An inherited app id
# would send even a message to the wrong panel.
unset SDL_VIDEO_WAYLAND_WMCLASS DS_DUAL_SCREENS
# The account snapshot is per-launch state from the daemon, never durable
# environment. A value that appears here came from env.sh, which is exactly
# where credentials must not be, so drop it instead of passing it on.
unset UMRK_RA_ACCOUNT_VERSION UMRK_RA_ACCOUNT_STATE UMRK_RA_ACCOUNT_USERNAME \
    UMRK_RA_ACCOUNT_PASSWORD UMRK_RA_ACCOUNT_REVISION \
    JAWAKA_CHEEVOS_USERNAME JAWAKA_CHEEVOS_PASSWORD

: "${PLATFORM:=mlp1}"
: "${SDCARD_PATH:=/mnt/sdcard}"
: "${USERDATA_PATH:=$SDCARD_PATH/.userdata/$PLATFORM}"
: "${LOGS_PATH:=$USERDATA_PATH/logs}"
: "${ROMS_PATH:=$SDCARD_PATH/Roms}"
: "${SAVES_PATH:=$SDCARD_PATH/Saves}"
: "${STATES_PATH:=$SDCARD_PATH/States}"
: "${BIOS_PATH:=$SDCARD_PATH/BIOS}"
: "${UMRK_RUNTIME_PATH:=${TMPDIR:-/tmp}/jawaka-runtime}"
export SDCARD_PATH ROMS_PATH

STATE_ROOT="$USERDATA_PATH/dsperate"
CACHE_DIR="$STATE_ROOT/cache"
RUNTIME_DIR="$UMRK_RUNTIME_PATH/dsperate"
GLOBAL_INI="$STATE_ROOT/dsperate.ini"
BIN="$ROOT_DIR/bin/dsperate"
NOTICE_BIN="$ROOT_DIR/bin/dsperate-notice"
LOG_FILE="$LOGS_PATH/dsperate.log"
CACHE_ROOT="$STATE_ROOT/cache"
# standalone-ra-account-v1: the non-secret directory the native managed token
# (cheevos.token) and its revision marker (.umrk-ra-account) live in. Shared
# across games and cards on the primary card, never beside a ROM.
MANAGED_DIR="$STATE_ROOT/retroachievements"
NOTICE_FONT=""

# The pak declares two cores on this one script, and Jawaka names the one it
# launched. dsperate_tate is TATE (see "TATE" below); anything else, including
# a direct launch with no core id, is plain DSperate.
TATE=0
[ "${JAWAKA_GAME_CORE_ID:-}" = dsperate_tate ] && TATE=1

log() { printf 'dsperate: %s\n' "$*" 2>/dev/null >>"$LOG_FILE" || true; }

# The launcher's font, resolved the way Jawaka's on-screen display resolves it:
# CAT_FONT_PATH (absolute, or relative to CAT_FONTS_DIR), then the launcher res
# tree. The notice program resolves the same fallbacks itself if this is empty.
if [ -n "${CAT_FONT_PATH:-}" ]; then
    case "$CAT_FONT_PATH" in
        /*) [ -r "$CAT_FONT_PATH" ] && NOTICE_FONT="$CAT_FONT_PATH" ;;
        *) [ -n "${CAT_FONTS_DIR:-}" ] && [ -r "$CAT_FONTS_DIR/$CAT_FONT_PATH" ] &&
               NOTICE_FONT="$CAT_FONTS_DIR/$CAT_FONT_PATH" ;;
    esac
fi
if [ -z "$NOTICE_FONT" ] && [ -n "${UMRK_LAUNCHER_PATH:-}" ] &&
   [ -r "$UMRK_LAUNCHER_PATH/res/font.ttf" ]; then
    NOTICE_FONT="$UMRK_LAUNCHER_PATH/res/font.ttf"
fi

# Show the pak's fullscreen message when a launch cannot proceed. Leaf has no
# error surface a content pak can use, so this is the only way the player sees
# why: without it a refused archive is a silent return to the launcher. Best
# effort -- a missing notice binary or a disabled test run must not become a
# second failure.
show_notice() {
    [ -n "${DS_NO_NOTICE:-}" ] && return 0
    [ -x "$NOTICE_BIN" ] || return 0
    if [ -n "$NOTICE_FONT" ]; then
        SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-wayland}" \
        WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/xylem/xdg}" \
        SDL_JOYSTICK_DISABLE_UDEV=1 \
        "$NOTICE_BIN" --font "$NOTICE_FONT" --timeout "${DS_NOTICE_TIMEOUT:-10}" \
            "$@" >>"$LOG_FILE" 2>&1 || true
    else
        SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-wayland}" \
        WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}" \
        XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/xylem/xdg}" \
        SDL_JOYSTICK_DISABLE_UDEV=1 \
        "$NOTICE_BIN" --timeout "${DS_NOTICE_TIMEOUT:-10}" \
            "$@" >>"$LOG_FILE" 2>&1 || true
    fi
}

die() { echo "dsperate: $*" >&2; log "$*"; show_notice "DSperate could not start" "$*"; exit 1; }

usage() {
    echo "usage: $0 ROM" >&2
}

if [ "$#" -ne 1 ]; then
    usage
    exit 2
fi

ROM_PATH="$1"
case "$ROM_PATH" in
    /*) ;;
    *) ROM_PATH="$PWD/$ROM_PATH" ;;
esac
if [ ! -f "$ROM_PATH" ]; then
    echo "dsperate: ROM not found: $ROM_PATH" >&2
    exit 1
fi

if [ ! -x "$BIN" ]; then
    echo "dsperate: emulator binary missing: $BIN" >&2
    exit 1
fi

# Extension, lower-cased, for the archive checks below.
ROM_EXT=""
case "$ROM_PATH" in
    *.*) ROM_EXT="$(printf '%s' "${ROM_PATH##*.}" | tr '[:upper:]' '[:lower:]')" ;;
esac

# DSperate reads .nds and .zip, not .7z. The NDS system passes archives through,
# so a .7z reaches here; refusing it with an on-screen explanation is the point,
# not a log line and a silent return to the launcher.
if [ "$ROM_EXT" = "7z" ]; then
    log "refused unsupported .7z archive: $ROM_PATH"
    show_notice "This archive is not supported" \
        "DSperate does not read .7z files." \
        "Extract the ROM to a .nds file, or choose another Nintendo DS emulator."
    exit 0
fi

# --- game identity -----------------------------------------------------------
# The launcher binds singular content roots to the selected source while the
# public plural list retains its stable slot order (including absent cards).
# Never infer the slot from a physical mount name or the presence of a card.
SOURCE_ID="$(awk 'BEGIN {
    roots = ENVIRON["ROMS_PATHS"]
    if (roots == "") roots = ENVIRON["SDCARD_PATH"] "/Roms"
    n = split(roots, r, ":")
    if (n < 1 || n > 2) exit 1
    selected = -1
    for (i = 1; i <= n; i++) {
        sub(/\/$/, "", r[i])
        if (r[i] == "" || seen[r[i]]++) exit 1
        if (r[i] == ENVIRON["ROMS_PATH"]) selected = i
    }
    if (selected < 0) exit 1
    print (selected == 1 ? "primary" : "secondary_sd")
}')" || die "cannot identify the selected source in ROMS_PATHS"
ROM_ROOT="${ROMS_PATH%/}/NDS"
case "$ROM_PATH" in
    "$ROM_ROOT"/*) ROM_REL="${ROM_PATH#"$ROM_ROOT"/}" ;;
    *) die "ROM must be inside the selected source's Roms/NDS" ;;
esac
# Reject traversal aliases: one spelling of a relative path means one identity.
case "/$ROM_REL/" in
    *'/../'*|*'/./'*|*'//'*) die "ROM path must not contain . or .. components" ;;
esac
DIGEST="$(printf '%s\000%s' "$SOURCE_ID" "$ROM_REL" | sha256sum)" || die "cannot hash game identity"
GAME_KEY="v2-${DIGEST%% *}"
GAME_DIR="$STATE_ROOT/games/$GAME_KEY"
SAVES_DIR="$SAVES_PATH/DSperate/$GAME_KEY"
STATES_DIR="$STATES_PATH/DSperate/$GAME_KEY"
SHOTS_DIR="$STATES_DIR/screenshots"
CACHE_DIR="$CACHE_DIR/$GAME_KEY"
mkdir -p "$RUNTIME_DIR" "$STATE_ROOT" "$SAVES_DIR" "$STATES_DIR" "$SHOTS_DIR" \
         "$CACHE_DIR" "$LOGS_PATH" "$MANAGED_DIR" || die "cannot create game data directories"

ROM_STEM="$(basename -- "$ROM_PATH")"
case "$ROM_STEM" in
    *.*) ROM_STEM="${ROM_STEM%.*}" ;;
esac

# A scoped XDG root gives DSperate a private config directory per game, so its
# per-game override files cannot collide between two ROMs with the same
# basename. The shared global config is passed with --config instead. TATE has
# a scope of its own, so the layout and turned controls it keeps per game never
# reach plain DSperate's.
if [ "$TATE" = 1 ]; then
    export XDG_CONFIG_HOME="$GAME_DIR/xdg-tate"
else
    export XDG_CONFIG_HOME="$GAME_DIR/xdg"
fi
CFG_DIR="$XDG_CONFIG_HOME/dsperate"
GAME_INI="$CFG_DIR/games/$ROM_STEM.ini"
mkdir -p "$CFG_DIR/games" || die "cannot create game config directory"

# Seed the shared global config once, from the pak's defaults. It is the user's
# file from then on; launches never rewrite it.
if [ ! -e "$GLOBAL_INI" ]; then
    cp "$ROOT_DIR/defaults/dsperate.ini" "$GLOBAL_INI.tmp.$$" &&
        mv "$GLOBAL_INI.tmp.$$" "$GLOBAL_INI" || die "cannot seed global config"
fi
[ -f "$GLOBAL_INI" ] && [ -r "$GLOBAL_INI" ] || die "cannot read global config"

# ini_set FILE SECTION KEY VALUE
#
# Set one key in one section, preserving every other line, comment and section.
# Refuse values DSperate's INI parser cannot represent; required paths must
# never silently fall back to the ROM directory. A file saved on Windows keeps
# its CR LF line ends. Writes through a temp file and renames, so the
# destination is never left half-written.
ini_set() {
    _file="$1" _section="$2" _key="$3" _value="$4"
    case "$_value" in
        *[\#\;\\]*|*"
"*|*"$(printf '\r')"*|[[:space:]]*|*[[:space:]])
            log "config value cannot be represented: $_key"
            return 1
            ;;
    esac
    [ ! -e "$_file" ] || [ -f "$_file" ] || return 1
    [ -f "$_file" ] || : >"$_file" || return 1
    _tmp="$_file.tmp.$$"
    if DS_INI_VALUE="$_value" awk -v S="$_section" -v K="$_key" '
        BEGIN { V = ENVIRON["DS_INI_VALUE"]; in_s = 0; have_s = 0; done = 0; cr = "" }
        {
            line = $0
            cr = sub(/\r$/, "", line) ? "\r" : ""
            if (line ~ /^[ \t]*\[[^]]*\][ \t]*$/) {
                if (in_s && !done) { print K " = " V cr; done = 1 }
                hdr = line
                sub(/^[ \t]*\[/, "", hdr)
                sub(/\][ \t]*$/, "", hdr)
                gsub(/^[ \t]+|[ \t]+$/, "", hdr)
                if (hdr == S) { in_s = 1; have_s = 1 } else { in_s = 0 }
                print $0
                next
            }
            if (in_s) {
                k = line
                sub(/=.*/, "", k)
                gsub(/^[ \t]+|[ \t]+$/, "", k)
                if (k == K) { print K " = " V cr; done = 1; next }
            }
            print $0
        }
        END {
            if (!done) {
                if (have_s) { print K " = " V cr }
                else { print cr; print "[" S "]" cr; print K " = " V cr }
            }
        }
    ' "$_file" >"$_tmp" 2>/dev/null && mv -f "$_tmp" "$_file" 2>/dev/null; then
        :
    else
        rm -f "$_tmp" 2>/dev/null || true
        log "could not update $_file"
        return 1
    fi
}

# --- defaults migration ------------------------------------------------------
# The global config is seeded once and then belongs to the user, so a new pak
# cannot refresh it wholesale. Each shipped revision of the defaults carries a
# number; a launch rewrites a key only while it still holds the value an earlier
# revision shipped, and only adds a key that is absent. Customized controls,
# layouts and unrelated lines are never touched. Re-running is safe: a key
# already at its new value no longer matches its old one.
DEFAULTS_VERSION_FILE="$ROOT_DIR/defaults/config.version"
INSTALLED_VERSION_FILE="$STATE_ROOT/.umrk-defaults-version"

# read_version FILE prints a plain integer, or fails for a missing/invalid file.
read_version() {
    [ -f "$1" ] || return 1
    _v="$(tr -d '[:space:]' <"$1" 2>/dev/null)" || return 1
    case "$_v" in ''|*[!0-9]*) return 1 ;; esac
    printf '%s' "$_v"
}

# ini_get FILE SECTION KEY prints the key's value, or nothing when absent. The
# last line that sets the key wins, as in DSperate's own loader.
ini_get() {
    awk -v S="$2" -v K="$3" '
        BEGIN { in_s = 0 }
        {
            line = $0
            sub(/\r$/, "", line)
            if (line ~ /^[ \t]*\[[^]]*\][ \t]*$/) {
                hdr = line
                sub(/^[ \t]*\[/, "", hdr)
                sub(/\][ \t]*$/, "", hdr)
                gsub(/^[ \t]+|[ \t]+$/, "", hdr)
                in_s = (hdr == S)
                next
            }
            if (!in_s) next
            k = line
            sub(/=.*/, "", k)
            gsub(/^[ \t]+|[ \t]+$/, "", k)
            if (k != K) next
            v = line
            sub(/^[^=]*=/, "", v)
            gsub(/^[ \t]+|[ \t]+$/, "", v)
            found = 1
        }
        END { if (found) print v }
    ' "$1" 2>/dev/null
}

# Add a key only when it is absent or empty; leave a present value alone.
cfg_ensure_key() {
    [ -n "$(ini_get "$1" "$2" "$3")" ] && return 0
    ini_set "$1" "$2" "$3" "$4"
}

# Replace a key only while it still holds a previously shipped default.
cfg_migrate_key() {
    [ "$(ini_get "$1" "$2" "$3")" = "$4" ] || return 0
    ini_set "$1" "$2" "$3" "$5"
}

# ini_unset FILE SECTION KEY...
#
# Remove keys from one section in one pass, preserving every other line. A
# missing file or key is already unset. Same temp-and-rename write as ini_set.
ini_unset() {
    _file="$1" _section="$2"
    shift 2
    [ -f "$_file" ] || return 0
    _tmp="$_file.tmp.$$"
    if awk -v S="$_section" -v KEYS="$*" '
        BEGIN { n = split(KEYS, ks, " "); for (i = 1; i <= n; i++) drop[ks[i]] = 1; in_s = 0 }
        {
            line = $0
            sub(/\r$/, "", line)
            if (line ~ /^[ \t]*\[[^]]*\][ \t]*$/) {
                hdr = line
                sub(/^[ \t]*\[/, "", hdr)
                sub(/\][ \t]*$/, "", hdr)
                gsub(/^[ \t]+|[ \t]+$/, "", hdr)
                in_s = (hdr == S)
                print $0
                next
            }
            if (in_s) {
                k = line
                sub(/=.*/, "", k)
                gsub(/^[ \t]+|[ \t]+$/, "", k)
                if (k in drop) next
            }
            print $0
        }
    ' "$_file" >"$_tmp" 2>/dev/null && mv -f "$_tmp" "$_file" 2>/dev/null; then
        :
    else
        rm -f "$_tmp" 2>/dev/null || true
        log "could not update $_file"
        return 1
    fi
}

record_defaults_version() {
    _tmp="$INSTALLED_VERSION_FILE.tmp.$$"
    printf '%s\n' "$1" >"$_tmp" 2>/dev/null && mv -f "$_tmp" "$INSTALLED_VERSION_FILE" 2>/dev/null \
        || { rm -f "$_tmp" 2>/dev/null; log "could not record the installed defaults version"; return 1; }
}

if DEFAULTS_VERSION="$(read_version "$DEFAULTS_VERSION_FILE")"; then
    if INSTALLED_VERSION="$(read_version "$INSTALLED_VERSION_FILE")"; then
        :
    else
        [ -e "$INSTALLED_VERSION_FILE" ] && log "invalid installed defaults version; treating as 0"
        INSTALLED_VERSION=0
    fi
    if [ "$INSTALLED_VERSION" -lt "$DEFAULTS_VERSION" ]; then
        # Revision 2 added the Menu binding. Revision 3 moved the stylus to the
        # one stick the MLP1 has and added its tap buttons. Revision 4 binds the
        # face X/Y buttons explicitly, because the MLP1 pad's SDL mapping names
        # them by printed label and the stock defaults swapped them. Revision 5
        # turns off DSperate 3's own face-button correction, which would
        # otherwise undo revision 4's binds.
        if [ "$INSTALLED_VERSION" -lt 2 ]; then
            cfg_ensure_key "$GLOBAL_INI" padhotkeys pause.alt guide || die "cannot migrate global config"
        fi
        if [ "$INSTALLED_VERSION" -lt 3 ]; then
            cfg_migrate_key "$GLOBAL_INI" pad stick_dpad left none || die "cannot migrate global config"
            cfg_migrate_key "$GLOBAL_INI" pad stylus_axis right left || die "cannot migrate global config"
            cfg_ensure_key "$GLOBAL_INI" pad stick_dpad none || die "cannot migrate global config"
            cfg_ensure_key "$GLOBAL_INI" pad stylus_axis left || die "cannot migrate global config"
            cfg_ensure_key "$GLOBAL_INI" pad stylus_button +righttrigger || die "cannot migrate global config"
            cfg_ensure_key "$GLOBAL_INI" pad stylus_button.alt +lefttrigger || die "cannot migrate global config"
        fi
        if [ "$INSTALLED_VERSION" -lt 4 ]; then
            cfg_ensure_key "$GLOBAL_INI" pad x x || die "cannot migrate global config"
            cfg_ensure_key "$GLOBAL_INI" pad y y || die "cannot migrate global config"
        fi
        if [ "$INSTALLED_VERSION" -lt 5 ]; then
            cfg_ensure_key "$GLOBAL_INI" pad face_fix off || die "cannot migrate global config"
        fi
        record_defaults_version "$DEFAULTS_VERSION" || die "cannot record the defaults version"
        log "defaults migration: $INSTALLED_VERSION -> $DEFAULTS_VERSION"
    fi
else
    log "missing or invalid defaults/config.version; skipping defaults migration"
fi

# Only launch-bound paths are pak-owned. Controls/deadzones stay user-owned.
# A roster and a JSON file do not prove the selected pad was calibrated.
ini_set "$GAME_INI" paths states "$STATES_DIR" || die "cannot bind save-state path"
ini_set "$GAME_INI" paths screenshots "$SHOTS_DIR" || die "cannot bind screenshot path"
ini_set "$GAME_INI" paths cache "$CACHE_DIR" || die "cannot bind cache path"
ini_set "$GAME_INI" paths firmware_override "$GAME_DIR/firmware.ovr" || die "cannot bind firmware sidecar"

# --- TATE --------------------------------------------------------------------
# TATE is the same emulator with the two DS screens stacked down a portrait
# picture. DSperate turns its picture a quarter (DS_ROTATE, below), so on the
# panel the player turns the MLP1 clockwise, d-pad at the top, and the stacked
# screens fill the panel's long side. Saves, states, the cache and the global
# config are the same as plain DSperate's, so switching cores keeps progress;
# only the per-game file is TATE's own (the XDG scope above).

# global_pad KEY DEFAULT prints the [pad] value DSperate reads from the global
# config, parsed the way its own loader does: the last line that sets the key
# wins and a # or ; ends the value. A key the file does not set has DSperate's
# built-in default.
global_pad() {
    awk -v K="$1" -v D="$2" '
        BEGIN { in_s = 0; v = D }
        {
            line = $0
            sub(/\r$/, "", line)
            gsub(/^[ \t]+|[ \t]+$/, "", line)
            if (line ~ /^\[.*\]$/) {
                hdr = substr(line, 2, length(line) - 2)
                gsub(/^[ \t]+|[ \t]+$/, "", hdr)
                in_s = (hdr == "pad")
                next
            }
            if (!in_s || line ~ /^[#;]/) next
            eq = index(line, "=")
            if (eq == 0) next
            k = substr(line, 1, eq - 1)
            gsub(/^[ \t]+|[ \t]+$/, "", k)
            if (k != K) next
            val = substr(line, eq + 1)
            sub(/[#;].*/, "", val)
            gsub(/^[ \t]+|[ \t]+$/, "", val)
            v = val
        }
        END { print v }
    ' "$GLOBAL_INI"
}

# An axis remap value with its direction reversed: [-]<axis>, or none.
axis_reversed() {
    case "$1" in
        none) printf 'none' ;;
        -*) printf '%s' "${1#-}" ;;
        +*) printf '%s%s' - "${1#+}" ;;
        *) printf '%s%s' - "$1" ;;
    esac
}

if [ "$TATE" = 1 ]; then
    # A game starts stacked. A layout picked with the hotkey is remembered in
    # this same file and wins from then on, and the hotkey steps only through
    # the layouts that suit a portrait picture.
    cfg_ensure_key "$GAME_INI" video layout vertical || die "cannot set the TATE layout"
    cfg_ensure_key "$GAME_INI" video layout_cycle vertical,single,dominant_v ||
        die "cannot set the TATE layout"
    # The screen the single and large-and-small layouts favour is TATE's own too:
    # DSperate keeps a hotkey's choice in this file only for a key it already
    # has, and in the shared config otherwise.
    _screen="$(ini_get "$GLOBAL_INI" video screen)"
    cfg_ensure_key "$GAME_INI" video screen "${_screen:-top}" || die "cannot set the TATE layout"

    # On the panel the controls turn with the MLP1: each DS button takes the
    # global binding of the one a quarter turn round from it, and the stick's
    # axes swap, so the d-pad, face buttons and stylus all point where the
    # picture does. They are worked out from the global config on every launch,
    # so a change made there carries over; they are this wrapper's keys, not
    # the player's. A TV (LEAF_DISPLAY_OUTPUT=hdmi, from Leaf 0.14) is the
    # thing turned instead, so there the keys are removed and the global
    # controls apply as they are. Before Leaf 0.14 the variable is unset and
    # counts as the panel.
    if [ "${LEAF_DISPLAY_OUTPUT:-panel}" = hdmi ]; then
        ini_unset "$GAME_INI" pad up right down left x a b y axis_leftx axis_lefty ||
            die "cannot reset the TATE controls"
        log "TATE on a TV: picture turned, controls as configured"
    else
        _up="$(global_pad up dpup)"
        _right="$(global_pad right dpright)"
        _down="$(global_pad down dpdown)"
        _left="$(global_pad left dpleft)"
        _x="$(global_pad x y)"
        _a="$(global_pad a b)"
        _b="$(global_pad b a)"
        _y="$(global_pad y x)"
        _axis_x="$(global_pad axis_leftx leftx)"
        _axis_y="$(global_pad axis_lefty lefty)"
        { ini_set "$GAME_INI" pad up "$_left" &&
          ini_set "$GAME_INI" pad right "$_up" &&
          ini_set "$GAME_INI" pad down "$_right" &&
          ini_set "$GAME_INI" pad left "$_down" &&
          ini_set "$GAME_INI" pad x "$_y" &&
          ini_set "$GAME_INI" pad a "$_x" &&
          ini_set "$GAME_INI" pad b "$_a" &&
          ini_set "$GAME_INI" pad y "$_b" &&
          ini_set "$GAME_INI" pad axis_leftx "$(axis_reversed "$_axis_y")" &&
          ini_set "$GAME_INI" pad axis_lefty "$_axis_x"; } ||
            die "cannot turn the TATE controls"
        log "TATE on the panel: picture and controls turned"
    fi
fi

# --- archive policy ----------------------------------------------------------
# The emulator unpacks a deflated ROM from a .zip under paths.cache, which the
# per-game file above pins to this game's directory. Upstream would prefer a
# .dsperate directory beside the ROM when that is writable; --cache-root-only
# makes the configured root authoritative. The per-directory cap it enforces is
# per game, so the cross-game total and the free-space check live here, before
# anything is written. --single-rom makes an archive with more than one .nds a
# refusal rather than a database guess.
# Overridable so the wrapper tests can exercise the bounds without a 1 GiB
# fixture; the shipped defaults are the pak policy.
TOTAL_CACHE_MB="${DS_TOTAL_CACHE_MB:-1024}"
PER_ROM_CACHE_MB="${DS_PER_ROM_CACHE_MB:-512}"
CACHE_MARGIN_MB="${DS_CACHE_MARGIN_MB:-16}"

# Total size in KiB of every game cache except the one named.
cache_other_kb() {
    _keep="${1%/}"
    _sum=0
    for _d in "$CACHE_ROOT"/v2-*; do
        [ -d "$_d" ] || continue
        [ "$_d" = "$_keep" ] && continue
        _sz="$(du -sk "$_d" 2>/dev/null | awk '{print $1}')"
        [ -n "$_sz" ] && _sum=$((_sum + _sz))
    done
    printf '%s' "$_sum"
}

# The least recently used other game cache directory, or nothing.
cache_oldest_other() {
    _keep="${1%/}"
    _victim=""
    for _d in $(ls -dt "$CACHE_ROOT"/v2-* 2>/dev/null); do
        [ -d "$_d" ] || continue
        [ "$_d" = "$_keep" ] && continue
        _victim="$_d"   # last in newest-first order is the oldest
    done
    printf '%s' "$_victim"
}

cache_free_kb() {
    df -Pk "$CACHE_ROOT" 2>/dev/null | awk 'NR == 2 { print $4 }'
}

# Evict other games' caches until $1 KiB fit the total budget and the card, or
# refuse the launch with an explanation.
require_cache_room() {
    _need="$1"
    if [ "$_need" -gt $((PER_ROM_CACHE_MB * 1024)) ]; then
        log "ROM needs ${_need} KiB, over the ${PER_ROM_CACHE_MB} MiB per-ROM cache limit"
        show_notice "This game is too large to unpack" \
            "It needs more space than DSperate's per-game cache allows." \
            "Set a larger cache_mb in your configuration, or use another emulator."
        exit 0
    fi
    _budget=$((TOTAL_CACHE_MB * 1024))
    _margin=$((CACHE_MARGIN_MB * 1024))
    while :; do
        _others="$(cache_other_kb "$CACHE_DIR")"
        _free="$(cache_free_kb)"
        [ -n "$_free" ] || _free=0
        if [ $((_others + _need)) -le "$_budget" ] &&
           [ "$_free" -ge $((_need + _margin)) ]; then
            return 0
        fi
        _victim="$(cache_oldest_other "$CACHE_DIR")"
        [ -n "$_victim" ] || break
        rm -rf "$_victim" || break
        log "cache evicted for space: $_victim"
    done
    log "not enough room to unpack: need=${_need}KiB free=${_free}KiB other=${_others}KiB budget=${_budget}KiB"
    show_notice "Not enough space to unpack this game" \
        "Free space on the card, or extract the ROM to .nds yourself." \
        "DSperate keeps a cache of unpacked zipped games."
    exit 0
}

if [ "$ROM_EXT" = "zip" ]; then
    if ! _report="$("$BIN" --config "$GLOBAL_INI" --cache-root-only --single-rom \
            --inspect-cart "$ROM_PATH" 2>"$RUNTIME_DIR/inspect.err")"; then
        _reason="$(cat "$RUNTIME_DIR/inspect.err" 2>/dev/null)"
        [ -n "$_reason" ] || _reason="the archive could not be read"
        log "cannot open archive: $_reason"
        show_notice "This archive cannot be opened" "$_reason" \
            "Extract the ROM to a .nds file, or choose another emulator."
        exit 0
    fi
    _extract="$(printf '%s\n' "$_report" | sed -n 's/^extract=//p')"
    _bytes="$(printf '%s\n' "$_report" | sed -n 's/^bytes=//p')"
    case "$_bytes" in ''|*[!0-9]*) die "cannot size the archive for the cache" ;; esac
    if [ "$_extract" = "yes" ]; then
        require_cache_room "$(( (_bytes + 1023) / 1024 ))"
    fi
else
    # A loose .nds needs no unpacking: --inspect-cart still reports it, but the
    # cache checks and the single-ROM rule do not apply to it.
    :
fi

# --- presentation ------------------------------------------------------------
# Weston owns the panel transform on MLP1, so the emulator runs a plain
# fullscreen Wayland window and never rotates the output for the panel. Only
# TATE asks DSperate to turn its own picture: 270 puts the picture's top at
# the window's left edge, which is the clockwise turn the controls above
# assume. Otherwise DS_ROTATE is cleared so an inherited value cannot turn it.
export SDL_VIDEODRIVER=wayland
export WAYLAND_DISPLAY="${WAYLAND_DISPLAY:-wayland-1}"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/xylem/xdg}"
export SDL_JOYSTICK_DISABLE_UDEV=1
if [ "$TATE" = 1 ]; then
    export DS_ROTATE=270
else
    unset DS_ROTATE
fi
# The Wayland dmabuf sink allocates four panel-sized buffers (five under GPU
# present). On xylem the choice of heap is DSperate's: its kernel has `system`
# and CMA only, and DSperate takes system pages first where the display
# controller can scan them, as the RK3566's can. Naming a heap that does not
# exist is worse than naming none, because a named heap is the only one tried
# and the picture then drops to the slower SDL renderer. A vendor kernel does
# have `system-uncached`; there DSperate would prefer a CMA pool that page cache
# usually fills, so it is named. DS_DMA_HEAP_DIR is for the wrapper tests.
if [ -e "${DS_DMA_HEAP_DIR:-/dev/dma_heap}/system-uncached" ]; then
    export DS_DMA_HEAP=system-uncached
else
    unset DS_DMA_HEAP
fi

# DSperate 4.6 writes straight to ALSA when SDL's audio driver is ALSA, as it is
# on xylem. ALSA's default device there is PulseAudio, and through it that path
# never builds up a buffer: the stream runs empty between frames and the sound
# breaks up. This keeps SDL's own device, which holds its usual 3 frames.
export DS_AUDIO_SDL=1

# The frozen controller roster that Jawaka publishes for the launch is kept.
# Without one, SDL scans for itself; a direct-launch fallback is not invented.
if [ -n "${SDL_JOYSTICK_DEVICE:-}" ]; then
    log "using inherited controller roster"
fi

# --- optional BIOS and firmware ----------------------------------------------
# The three dumps Leaf names under BIOS/NDS. They are never shipped and are
# never required: DSperate's own FreeBIOS/generated firmware boot games without
# them. An absent dump is the normal case.
NDS_BIOS_DIR="$BIOS_PATH/NDS"
bios_file() {
    [ -f "$1" ] && printf '%s' "$1"
}
ARM9="$(bios_file "$NDS_BIOS_DIR/nds_bios_arm9.bin")"
ARM7="$(bios_file "$NDS_BIOS_DIR/nds_bios_arm7.bin")"
FW="$(bios_file "$NDS_BIOS_DIR/nds_firmware.bin")"

# --- saves from DraStic ------------------------------------------------------
# DraStic's .dsv and Fun DraStic's .sram hold the same image of the save chip as
# DSperate's .sav, with 122 bytes behind it that end in a fixed mark. DSperate
# is told the name of its save (--save), so it never looks for them itself. The
# first time a game starts without a save of DSperate's own, the newest old one
# under the ROM's name is copied. Only copied: the old file is never changed, and
# DSperate's own save always wins.
SAVE_FILE="$SAVES_DIR/$ROM_STEM.sav"

has_dsv_footer() {
    [ "$(tail -c 16 "$1" 2>/dev/null | tr -d '\000')" = '|-DESMUME SAVE-|' ]
}

# copy_old_save OLD NEW: the image without the footer. 0 when NEW holds it, 1
# when nothing was ever saved in it (every byte 0x00 or 0xFF), 2 on a failure.
copy_old_save() {
    _bytes="$(wc -c <"$1" 2>/dev/null | tr -d ' ')"
    [ -n "$_bytes" ] || return 2
    if has_dsv_footer "$1"; then _bytes=$((_bytes - 122)); fi
    [ "$_bytes" -gt 0 ] || return 1
    head -c "$_bytes" "$1" >"$2" 2>/dev/null || return 2
    [ "$(wc -c <"$2" 2>/dev/null | tr -d ' ')" = "$_bytes" ] || return 2
    for _fill in '\000' '\377'; do
        [ "$(LC_ALL=C tr -d "$_fill" <"$2" | head -c 1 | wc -c | tr -d ' ')" != 0 ] || return 1
    done
    return 0
}

import_old_save() {
    [ ! -s "$SAVE_FILE" ] || return 0
    _tmp="$SAVE_FILE.import"
    _best="$_tmp.best"
    _from=""
    # Leaf 0.14 kept Fun DraStic's saves on the primary card, whichever card the
    # ROM was on, and DraStic's in its own folder on the card Leaf ran from. The
    # other places are where a person would put one.
    for _old in "$SAVES_PATH/NDS/$ROM_STEM.dsv" \
                "$SAVES_PATH/NDS/$ROM_STEM.sram" \
                "$SDCARD_PATH/Saves/NDS/$ROM_STEM.dsv" \
                "$SDCARD_PATH/Saves/NDS/$ROM_STEM.sram" \
                "${ROM_PATH%/*}/$ROM_STEM.dsv" \
                "${ROMS_PATH%/Roms}/.umrk/mlp1/drastic/backup/$ROM_STEM.dsv" \
                "$SDCARD_PATH/.umrk/mlp1/drastic/backup/$ROM_STEM.dsv"; do
        [ -f "$_old" ] || continue
        if [ -n "$_from" ] && [ ! "$_old" -nt "$_from" ]; then continue; fi
        _rc=0
        copy_old_save "$_old" "$_tmp" || _rc=$?
        case "$_rc" in
            0) mv -f "$_tmp" "$_best" || _rc=2; _from="$_old" ;;
            1) log "nothing saved in $_old, not importing it" ;;
        esac
        if [ "$_rc" = 2 ]; then
            rm -f "$_tmp" "$_best"
            # Starting without it would begin a new game over the old one.
            die "Could not copy your old save for this game. Check that the card has free space."
        fi
    done
    rm -f "$_tmp"
    [ -n "$_from" ] || return 0
    sync "$_best" 2>/dev/null || sync
    if ! mv -f "$_best" "$SAVE_FILE"; then
        rm -f "$_best"
        die "Could not copy your old save for this game. Check that the card has free space."
    fi
    log "imported the save $_from as $SAVE_FILE"
}
import_old_save

# --- one window or two -------------------------------------------------------
# On the RG DS Plus a game gets a window on each panel: the DS's upper screen
# on the top one, the touch screen on the lower one, which has the digitizer.
# xylem writes how many screens the running display started with (Leaf's "Use
# Both Screens") to this file, and only on a board with two. Anything but 2, no
# file as on the MLP1, and TATE, whose picture is one portrait page, is one
# window. LEAF_XYLEM_DISPLAY_SCREENS is for the wrapper tests.
#
# The command line decides, because it wins over both config files: a config
# seeded before this has dual_window = false, and it stays the player's. There
# is no switch for one window, so the per-game file says it, as it does the
# paths; DSperate would refuse to start with two windows on one display.
#
# The app id is the compositor's side of it. Under "dsperate" a window goes to
# the output it asks for. SDL numbers the lower panel 0 and the top one 1, the
# reverse of DSperate's own default, so the map below names them. One window
# would ask for display 0 and land on the lower panel; under an id the
# compositor doesn't know it goes where every other program's does, the top one.
#
# --screen top: a game that started swapped would have its touch screen on the
# panel without touch. DSperate also stores every Screen Swap, in the shared
# config unless the game's own file has the key, and from there it would turn
# the screens round in all one-window games. So with two windows the game's file
# gets the key, next to a note of what it held, and the next start of the game
# puts that back.
#
# Exported only here, so the notices above keep their own app id.
SCREENS=""
read -r SCREENS 2>/dev/null \
    <"${LEAF_XYLEM_DISPLAY_SCREENS:-/run/xylem/display-screens}" || true
WINDOWS=1
[ "$SCREENS" = 2 ] && [ "$TATE" = 0 ] && WINDOWS=2
if [ "$(ini_get "$GAME_INI" video dual_window)" != false ]; then
    ini_set "$GAME_INI" video dual_window false || die "cannot set the number of windows"
fi
_screen="$(ini_get "$GAME_INI" leaf screen_before_two_windows)"
case "$_screen" in
    '') ;;
    none) ini_unset "$GAME_INI" video screen || die "cannot reset the main screen" ;;
    *) ini_set "$GAME_INI" video screen "$_screen" || die "cannot reset the main screen" ;;
esac
if [ "$WINDOWS" = 2 ]; then
    if [ -z "$_screen" ]; then
        _screen="$(ini_get "$GAME_INI" video screen)"
        ini_set "$GAME_INI" leaf screen_before_two_windows "${_screen:-none}" ||
            die "cannot set the main screen"
    fi
    ini_set "$GAME_INI" video screen top || die "cannot set the main screen"
elif [ -n "$_screen" ]; then
    ini_unset "$GAME_INI" leaf screen_before_two_windows || die "cannot reset the main screen"
fi
if [ "$WINDOWS" = 2 ]; then
    export SDL_VIDEO_WAYLAND_WMCLASS=dsperate
    export DS_DUAL_SCREENS=upper=1,lower=0
else
    export SDL_VIDEO_WAYLAND_WMCLASS=dsperate-one-window
    unset DS_DUAL_SCREENS
fi

# --- launch ------------------------------------------------------------------
# Battery saves go to a per-source, per-game file under Saves/DSperate; the
# states and cache paths were set above. No video sink is named: with
# SDL_VIDEODRIVER=wayland, DSperate's automatic choice skips the direct-panel
# tiers and tries the Wayland dmabuf sink, then (since v3.5.0) the SDL renderer
# on its own present thread, or the window surface for TATE's turned picture.
# Both fallbacks were checked on the MLP1 with the dmabuf allocation forced to
# fail. --no-mic disables real capture.
set -- --config "$GLOBAL_INI" --cache-root-only --single-rom \
       --save "$SAVE_FILE" \
       --fullscreen --no-mic \
       --managed-account-dir "$MANAGED_DIR"

[ "$WINDOWS" = 2 ] && set -- "$@" --dual-window --screen top
[ -n "$ARM9" ] && set -- "$@" --bios9 "$ARM9"
[ -n "$ARM7" ] && set -- "$@" --bios7 "$ARM7"
[ -n "$FW" ]   && set -- "$@" --firmware "$FW"

log "launching $BIN for $ROM_REL (saves=$SAVES_DIR states=$STATES_DIR windows=$WINDOWS)"
# The snapshot is restored only now, for the emulator itself; the helpers above
# never saw it.
restore_ra_account_snapshot
exec "$BIN" "$@" "$ROM_PATH"
