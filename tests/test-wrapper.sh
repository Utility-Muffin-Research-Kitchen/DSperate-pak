#!/bin/sh
# Checks for pak/scripts/run.sh, run in dry-run mode so no DSperate binary is
# needed.
#
#   sh tests/test-wrapper.sh
#
# The wrapper is copied into a fake installed pak with a stand-in `bin/dsperate`
# that records its arguments, so every launch decision can be asserted without
# building anything. POSIX sh only, so the same file runs on a host and on an
# MLP1 (BusyBox grep/sed).
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
WRAPPER="${WRAPPER:-$REPO_ROOT/pak/scripts/run.sh}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/dsperate-wrapper.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT INT TERM

failures=0
checks=0
pass() { checks=$((checks + 1)); }
fail() { checks=$((checks + 1)); failures=$((failures + 1)); echo "FAIL $*"; }
check_contains() {
    # check_contains <file> <needle> <label>
    if grep -Fq -- "$2" "$1"; then pass; else fail "$3 (missing: $2)"; fi
}
check_line() {
    # check_line <file> <whole line> <label>
    if grep -Fxq -- "$2" "$1"; then pass; else fail "$3 (missing line: $2)"; fi
}

# What Jawaka sets per launch: the launching core and the screen. A value
# inherited from the shell running the tests must not choose for them.
unset JAWAKA_GAME_CORE_ID LEAF_DISPLAY_OUTPUT DS_DUAL_SCREENS SDL_VIDEO_WAYLAND_WMCLASS

SD="$TMP/sd"
PAK="$TMP/DSperate.pak"
OUT="$TMP/args.txt"
mkdir -p "$PAK/scripts" "$PAK/bin" "$PAK/defaults"
cp "$WRAPPER" "$PAK/scripts/run.sh"
cp "$REPO_ROOT/pak/defaults/dsperate.ini" "$PAK/defaults/dsperate.ini"
cp "$REPO_ROOT/pak/defaults/config.version" "$PAK/defaults/config.version"
cat >"$PAK/bin/dsperate" <<'FAKE'
#!/bin/sh
for a in "$@"; do
    if [ "$a" = "--inspect-cart" ]; then
        printf '%s\n' "$@" >"${DS_FAKE_OUT}.inspect"
        env | grep -E '^(UMRK_RA_ACCOUNT_|JAWAKA_CHEEVOS_)' >"${DS_FAKE_OUT}.inspect.env" || true
        [ -n "${DS_FAKE_INSPECT:-}" ] && printf '%s\n' "$DS_FAKE_INSPECT"
        [ -n "${DS_FAKE_INSPECT_ERR:-}" ] && printf '%s\n' "$DS_FAKE_INSPECT_ERR" >&2
        exit "${DS_FAKE_INSPECT_RC:-0}"
    fi
done
: >"$DS_FAKE_OUT"
for a in "$@"; do printf '%s\n' "$a" >>"$DS_FAKE_OUT"; done
printf '%s\n' "$0" >"$DS_FAKE_OUT.bin"
printf '%s\n' "$XDG_CONFIG_HOME" >"$DS_FAKE_OUT.xdg"
: >"$DS_FAKE_OUT.env"
for v in UMRK_RA_ACCOUNT_VERSION UMRK_RA_ACCOUNT_STATE UMRK_RA_ACCOUNT_USERNAME \
         UMRK_RA_ACCOUNT_PASSWORD UMRK_RA_ACCOUNT_REVISION JAWAKA_CHEEVOS_USERNAME \
         JAWAKA_CHEEVOS_PASSWORD; do
    eval "set_=\${$v+1} val_=\${$v-}"
    if [ -n "$set_" ]; then printf '%s=[%s]\n' "$v" "$val_" >>"$DS_FAKE_OUT.env"; fi
done
printf '%s\n' "$SDL_VIDEODRIVER" "${DS_ROTATE-unset}" "heap=${DS_DMA_HEAP-unset}" \
    "display=${WAYLAND_DISPLAY-unset}" "runtime=${XDG_RUNTIME_DIR-unset}" \
    "audio_sdl=${DS_AUDIO_SDL-unset}" "app_id=${SDL_VIDEO_WAYLAND_WMCLASS-unset}" \
    "dual_screens=${DS_DUAL_SCREENS-unset}" >"$DS_FAKE_OUT.video"
FAKE
cat >"$PAK/bin/dsperate-notice" <<'FAKE'
#!/bin/sh
[ -n "${DS_NOTICE_OUT:-}" ] || exit 0
: >"$DS_NOTICE_OUT"
for a in "$@"; do printf '%s\n' "$a" >>"$DS_NOTICE_OUT"; done
printf '%s\n' "display=$WAYLAND_DISPLAY" "runtime=$XDG_RUNTIME_DIR" \
    "app_id=${SDL_VIDEO_WAYLAND_WMCLASS-unset}" >"$DS_NOTICE_OUT.video"
exit 0
FAKE
chmod 755 "$PAK/scripts/run.sh" "$PAK/bin/dsperate" "$PAK/bin/dsperate-notice"

# /dev/dma_heap as xylem's kernel and a vendor kernel have it.
mkdir -p "$TMP/heaps-xylem" "$TMP/heaps-vendor"
: >"$TMP/heaps-xylem/system"
: >"$TMP/heaps-vendor/system-uncached"
mkdir -p "$SD/Roms/NDS/Some Folder" "$SD/Saves" "$SD/States" "$SD/BIOS/NDS" "$TMP/run"
ROM="$SD/Roms/NDS/Some Folder/Game (USA).nds"
: >"$ROM"

run_wrapper() {
    _plat="${TEST_PLATFORM:-mlp1}"
    _udata="${TEST_USERDATA:-$SD/.userdata/$_plat}"
    DS_FAKE_OUT="$OUT" \
    PLATFORM="$_plat" \
    SDCARD_PATH="${TEST_PRIMARY:-$SD}" \
    USERDATA_PATH="$_udata" \
    LOGS_PATH="$_udata/logs" \
    ROMS_PATH="${TEST_SOURCE:-$SD}/Roms" \
    ROMS_PATHS="${TEST_ROOTS:-$SD/Roms:$TMP/secondary/Roms}" \
    SAVES_PATH="${TEST_SOURCE:-$SD}/Saves" \
    STATES_PATH="${TEST_SOURCE:-$SD}/States" \
    BIOS_PATH="$SD/BIOS" \
    UMRK_RUNTIME_PATH="$TMP/run" \
    XDG_RUNTIME_DIR="${TEST_XDG_RUNTIME-$TMP/run}" \
    WAYLAND_DISPLAY="${TEST_WAYLAND-}" \
    DS_DMA_HEAP_DIR="${TEST_HEAPS:-$TMP/heaps-xylem}" \
    LEAF_XYLEM_DISPLAY_SCREENS="${TEST_SCREENS:-$TMP/no-display-screens}" \
    sh "${TEST_SCRIPT:-$PAK/scripts/run.sh}" "$@"
}

# --- argument contract -------------------------------------------------------
run_wrapper "$ROM"
check_contains "$OUT" "--config" "passes --config"
check_contains "$OUT" "--save" "passes --save"
# The sink is left to DSperate: an explicit one drops the window-surface
# fallback, and the deprecated per-tier switches only add log noise.
if grep -q -e '^--sink$' -e '^--no-disp$' -e '^--no-fbdev$' "$OUT"; then fail "names a video sink"; else pass; fi
check_contains "$OUT" "--fullscreen" "passes --fullscreen"
check_contains "$OUT" "--no-mic" "passes --no-mic"
if [ "$(tail -n 1 "$OUT")" = "$ROM" ]; then pass; else fail "content path is the last argument"; fi
SAVE1="$(sed -n '/^--save$/{n;p;}' "$OUT")"
KEY1="$(basename "$(dirname "$SAVE1")")"
case "$SAVE1" in "$SD/Saves/DSperate/v2-"*"/Game (USA).sav") pass ;; *) fail "save path is per-game" ;; esac

# --- data separation ---------------------------------------------------------
GAME_DIR="$(find "$SD/.userdata/mlp1/dsperate/games" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
GAME_INI="$GAME_DIR/xdg/dsperate/games/Game (USA).ini"
if [ -f "$GAME_INI" ]; then pass; else fail "per-game config file was written"; fi
check_contains "$GAME_INI" "states = $SD/States/DSperate/$KEY1" "per-game states path"
check_contains "$GAME_INI" "cache = $SD/.userdata/mlp1/dsperate/cache/$KEY1" "per-game cache path"

# A same-named ROM in another folder must not share the per-game directory.
mkdir -p "$SD/Roms/NDS/Other"
cp "$ROM" "$SD/Roms/NDS/Other/Game (USA).nds"
run_wrapper "$SD/Roms/NDS/Other/Game (USA).nds"
GAME_DIRS="$(find "$SD/.userdata/mlp1/dsperate/games" -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')"
if [ "$GAME_DIRS" = "2" ]; then pass; else fail "two same-named ROMs got separate game keys (got $GAME_DIRS)"; fi

