#!/usr/bin/env bash

set -euo pipefail

PACKED="${1:?the folder the webOS 26 package was made from}"
OUT_DIR="${2:?where the new .ipk goes}"
BUILT="${3:-}"
HOME_DIR="${VYSE_WEBOS_HOME:-$HOME/.cache/vysetv-webos}"
WORK="$HOME_DIR/older"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

DEBIAN="https://deb.debian.org/debian"
DEBIAN_KEPT="https://snapshot.debian.org/archive/debian/20261126T000000Z"
RUNTIME_PACKAGES=(
  "pool/main/g/glibc/libc6_2.41-12+deb13u5_armel.deb e6d49111722906c475ba891b613161f1359e4d15e5e86efc68533bbf846eafdb"
  "pool/main/g/gcc-14/libstdc++6_14.2.0-19_armel.deb 8067dee08a90833f1018421d2b41216e51948d0642239c5a1f8522434b70281f"
  "pool/main/g/gcc-14/libgcc-s1_14.2.0-19_armel.deb 2a7efceac4acc13ee23ff73fee1ca3e865baa2b09b9537f0d8496fac7dff7d4f"
  "pool/main/g/gcc-14/libatomic1_14.2.0-19_armel.deb 133a0a2dbaeff15a8264b15b13c557f23fcd67cdc85c001c9bfc04ecaef953b3"
)
RUNTIME_FILES=(
  ld-linux.so.3 libc.so.6 libm.so.6 libpthread.so.0 libdl.so.2 librt.so.1 libresolv.so.2
  libutil.so.1 libanl.so.1 libnss_dns.so.2 libnss_files.so.2
  libstdc++.so.6 libgcc_s.so.1 libatomic.so.1
)
RUNTIME_FIRST=(libpthread.so.0 libdl.so.2 librt.so.1 libresolv.so.2 libutil.so.1 libanl.so.1)

command -v patchelf >/dev/null 2>&1 || { echo "patchelf is not installed (tool/webos/setup.sh installs it)." >&2; exit 1; }
command -v dpkg-deb >/dev/null 2>&1 || { echo "dpkg-deb is not installed." >&2; exit 1; }

echo "   the runtime (Debian 13, armel)"
mkdir -p "$HOME_DIR/runtime/debs"
rm -rf "$HOME_DIR/runtime/root"
mkdir -p "$HOME_DIR/runtime/root"
for entry in "${RUNTIME_PACKAGES[@]}"; do
  path="${entry%% *}"
  sum="${entry##* }"
  deb="$HOME_DIR/runtime/debs/$(basename "$path")"
  if ! echo "$sum  $deb" | sha256sum -c - >/dev/null 2>&1; then
    curl -fsSL --retry 3 -o "$deb" "$DEBIAN/$path" || curl -fsSL --retry 3 -o "$deb" "$DEBIAN_KEPT/$path"
    echo "$sum  $deb" | sha256sum -c - >/dev/null || { echo "$(basename "$path") is not the file expected (checksum)." >&2; exit 1; }
  fi
  dpkg-deb -x "$deb" "$HOME_DIR/runtime/root"
  echo "     $(basename "$path")"
done
FROM="$HOME_DIR/runtime/root/usr/lib/arm-linux-gnueabi"

rm -rf "$WORK"
mkdir -p "$WORK"
cp -a "$PACKED" "$WORK/data"
INFO="$(find "$WORK/data" -type f -name appinfo.json | head -n 1)"
[ -n "$INFO" ] || { echo "no appinfo.json under $PACKED" >&2; exit 1; }
APP="$(dirname "$INFO")"
ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$INFO")"
MAIN="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["main"])' "$INFO")"
INSTALLED="/media/developer/apps/usr/palm/applications/$ID"

mkdir -p "$APP/runtime"
for f in "${RUNTIME_FILES[@]}"; do
  [ -e "$FROM/$f" ] || { echo "Debian's packages have no $f" >&2; exit 1; }
  cp -L "$FROM/$f" "$APP/runtime/$f"
  chmod 644 "$APP/runtime/$f"
