#!/usr/bin/env bash
set -euo pipefail

REPO="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="${1:?output folder}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
TS="${TIZEN_STUDIO:-$HOME/tizen-studio}"
export PATH="$PATH:$TS/tools/ide/bin"
WORK="${VYSE_TIZEN_TOOLS:-$HOME/.cache/vysetv-tizen}/native"
mkdir -p "$WORK"

QJS_REPO="https://github.com/abner/quickjs-c-bridge.git"
QJS_COMMIT="7204d9bf1afbe0550d51d7decdcce398b2c22e1a"
ROOTSTRAP="iot-headed-6.0-device.core"

echo "== QuickJS (quickjs-c-bridge ${QJS_COMMIT:0:12})"
src="$WORK/quickjs-c-bridge"
if [ ! -d "$src/.git" ]; then
  git init -q "$src"
  git -C "$src" remote add origin "$QJS_REPO"
fi
git -C "$src" fetch -q --depth 1 origin "$QJS_COMMIT"
git -C "$src" checkout -q --force FETCH_HEAD
have="$(git -C "$src" rev-parse HEAD)"
if [ "$have" != "$QJS_COMMIT" ]; then
  echo "quickjs-c-bridge is at $have, not $QJS_COMMIT"
  exit 1
fi

proj="$WORK/quickjs_project"
rm -rf "$proj"
mkdir -p "$proj/src/quickjs"
cp "$src"/cxx/quickjs/*.c "$src"/cxx/quickjs/*.h "$proj/src/quickjs/"
cp "$src/cxx/libfastdev_quickjs_runtime.cpp" "$proj/src/"
cp "$REPO/packages/vyse_webos/webos/quickjs_memory_limit.cc" "$proj/src/"
version="$(tr -d '\r\n' < "$src/cxx/quickjs/VERSION")"
{ printf '#define CONFIG_VERSION "%s"\n' "$version"; cat "$src/cxx/quickjs/quickjs.c"; } > "$proj/src/quickjs/quickjs.c"
cat > "$proj/project_def.prop" <<'PROP'
APPNAME = quickjs_c_bridge_plugin
type = sharedLib
profile = tv-6.0

USER_SRCS = src/quickjs/cutils.c src/quickjs/libregexp.c src/quickjs/libunicode.c src/quickjs/quickjs.c src/libfastdev_quickjs_runtime.cpp src/quickjs_memory_limit.cc
USER_DEFS = _GNU_SOURCE
USER_CPP_DEFS = _GNU_SOURCE
USER_INC_DIRS = src
USER_LIBS = pthread m
PROP
USER_CPP_OPTS='-std=c++17' tizen build-native -C Release -a arm -c gcc -r "$ROOTSTRAP" \
  -e "-O2 -w -Wl,-soname,libquickjs_c_bridge_plugin.so" -- "$proj"
cp "$proj/Release/libquickjs_c_bridge_plugin.so" "$OUT/"

echo "== the torrent engine"
bash "$REPO/packages/torrserver_flutter/tool/go-shim/build-tizen-so.sh" "$OUT"

echo "== the Usenet engine"
USENET_ZIP="$REPO/packages/vyse_usenet/binaries/vyse-usenet-tizen-arm.zip"
want="$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['sha256']['vyse-usenet-tizen-arm.zip'])" "$REPO/packages/vyse_usenet/binaries/manifest.json")"
got="$(sha256sum "$USENET_ZIP" | cut -d' ' -f1)"
[ "$got" = "$want" ] || { echo "vyse-usenet-tizen-arm.zip is not the build manifest.json names ($got)"; exit 1; }
unzip -o -q "$USENET_ZIP" libvyse_usenet.so -d "$OUT"

echo "== the TV converter"
TIZEN_STUDIO="$TS" python3 "$REPO/native/tvconv/build.py" tizen-arm "$WORK/tvconv"
cp "$WORK/tvconv/libvyse_tvconv.so" "$OUT/"

echo "== what was built"
for lib in "$OUT"/*.so; do
  file "$lib"
  readelf -d "$lib" | grep -E 'SONAME|NEEDED' || true
done
qjs_syms="$(readelf --dyn-syms -W "$OUT/libquickjs_c_bridge_plugin.so" | grep -v ' UND ')"
for sym in jsSetMemoryLimit jsNewRuntime jsNewContext jsEval jsFreeRuntime jsCall jsNewString; do
  grep -qw "$sym" <<<"$qjs_syms" || { echo "libquickjs_c_bridge_plugin.so has no $sym"; exit 1; }
done
torr_syms="$(readelf --dyn-syms -W "$OUT/libtorrserver.so" | grep -v ' UND ')"
for sym in TorrServerStart TorrServerStop TorrServerIsRunning TorrServerFree; do
  grep -qw "$sym" <<<"$torr_syms" || { echo "libtorrserver.so has no $sym"; exit 1; }
done
usenet_syms="$(readelf --dyn-syms -W "$OUT/libvyse_usenet.so" | grep -v ' UND ')"
for sym in VyseUsenetStart VyseUsenetStop VyseUsenetError; do
  grep -qw "$sym" <<<"$usenet_syms" || { echo "libvyse_usenet.so has no $sym"; exit 1; }
done
conv_syms="$(readelf --dyn-syms -W "$OUT/libvyse_tvconv.so" | awk '$5=="GLOBAL" && $7!="UND" {print $8}')"
for sym in vtc_start vtc_probe vtc_open vtc_close vtc_status vtc_subtitles vtc_log vtc_free; do
  grep -qx "$sym" <<<"$conv_syms" || { echo "libvyse_tvconv.so has no $sym"; exit 1; }
done
if grep -vq '^vtc_' <<<"$conv_syms"; then echo "libvyse_tvconv.so exports more than vtc_*"; exit 1; fi
conv_needs="$(readelf -d "$OUT/libvyse_tvconv.so" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')"
for n in $conv_needs; do
  case "$n" in libc.so.6|libm.so.6|libpthread.so.0|libdl.so.2|ld-linux.so.3|libgcc_s.so.1) ;; *) echo "libvyse_tvconv.so needs $n"; exit 1 ;; esac
done
conv_abi="$(readelf -A "$OUT/libvyse_tvconv.so")"
if grep -q 'Tag_ABI_VFP_args: VFP registers' <<<"$conv_abi"; then echo "libvyse_tvconv.so calls the hard-float way"; exit 1; fi
echo "native libraries ready in $OUT"