SAVE2="$(sed -n '/^--save$/{n;p;}' "$OUT")"
KEY2="$(basename "$(dirname "$SAVE2")")"
[ "$SAVE1" != "$SAVE2" ] && pass || fail "same basenames share a save"
INI2="$(cat "$OUT.xdg")/dsperate/games/Game (USA).ini"
check_contains "$INI2" "states = $SD/States/DSperate/$KEY2" "separate game-code states namespace"
check_contains "$GAME_INI" "firmware_override = $GAME_DIR/firmware.ovr" "firmware sidecar stays in userdata"

# Both slots share primary userdata, so a source slot must enter the game key.
SECONDARY="$TMP/secondary"
mkdir -p "$SECONDARY/Roms/NDS/Some Folder"
cp "$ROM" "$SECONDARY/Roms/NDS/Some Folder/Game (USA).nds"
( TEST_SOURCE="$SECONDARY" run_wrapper "$SECONDARY/Roms/NDS/Some Folder/Game (USA).nds" )
INI3="$(cat "$OUT.xdg")/dsperate/games/Game (USA).ini"
[ "$INI3" != "$GAME_INI" ] && pass || fail "cards share a per-game INI"
case "$(sed -n '/^--save$/{n;p;}' "$OUT")" in "$SECONDARY/Saves/DSperate/"*) pass ;; *) fail "secondary saves binding lost" ;; esac

# A mount rename keeps the same logical slot and relative path.
MOVED="$TMP/remounted"
mv "$SECONDARY" "$MOVED"
( TEST_SOURCE="$MOVED" TEST_ROOTS="$SD/Roms:$MOVED/Roms" run_wrapper "$MOVED/Roms/NDS/Some Folder/Game (USA).nds" )
[ "$(cat "$OUT.xdg")/dsperate/games/Game (USA).ini" = "$INI3" ] && pass || fail "mount prefix changed identity"

# Config and calibration are user-owned; neither a bogus profile nor a roster
# proves calibration. Preserve an explicit per-game zero and unrelated layout.
printf '\n[pad]\nstick_deadzone = 8000\n[video]\nlayout = horizontal\n' >>"$GAME_INI"
mkdir -p "$SD/.userdata/mlp1/input"
printf '{"version":1,"left":{"x_min":-100,"x_max":100,"y_min":-100,"y_max":100}}\n' \
    >"$SD/.userdata/mlp1/input/loong-gamepad-calibration.json"
( SDL_JOYSTICK_DEVICE=/dev/input/event5 run_wrapper "$ROM" )
check_contains "$GAME_INI" "stick_deadzone = 8000" "invalid calibration does not override controls"
check_contains "$GAME_INI" "layout = horizontal" "layout preserved"
sed 's/stick_deadzone = 8000/stick_deadzone = 0/' "$GAME_INI" >"$GAME_INI.edit"
mv "$GAME_INI.edit" "$GAME_INI"
run_wrapper "$ROM"
check_contains "$GAME_INI" "stick_deadzone = 0" "explicit calibrated setting preserved"
check_contains "$SD/.userdata/mlp1/dsperate/dsperate.ini" "stick_deadzone = 12000" "global raw default preserved"

( SDL_VIDEODRIVER=kmsdrm DS_ROTATE=90 DS_DMA_HEAP=cma-uncached run_wrapper "$ROM" )
check_contains "$OUT.video" "wayland" "forces Weston backend"
check_contains "$OUT.video" "unset" "clears rotation"
check_line "$OUT.video" "heap=unset" "names no dmabuf heap the kernel does not have"
( TEST_HEAPS="$TMP/heaps-vendor" run_wrapper "$ROM" )
check_line "$OUT.video" "heap=system-uncached" "names the non-contiguous heap where it exists"

check_line "$OUT.video" "audio_sdl=1" "keeps SDL's audio device, which buffers through PulseAudio"

# The session socket: xylem's by default, the launcher's when it names one.
( TEST_XDG_RUNTIME= run_wrapper "$ROM" )
check_line "$OUT.video" "display=wayland-1" "defaults to xylem's Wayland display"
check_line "$OUT.video" "runtime=/run/xylem/xdg" "defaults to xylem's runtime directory"
( TEST_WAYLAND=wayland-7 run_wrapper "$ROM" )
check_line "$OUT.video" "display=wayland-7" "keeps the launcher's Wayland display"
check_line "$OUT.video" "runtime=$TMP/run" "keeps the launcher's runtime directory"

# --- optional BIOS -----------------------------------------------------------
: >"$SD/BIOS/NDS/nds_bios_arm9.bin"
: >"$SD/BIOS/NDS/nds_bios_arm7.bin"
: >"$SD/BIOS/NDS/nds_firmware.bin"
run_wrapper "$ROM"
check_contains "$OUT" "--bios9" "passes --bios9 when present"
check_contains "$OUT" "--bios7" "passes --bios7 when present"
check_contains "$OUT" "--firmware" "passes --firmware when present"

# --- error cases -------------------------------------------------------------
if run_wrapper >/dev/null 2>&1; then fail "no argument should fail"; else pass; fi
if run_wrapper "$TMP/does-not-exist.nds" >/dev/null 2>&1; then fail "missing ROM should fail"; else pass; fi

# Required config failures must stop BEFORE the emulator starts.
rm "$GAME_INI" "$OUT"
mkdir "$GAME_INI"
if run_wrapper "$ROM" >/dev/null 2>&1; then fail "INI directory should fail"; else pass; fi
[ ! -e "$OUT" ] && pass || fail "launched after config creation failure"
rmdir "$GAME_INI"
run_wrapper "$ROM"
cp "$GAME_INI" "$TMP/previous.ini"
mkdir "$TMP/fail-bin"
printf '#!/bin/sh\nexit 1\n' >"$TMP/fail-bin/mv"
chmod +x "$TMP/fail-bin/mv"
rm "$OUT"
if ( PATH="$TMP/fail-bin:$PATH" run_wrapper "$ROM" >/dev/null 2>&1 ); then fail "rename failure should fail"; else pass; fi
[ ! -e "$OUT" ] && pass || fail "launched after rename failure"
cmp -s "$GAME_INI" "$TMP/previous.ini" && pass || fail "failed config write changed original"

for BAD in "$TMP/card#one" "$TMP/card;two"; do
    rm -f "$OUT"
    if ( TEST_SOURCE="$BAD" TEST_ROOTS="$BAD/Roms" run_wrapper "$ROM" >/dev/null 2>&1 ); then fail "mismatched ROM source should fail"; else pass; fi
    mkdir -p "$BAD/Roms/NDS"
    cp "$ROM" "$BAD/Roms/NDS/Game.nds"
    if ( TEST_SOURCE="$BAD" TEST_ROOTS="$BAD/Roms" run_wrapper "$BAD/Roms/NDS/Game.nds" >/dev/null 2>&1 ); then fail "unrepresentable INI root should fail"; else pass; fi
    [ ! -e "$OUT" ] && pass || fail "launched with truncated config path"
done
if ( TEST_ROOTS="$SD/Roms:$SD/Roms" run_wrapper "$ROM" >/dev/null 2>&1 ); then fail "duplicate source roots should fail"; else pass; fi
if ( TEST_ROOTS="$SD/Roms:" run_wrapper "$ROM" >/dev/null 2>&1 ); then fail "empty source root should fail"; else pass; fi

# ROM names need no INI serialization; punctuation is safe in the filename.
SPECIAL="$SD/Roms/NDS/Space 'quote';hash#.nds"
cp "$ROM" "$SPECIAL"
run_wrapper "$SPECIAL"
[ "$(tail -n 1 "$OUT")" = "$SPECIAL" ] && pass || fail "special filename did not round-trip"

# --- defaults migration ------------------------------------------------------
# The global config is seeded once and never refreshed, so an upgrade must
# rewrite only keys that still hold an earlier shipped default. Customized
# controls and layouts survive; the work is idempotent.
GLOBAL_INI="$SD/.userdata/mlp1/dsperate/dsperate.ini"
STAMP="$SD/.userdata/mlp1/dsperate/.umrk-defaults-version"
SHIPPED_VERSION="$(tr -d '[:space:]' <"$REPO_ROOT/pak/defaults/config.version")"

# A fresh install records the shipped revision.
rm -f "$STAMP"
run_wrapper "$ROM"
[ "$(cat "$STAMP" 2>/dev/null | tr -d '[:space:]')" = "$SHIPPED_VERSION" ] \
    && pass || fail "fresh install records the defaults version"

# Upgrading the revision before the MLP1 profile was fixed.
cat >"$GLOBAL_INI" <<'INI'
[emu]
realtime = off

[pad]
stick_dpad = left
stylus_axis = right
a = y

[video]
layout = vertical
INI
rm -f "$STAMP"
run_wrapper "$ROM"
check_contains "$GLOBAL_INI" "stick_dpad = none" "old stick_dpad migrated"
check_contains "$GLOBAL_INI" "stylus_axis = left" "old stylus_axis migrated"
check_contains "$GLOBAL_INI" "stylus_button = +righttrigger" "missing stylus_button added"
check_contains "$GLOBAL_INI" "stylus_button.alt = +lefttrigger" "missing stylus_button.alt added"
check_contains "$GLOBAL_INI" "pause.alt = guide" "missing pause.alt added"
check_contains "$GLOBAL_INI" "x = x" "missing pad.x bind added"
check_contains "$GLOBAL_INI" "y = y" "missing pad.y bind added"
check_contains "$GLOBAL_INI" "face_fix = off" "missing pad.face_fix added"
check_contains "$GLOBAL_INI" "a = y" "custom pad binding preserved"
check_contains "$GLOBAL_INI" "layout = vertical" "custom layout preserved"
[ "$(cat "$STAMP" | tr -d '[:space:]')" = "$SHIPPED_VERSION" ] \
    && pass || fail "upgrade records the defaults version"