done
chmod 755 "$APP/runtime/ld-linux.so.3"
python3 - "$APP/runtime/ld-linux.so.3" <<'PY'
import sys
p = sys.argv[1]
b = open(p, 'rb').read()
old, new = b'/etc/ld.so.preload\0', b'/etc/ld.so.nopreld\0'
assert len(old) == len(new)
if b.count(old) != 1:
    sys.exit('the loader names /etc/ld.so.preload %d times, not once' % b.count(old))
open(p, 'wb').write(b.replace(old, new))
print('   the loader: /etc/ld.so.preload is not read (the TV\'s crash handler stays out)')
PY
cat > "$APP/runtime/README.txt" <<'NOTICE'
The system runtime VyseTV brings along on an older webOS: the loader (ld-linux.so.3), the GNU C
Library and the GNU C++ runtime, as Debian 13 ("trixie") builds them for armel, unchanged but
for one name in the loader: it looks for /etc/ld.so.nopreld where Debian's looks for
/etc/ld.so.preload, so the crash handler the TV preloads into every program is not loaded into
VyseTV's (it is built for the TV's own C library).

  libc6       2.41-12+deb13u5   GNU C Library, LGPL-2.1-or-later
  libstdc++6  14.2.0-19         GNU Standard C++ Library, GPL-3.0-or-later with the GCC Runtime Library Exception
  libgcc-s1   14.2.0-19         GCC support library, GPL-3.0-or-later with the GCC Runtime Library Exception
  libatomic1  14.2.0-19         GCC atomic helpers, GPL-3.0-or-later with the GCC Runtime Library Exception

Their source is Debian's: https://sources.debian.org/src/glibc/2.41-12+deb13u5/ and
https://sources.debian.org/src/gcc-14/14.2.0-19/ (and for ever at https://snapshot.debian.org).
You may replace these files with builds of your own: they are found by name, in this folder.
NOTICE

echo "   the program: its own loader, its own runtime first"
ADD=(--add-needed libvyse_sdl.so --add-needed libvyse_start.so --add-needed libvyse_wayland.so)
for f in "${RUNTIME_FIRST[@]}"; do ADD+=(--add-needed "$f"); done
patchelf --set-interpreter "$INSTALLED/runtime/ld-linux.so.3" \
  --force-rpath --set-rpath '$ORIGIN/runtime:$ORIGIN:$ORIGIN/lib' \
  "${ADD[@]}" "$APP/$MAIN"

echo "   LG's embedder: the two stand-ins"
patchelf --replace-needed libsystemd.so.0 libvyse_sdevent.so \
  --replace-needed libwayland-egl.so.1 libvyse_wlegl.so \
  "$APP/lib/libflutter_webos_media.so"
chmod 755 "$APP/$MAIN"

echo "   as it now stands:"
echo "     loader:  $(patchelf --print-interpreter "$APP/$MAIN")"
echo "     looks in: $(patchelf --print-rpath "$APP/$MAIN")"
echo "     program needs:  $(patchelf --print-needed "$APP/$MAIN" | tr '\n' ' ')"
echo "     embedder needs: $(patchelf --print-needed "$APP/lib/libflutter_webos_media.so" | tr '\n' ' ')"
for want in libvyse_sdl.so libvyse_start.so libvyse_wayland.so libvyse_sdevent.so libvyse_wlegl.so libvyse_fallback.so; do
  [ -f "$APP/lib/$want" ] || { echo "lib/$want is not in the package LG's tool built" >&2; exit 1; }
done

