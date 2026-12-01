#!/bin/bash
# build.sh: build mcomp-vm = the Lume release pinned in UPSTREAM + patches/.
#
#   ./build.sh          -> dist/mcomp-vm/ (the lume binary, its resource bundle and the loopback guard
#                          library it loads, ad-hoc signed with Lume's own virtualization entitlement)
#   ./build.sh --test   the same, after running the unit tests the patches add
#                       (swift test in the patched source), and then the loopback live view's own
#                       check of the built binary (vnc-loopback-check: no VM, 127.0.0.1 only)
#
# It clones exactly the pinned tag, refuses anything but the pinned commit,
# applies every patch in order (failing if one doesn't apply cleanly), builds
# with SwiftPM, signs, and checks that the result runs, reports the expected
# version (LUME_VERSION-mcomp.MCOMP_REVISION) and has the new flags.
# Needs git, Swift and clang (Apple's Command Line Tools: xcode-select --install).
set -Eeuo pipefail
cd "$(dirname "$0")"; ROOT="$PWD"
die() { printf 'build: %s\n' "$*" >&2; exit 1; }
trap 'die "failed at line $LINENO: $BASH_COMMAND"' ERR
TEST=
case "${1:-}" in --test) TEST=1 ;; "") ;; *) die "usage: ./build.sh [--test]" ;; esac
# shellcheck source=UPSTREAM
. ./UPSTREAM
command -v git >/dev/null || die "git is needed"
command -v swift >/dev/null || die "Swift is needed: install Apple's Command Line Tools (xcode-select --install)"

WORK="$(mktemp -d /tmp/mcomp-vm.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
echo "==> Lume $UPSTREAM_TAG ($UPSTREAM_COMMIT)"
git clone -q --filter=blob:none --no-checkout --depth 1 --branch "$UPSTREAM_TAG" "$UPSTREAM_REPO" "$WORK/src"
got="$(git -C "$WORK/src" rev-parse HEAD)"
[ "$got" = "$UPSTREAM_COMMIT" ] || die "$UPSTREAM_TAG is $got, not the pinned $UPSTREAM_COMMIT"
git -C "$WORK/src" sparse-checkout set libs/lume
git -C "$WORK/src" checkout -q