# Repeated launch is a no-op and never duplicates a key.
cp "$GLOBAL_INI" "$TMP/after-migration.ini"
run_wrapper "$ROM"
cmp -s "$GLOBAL_INI" "$TMP/after-migration.ini" && pass || fail "repeated launch rewrote the global config"
[ "$(grep -c '^stylus_button = +righttrigger$' "$GLOBAL_INI")" = "1" ] \
    && pass || fail "stylus_button duplicated"

# A deliberate change away from a shipped default is kept.
cat >"$GLOBAL_INI" <<'INI'
[pad]
stick_dpad = left
stylus_axis = none
x = q
INI
rm -f "$STAMP"
run_wrapper "$ROM"
check_contains "$GLOBAL_INI" "stylus_axis = none" "custom stylus_axis preserved"
check_contains "$GLOBAL_INI" "stick_dpad = none" "old stick_dpad still migrates beside a custom key"
check_contains "$GLOBAL_INI" "x = q" "custom pad.x preserved"
check_contains "$GLOBAL_INI" "y = y" "pad.y added beside a custom pad.x"

# An interrupted migration (keys written, version not recorded) is safe to
# repeat: nothing duplicates and the stamp is then written.
rm -f "$STAMP"
run_wrapper "$ROM"
[ "$(grep -c '^stylus_axis = none$' "$GLOBAL_INI")" = "1" ] \
    && pass || fail "interrupted migration duplicated a key"
[ -f "$STAMP" ] && pass || fail "interrupted migration did not record the version"

# An invalid installed stamp is treated as an unversioned install.
printf 'bogus\n' >"$STAMP"
run_wrapper "$ROM"
[ "$(cat "$STAMP" | tr -d '[:space:]')" = "$SHIPPED_VERSION" ] \
    && pass || fail "invalid installed stamp was not repaired"

# A revision-4 install gains only the revision-5 key, and a player who turned
# the correction back on keeps it.
cat >"$GLOBAL_INI" <<'INI'
[pad]
x = x
y = y
INI
printf '4\n' >"$STAMP"
run_wrapper "$ROM"
check_contains "$GLOBAL_INI" "face_fix = off" "revision 4 gains pad.face_fix"
[ "$(grep -c '^stick_dpad' "$GLOBAL_INI")" = "0" ] \
    && pass || fail "revision 4 re-ran an earlier revision's step"
cat >"$GLOBAL_INI" <<'INI'
[pad]
x = y
y = x
face_fix = auto
INI
printf '4\n' >"$STAMP"
run_wrapper "$ROM"
check_contains "$GLOBAL_INI" "face_fix = auto" "custom pad.face_fix preserved"

# --- TATE --------------------------------------------------------------------
# dsperate_tate is this same script under another core id. The picture turns,
# a game starts stacked, and on the panel the controls turn with the MLP1:
# each DS button takes the global binding a quarter turn round from it. Saves
# and states are plain DSperate's; the per-game file is TATE's own.
cp "$REPO_ROOT/pak/defaults/dsperate.ini" "$GLOBAL_INI"
printf '%s\n' "$SHIPPED_VERSION" >"$STAMP"
tate_run() { ( JAWAKA_GAME_CORE_ID=dsperate_tate; export JAWAKA_GAME_CORE_ID; run_wrapper "$@" ); }
TATE_PAD='^(up|right|down|left|x|a|b|y|axis_leftx|axis_lefty) = '

run_wrapper "$ROM"
PLAIN_SAVE="$(sed -n '/^--save$/{n;p;}' "$OUT")"
PLAIN_XDG="$(cat "$OUT.xdg")"
PLAIN_INI="$PLAIN_XDG/dsperate/games/Game (USA).ini"
cp "$GLOBAL_INI" "$TMP/global-before-tate.ini"

tate_run "$ROM"
TATE_XDG="$(cat "$OUT.xdg")"
TATE_INI="$TATE_XDG/dsperate/games/Game (USA).ini"
[ "$TATE_XDG" = "${PLAIN_XDG%/xdg}/xdg-tate" ] && pass || fail "TATE has its own per-game scope (got $TATE_XDG)"
[ "$(sed -n '/^--save$/{n;p;}' "$OUT")" = "$PLAIN_SAVE" ] && pass || fail "TATE shares the battery save"
check_line "$TATE_INI" "states = $SD/States/DSperate/$KEY1" "TATE shares the states path"
check_line "$TATE_INI" "cache = $SD/.userdata/mlp1/dsperate/cache/$KEY1" "TATE shares the cache"
[ "$(sed -n 2p "$OUT.video")" = 270 ] && pass || fail "TATE turns the picture a quarter"
check_line "$OUT.video" "heap=unset" "TATE leaves the dmabuf heap to DSperate"
[ "$(tail -n 1 "$OUT")" = "$ROM" ] && pass || fail "TATE content path is the last argument"
if grep -q '^--layout$' "$OUT"; then fail "TATE forces the layout on the command line"; else pass; fi
check_line "$TATE_INI" "layout = vertical" "TATE starts stacked"
check_line "$TATE_INI" "layout_cycle = vertical,single,dominant_v" "TATE cycles portrait layouts only"
check_line "$TATE_INI" "screen = top" "TATE keeps its main screen to itself"
if grep -q '^screen = ' "$PLAIN_INI"; then fail "plain DSperate gets a main screen of its own"; else pass; fi
# The shipped global binds x = x and y = y and leaves a, b, the d-pad and the
# stick at DSperate's defaults (a = b, b = a, dpup..., leftx/lefty).
check_line "$TATE_INI" "up = dpleft" "TATE up is the global left"
check_line "$TATE_INI" "right = dpup" "TATE right is the global up"
check_line "$TATE_INI" "down = dpright" "TATE down is the global right"
check_line "$TATE_INI" "left = dpdown" "TATE left is the global down"
check_line "$TATE_INI" "x = y" "TATE X is the global Y"
check_line "$TATE_INI" "a = x" "TATE A is the global X"
check_line "$TATE_INI" "b = b" "TATE B is the global A"
check_line "$TATE_INI" "y = a" "TATE Y is the global B"
check_line "$TATE_INI" "axis_leftx = -lefty" "TATE stick x is the global stick y reversed"
check_line "$TATE_INI" "axis_lefty = leftx" "TATE stick y is the global stick x"
cmp -s "$GLOBAL_INI" "$TMP/global-before-tate.ini" && pass || fail "a TATE launch changed the global config"
if grep -Eq "$TATE_PAD|^layout_cycle" "$PLAIN_INI"; then fail "TATE keys reached plain DSperate's per-game file"; else pass; fi

# Relaunching rewrites the turned keys in place, never twice.
tate_run "$ROM"
[ "$(grep -c '^up = ' "$TATE_INI")" = 1 ] && [ "$(grep -c '^layout = ' "$TATE_INI")" = 1 ] \
    && pass || fail "a TATE relaunch duplicated a key"

# A layout picked with the hotkey is remembered in the same file and kept.
sed 's/^layout = vertical$/layout = single/' "$TATE_INI" >"$TATE_INI.edit"
mv "$TATE_INI.edit" "$TATE_INI"
tate_run "$ROM"
check_line "$TATE_INI" "layout = single" "TATE keeps a hotkey-picked layout"

# The turn follows the player's own global bindings, read as DSperate reads
# them: a comment ends a value and the last line for a key wins.
cat >"$GLOBAL_INI" <<'INI'
[pad]
a = y
up = dpdown   # mine
x = x
axis_lefty = -lefty
x = leftshoulder
INI
tate_run "$ROM"
check_line "$TATE_INI" "b = y" "TATE B follows a custom global A"
check_line "$TATE_INI" "right = dpdown" "TATE right follows a commented global up"
check_line "$TATE_INI" "a = leftshoulder" "TATE A follows the last global X"
check_line "$TATE_INI" "y = a" "TATE Y follows the default global B"
check_line "$TATE_INI" "axis_leftx = lefty" "TATE reverses an already reversed axis"

# A global binding the per-game file cannot hold stops the launch.
printf '[pad]\na = x\\y\n' >"$GLOBAL_INI"
rm -f "$OUT"
if tate_run "$ROM" >/dev/null 2>&1; then fail "TATE launched with a binding it could not copy"; else pass; fi
[ ! -e "$OUT" ] && pass || fail "TATE launched after the control turn failed"
cp "$TMP/global-before-tate.ini" "$GLOBAL_INI"

# On a TV the screen turns instead of the MLP1, so the controls stay as
# configured. The picture still turns and the layout stays TATE's.
( LEAF_DISPLAY_OUTPUT=hdmi; export LEAF_DISPLAY_OUTPUT; tate_run "$ROM" )
if grep -Eq "$TATE_PAD" "$TATE_INI"; then fail "TATE on a TV kept turned controls"; else pass; fi
[ "$(sed -n 2p "$OUT.video")" = 270 ] && pass || fail "TATE on a TV turns the picture"
check_line "$TATE_INI" "layout = single" "TATE on a TV keeps the layout"
check_line "$TATE_INI" "states = $SD/States/DSperate/$KEY1" "TATE on a TV keeps the bound paths"
( LEAF_DISPLAY_OUTPUT=panel; export LEAF_DISPLAY_OUTPUT; tate_run "$ROM" )
check_line "$TATE_INI" "up = dpleft" "TATE back on the panel turns the controls again"

