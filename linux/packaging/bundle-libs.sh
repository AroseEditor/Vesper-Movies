#!/usr/bin/env bash

set -euo pipefail

BUNDLE_DIR="$(realpath "$1")"
LIB_DIR="$BUNDLE_DIR/lib"
BINARY="$BUNDLE_DIR/vyse_tv"

if [[ ! -f "$BINARY" ]]; then
    echo "Error: binary not found at $BINARY" >&2
    exit 1
fi

EXCLUDE_PATTERN='linux-vdso\.so|ld-linux.*\.so|libc\.so|libm\.so|libpthread\.so|libdl\.so|librt\.so|libmvec\.so|libresolv\.so|libnss_.*\.so|libGL\.so|libEGL\.so|libGLX\.so|libGLESv2\.so|libGLdispatch\.so|libOpenGL\.so|libepoxy\.so|libvulkan\.so|libdrm\.so|libgbm\.so|libnvidia.*\.so|libcuda.*\.so|libasound\.so|libwayland.*\.so|libxcb.*\.so|libva.*\.so|libvdpau\.so|libX11\.so|libX11-xcb\.so|libXext\.so'

collect_deps() {
    ldd "$@" 2>/dev/null \
        | grep -oP '(?<==> )/\S+' \
        | sort -u \
        | grep -vE "$EXCLUDE_PATTERN" \
        || true
}

bundle_dlopen_lib() {
    local name="$1"
    local path
    path="$(ldconfig -p | grep -oP "/\S+/${name}[^\s]*" | head -1 || true)"
    if [[ -n "$path" && -f "$path" ]]; then
        local base
        base="$(basename "$path")"
        if [[ ! -f "$LIB_DIR/$base" ]]; then
            echo "==> Bundling dlopen'd library: $path"
            cp -L "$path" "$LIB_DIR/$base"
        fi
    else
        echo "WARNING: Could not find $name" >&2
    fi
}

echo "==> Discovering shared library dependencies..."

mapfile -t seed_files < <(find "$LIB_DIR" -name '*.so*' -type f 2>/dev/null; echo "$BINARY")

