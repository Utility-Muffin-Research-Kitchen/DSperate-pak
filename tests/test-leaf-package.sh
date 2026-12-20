#!/bin/sh
# Checks for the Leaf 1.0 built-in emulator folder (`make package-leaf`).
#
#   sh tests/test-leaf-package.sh [output/xylem/dsperate]
#
# Verifies the exact tree layout, absence of symlinks, file and directory
# modes, wrapper identity, RetroAchievements capability record, locked binary
# hashes, and absence of store-pak `Apps/` references outside licence texts.
set -eu

REPO_ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
PKG="${1:-$REPO_ROOT/output/xylem/dsperate}"
LOCK="$REPO_ROOT/standalone/upstream.lock.json"

checks=0
failures=0
pass() { checks=$((checks + 1)); }
fail() { checks=$((checks + 1)); failures=$((failures + 1)); echo "FAIL $*"; }

if [ ! -d "$PKG" ] || [ -L "$PKG" ]; then
    fail "package directory missing or is a symlink: $PKG"
    echo "test-leaf-package: $((checks - failures))/$checks checks passed"
    exit 1
fi
pass

file_mode() {
    python3 -c 'import os, stat, sys; print(format(stat.S_IMODE(os.lstat(sys.argv[1]).st_mode), "03o"))' "$1"
}

sha256_file() {
    python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"
}

lock_sha256() {
    python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]]["sha256"])' "$LOCK" "$1"
}

# --- exact file list and nothing else ----------------------------------------
EXPECTED="$(printf '%s\n' \
    LICENSE-DSPERATE.txt \
    LICENSE-REPO.txt \
    LICENSE-THIRD-PARTY.txt \
    bin \
    bin/dsperate \
    bin/dsperate-notice \
    defaults \
    defaults/config.version \
    defaults/dsperate.ini \
    launch.sh \
    ra-account-v1 | LC_ALL=C sort)"
ACTUAL="$(cd "$PKG" && find . | sed '/^\.$/d; s|^\./||' | LC_ALL=C sort)"
if [ "$ACTUAL" = "$EXPECTED" ]; then
    pass
else
    fail "exact tree entries mismatch (got: $(printf '%s' "$ACTUAL" | tr '\n' ' '))"
fi

# --- no symlinks -------------------------------------------------------------
SYMLINKS="$(find "$PKG" -type l)"
if [ -z "$SYMLINKS" ]; then
    pass
else
    fail "symlinks present in package: $(printf '%s' "$SYMLINKS" | tr '\n' ' ')"
fi

# --- types and modes ---------------------------------------------------------
for rel in . bin defaults; do
    p="$PKG/$rel"
    if [ -d "$p" ] && [ ! -L "$p" ]; then
        m="$(file_mode "$p")"
        if [ "$m" = "755" ]; then
            pass
        else
            fail "directory $rel has mode $m (expected 755)"
        fi
    else
        fail "expected directory $rel"
    fi
done

for rel in launch.sh bin/dsperate bin/dsperate-notice; do
    p="$PKG/$rel"
    if [ -f "$p" ] && [ ! -L "$p" ]; then
        m="$(file_mode "$p")"
        if [ "$m" = "755" ]; then
            pass
        else
            fail "executable $rel has mode $m (expected 755)"
        fi
    else
        fail "expected regular executable file $rel"
    fi
done

for rel in \
    ra-account-v1 \
    defaults/dsperate.ini \
    defaults/config.version \
    LICENSE-DSPERATE.txt \
    LICENSE-REPO.txt \
    LICENSE-THIRD-PARTY.txt
do
    p="$PKG/$rel"
    if [ -f "$p" ] && [ ! -L "$p" ]; then
        m="$(file_mode "$p")"
        if [ "$m" = "644" ]; then
            pass
        else
            fail "plain file $rel has mode $m (expected 644)"
        fi
    else
        fail "expected regular file $rel"
    fi
done

# --- launch.sh identical to pak/scripts/run.sh -------------------------------
if [ -f "$PKG/launch.sh" ] && cmp -s "$PKG/launch.sh" "$REPO_ROOT/pak/scripts/run.sh"; then
    pass
else
    fail "launch.sh differs from pak/scripts/run.sh"
fi

# --- ra-account-v1 single line is standalone-ra-account-v1 -------------------
if [ -f "$PKG/ra-account-v1" ] && python3 -c '
import pathlib, sys
data = pathlib.Path(sys.argv[1]).read_bytes()
sys.exit(0 if data in (b"standalone-ra-account-v1", b"standalone-ra-account-v1\n") else 1)
' "$PKG/ra-account-v1"; then
    pass
else
    fail "ra-account-v1 must contain only the single line standalone-ra-account-v1"
fi

# --- locked binary hashes ----------------------------------------------------
if [ -f "$PKG/bin/dsperate" ]; then
    ART_WANT="$(lock_sha256 artifact)"
    ART_GOT="$(sha256_file "$PKG/bin/dsperate")"
    if [ "$ART_GOT" = "$ART_WANT" ]; then
        pass
    else
        fail "bin/dsperate sha256 $ART_GOT != lock $ART_WANT"
    fi
else
    fail "bin/dsperate missing"
fi

if [ -f "$PKG/bin/dsperate-notice" ]; then
    NOTICE_WANT="$(lock_sha256 notice)"
    NOTICE_GOT="$(sha256_file "$PKG/bin/dsperate-notice")"
    if [ "$NOTICE_GOT" = "$NOTICE_WANT" ]; then
        pass
    else
        fail "bin/dsperate-notice sha256 $NOTICE_GOT != lock $NOTICE_WANT"
    fi
else
    fail "bin/dsperate-notice missing"
fi

# --- copied defaults and licences --------------------------------------------
for pair in \
    "defaults/dsperate.ini:pak/defaults/dsperate.ini" \
    "defaults/config.version:pak/defaults/config.version" \
    "LICENSE-DSPERATE.txt:LICENSES/DSPERATE-LICENSE.txt" \
    "LICENSE-REPO.txt:LICENSES/REPO-LICENSE.txt"
do
    dst="${pair%%:*}"
    src="${pair#*:}"
    if [ -f "$PKG/$dst" ] && cmp -s "$PKG/$dst" "$REPO_ROOT/$src"; then
        pass
    else
        fail "$dst differs from $src"
    fi
done

if [ -s "$PKG/LICENSE-THIRD-PARTY.txt" ]; then
    pass
else
    fail "LICENSE-THIRD-PARTY.txt is missing or empty"
fi

# --- no Apps/ mentions outside licence texts ---------------------------------
APPS_HITS="$(python3 - "$PKG" <<'PY'
import sys
from pathlib import Path

root = Path(sys.argv[1])
skip = {"LICENSE-DSPERATE.txt", "LICENSE-REPO.txt", "LICENSE-THIRD-PARTY.txt"}
hits = []
for path in sorted(root.rglob("*")):
    if not path.is_file() or path.is_symlink():
        continue
    rel = path.relative_to(root).as_posix()
    if rel in skip:
        continue
    if b"Apps/" in path.read_bytes():
        hits.append(rel)
print(" ".join(hits))
PY
)"
if [ -z "$APPS_HITS" ]; then
    pass
else
    fail "files outside licence texts mention Apps/: $APPS_HITS"
fi

echo "test-leaf-package: $((checks - failures))/$checks checks passed"
[ "$failures" -eq 0 ]