# Plain DSperate is untouched by any of it.
run_wrapper "$ROM"
[ "$(cat "$OUT.xdg")" = "$PLAIN_XDG" ] && pass || fail "plain DSperate kept its scope"
[ "$(sed -n 2p "$OUT.video")" = unset ] && pass || fail "plain DSperate does not turn the picture"
( JAWAKA_GAME_CORE_ID=dsperate; export JAWAKA_GAME_CORE_ID; run_wrapper "$ROM" )
[ "$(sed -n 2p "$OUT.video")" = unset ] && pass || fail "core id dsperate is plain DSperate"

# --- one window or two -------------------------------------------------------
# xylem writes how many screens the running display started with, on the
# RG DS Plus only. With 2 a game gets a window per panel, whatever the config
# says; otherwise, and for TATE, one, under an app id of its own so the
# compositor puts it on the top panel. The player's config is never written.
W_USERDATA="$SD/.userdata/rgdsplus-windows"
W_INI="$W_USERDATA/dsperate/dsperate.ini"
W_SCREENS="$TMP/display-screens"
win_run() {
    rm -f "$OUT" "$OUT.video"
    ( TEST_PLATFORM=rgdsplus TEST_USERDATA="$W_USERDATA" TEST_SCREENS="$W_SCREENS"; run_wrapper "$@" )
}
win_game_ini() { printf '%s' "$(cat "$OUT.xdg")/dsperate/games/Game (USA).ini"; }
check_two() {
    check_line "$OUT" "--dual-window" "$1: two windows"
    [ "$(sed -n '/^--screen$/{n;p;}' "$OUT")" = top ] && pass || fail "$1: starts with the touch screen on the lower panel"
    check_line "$OUT.video" "app_id=dsperate" "$1: the app id the compositor places by panel"
    check_line "$OUT.video" "dual_screens=upper=1,lower=0" "$1: upper screen on the top panel"
}
check_one() {
    if grep -q -e '^--dual-window$' -e '^--screen$' "$OUT"; then fail "$1: one window"; else pass; fi
    check_line "$OUT.video" "app_id=dsperate-one-window" "$1: an app id the compositor does not place"
    check_line "$OUT.video" "dual_screens=unset" "$1: no panel map"
    check_line "$(win_game_ini)" "dual_window = false" "$1: the game's file says one window"
}

# A config from before this, edited by the player, is enough for two windows.
mkdir -p "$W_USERDATA/dsperate"
sed 's/^stick_deadzone = 12000$/stick_deadzone = 777/' "$REPO_ROOT/pak/defaults/dsperate.ini" >"$W_INI"
printf '%s\n' "$SHIPPED_VERSION" >"$W_USERDATA/dsperate/.umrk-defaults-version"
check_line "$W_INI" "dual_window = false" "the seeded config says one window"
cp "$W_INI" "$TMP/windows-before.ini"
printf '2\n' >"$W_SCREENS"
win_run "$ROM"
check_two "two screens"
[ "$(tail -n 1 "$OUT")" = "$ROM" ] && pass || fail "two screens: content path is the last argument"
[ "$(sed -n 2p "$OUT.video")" = unset ] && pass || fail "two screens: the picture is not turned"
check_line "$OUT.video" "heap=unset" "two screens: the dmabuf heap is DSperate's choice"
W_TWO_SAVE="$(sed -n '/^--save$/{n;p;}' "$OUT")"
cmp -s "$W_INI" "$TMP/windows-before.ini" && pass || fail "two screens changed the player's config"

# TATE is one portrait picture, on both screens too.
( JAWAKA_GAME_CORE_ID=dsperate_tate; export JAWAKA_GAME_CORE_ID; win_run "$ROM" )
check_one "TATE with two screens"
[ "$(sed -n 2p "$OUT.video")" = 270 ] && pass || fail "TATE with two screens turns the picture"

# The setting off, no file, and a file that says nothing known.
for screens in 1 "" junk 22; do
    printf '%s\n' "$screens" >"$W_SCREENS"
    win_run "$ROM"
    check_one "screens '$screens'"
done
[ "$(sed -n '/^--save$/{n;p;}' "$OUT")" = "$W_TWO_SAVE" ] && pass || fail "one and two windows share the battery save"
rm -f "$W_SCREENS"
win_run "$ROM" 2>"$TMP/windows.err"
check_one "no screens file"
[ ! -s "$TMP/windows.err" ] && pass || fail "no screens file: $(cat "$TMP/windows.err")"
cmp -s "$W_INI" "$TMP/windows-before.ini" && pass || fail "one screen changed the player's config"

# A game's own file keeps what the player has in it, and a config that asks for
# two windows doesn't stop a launch on one screen: DSperate would refuse it.
sed 's/^dual_window = false$/dual_window = true/' "$W_INI" >"$W_INI.edit"
mv "$W_INI.edit" "$W_INI"
cp "$W_INI" "$TMP/windows-true.ini"
W_GAME_INI="$(win_game_ini)"
printf '[video]\ncolour = ds\ndual_window = true\n' >"$W_GAME_INI"
win_run "$ROM"
check_one "one screen, config says two"
check_line "$W_GAME_INI" "colour = ds" "the game's own settings stay"
[ "$(grep -c '^dual_window' "$W_GAME_INI")" = 1 ] && pass || fail "the number of windows is in the game's file twice"
cmp -s "$W_INI" "$TMP/windows-true.ini" && pass || fail "one screen changed a config that says two"
printf '2\n' >"$W_SCREENS"
win_run "$ROM"
check_two "two screens again"

# DSperate reads the last line that sets a key, so a second one further down
# must not bring the second window back.
printf '1\n' >"$W_SCREENS"
printf '[video]\ndual_window = false\n\n[audio]\nvolume = 50\n\n[video]\ndual_window = true\n' >"$W_GAME_INI"
win_run "$ROM"
if grep -q 'dual_window = true' "$W_GAME_INI"; then fail "a second dual_window line in the game's file wins"; else pass; fi
check_line "$W_GAME_INI" "volume = 50" "a second [video] section: other settings stay"

# A file saved on Windows ends its lines in CR LF. Its sections and keys are
# the same ones, and it settles after one launch.
printf '[video]\r\ncolour = ds\r\ndual_window = true\r\n' >"$W_GAME_INI"
win_run "$ROM"
if grep -q 'dual_window = true' "$W_GAME_INI"; then fail "CR LF: the game's file still says two windows"; else pass; fi
[ "$(grep -c '^\[video\]' "$W_GAME_INI")" = 1 ] && pass || fail "CR LF: a second [video] section was added"
[ "$(grep -c "^colour = ds$(printf '\r')\$" "$W_GAME_INI")" = 1 ] && pass || fail "CR LF: the player's line changed"
cp "$W_GAME_INI" "$TMP/windows-crlf.ini"
win_run "$ROM"
cmp -s "$W_GAME_INI" "$TMP/windows-crlf.ini" && pass || fail "CR LF: the game's file changes at every launch"

# A Screen Swap with two windows is over when the game ends. DSperate keeps it
# in the game's own file when that has the key and in the shared one otherwise,
# where it would reach every one-window game and each new TATE file.
game_screen() { sed -n 's/^screen = //p' "$W_GAME_INI"; }
swap_in_game() { sed 's/^screen = .*/screen = bottom/' "$W_GAME_INI" >"$W_GAME_INI.edit" && mv "$W_GAME_INI.edit" "$W_GAME_INI"; }
printf '[video]\ncolour = ds\n' >"$W_GAME_INI"
printf '2\n' >"$W_SCREENS"
win_run "$ROM"
[ "$(game_screen)" = top ] && pass || fail "two screens: a swap would go to the shared config"
swap_in_game
win_run "$ROM"
[ "$(game_screen)" = top ] && pass || fail "two screens again: the last swap is still there"
swap_in_game
printf '1\n' >"$W_SCREENS"
win_run "$ROM"
[ -z "$(game_screen)" ] && pass || fail "one screen after a swap with two: starts with '$(game_screen)'"
if grep -q before_two_windows "$W_GAME_INI"; then fail "the wrapper's note stays in the game's file"; else pass; fi
# The screen a player picked for one window comes back after two.
printf '[video]\nscreen = bottom\n' >"$W_GAME_INI"
printf '2\n' >"$W_SCREENS"
win_run "$ROM"
win_run "$ROM"
printf '1\n' >"$W_SCREENS"
win_run "$ROM"
[ "$(game_screen)" = bottom ] && pass || fail "the player's own screen is lost after two windows: '$(game_screen)'"
cmp -s "$W_INI" "$TMP/windows-true.ini" && pass || fail "a swap with two windows reached the shared config"
printf '[video]\ncolour = ds\n' >"$W_GAME_INI"
printf '2\n' >"$W_SCREENS"

