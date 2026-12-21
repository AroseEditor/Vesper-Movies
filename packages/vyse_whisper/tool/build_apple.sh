#!/bin/bash
set -euo pipefail

platform="${1:?which platform: macos, ios, ios-sim, tvos or tvos-sim}"
out="${2:?where the xcframework goes}"
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
builds="$here/build"

[ -f "$repo/third_party/whisper.cpp/src/whisper.cpp" ] || {
  echo "third_party/whisper.cpp is empty: git submodule update --init third_party/whisper.cpp" >&2
  exit 1
}
echo "whisper.cpp $(git -C "$repo/third_party/whisper.cpp" describe --tags --always 2>/dev/null || echo '?') for $platform"
mkdir -p "$builds"

build_slice() {
  local slice="$1" sdk="$2" arch="$3" floor="$4" system="${5:-}" blas="${6:-ON}"
  local build="$builds/$slice"
  local flags="-Wno-macro-redefined -Wno-shorten-64-to-32 -Wno-unused-command-line-argument -Werror=unguarded-availability -Werror=unguarded-availability-new"
  local args=(-G Xcode
    -DCMAKE_OSX_SYSROOT="$sdk"
    -DCMAKE_OSX_ARCHITECTURES="$arch"
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$floor"
    -DCMAKE_XCODE_ATTRIBUTE_SUPPORTED_PLATFORMS="$sdk"
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_REQUIRED=NO
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGN_IDENTITY=
    -DVYSE_WHISPER_BLAS="$blas"
    "-DCMAKE_C_FLAGS=$flags"
    "-DCMAKE_CXX_FLAGS=$flags")
  [ -z "$system" ] || args+=(-DCMAKE_SYSTEM_NAME="$system")
  rm -rf "$build"
  echo "== $slice ($sdk, $arch, from $floor, Accelerate's BLAS $blas)"
  cmake -S "$here/apple" -B "$build" "${args[@]}" > "$build.configure.log" 2>&1 || {
    tail -n 80 "$build.configure.log"
    echo "configuring $slice failed (the whole of it: $build.configure.log)" >&2
    exit 1
  }
  grep -E 'whisper.cpp version|BLAS|Accelerate|detected|Unknown|generic' "$build.configure.log" | head -n 20 || true
  cmake --build "$build" --config Release --target vyse_whisper_parts -- -quiet -jobs "$(sysctl -n hw.ncpu)"
  local parts=() name found names=(vyse_whisper_bridge whisper ggml ggml-base ggml-cpu)
  [ "$blas" = OFF ] || names+=(ggml-blas)
  for name in "${names[@]}"; do
    found="$(find "$build" -name "lib$name.a" -path '*Release*')"
    if [ -z "$found" ] || [ "$(printf '%s\n' "$found" | wc -l | tr -d ' ')" != 1 ]; then
      echo "$slice: lib$name.a: expected one, found: ${found:-none}" >&2
      exit 1
    fi
    parts+=("$found")
  done
  xcrun libtool -static -no_warning_for_no_symbols -o "$build/libvyse_whisper.a" "${parts[@]}"
}

case "$platform" in
  macos)
    build_slice macos-arm64 macosx arm64 14.0
    build_slice macos-x86_64 macosx x86_64 14.0
    mkdir -p "$builds/macos"
    lib="$builds/macos/libvyse_whisper.a"
    lipo -create "$builds/macos-arm64/libvyse_whisper.a" "$builds/macos-x86_64/libvyse_whisper.a" -output "$lib"
    ;;
  ios)      build_slice ios iphoneos arm64 15.5 iOS OFF;            lib="$builds/ios/libvyse_whisper.a" ;;
  ios-sim)  build_slice ios-sim iphonesimulator arm64 15.5 iOS OFF; lib="$builds/ios-sim/libvyse_whisper.a" ;;
  tvos)     build_slice tvos appletvos arm64 17.0 tvOS;            lib="$builds/tvos/libvyse_whisper.a" ;;
  tvos-sim) build_slice tvos-sim appletvsimulator arm64 17.0 tvOS; lib="$builds/tvos-sim/libvyse_whisper.a" ;;
  *) echo "no such platform: $platform (macos, ios, ios-sim, tvos, tvos-sim)" >&2; exit 2 ;;
esac

for arch in $(lipo -archs "$lib"); do
  missing=""
  symbols="$(nm -gU -arch "$arch" "$lib" 2>/dev/null || true)"
  for sym in vysetv_whisper_open vysetv_whisper_close vysetv_whisper_abort vysetv_whisper_transcribe vysetv_whisper_free vysetv_vad_probs; do
    grep -q " T _$sym\$" <<< "$symbols" || missing="$missing $sym"
  done
  [ -z "$missing" ] || { echo "not in libvyse_whisper.a ($arch):$missing" >&2; exit 1; }
done

rm -rf "$out"
mkdir -p "$(dirname "$out")"
xcodebuild -create-xcframework -library "$lib" -output "$out" > /dev/null
echo "$out: $(lipo -archs "$lib"), $(( $(stat -f%z "$lib") / 1048576 )) MB"
plutil -p "$out/Info.plist" | grep -E 'LibraryIdentifier|SupportedPlatform'