for p in "$ROOT"/patches/*.patch; do
  echo "==> applying $(basename "$p")"
  git -C "$WORK/src" apply --check "$p" || die "$(basename "$p") doesn't apply to $UPSTREAM_TAG"
  git -C "$WORK/src" apply "$p"
done

if [ -n "$TEST" ]; then
  # The tests the patches add: top-level test functions and suites in their test files.
  names="$(awk '/^\+\+\+ /{t = ($2 ~ /^b\/libs\/lume\/tests\//); next}
    t && match($0, /^\+(func|struct) [A-Za-z0-9_]+/) {s = substr($0, 2, RLENGTH - 1); sub(/^[a-z]+ /, "", s); print s}' \
    "$ROOT"/patches/*.patch | paste -sd'|' -)"
  [ -n "$names" ] || die "the patches add no unit tests"
  echo "==> swift test: the patches' unit tests"
  (cd "$WORK/src/libs/lume" && swift test --filter "\.($names)[(/]")
fi

# The loopback live view's guard (patch 0007, run --vnc loopback): a library loaded at launch beside the binary, which
# keeps Virtualization's VNC server off every address but 127.0.0.1. dyld applies its interposer only to a library the
# binary names (never one loaded later, never the binary itself), so lume is linked to it as a needed library.
GUARD_NAME=libmcomp-vnc-loopback.dylib
GUARD_SRC="$WORK/src/libs/lume/mcomp/vnc-loopback-guard.c"
[ -f "$GUARD_SRC" ] || die "the patches don't bring the loopback guard's source (libs/lume/mcomp/vnc-loopback-guard.c)"
mkdir -p "$WORK/guard"
echo "==> the loopback guard ($GUARD_NAME)"
clang -dynamiclib -O2 -Wall -Wextra -Werror -mmacosx-version-min=14.0 -framework Network \
  -install_name "@executable_path/$GUARD_NAME" -o "$WORK/guard/$GUARD_NAME" "$GUARD_SRC"

echo "==> swift build -c release (about a minute)"
(cd "$WORK/src/libs/lume" && swift build -c release --product lume -Xlinker -needed_library -Xlinker "$WORK/guard/$GUARD_NAME")
B="$WORK/src/libs/lume/.build/release"
OUT="$ROOT/dist/mcomp-vm"
rm -rf "$OUT"; mkdir -p "$OUT"
cp "$B/lume" "$OUT/lume"
cp "$WORK/guard/$GUARD_NAME" "$OUT/$GUARD_NAME"
[ -d "$B/lume_lume.bundle" ] && cp -R "$B/lume_lume.bundle" "$OUT/"
codesign --force --identifier io.metavert.mcomp-vm.vnc-loopback --sign - "$OUT/$GUARD_NAME"
codesign --force --identifier io.metavert.mcomp-vm \
  --entitlements "$WORK/src/libs/lume/resources/lume.local.entitlements" --sign - "$OUT/lume"
otool -L "$OUT/lume" | grep -q "@executable_path/$GUARD_NAME " || die "the built binary doesn't load $GUARD_NAME at launch"

export LUME_TELEMETRY_ENABLED=0   # the checks below run the binary; keep them silent
VERSION="$LUME_VERSION-mcomp.$MCOMP_REVISION"
got="$("$OUT/lume" --version)" || die "the built binary doesn't run"
[ "$got" = "$VERSION" ] || die "the built binary says $got, not $VERSION: check LUME_VERSION and MCOMP_REVISION in UPSTREAM against the source and MCompVM.revision in patches/0002"
"$OUT/lume" run --help 2>&1 | grep -q -- "--no-host-sharing" || die "the built binary lacks the host-sharing flags"
for flag in --no-share-folders --setup-typing-socket --vnc-password-file; do
  "$OUT/lume" run --help 2>&1 | grep -q -- "$flag" || die "the built binary lacks run $flag"
done
"$OUT/lume" create --help 2>&1 | grep -q -- "--isolated-install" || die "the built binary lacks create --isolated-install"
"$OUT/lume" setup --help 2>&1 | grep -q -- "--no-boot" || die "the built binary lacks setup --no-boot"
"$OUT/lume" set --help 2>&1 | grep -q -- "--network" || die "the built binary lacks set --network"
"$OUT/lume" type --help >/dev/null 2>&1 || die "the built binary lacks the type command"
if [ -n "$TEST" ]; then
  # The loopback live view for real, with no VM: Virtualization's VNC server inside its guards on a free port of
  # 127.0.0.1 (only the front door's own connections let through), its front door on another; a viewer through the
  # front door to the server's ServerInit, a wrong password turned away, neither port reached on this Mac's other
  # addresses; then stopped (it never listens elsewhere).
  echo "==> the loopback live view, with no VM"
  "$OUT/lume" vnc-loopback-check || die "the loopback live view doesn't serve on 127.0.0.1 only on this Mac (above)"
fi
{
  echo "version=$VERSION"
  echo "lume_version=$LUME_VERSION"
  echo "mcomp_revision=$MCOMP_REVISION"
  echo "upstream=$UPSTREAM_TAG $UPSTREAM_COMMIT"
  echo "loopback_guard=$GUARD_NAME $(shasum -a 256 "$OUT/$GUARD_NAME" | cut -d' ' -f1)"
  for p in "$ROOT"/patches/*.patch; do echo "patch=$(basename "$p") $(shasum -a 256 "$p" | cut -d' ' -f1)"; done
} > "$OUT/BUILD_INFO"
echo "==> built dist/mcomp-vm: mcomp-vm $VERSION (Lume $LUME_VERSION + patches)"