# A message before the game starts is a window of its own, on the top panel.
rm -f "$TMP/windows-notice" "$TMP/windows-notice.video"
: >"$SD/Roms/NDS/Packed.7z"
( DS_NOTICE_OUT="$TMP/windows-notice"; export DS_NOTICE_OUT; win_run "$SD/Roms/NDS/Packed.7z" )
check_line "$TMP/windows-notice.video" "app_id=unset" "a message keeps its own app id"
rm -f "$TMP/windows-notice" "$TMP/windows-notice.video"
( DS_NOTICE_OUT="$TMP/windows-notice"; SDL_VIDEO_WAYLAND_WMCLASS=dsperate; DS_DUAL_SCREENS=upper=0,lower=1
  export DS_NOTICE_OUT SDL_VIDEO_WAYLAND_WMCLASS DS_DUAL_SCREENS; win_run "$SD/Roms/NDS/Packed.7z" )
check_line "$TMP/windows-notice.video" "app_id=unset" "a message doesn't take an inherited app id"
( SDL_VIDEO_WAYLAND_WMCLASS=dsperate; DS_DUAL_SCREENS=upper=0,lower=1
  export SDL_VIDEO_WAYLAND_WMCLASS DS_DUAL_SCREENS; win_run "$ROM" )
check_two "inherited window settings"
rm -f "$SD/Roms/NDS/Packed.7z"

# An MLP1 has no such file: one window, as before.
rm -f "$OUT" "$OUT.video"
run_wrapper "$ROM"
check_one "MLP1"
check_line "$GLOBAL_INI" "dual_window = false" "MLP1: the config is as seeded"

# --- archive policy and visible errors ---------------------------------------
# A launch that cannot proceed shows the notice instead of exiting silently.
ZIP="$SD/Roms/NDS/Some Folder/Game (USA).zip"
: >"$ZIP"
NOTICE="$TMP/notice.txt"
rm -f "$OUT" "$OUT.inspect"

# A loose .nds never needs an archive inspection.
DS_NOTICE_OUT="$NOTICE" run_wrapper "$ROM" >/dev/null 2>&1
[ ! -e "$OUT.inspect" ] && pass || fail "a loose .nds should not run --inspect-cart"

# A .7z is refused on screen and returns to Leaf without launching.
SEVEN="$SD/Roms/NDS/Some Folder/Game (USA).7z"
: >"$SEVEN"
rm -f "$OUT" "$OUT.inspect" "$NOTICE"
DS_NOTICE_OUT="$NOTICE" run_wrapper "$SEVEN" >/dev/null 2>&1
rc=$?
[ "$rc" -eq 0 ] && pass || fail ".7z should return to Leaf cleanly (rc=$rc)"
[ ! -e "$OUT" ] && pass || fail ".7z should not launch the emulator"
check_contains "$NOTICE" "not supported" ".7z notice title"
check_contains "$NOTICE" ".7z" ".7z notice names the format"

# The message finds xylem's session by itself, with and without Leaf's font.
TEST_XDG_RUNTIME= DS_NOTICE_OUT="$NOTICE" run_wrapper "$SEVEN" >/dev/null 2>&1
check_line "$NOTICE.video" "display=wayland-1" "notice defaults to xylem's Wayland display"
check_line "$NOTICE.video" "runtime=/run/xylem/xdg" "notice defaults to xylem's runtime directory"
: >"$TMP/font.ttf"
rm -f "$NOTICE.video"
TEST_XDG_RUNTIME= CAT_FONT_PATH="$TMP/font.ttf" DS_NOTICE_OUT="$NOTICE" run_wrapper "$SEVEN" >/dev/null 2>&1
check_contains "$NOTICE" "--font" "notice uses Leaf's font when there is one"
check_line "$NOTICE.video" "display=wayland-1" "notice with a font defaults to xylem's Wayland display"
check_line "$NOTICE.video" "runtime=/run/xylem/xdg" "notice with a font defaults to xylem's runtime directory"
unset TEST_XDG_RUNTIME CAT_FONT_PATH

# Every case sets all three explicitly: an assignment before a function call
# persists in this shell, so a failure mode would otherwise leak forward. They
# must be exported for the wrapper's child to see a standalone assignment.
export DS_FAKE_INSPECT DS_FAKE_INSPECT_RC DS_FAKE_INSPECT_ERR
DS_FAKE_INSPECT="" DS_FAKE_INSPECT_RC=0 DS_FAKE_INSPECT_ERR=""

# An archive the emulator cannot read is refused with its reason.
rm -f "$OUT" "$OUT.inspect" "$NOTICE"
DS_FAKE_INSPECT_RC=1
DS_FAKE_INSPECT_ERR="dsperate: not a zip archive (no end-of-central-directory record)"
DS_NOTICE_OUT="$NOTICE" run_wrapper "$ZIP" >/dev/null 2>&1
[ ! -e "$OUT" ] && pass || fail "unreadable zip should not launch"
check_contains "$NOTICE" "no end-of-central-directory" "unreadable zip reason shown"

# More than one eligible .nds is a refusal, not a database guess.
rm -f "$OUT" "$OUT.inspect" "$NOTICE"
DS_FAKE_INSPECT_ERR="dsperate: the archive holds more than one .nds file"
DS_NOTICE_OUT="$NOTICE" run_wrapper "$ZIP" >/dev/null 2>&1
[ ! -e "$OUT" ] && pass || fail "multi-nds zip should not launch"
check_contains "$NOTICE" "more than one" "multi-nds reason shown"

# A deflated archive within budget launches with the pak cache policy pinned.
rm -f "$OUT" "$OUT.inspect" "$NOTICE"
DS_FAKE_INSPECT_RC=0 DS_FAKE_INSPECT_ERR=""
DS_FAKE_INSPECT="$(printf 'kind=zip\nextract=yes\nbytes=1048576\nentry=Game.nds')"
DS_NOTICE_OUT="$NOTICE" run_wrapper "$ZIP" >/dev/null 2>&1
check_contains "$OUT" "--cache-root-only" "zip launch pins the cache root"
check_contains "$OUT" "--single-rom" "zip launch requires one ROM"
check_contains "$OUT.inspect" "--inspect-cart" "zip launch inspects first"
[ "$(tail -n 1 "$OUT")" = "$ZIP" ] && pass || fail "zip content path last"

# A stored archive needs no unpacking, so nothing is refused or evicted.
rm -f "$NOTICE"
DS_FAKE_INSPECT="$(printf 'kind=zip\nextract=no\nbytes=1048576\nentry=Game.nds')"
DS_NOTICE_OUT="$NOTICE" run_wrapper "$ZIP" >/dev/null 2>&1
[ ! -e "$NOTICE" ] && pass || fail "stored archive should not show a notice"

# A ROM over the per-ROM limit is refused before anything is written.
rm -f "$OUT" "$NOTICE"
DS_FAKE_INSPECT="$(printf 'kind=zip\nextract=yes\nbytes=600000000')"
DS_NOTICE_OUT="$NOTICE" run_wrapper "$ZIP" >/dev/null 2>&1
[ ! -e "$OUT" ] && pass || fail "oversized ROM should not launch"
check_contains "$NOTICE" "too large" "per-ROM limit notice"

# The total budget evicts the least recently used other game first.
CACHEROOT="$SD/.userdata/mlp1/dsperate/cache"
mkdir -p "$CACHEROOT/v2-oldest" "$CACHEROOT/v2-newer"
dd if=/dev/zero of="$CACHEROOT/v2-oldest/blob" bs=1024 count=1024 2>/dev/null
dd if=/dev/zero of="$CACHEROOT/v2-newer/blob" bs=1024 count=1024 2>/dev/null
touch -t 202001010000 "$CACHEROOT/v2-oldest"
touch -t 203001010000 "$CACHEROOT/v2-newer"
rm -f "$OUT" "$NOTICE"
DS_FAKE_INSPECT="$(printf 'kind=zip\nextract=yes\nbytes=524288')"
DS_TOTAL_CACHE_MB=2 DS_CACHE_MARGIN_MB=0 run_wrapper "$ZIP" >/dev/null 2>&1
[ ! -d "$CACHEROOT/v2-oldest" ] && pass || fail "oldest cache not evicted first"
[ -d "$CACHEROOT/v2-newer" ] && pass || fail "newer cache evicted anyway"

# When nothing can be freed the launch is refused with a message.
rm -rf "$CACHEROOT"/v2-*
rm -f "$OUT" "$NOTICE"
DS_FAKE_INSPECT="$(printf 'kind=zip\nextract=yes\nbytes=524288')"
DS_TOTAL_CACHE_MB=0 DS_CACHE_MARGIN_MB=0 DS_NOTICE_OUT="$NOTICE" run_wrapper "$ZIP" >/dev/null 2>&1
check_contains "$NOTICE" "Not enough space" "budget refusal notice"