declare -A seen
while true; do
    mapfile -t deps < <(collect_deps "${seed_files[@]}")
    new_files=()
    for dep in "${deps[@]}"; do
        base="$(basename "$dep")"
        if [[ -z "${seen[$base]:-}" && ! -f "$LIB_DIR/$base" ]]; then
            seen[$base]=1
            cp -L "$dep" "$LIB_DIR/$base" 2>/dev/null || true
            new_files+=("$LIB_DIR/$base")
        fi
    done
    if [[ ${#new_files[@]} -eq 0 ]]; then
        break
    fi
    echo "    Bundled ${#new_files[@]} new libraries"
    seed_files=("${new_files[@]}")
done


bundle_module_dir() {
    local src_dir="$1" dest_dir="$2"
    if [[ -d "$src_dir" ]]; then
        echo "==> Bundling modules from $src_dir"
        mkdir -p "$dest_dir"
        find "$src_dir" -name '*.so' -exec cp -L {} "$dest_dir/" \;
        mapfile -t mod_deps < <(collect_deps "$dest_dir"/*.so 2>/dev/null)
        for dep in "${mod_deps[@]}"; do
            base="$(basename "$dep")"
            if [[ ! -f "$LIB_DIR/$base" ]]; then
                cp -L "$dep" "$LIB_DIR/$base" 2>/dev/null || true
            fi
        done
    fi
}

PIXBUF_MODULE_DIR="$(pkg-config --variable=gdk_pixbuf_moduledir gdk-pixbuf-2.0 2>/dev/null || true)"
PIXBUF_DEST="$LIB_DIR/gdk-pixbuf-2.0/2.10.0/loaders"
if [[ -n "$PIXBUF_MODULE_DIR" && -d "$PIXBUF_MODULE_DIR" ]]; then
    bundle_module_dir "$PIXBUF_MODULE_DIR" "$PIXBUF_DEST"
    GDK_PIXBUF_MODULEDIR="$PIXBUF_DEST" \
        gdk-pixbuf-query-loaders "$PIXBUF_DEST"/*.so > "$LIB_DIR/gdk-pixbuf-2.0/2.10.0/loaders.cache" 2>/dev/null || true
fi

GIO_MODULE_DIR="$(pkg-config --variable=giomoduledir gio-2.0 2>/dev/null || true)"
GIO_DEST="$LIB_DIR/gio/modules"
if [[ -n "$GIO_MODULE_DIR" && -d "$GIO_MODULE_DIR" ]]; then
    bundle_module_dir "$GIO_MODULE_DIR" "$GIO_DEST"
fi

if compgen -G "$LIB_DIR/libgio-2.0.so*" > /dev/null; then
    GLIB_LIBDIR="$(pkg-config --variable=libdir glib-2.0 2>/dev/null || true)"
    GIO_HELPER=""
    for candidate in "${GLIB_LIBDIR:+$GLIB_LIBDIR/glib-2.0/gio-launch-desktop}" \
        /usr/libexec/gio-launch-desktop \
        /usr/lib/glib-2.0/gio-launch-desktop; do
        if [[ -n "$candidate" && -x "$candidate" ]]; then
            GIO_HELPER="$candidate"
            break
        fi
    done
    if [[ -z "$GIO_HELPER" ]]; then
        echo "Error: libgio is bundled but no gio-launch-desktop helper was found on the build host." >&2
        echo "Without it, URL launching breaks on every distro whose glib layout differs from the builder's." >&2
        exit 1
    fi
    mkdir -p "$LIB_DIR/glib-2.0"
    cp -a "$GIO_HELPER" "$LIB_DIR/glib-2.0/gio-launch-desktop"
    echo "==> Bundled gio-launch-desktop from $GIO_HELPER"
fi

GTK_LIBDIR="$(pkg-config --variable=libdir gtk+-3.0 2>/dev/null || true)"
if [[ -n "$GTK_LIBDIR" ]]; then
    IM_MODULE_DIR="$GTK_LIBDIR/gtk-3.0/3.0.0/immodules"
    IM_DEST="$LIB_DIR/gtk-3.0/3.0.0/immodules"
    bundle_module_dir "$IM_MODULE_DIR" "$IM_DEST"

    if [[ -d "$IM_DEST" ]] && command -v gtk-query-immodules-3.0 &>/dev/null; then
        gtk-query-immodules-3.0 "$IM_DEST"/*.so > "$IM_DEST/../immodules.cache" 2>/dev/null || true
    fi

    PRINT_MODULE_DIR="$GTK_LIBDIR/gtk-3.0/3.0.0/printbackends"
    PRINT_DEST="$LIB_DIR/gtk-3.0/3.0.0/printbackends"
    bundle_module_dir "$PRINT_MODULE_DIR" "$PRINT_DEST"
fi

GST_PLUGIN_SRC="$(pkg-config --variable=pluginsdir gstreamer-1.0 2>/dev/null || true)"
GST_DEST="$LIB_DIR/gstreamer-1.0"
if [[ -n "$GST_PLUGIN_SRC" && -d "$GST_PLUGIN_SRC" ]] && compgen -G "$LIB_DIR/libgstreamer-1.0.so*" > /dev/null; then
    echo "==> Bundling GStreamer plugins from $GST_PLUGIN_SRC"
    mkdir -p "$GST_DEST"
    for plugin in coreelements playback typefindfunctions app audioconvert audioresample volume \
        audioparsers wavparse audiofx autodetect pulseaudio alsa; do
        if [[ -f "$GST_PLUGIN_SRC/libgst$plugin.so" ]]; then
            cp -L "$GST_PLUGIN_SRC/libgst$plugin.so" "$GST_DEST/"
        else
            echo "WARNING: GStreamer plugin '$plugin' not found on the build host" >&2
        fi
    done
    GST_SCANNER_DIR="$(pkg-config --variable=pluginscannerdir gstreamer-1.0 2>/dev/null || true)"
    GST_SCANNER=""
    for candidate in "${GST_SCANNER_DIR:+$GST_SCANNER_DIR/gst-plugin-scanner}" \
        /usr/libexec/gstreamer-1.0/gst-plugin-scanner \
        /usr/lib/x86_64-linux-gnu/gstreamer1.0/gstreamer-1.0/gst-plugin-scanner \
        /usr/lib/aarch64-linux-gnu/gstreamer1.0/gstreamer-1.0/gst-plugin-scanner; do
        if [[ -n "$candidate" && -x "$candidate" ]]; then
            GST_SCANNER="$candidate"
            break
        fi
    done
    if [[ -n "$GST_SCANNER" ]]; then
        cp -L "$GST_SCANNER" "$GST_DEST/gst-plugin-scanner"
        chmod 0755 "$GST_DEST/gst-plugin-scanner"
    fi
fi

echo "==> Resolving transitive dependencies of bundled modules..."
mapfile -t seed_files < <(find "$LIB_DIR" -name '*.so*' -type f 2>/dev/null)
while true; do
    mapfile -t deps < <(collect_deps "${seed_files[@]}")
    new_files=()
    for dep in "${deps[@]}"; do
        base="$(basename "$dep")"
        if [[ -z "${seen[$base]:-}" && ! -f "$LIB_DIR/$base" ]]; then
            seen[$base]=1
            cp -L "$dep" "$LIB_DIR/$base" 2>/dev/null || true
            new_files+=("$LIB_DIR/$base")
        fi
    done
    if [[ ${#new_files[@]} -eq 0 ]]; then
        break
    fi
    echo "    Bundled ${#new_files[@]} new libraries"
    seed_files=("${new_files[@]}")
done

SCHEMAS_SRC="/usr/share/glib-2.0/schemas"
SCHEMAS_DEST="$BUNDLE_DIR/share/glib-2.0/schemas"
if [[ -d "$SCHEMAS_SRC" ]]; then
    echo "==> Bundling GSettings schemas"
    mkdir -p "$SCHEMAS_DEST"
    cp "$SCHEMAS_SRC"/*.xml "$SCHEMAS_DEST/" 2>/dev/null || true
    cp "$SCHEMAS_SRC"/*.override "$SCHEMAS_DEST/" 2>/dev/null || true
    glib-compile-schemas "$SCHEMAS_DEST" 2>/dev/null || true
fi

echo "==> Stripping debug symbols..."
find "$LIB_DIR" -name '*.so*' -type f -exec strip --strip-unneeded {} \; 2>/dev/null || true

echo "==> Done. Bundled libraries in $LIB_DIR"
du -sh "$LIB_DIR"
