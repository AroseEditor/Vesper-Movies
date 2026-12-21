#!/usr/bin/env bash

set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "Usage: $0 <bundle-dir> <x64|arm64> <output-dir>" >&2
    exit 1
fi

BUNDLE_DIR="$(realpath "$1")"
ARCH_SUFFIX="$2"
OUTPUT_DIR="$(realpath "$3")"
SCRIPT_DIR="$(dirname "$(realpath "$0")")"
APPIMAGETOOL="${APPIMAGETOOL:-appimagetool}"

case "$ARCH_SUFFIX" in
    x64) APPIMAGE_ARCH=x86_64 ;;
    arm64) APPIMAGE_ARCH=aarch64 ;;
    *)
        echo "Error: unknown arch '$ARCH_SUFFIX' (expected x64 or arm64)" >&2
        exit 1
        ;;
esac

for file in vyse_tv vesper_movies.sh; do
    if [[ ! -f "$BUNDLE_DIR/$file" ]]; then
        echo "Error: $file not found in $BUNDLE_DIR" >&2
        exit 1
    fi
done
for file in com.vyse.vyse_tv.desktop vesper_movies.png; do
    if [[ ! -f "$SCRIPT_DIR/$file" ]]; then
        echo "Error: $file not found in $SCRIPT_DIR" >&2
        exit 1
    fi
done

OUTPUT_NAME="Vesper_Movies_$APPIMAGE_ARCH.AppImage"
OUTPUT="$OUTPUT_DIR/$OUTPUT_NAME"

TOOL_ARGS=(--no-appstream)
if [[ -n "${RUNTIME_FILE:-}" ]]; then
    TOOL_ARGS+=(--runtime-file "$(realpath "$RUNTIME_FILE")")
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
APPDIR="$WORK_DIR/Vesper_Movies.AppDir"

echo "==> Assembling AppDir"
cp -a "$BUNDLE_DIR" "$APPDIR"

chmod 0755 "$APPDIR/vesper_movies.sh" "$APPDIR/vyse_tv"
ln -s vesper_movies.sh "$APPDIR/AppRun"

for helper in lib/torrserver lib/glib-2.0/gio-launch-desktop lib/gstreamer-1.0/gst-plugin-scanner; do
    if [[ -f "$APPDIR/$helper" ]]; then
        chmod 0755 "$APPDIR/$helper"
    fi
done
if [[ -s "$APPDIR/lib/torrserver" ]]; then
    echo "    torrent engine: bundled"
else
    echo "WARNING: no torrent engine in the bundle; the app would fetch one on first use" >&2
fi

cp "$SCRIPT_DIR/com.vyse.vyse_tv.desktop" "$APPDIR/"
ICON_DIR="$APPDIR/usr/share/icons/hicolor/256x256/apps"
mkdir -p "$ICON_DIR"
cp "$SCRIPT_DIR/vesper_movies.png" "$ICON_DIR/vesper_movies.png"
ln -s usr/share/icons/hicolor/256x256/apps/vesper_movies.png "$APPDIR/vesper_movies.png"
ln -s vesper_movies.png "$APPDIR/.DirIcon"

echo "==> Building $OUTPUT_NAME"
rm -f "$OUTPUT"
(cd "$OUTPUT_DIR" && OWD="$OUTPUT_DIR" ARCH="$APPIMAGE_ARCH" "$APPIMAGETOOL" "${TOOL_ARGS[@]}" "$APPDIR" "$OUTPUT")

chmod 0755 "$OUTPUT"
echo "==> Done"
ls -l "$OUTPUT"