# --- standalone-ra-account-v1 handoff ------------------------------------------
# The snapshot reaches the emulator exactly as Jawaka exported it, and nothing
# else: no helper the wrapper runs (awk, sed, sha256sum, du, ...), not the
# --inspect-cart preflight, not argv, not the log. Every helper the wrapper can
# run is shadowed by a recorder that notes any account variable or the secret
# in its environment, then runs the real tool. Synthetic credentials only.
RA_SECRET='synthetic pass phrase 7'
RA_STALE_SECRET='synthetic retroarch secret 9'
SHADOW="$TMP/shadow"
HELPER_LOG="$TMP/helpers.log"
mkdir -p "$SHADOW"
: >"$HELPER_LOG"
for tool in awk sed tr sha256sum du df ls mkdir cp mv cat rm basename dirname touch head tail wc sort; do
    real="$(command -v "$tool" 2>/dev/null)" || continue
    case "$real" in /*) ;; *) continue ;; esac
    cat >"$SHADOW/$tool" <<SHIM
#!/bin/sh
if env | grep -Eq '^(UMRK_RA_ACCOUNT_|JAWAKA_CHEEVOS_)' || env | grep -Fq -e '$RA_SECRET' -e '$RA_STALE_SECRET'; then
    printf '%s saw the account environment\n' '$tool' >>'$HELPER_LOG'
fi
exec '$real' "\$@"
SHIM
    chmod 755 "$SHADOW/$tool"
done

ra_launch() {
    # ra_launch ROM [VAR=VALUE ...]: launch with the given account variables,
    # every helper shadowed, stdout/stderr captured.
    _rom="$1"
    shift
    rm -f "$OUT" "$OUT.env" "$OUT.inspect" "$OUT.inspect.env"
    ( for assignment in "$@"; do export "$assignment"; done
      PATH="$SHADOW:$PATH" run_wrapper "$_rom" >"$TMP/ra-stdout.txt" 2>&1 )
}

MANAGED="$SD/.userdata/mlp1/dsperate/retroachievements"
LOGFILE="$SD/.userdata/mlp1/logs/dsperate.log"
DS_FAKE_INSPECT_RC=0 DS_FAKE_INSPECT_ERR=""
DS_FAKE_INSPECT="$(printf 'kind=zip\nextract=no\nbytes=1024\nentry=Game.nds')"
: >"$HELPER_LOG"
ra_launch "$ZIP" \
    UMRK_RA_ACCOUNT_VERSION=1 UMRK_RA_ACCOUNT_STATE=configured \
    UMRK_RA_ACCOUNT_USERNAME=player-one "UMRK_RA_ACCOUNT_PASSWORD=$RA_SECRET" \
    UMRK_RA_ACCOUNT_REVISION=7 \
    JAWAKA_CHEEVOS_USERNAME=player-one "JAWAKA_CHEEVOS_PASSWORD=$RA_STALE_SECRET"
[ -e "$OUT" ] && pass || fail "account launch reached the emulator"
[ -s "$SHADOW/awk" ] && [ -s "$SHADOW/sha256sum" ] && pass || fail "helpers are shadowed"
if [ -s "$HELPER_LOG" ]; then fail "a helper saw the account environment: $(sort -u "$HELPER_LOG" | tr '\n' ' ')"; else pass; fi
[ -e "$OUT.inspect" ] && pass || fail "the zip preflight ran"
if [ -s "$OUT.inspect.env" ]; then fail "--inspect-cart saw the account environment"; else pass; fi
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_VERSION=[1]" "emulator gets VERSION"
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_STATE=[configured]" "emulator gets STATE"
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_USERNAME=[player-one]" "emulator gets USERNAME"
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_PASSWORD=[$RA_SECRET]" "emulator gets PASSWORD byte for byte"
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_REVISION=[7]" "emulator gets REVISION"
# A leaked RetroArch pair: its presence reaches the emulator, which then
# refuses the handoff, but its value never does.
check_contains "$OUT.env" "JAWAKA_CHEEVOS_USERNAME=[]" "leaked RetroArch username: presence only"
check_contains "$OUT.env" "JAWAKA_CHEEVOS_PASSWORD=[]" "leaked RetroArch password: presence only"
if grep -Fq "$RA_STALE_SECRET" "$OUT.env"; then fail "the RetroArch password reached the emulator"; else pass; fi
# The managed directory: one non-secret argument, created, shared by all games.
if [ "$(sed -n '/^--managed-account-dir$/{n;p;}' "$OUT")" = "$MANAGED" ]; then pass; else fail "--managed-account-dir names the shared userdata directory"; fi
[ "$(grep -c '^--managed-account-dir$' "$OUT")" = 1 ] && pass || fail "--managed-account-dir passed once"
[ -d "$MANAGED" ] && pass || fail "managed account directory created"
case "$MANAGED" in "$SD/.userdata/mlp1/dsperate/games/"*|"$SD/Roms/"*) fail "managed directory is per-game or beside ROMs" ;; *) pass ;; esac
[ "$(tail -n 1 "$OUT")" = "$ZIP" ] && pass || fail "content path still last with the account"
for leak in "$RA_SECRET" "$RA_STALE_SECRET"; do
    if grep -Fq "$leak" "$OUT"; then fail "a secret is in argv"; else pass; fi
    if grep -Fq "$leak" "$LOGFILE"; then fail "a secret is in the log"; else pass; fi
    if grep -Fq "$leak" "$TMP/ra-stdout.txt"; then fail "a secret is on stdout/stderr"; else pass; fi
done
if grep -Fq "$RA_SECRET" "$OUT.inspect"; then fail "a secret is in the preflight argv"; else pass; fi

# The same account on a loose .nds (no preflight), and a second game: the same
# managed directory, not a per-game one.
ra_launch "$ROM" UMRK_RA_ACCOUNT_VERSION=1 UMRK_RA_ACCOUNT_STATE=signed-out UMRK_RA_ACCOUNT_REVISION=8
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_STATE=[signed-out]" "signed-out snapshot reaches the emulator"
if grep -q '^JAWAKA_CHEEVOS_' "$OUT.env"; then fail "no RetroArch pair invented"; else pass; fi
if grep -q '^UMRK_RA_ACCOUNT_PASSWORD=' "$OUT.env"; then fail "an absent variable is fabricated"; else pass; fi
[ "$(sed -n '/^--managed-account-dir$/{n;p;}' "$OUT")" = "$MANAGED" ] && pass || fail "second game shares the managed directory"

# Set-but-empty stays set-but-empty: the classifier tells it from absent.
ra_launch "$ROM" UMRK_RA_ACCOUNT_VERSION=1 UMRK_RA_ACCOUNT_STATE=configured \
    UMRK_RA_ACCOUNT_USERNAME= "UMRK_RA_ACCOUNT_PASSWORD=$RA_SECRET" UMRK_RA_ACCOUNT_REVISION=1
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_USERNAME=[]" "an empty variable stays set"

# No handoff at all: nothing account-related reaches the emulator.
ra_launch "$ROM"
[ -e "$OUT.env" ] && [ ! -s "$OUT.env" ] && pass || fail "no handoff: the emulator sees no account variable"
if [ -s "$HELPER_LOG" ]; then fail "a helper saw the account environment (later launches)"; else pass; fi

# env.sh is durable launcher state, never a credential source: an account
# variable it sets is dropped, and a real per-launch snapshot still wins.
ENVSH="$TMP/env-with-account.sh"
cat >"$ENVSH" <<ENVEOF
export UMRK_RA_ACCOUNT_PASSWORD='from env.sh'
export JAWAKA_CHEEVOS_PASSWORD='from env.sh'
export UMRK_RA_ACCOUNT_STATE=configured
ENVEOF
ra_launch "$ROM" "UMRK_ENV_FILE=$ENVSH"
if grep -q 'from env.sh' "$OUT.env"; then fail "env.sh credentials reached the emulator"; else pass; fi
if grep -q '^UMRK_RA_ACCOUNT_STATE=' "$OUT.env"; then fail "env.sh account state reached the emulator"; else pass; fi
ra_launch "$ROM" "UMRK_ENV_FILE=$ENVSH" UMRK_RA_ACCOUNT_VERSION=1 UMRK_RA_ACCOUNT_STATE=never-configured
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_STATE=[never-configured]" "the per-launch snapshot wins over env.sh"
if grep -q 'from env.sh' "$OUT.env"; then fail "env.sh leaked beside a real snapshot"; else pass; fi

# TATE runs more helpers (the control turn), and none of them sees the account
# either. A snapshot it is given still reaches the emulator unchanged.
: >"$HELPER_LOG"
ra_launch "$ROM" JAWAKA_GAME_CORE_ID=dsperate_tate \
    UMRK_RA_ACCOUNT_VERSION=1 UMRK_RA_ACCOUNT_STATE=configured \
    UMRK_RA_ACCOUNT_USERNAME=player-one "UMRK_RA_ACCOUNT_PASSWORD=$RA_SECRET" \
    UMRK_RA_ACCOUNT_REVISION=7
[ -e "$OUT" ] && pass || fail "TATE account launch reached the emulator"
if [ -s "$HELPER_LOG" ]; then fail "a TATE helper saw the account environment: $(sort -u "$HELPER_LOG" | tr '\n' ' ')"; else pass; fi
check_contains "$OUT.env" "UMRK_RA_ACCOUNT_PASSWORD=[$RA_SECRET]" "TATE passes the snapshot through"

# --- Leaf built-in layout (launch.sh at the root) ----------------------------
# Leaf 1.0 ships the same wrapper at the package root as launch.sh beside bin/
# and defaults/ (no scripts/ folder, no pak.json). Settings, saves and the
# RetroAchievements account directory must match the store pak's paths so a
# store-package user's data carries over unchanged, on mlp1, on rgdsplus, and
# for a ROM on a second card.
LEAF="$TMP/leaf-dsperate"
mkdir -p "$LEAF/bin" "$LEAF/defaults"
cp "$WRAPPER" "$LEAF/launch.sh"
cp "$REPO_ROOT/pak/ra-account-v1" "$LEAF/ra-account-v1"
cp "$REPO_ROOT/pak/defaults/dsperate.ini" "$LEAF/defaults/dsperate.ini"
cp "$REPO_ROOT/pak/defaults/config.version" "$LEAF/defaults/config.version"
cp "$PAK/bin/dsperate" "$LEAF/bin/dsperate"
cp "$PAK/bin/dsperate-notice" "$LEAF/bin/dsperate-notice"
chmod 755 "$LEAF/launch.sh" "$LEAF/bin/dsperate" "$LEAF/bin/dsperate-notice"
LEAF_ROOT="$(CDPATH= cd -- "$LEAF" && pwd)"
PAK_ROOT="$(CDPATH= cd -- "$PAK" && pwd)"

run_leaf() { ( TEST_SCRIPT="$LEAF/launch.sh" run_wrapper "$@" ); }
arg_value() { sed -n "/^$2\$/{n;p;}" "$1"; }

# MLP1: same ROM and same environment as the pak run.
rm -f "$OUT" "$OUT.bin" "$OUT.xdg" "$OUT.video"
run_wrapper "$ROM"
[ "$(cat "$OUT.bin")" = "$PAK_ROOT/bin/dsperate" ] && pass || fail "pak starts its own bin/dsperate"
PAK_CFG="$(arg_value "$OUT" --config)"
PAK_SAVE="$(arg_value "$OUT" --save)"
PAK_MANAGED="$(arg_value "$OUT" --managed-account-dir)"
PAK_XDG="$(cat "$OUT.xdg")"

sed 's/^stick_deadzone = 12000$/stick_deadzone = 4321/' "$GLOBAL_INI" >"$GLOBAL_INI.edit"
mv "$GLOBAL_INI.edit" "$GLOBAL_INI"
cp "$GLOBAL_INI" "$TMP/mlp1-user-edit.ini"

rm -f "$OUT" "$OUT.bin" "$OUT.xdg" "$OUT.video"
run_leaf "$ROM"
[ "$(cat "$OUT.bin")" = "$LEAF_ROOT/bin/dsperate" ] && pass || fail "Leaf layout starts its own bin/dsperate"
[ "$(arg_value "$OUT" --config)" = "$PAK_CFG" ] && pass || fail "Leaf --config matches pak"
[ "$(arg_value "$OUT" --save)" = "$PAK_SAVE" ] && pass || fail "Leaf --save matches pak"
[ "$(arg_value "$OUT" --managed-account-dir)" = "$PAK_MANAGED" ] && pass || fail "Leaf --managed-account-dir matches pak"
[ "$(cat "$OUT.xdg")" = "$PAK_XDG" ] && pass || fail "Leaf XDG_CONFIG_HOME matches pak"
cmp -s "$GLOBAL_INI" "$TMP/mlp1-user-edit.ini" && pass || fail "Leaf left existing dsperate.ini untouched"
check_contains "$GLOBAL_INI" "stick_deadzone = 4321" "Leaf preserved user edit in dsperate.ini"

rm -f "$OUT" "$OUT.bin" "$OUT.video"
( JAWAKA_GAME_CORE_ID=dsperate_tate; export JAWAKA_GAME_CORE_ID; run_leaf "$ROM" )
[ "$(cat "$OUT.bin")" = "$LEAF_ROOT/bin/dsperate" ] && pass || fail "Leaf TATE starts its own bin/dsperate"
[ "$(sed -n 2p "$OUT.video")" = 270 ] && pass || fail "Leaf TATE sets DS_ROTATE=270"

# rgdsplus: USERDATA_PATH under .userdata/rgdsplus, primary card and a second
# card in ROMS_PATHS="<primary>/Roms:<second>/Roms" (xylem's /roms card).
RG_USERDATA="$SD/.userdata/rgdsplus"
RG_CARD2="$TMP/rgdsplus-card2"
mkdir -p "$RG_CARD2/Roms/NDS/Some Folder" "$RG_CARD2/Saves" "$RG_CARD2/States"
RG_ROM2="$RG_CARD2/Roms/NDS/Some Folder/Game (USA).nds"
: >"$RG_ROM2"
RG_ROOTS="$SD/Roms:$RG_CARD2/Roms"

rm -f "$OUT" "$OUT.bin" "$OUT.xdg" "$OUT.video"
( TEST_PLATFORM=rgdsplus TEST_USERDATA="$RG_USERDATA" TEST_ROOTS="$RG_ROOTS" run_wrapper "$ROM" )
RG1_PAK_CFG="$(arg_value "$OUT" --config)"
RG1_PAK_SAVE="$(arg_value "$OUT" --save)"
RG1_PAK_MANAGED="$(arg_value "$OUT" --managed-account-dir)"
RG1_PAK_XDG="$(cat "$OUT.xdg")"

RG_GLOBAL_INI="$RG_USERDATA/dsperate/dsperate.ini"
sed 's/^stick_deadzone = 12000$/stick_deadzone = 5678/' "$RG_GLOBAL_INI" >"$RG_GLOBAL_INI.edit"
mv "$RG_GLOBAL_INI.edit" "$RG_GLOBAL_INI"
cp "$RG_GLOBAL_INI" "$TMP/rg-user-edit.ini"

rm -f "$OUT" "$OUT.bin" "$OUT.xdg" "$OUT.video"
( TEST_PLATFORM=rgdsplus TEST_USERDATA="$RG_USERDATA" TEST_ROOTS="$RG_ROOTS" run_leaf "$ROM" )
[ "$(cat "$OUT.bin")" = "$LEAF_ROOT/bin/dsperate" ] && pass || fail "rgdsplus Leaf starts its own bin/dsperate"
[ "$(arg_value "$OUT" --config)" = "$RG1_PAK_CFG" ] && pass || fail "rgdsplus Leaf --config matches pak"
[ "$(arg_value "$OUT" --config)" = "$RG_GLOBAL_INI" ] && pass || fail "rgdsplus --config is under .userdata/rgdsplus"
[ "$(arg_value "$OUT" --save)" = "$RG1_PAK_SAVE" ] && pass || fail "rgdsplus Leaf --save matches pak"
[ "$(arg_value "$OUT" --managed-account-dir)" = "$RG1_PAK_MANAGED" ] && pass || fail "rgdsplus Leaf --managed-account-dir matches pak"
[ "$(arg_value "$OUT" --managed-account-dir)" = "$RG_USERDATA/dsperate/retroachievements" ] \
    && pass || fail "rgdsplus --managed-account-dir is under .userdata/rgdsplus"
[ "$(cat "$OUT.xdg")" = "$RG1_PAK_XDG" ] && pass || fail "rgdsplus Leaf XDG_CONFIG_HOME matches pak"
case "$(cat "$OUT.xdg")" in "$RG_USERDATA/dsperate/games/"*) pass ;; *) fail "rgdsplus XDG_CONFIG_HOME is under .userdata/rgdsplus" ;; esac
cmp -s "$RG_GLOBAL_INI" "$TMP/rg-user-edit.ini" && pass || fail "rgdsplus Leaf left existing dsperate.ini untouched"
check_contains "$RG_GLOBAL_INI" "stick_deadzone = 5678" "rgdsplus Leaf preserved user edit in dsperate.ini"

rm -f "$OUT" "$OUT.bin" "$OUT.video"
( TEST_PLATFORM=rgdsplus TEST_USERDATA="$RG_USERDATA" TEST_ROOTS="$RG_ROOTS" \
  JAWAKA_GAME_CORE_ID=dsperate_tate; export JAWAKA_GAME_CORE_ID; run_leaf "$ROM" )
[ "$(cat "$OUT.bin")" = "$LEAF_ROOT/bin/dsperate" ] && pass || fail "rgdsplus Leaf TATE starts its own bin/dsperate"
[ "$(sed -n 2p "$OUT.video")" = 270 ] && pass || fail "rgdsplus Leaf TATE sets DS_ROTATE=270"

# Same on rgdsplus for a ROM on the second card: save must go to that card.
rm -f "$OUT" "$OUT.bin" "$OUT.xdg" "$OUT.video"
( TEST_PLATFORM=rgdsplus TEST_USERDATA="$RG_USERDATA" TEST_SOURCE="$RG_CARD2" TEST_ROOTS="$RG_ROOTS" \
  run_wrapper "$RG_ROM2" )
RG2_PAK_CFG="$(arg_value "$OUT" --config)"
RG2_PAK_SAVE="$(arg_value "$OUT" --save)"
RG2_PAK_MANAGED="$(arg_value "$OUT" --managed-account-dir)"
RG2_PAK_XDG="$(cat "$OUT.xdg")"

rm -f "$OUT" "$OUT.bin" "$OUT.xdg" "$OUT.video"
( TEST_PLATFORM=rgdsplus TEST_USERDATA="$RG_USERDATA" TEST_SOURCE="$RG_CARD2" TEST_ROOTS="$RG_ROOTS" \
  run_leaf "$RG_ROM2" )
RG2_LEAF_SAVE="$(arg_value "$OUT" --save)"
[ "$(cat "$OUT.bin")" = "$LEAF_ROOT/bin/dsperate" ] && pass || fail "rgdsplus second-card Leaf starts its own bin/dsperate"
[ "$(arg_value "$OUT" --config)" = "$RG2_PAK_CFG" ] && pass || fail "rgdsplus second-card Leaf --config matches pak"
[ "$RG2_LEAF_SAVE" = "$RG2_PAK_SAVE" ] && pass || fail "rgdsplus second-card Leaf --save matches pak"
case "$RG2_LEAF_SAVE" in "$RG_CARD2/Saves/DSperate/v2-"*"/Game (USA).sav") pass ;; *) fail "rgdsplus second-card save goes to the second card (got $RG2_LEAF_SAVE)" ;; esac
[ "$RG2_LEAF_SAVE" != "$RG1_PAK_SAVE" ] && pass || fail "rgdsplus second-card save is separate from primary card"
[ "$(arg_value "$OUT" --managed-account-dir)" = "$RG2_PAK_MANAGED" ] && pass || fail "rgdsplus second-card Leaf --managed-account-dir matches pak"
[ "$(cat "$OUT.xdg")" = "$RG2_PAK_XDG" ] && pass || fail "rgdsplus second-card Leaf XDG_CONFIG_HOME matches pak"
[ "$(cat "$OUT.xdg")" != "$RG1_PAK_XDG" ] && pass || fail "rgdsplus second-card XDG_CONFIG_HOME is separate from primary card"
cmp -s "$RG_GLOBAL_INI" "$TMP/rg-user-edit.ini" && pass || fail "rgdsplus second-card Leaf left existing dsperate.ini untouched"

rm -f "$OUT" "$OUT.bin" "$OUT.video"
( TEST_PLATFORM=rgdsplus TEST_USERDATA="$RG_USERDATA" TEST_SOURCE="$RG_CARD2" TEST_ROOTS="$RG_ROOTS" \
  JAWAKA_GAME_CORE_ID=dsperate_tate; export JAWAKA_GAME_CORE_ID; run_leaf "$RG_ROM2" )
[ "$(cat "$OUT.bin")" = "$LEAF_ROOT/bin/dsperate" ] && pass || fail "rgdsplus second-card Leaf TATE starts its own bin/dsperate"
[ "$(sed -n 2p "$OUT.video")" = 270 ] && pass || fail "rgdsplus second-card Leaf TATE sets DS_ROTATE=270"
[ "$(arg_value "$OUT" --save)" = "$RG2_PAK_SAVE" ] && pass || fail "rgdsplus second-card Leaf TATE saves to the second card"

# --- saves from DraStic ------------------------------------------------------
# An image with something in it, as DraStic keeps it: the chip and the 122-byte
# footer that ends in DeSmuME's mark.
DS_IMG="$TMP/ds-image"
DS_OLD="$TMP/ds-old"
printf 'progress' >"$DS_IMG"
head -c 504 /dev/zero >>"$DS_IMG"
{ cat "$DS_IMG"; printf '|<--Snip above here to create a raw sav by excluding this DeSmuME savedata footer:'; \
  head -c 24 /dev/zero; printf '|-DESMUME SAVE-|'; } >"$DS_OLD"
[ "$(wc -c <"$DS_OLD" | tr -d ' ')" = 634 ] && pass || fail "the test's .dsv has a 122-byte footer"
DS_N=0
# ds_game: a ROM of its own for each case; sets DS_ROM and DS_STEM
ds_game() {
    DS_N=$((DS_N + 1)); DS_STEM="Old Save $DS_N (USA)"; DS_ROM="${1:-$SD}/Roms/NDS/$DS_STEM.nds"
    : >"$DS_ROM"; rm -f "$OUT"
}
ds_saves() { arg_value "$OUT" --save; }
mkdir -p "$SD/Saves/NDS" "$SECONDARY/Roms/NDS" "$SECONDARY/Saves/NDS" "$SECONDARY/.umrk/mlp1/drastic/backup"
DS_LOG="$SD/.userdata/mlp1/logs/dsperate.log"

ds_game; cp "$DS_OLD" "$SD/Saves/NDS/$DS_STEM.dsv"
run_wrapper "$DS_ROM"; DS_SAVE="$(ds_saves)"
cmp -s "$DS_SAVE" "$DS_IMG" && pass || fail "a .dsv in Saves/NDS becomes DSperate's save, without its footer"
cmp -s "$SD/Saves/NDS/$DS_STEM.dsv" "$DS_OLD" && pass || fail "the .dsv itself stays as it was"
check_contains "$DS_LOG" "imported the save $SD/Saves/NDS/$DS_STEM.dsv" "the import is logged"
[ "$(ls "$(dirname "$DS_SAVE")" | wc -l | tr -d ' ')" = 1 ] && pass || fail "the import leaves nothing beside the save"
printf 'played on' >"$DS_SAVE"; touch "$SD/Saves/NDS/$DS_STEM.dsv"
run_wrapper "$DS_ROM"
[ "$(cat "$DS_SAVE")" = 'played on' ] && pass || fail "DSperate's own save wins over a newer .dsv"

ds_game; cp "$DS_OLD" "$SD/Saves/NDS/$DS_STEM.sram"
run_leaf "$DS_ROM"
cmp -s "$(ds_saves)" "$DS_IMG" && pass || fail "Fun DraStic's .sram is taken too, by Leaf's built-in DSperate"

ds_game; cp "$DS_IMG" "${DS_ROM%.nds}.dsv"
run_wrapper "$DS_ROM"
cmp -s "$(ds_saves)" "$DS_IMG" && pass || fail "a .dsv beside the ROM, without a footer, is copied whole"

# Leaf 0.14 wrote them to the primary card for a ROM on the second one too
ds_game "$SECONDARY"; cp "$DS_OLD" "$SD/Saves/NDS/$DS_STEM.sram"
( TEST_SOURCE="$SECONDARY" run_wrapper "$DS_ROM" )
cmp -s "$(ds_saves)" "$DS_IMG" && pass || fail "a second-card ROM finds its save on the primary card"
case "$(ds_saves)" in "$SECONDARY/Saves/DSperate/"*) pass ;; *) fail "and keeps its own on the second card" ;; esac

ds_game "$SECONDARY"; cp "$DS_OLD" "$SECONDARY/.umrk/mlp1/drastic/backup/$DS_STEM.dsv"
( TEST_SOURCE="$SECONDARY" run_wrapper "$DS_ROM" )
cmp -s "$(ds_saves)" "$DS_IMG" && pass || fail "a Leaf 0.14 card in the second slot brings DraStic's own folder"

ds_game; cp "$DS_OLD" "$SD/Saves/NDS/$DS_STEM.dsv"; { printf 'newer'; tail -c +6 "$DS_OLD"; } >"$SD/Saves/NDS/$DS_STEM.sram"
touch -t 202601010000 "$SD/Saves/NDS/$DS_STEM.dsv"; touch -t 202602010000 "$SD/Saves/NDS/$DS_STEM.sram"
run_wrapper "$DS_ROM"
[ "$(head -c 5 "$(ds_saves)")" = newer ] && pass || fail "the newer of two old saves is taken"
ds_game; cp "$DS_OLD" "$SD/Saves/NDS/$DS_STEM.dsv"; { head -c 512 /dev/zero | LC_ALL=C tr '\000' '\377'; tail -c 122 "$DS_OLD"; } >"$SD/Saves/NDS/$DS_STEM.sram"
touch -t 202601010000 "$SD/Saves/NDS/$DS_STEM.dsv"; touch -t 202602010000 "$SD/Saves/NDS/$DS_STEM.sram"
run_wrapper "$DS_ROM"
cmp -s "$(ds_saves)" "$DS_IMG" && pass || fail "a newer but blank one doesn't hide a save"

ds_game; head -c 634 /dev/zero >"$SD/Saves/NDS/$DS_STEM.dsv"; : >"$SD/Saves/NDS/$DS_STEM.sram"
run_wrapper "$DS_ROM"
[ ! -e "$(ds_saves)" ] && pass || fail "a blank and an empty file are not imported"
[ -s "$OUT" ] && pass || fail "and the game starts without one"

ds_game; cp "$DS_OLD" "$SD/Saves/NDS/Another Game (USA).dsv"
run_wrapper "$DS_ROM"
[ ! -e "$(ds_saves)" ] && pass || fail "another game's save is left alone"

# A copy cut short: the game must not start without its save
mkdir -p "$TMP/full-card"
cat >"$TMP/full-card/head" <<'FAKE'
#!/bin/sh
printf 'half'
exit 1
FAKE
chmod 755 "$TMP/full-card/head"
ds_game; cp "$DS_OLD" "$SD/Saves/NDS/$DS_STEM.dsv"
DS_RC=0; ( PATH="$TMP/full-card:$PATH" run_wrapper "$DS_ROM" ) >/dev/null 2>&1 || DS_RC=$?
[ "$DS_RC" = 1 ] && [ ! -e "$OUT" ] && pass || fail "a failed copy stops the launch"
check_contains "$DS_LOG" "Could not copy your old save" "and says why"
[ -z "$(find "$SD/Saves/DSperate" -name "$DS_STEM*" | head -n 1)" ] && pass || fail "and leaves no part of a save"
run_wrapper "$DS_ROM"
cmp -s "$(ds_saves)" "$DS_IMG" && pass || fail "the next start imports it after all"

echo "test-wrapper: $((checks - failures))/$checks checks passed"
[ "$failures" -eq 0 ]