if command -v qemu-arm-static >/dev/null 2>&1; then
  echo "   a start without a TV (emulated: where the loader finds each library)"
  ROOT="$WORK/root"
  mkdir -p "$ROOT$INSTALLED"
  cp -a "$APP/." "$ROOT$INSTALLED/"
  FOUND="$(QEMU_LD_PREFIX="$ROOT" timeout 120 qemu-arm-static -E LD_TRACE_LOADED_OBJECTS=1 "$ROOT$INSTALLED/$MAIN" 2>&1 || true)"
  printf '%s\n' "$FOUND" | sed "s#$ROOT##" | sed 's/^[[:space:]]*/     /'
  BAD=0
  for f in libc.so.6 libm.so.6 libstdc++.so.6 libgcc_s.so.1 libatomic.so.1 "${RUNTIME_FIRST[@]}"; do
    if ! printf '%s\n' "$FOUND" | grep -F "$f =>" | grep -q "/runtime/$f"; then
      echo "   $f does not come from the package's runtime" >&2
      BAD=1
    fi
  done
  for f in libvyse_sdl.so libvyse_start.so libvyse_wayland.so libvyse_sdevent.so libvyse_wlegl.so libvyse_fallback.so libflutter_webos_media.so libflutter_engine.so libvyse_webos_plugin.so; do
    if ! printf '%s\n' "$FOUND" | grep -F "$f =>" | grep -q "/lib/$f"; then
      echo "   $f of the package is not found" >&2
      BAD=1
    fi
  done
  if printf '%s\n' "$FOUND" | grep -E 'libsystemd\.so|libwayland-egl\.so' >/dev/null; then
    echo "   the embedder still asks for a library an older TV lacks" >&2
    BAD=1
  fi
  if printf '%s\n' "$FOUND" | grep -E 'libvyse_[a-z]+\.so: (no version information|version .* not found)' >/dev/null; then
    echo "   a stand-in lacks a version name the embedder asks for" >&2
    BAD=1
  fi
  ORDER="$(printf '%s\n' "$FOUND" | grep -n -E 'libvyse_wayland\.so =>|libflutter_webos_media\.so =>' | cut -d: -f1 | tr '\n' ' ')"
  set -- $ORDER
  if [ "$#" -ne 2 ] || [ "$1" -ge "$2" ]; then
    echo "   libvyse_wayland.so is not ahead of LG's embedder" >&2
    BAD=1
  fi
  [ "$BAD" = 0 ] || { echo "The package for older webOS would not start right." >&2; exit 1; }
  QEMU_LD_PREFIX="$ROOT" timeout 60 qemu-arm-static "$ROOT$INSTALLED/$MAIN" 2>&1 | head -n 3 | sed "s#$ROOT##" | sed 's/^/     run: /' || true
  rm -rf "$ROOT"

  TEST="$([ -n "$BUILT" ] && find "$BUILT" -type f -name vyse_wayland_test 2>/dev/null | head -n 1 || true)"
  if [ -n "$TEST" ]; then
    for shape in old new; do
      echo "   requests to the compositor, tried against a stand-in for the Wayland library of a TV ($shape)"
      FAKE="$(dirname "$TEST")/fake-$shape"
      [ -f "$FAKE/libvyse_fake_wayland.so" ] || { echo "no stand-in library in $FAKE" >&2; exit 1; }
      (cd "$WORK" && timeout 120 qemu-arm-static "$APP/runtime/ld-linux.so.3" --library-path "$APP/runtime:$APP/lib:$FAKE" "$TEST" "$shape") \
        || { echo "The package for older webOS would not talk to the compositor right." >&2; exit 1; }
    done
  elif [ -n "$BUILT" ]; then
    echo "The test of libvyse_wayland.so was not built (looked under $BUILT)." >&2
    exit 1
  fi
else
  echo "   (no qemu-arm-static here: the start without a TV is skipped)"
fi

echo "   the package"
mkdir -p "$WORK/ipk" "$OUT_DIR"
(cd "$WORK/ipk" && ares-package --no-minify "$APP" -o "$WORK/ipk")
MADE="$(ls -t "$WORK/ipk"/*.ipk 2>/dev/null | head -n 1 || true)"
[ -n "$MADE" ] || { echo "ares-package made no .ipk in $WORK/ipk" >&2; exit 1; }
NAME="$(basename "$MADE" .ipk)_older-webos.ipk"
cp -f "$MADE" "$OUT_DIR/$NAME"
echo "$OUT_DIR/$NAME"
